// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'independent_verifier.dart';
import 'models.dart';
import 'worker.dart';

/// Cancellation token passed to [AnytimeSolverAccelerator.run] so callers can
/// abort mid-search while preserving the best verified Stage-1 incumbent.
final class AnytimeCancellationToken {
  bool _canceled = false;
  DateTime? _canceledAtUtc;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCanceled => _canceled;
  DateTime? get canceledAtUtc => _canceledAtUtc;

  void cancel() {
    if (_canceled) {
      return;
    }
    _canceled = true;
    _canceledAtUtc = DateTime.now().toUtc();
    for (final fn in List<void Function()>.of(_listeners)) {
      fn();
    }
    _listeners.clear();
  }

  void addListener(void Function() listener) {
    if (_canceled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// Output of pre-filtering invalid/excluded choices before search.
final class ChoicePreFilterResult {
  ChoicePreFilterResult({
    required this.filteredRequest,
    required this.removedChoiceCount,
    required this.fromCache,
    required this.inputHash,
  });

  final SolverRequest filteredRequest;
  final int removedChoiceCount;
  final bool fromCache;
  final String inputHash;
}

/// Screens out provably unusable choices (unselected events, non-Chaldea or
/// zero-sample choices, `max == 0` excluded lock choices, and zero-run window
/// choices) and caches filtered combinations by `inputHash`.
final class ChoicePreFilter {
  final Map<String, SolverRequest> _cache = <String, SolverRequest>{};

  int get cacheSize => _cache.length;

  ChoicePreFilterResult filter(SolverRequest request) {
    final canonical = request.toCanonicalJson();
    final hash = sha256.convert(utf8.encode(canonical)).toString();
    final cached = _cache[hash];
    if (cached != null) {
      return ChoicePreFilterResult(
        filteredRequest: cached,
        removedChoiceCount: request.choices.length - cached.choices.length,
        fromCache: true,
        inputHash: hash,
      );
    }

    final selectedEvents = request.selectedEvents.toSet();
    final excludedChoiceIds = <String>{};
    for (final lock in request.locks) {
      if (lock.max == 0) {
        excludedChoiceIds.addAll(lock.choices);
      }
    }
    final activeWindowIds = <String>{
      for (final w in request.windows)
        if (w.maxRuns > 0) w.id,
    };

    final keptChoices = <SolverChoice>[
      for (final c in request.choices)
        if (selectedEvents.contains(c.event) &&
            c.approved &&
            c.source == 'chaldea' &&
            c.samples > 0 &&
            !excludedChoiceIds.contains(c.id) &&
            activeWindowIds.contains(c.window))
          c,
    ];
    final keptChoiceIds = <String>{for (final c in keptChoices) c.id};

    // Keep locks whose referenced choices still exist OR have min > 0 (so
    // infeasibility is NEVER silently dropped!).
    final keptLocks = <SolverLock>[
      for (final l in request.locks)
        if (l.min > 0 || l.choices.any(keptChoiceIds.contains))
          SolverLock(
            id: l.id,
            choices: <String>[
              for (final cid in l.choices)
                if (keptChoiceIds.contains(cid)) cid,
            ],
            min: l.min,
            max: l.max,
          ),
    ];

    final filtered = SolverRequest(
      version: request.version,
      selectedEvents: request.selectedEvents,
      targets: request.targets,
      people: request.people,
      apples: request.apples,
      windows: request.windows,
      choices: keptChoices,
      locks: keptLocks,
      tracks: request.tracks,
      rewards: request.rewards,
    );
    _cache[hash] = filtered;
    return ChoicePreFilterResult(
      filteredRequest: filtered,
      removedChoiceCount: request.choices.length - keptChoices.length,
      fromCache: false,
      inputHash: hash,
    );
  }
}

/// Safe macro-step block compilation preserving boundary alignment before
/// bond thresholds, rewards, locks, tea usage, and window transitions.
final class MacroBatchCompilation {
  MacroBatchCompilation({
    required this.batchedRequest,
    required Map<String, int> blockSizeByWindowId,
    required Map<String, (String, int)> packedAppleOrigin,
    required this.isBatched,
  })  : blockSizeByWindowId = Map<String, int>.unmodifiable(blockSizeByWindowId),
        packedAppleOrigin =
            Map<String, (String, int)>.unmodifiable(packedAppleOrigin);

  final SolverRequest batchedRequest;
  final Map<String, int> blockSizeByWindowId;

  /// Maps synthetic packed apple ID -> `(originalAppleId, packMultiplier)`.
  final Map<String, (String, int)> packedAppleOrigin;
  final bool isBatched;
}

/// Compiles safe uniform per-window block sizes `G_w` for long-horizon search
/// (`1000+` runs) while stopping strictly before passive bond boundaries, tea
/// runs, reward thresholds, and lock boundaries (`02-OPTIMIZER.md` § P4.06).
abstract final class MacroBatchCompiler {
  static MacroBatchCompilation compile({
    required SolverRequest request,
    required int targetBlockSize,
    bool disallowBatching = false,
  }) {
    if (targetBlockSize <= 1 || disallowBatching) {
      return MacroBatchCompilation(
        batchedRequest: request,
        blockSizeByWindowId: <String, int>{
          for (final w in request.windows) w.id: 1,
        },
        packedAppleOrigin: const <String, (String, int)>{},
        isBatched: false,
      );
    }

    final choiceWindowById = <String, String>{
      for (final c in request.choices) c.id: c.window,
    };
    final blockSizeByWindow = <String, int>{};

    for (final w in request.windows) {
      final wChoices =
          request.choices.where((c) => c.window == w.id).toList();
      if (w.maxRuns < 20 || wChoices.isEmpty) {
        blockSizeByWindow[w.id] = 1;
        continue;
      }
      // Never macro-batch windows with tea or passive bond ranges or segmented
      // per-window apple constraints.
      final hasTea = w.tea > 0 || wChoices.any((c) => c.tea);
      final hasPassiveBond = wChoices.any(
        (c) =>
            c.minBond.isNotEmpty ||
            c.beforeBond.isNotEmpty ||
            c.requireRoom.isNotEmpty,
      );
      if (hasTea ||
          hasPassiveBond ||
          w.appleMin.isNotEmpty ||
          w.appleMax.isNotEmpty) {
        blockSizeByWindow[w.id] = 1;
        continue;
      }

      // Start from a divisor of maxRuns <= targetBlockSize.
      var g = math.min<int>(targetBlockSize, w.maxRuns);
      // Align strictly with lock bounds touching this window; refuse batching
      // if a lock spans multiple windows.
      var safe = true;
      for (final lock in request.locks) {
        final touchesThis =
            lock.choices.any((cid) => choiceWindowById[cid] == w.id);
        if (!touchesThis) continue;
        final spansMultiple = lock.choices
            .map((cid) => choiceWindowById[cid])
            .whereType<String>()
            .toSet()
            .length > 1;
        if (spansMultiple) {
          safe = false;
          break;
        }
        if (lock.min > 0) {
          g = _gcd(g, lock.min);
        }
        if (lock.max != null && lock.max! > 0) {
          g = _gcd(g, lock.max!);
        }
      }
      if (!safe || g <= 1) {
        blockSizeByWindow[w.id] = 1;
        continue;
      }

      // Align strictly with reward thresholds on tracks incremented in this
      // window so no reward threshold is skipped silently mid-block.
      final windowTracks = <String>{
        for (final c in wChoices) ...c.tracks.keys,
      };
      for (final rew in request.rewards) {
        if (!windowTracks.contains(rew.track)) continue;
        for (final c in wChoices) {
          final inc = c.tracks[rew.track] ?? 0;
          if (inc <= 0) continue;
          if (rew.first % inc == 0) {
            final runsToFirst = rew.first ~/ inc;
            if (runsToFirst > 0) {
              g = _gcd(g, runsToFirst);
            }
          } else {
            g = 1;
          }
          if (rew.limit > 1 && rew.every % inc == 0) {
            final runsPerEvery = rew.every ~/ inc;
            if (runsPerEvery > 0) {
              g = _gcd(g, runsPerEvery);
            }
          }
        }
      }

      // Align with bond stone milestones so crossing lands on a block boundary.
      for (final p in request.people) {
        for (final c in wChoices) {
          final bInc = c.bond[p.id] ?? 0;
          if (bInc <= 0) continue;
          for (final ms in p.stones) {
            if (ms.at % bInc == 0) {
              final runsToStone = ms.at ~/ bInc;
              if (runsToStone > 0 && runsToStone < g) {
                g = _gcd(g, runsToStone);
              }
            }
          }
        }
      }

      g = _gcd(g, w.maxRuns);
      blockSizeByWindow[w.id] = math.max<int>(1, g);
    }

    final anyBatched = blockSizeByWindow.values.any((g) => g > 1);
    if (!anyBatched) {
      return MacroBatchCompilation(
        batchedRequest: request,
        blockSizeByWindowId: blockSizeByWindow,
        packedAppleOrigin: const <String, (String, int)>{},
        isBatched: false,
      );
    }

    final scaledWindows = <SolverWindow>[
      for (final w in request.windows)
        SolverWindow(
          id: w.id,
          ap: w.ap,
          maxRuns: w.maxRuns ~/ (blockSizeByWindow[w.id] ?? 1),
          carryCap: w.carryCap,
          tea: w.tea,
          teaUntil: w.teaUntil,
          appleMin: w.appleMin,
          appleMax: w.appleMax,
        ),
    ];

    final scaledChoices = <SolverChoice>[
      for (final c in request.choices)
        () {
          final g = blockSizeByWindow[c.window] ?? 1;
          if (g <= 1) return c;
          return SolverChoice(
            id: c.id,
            event: c.event,
            window: c.window,
            quest: c.quest,
            team: c.team,
            setup: c.setup,
            source: c.source,
            samples: c.samples,
            approved: c.approved,
            ap: c.ap * g,
            items: <String, int>{
              for (final e in c.items.entries) e.key: e.value * g,
            },
            tracks: <String, int>{
              for (final e in c.tracks.entries) e.key: e.value * g,
            },
            bond: <String, int>{
              for (final e in c.bond.entries) e.key: e.value * g,
            },
            tea: c.tea,
            requireRoom: c.requireRoom,
            minBond: c.minBond,
            beforeBond: c.beforeBond,
          );
        }(),
    ];

    final scaledLocks = <SolverLock>[
      for (final l in request.locks)
        () {
          final windows = l.choices
              .map((cid) => choiceWindowById[cid])
              .whereType<String>()
              .toSet();
          final g = windows.length == 1
              ? (blockSizeByWindow[windows.first] ?? 1)
              : 1;
          if (g <= 1) return l;
          return SolverLock(
            id: l.id,
            choices: l.choices,
            min: l.min ~/ g,
            max: l.max == null ? null : l.max! ~/ g,
          );
        }(),
    ];

    // Pack small apples into macro-packs so `pay(s, blockCost)` never explodes
    // combinatorially on 10-AP/40-AP apples during 1,000+ run searches.
    final minBatchedChoiceAp = scaledChoices.fold<int>(
      0,
      (acc, c) => acc == 0 ? c.ap : math.min<int>(acc, c.ap),
    );
    final returnedAppleIds = <String>{
      for (final r in request.rewards) ...r.apples.keys,
    };
    final packedApples = <SolverApple>[];
    final packedOrigin = <String, (String, int)>{};
    // Target each apple pack to cover roughly 1 macro-step cost so `pay()`
    // explores O(appleTypes) instead of O(combinations^4) per macro-step.
    final targetPackAp = math.max<int>(140, minBatchedChoiceAp);

    for (final a in request.apples) {
      final spendable = math.max<int>(0, a.stock - a.reserve);
      final effectiveSpendable =
          a.limit == null ? spendable : math.min<int>(spendable, a.limit!);
      final isReturned = returnedAppleIds.contains(a.id);

      if (effectiveSpendable >= 4 && a.ap < targetPackAp) {
        final packSize = math.min<int>(
          effectiveSpendable,
          math.max<int>(2, targetPackAp ~/ a.ap),
        );
        final packCount = effectiveSpendable ~/ packSize;
        if (packCount > 0) {
          final packId = '__pack_${a.id}';
          packedOrigin[packId] = (a.id, packSize);
          packedApples.add(
            SolverApple(
              id: packId,
              ap: a.ap * packSize,
              stock: packCount,
              reserve: 0,
              limit: a.limit == null ? null : a.limit! ~/ packSize,
            ),
          );
          if (isReturned) {
            // Keep original apple ID with 0 initial spendable stock so reward
            // returns still land cleanly without duplicating packed stock.
            packedApples.add(
              SolverApple(
                id: a.id,
                ap: a.ap,
                stock: a.reserve,
                reserve: a.reserve,
                limit: a.limit,
              ),
            );
          }
          continue;
        }
      }
      packedApples.add(a);
    }

    return MacroBatchCompilation(
      batchedRequest: SolverRequest(
        version: request.version,
        selectedEvents: request.selectedEvents,
        targets: request.targets,
        people: request.people,
        apples: packedApples,
        windows: scaledWindows,
        choices: scaledChoices,
        locks: scaledLocks,
        tracks: request.tracks,
        rewards: request.rewards,
      ),
      blockSizeByWindowId: blockSizeByWindow,
      packedAppleOrigin: packedOrigin,
      isBatched: true,
    );
  }

  static Map<String, int> _unpackAppleMap(
    Object? rawMap,
    Map<String, (String, int)> packedOrigin,
  ) {
    final result = <String, int>{};
    if (rawMap is Map<Object?, Object?>) {
      for (final e in rawMap.entries) {
        final key = e.key.toString();
        final count = (e.value as num?)?.toInt() ?? 0;
        final origin = packedOrigin[key];
        if (origin != null) {
          final (origId, mult) = origin;
          result[origId] = (result[origId] ?? 0) + count * mult;
        } else {
          result[key] = (result[key] ?? 0) + count;
        }
      }
    }
    return result;
  }

  /// Expands a macro-batched [SolverSolveResponse] back into 1-run canonical
  /// run counts and unpacked apple counts (strictly marking
  /// `status = 'candidate'`, `exhaustive = false` whenever batching was active!).
  static SolverSolveResponse expandResponse({
    required SolverSolveResponse batchedResponse,
    required MacroBatchCompilation compilation,
  }) {
    if (!compilation.isBatched) {
      return batchedResponse;
    }
    final plan = batchedResponse.plan;
    if (plan == null) {
      return SolverSolveResponse(
        stamp: batchedResponse.stamp,
        status: 'unknown',
        exhaustive: false,
        truncated: true,
        pruned: batchedResponse.pruned,
        visited: batchedResponse.visited,
        skipped: batchedResponse.skipped,
        plan: null,
        closest: batchedResponse.closest,
        beforeSwitchReduction: null,
        frontier: const <Map<String, Object?>>[],
        rawResult: <String, Object?>{
          ...batchedResponse.rawResult,
          'status': 'unknown',
          'exhaustive': false,
        },
      );
    }

    final rawSteps = (plan['steps'] as List<Object?>?) ?? const <Object?>[];
    var expandedTotalRuns = 0;
    final expandedSteps = <Map<String, Object?>>[];
    for (final raw in rawSteps) {
      final stepMap = Map<String, Object?>.from(raw! as Map);
      final wId = (stepMap['window'] as String?) ?? '';
      final g = compilation.blockSizeByWindowId[wId] ?? 1;
      final blockRuns = (stepMap['runs'] as num?)?.toInt() ?? 0;
      final realRuns = blockRuns * g;
      expandedTotalRuns += realRuns;
      final after = stepMap['after'] is Map
          ? Map<String, Object?>.from(stepMap['after']! as Map)
          : <String, Object?>{};
      after['runs'] = expandedTotalRuns;
      if (compilation.packedAppleOrigin.isNotEmpty) {
        after['apples'] = _unpackAppleMap(
          after['apples'],
          compilation.packedAppleOrigin,
        );
        after['returned'] = _unpackAppleMap(
          after['returned'],
          compilation.packedAppleOrigin,
        );
      }
      stepMap['runs'] = realRuns;
      stepMap['after'] = after;
      expandedSteps.add(stepMap);
    }

    final expandedPlan = Map<String, Object?>.from(plan)
      ..['runs'] = expandedTotalRuns
      ..['steps'] = expandedSteps;
    if (compilation.packedAppleOrigin.isNotEmpty) {
      expandedPlan['apples'] = _unpackAppleMap(
        expandedPlan['apples'],
        compilation.packedAppleOrigin,
      );
      expandedPlan['returned'] = _unpackAppleMap(
        expandedPlan['returned'],
        compilation.packedAppleOrigin,
      );
    }

    return SolverSolveResponse(
      stamp: batchedResponse.stamp,
      // Macro-batched result is ALWAYS a candidate, NEVER proven optimal!
      status: 'candidate',
      exhaustive: false,
      truncated: batchedResponse.truncated,
      pruned: true,
      visited: batchedResponse.visited,
      skipped: batchedResponse.skipped,
      plan: expandedPlan,
      closest: null,
      beforeSwitchReduction: batchedResponse.beforeSwitchReduction,
      frontier: batchedResponse.frontier,
      rawResult: <String, Object?>{
        ...batchedResponse.rawResult,
        'status': 'candidate',
        'exhaustive': false,
        'plan': expandedPlan,
      },
    );
  }

  static int _gcd(int a, int b) {
    var x = a.abs();
    var y = b.abs();
    while (y != 0) {
      final t = x % y;
      x = y;
      y = t;
    }
    return x == 0 ? 1 : x;
  }
}

/// Telemetry recorded for each executed stage of [AnytimeSolverAccelerator].
final class AnytimeStageTelemetry {
  AnytimeStageTelemetry({
    required this.stageIndex,
    required this.label,
    required Map<String, int> blockSizes,
    required this.beam,
    required this.maxNodes,
    required this.elapsedMs,
    required this.visited,
    required this.status,
    required this.hasFeasiblePlan,
    required this.improvedIncumbent,
    required this.verifiedValid,
  }) : blockSizes = Map<String, int>.unmodifiable(blockSizes);

  final int stageIndex;
  final String label;
  final Map<String, int> blockSizes;
  final int beam;
  final int maxNodes;
  final int elapsedMs;
  final int visited;
  final String status;
  final bool hasFeasiblePlan;
  final bool improvedIncumbent;
  final bool verifiedValid;
}

/// Final result of a two-stage anytime solve with strict monotonicity and
/// honesty invariants (`docs/handoff/02-OPTIMIZER.md` § P4.06).
final class AnytimeSolveResult {
  AnytimeSolveResult({
    required this.status,
    required this.exhaustive,
    required this.isHeuristicAccelerated,
    required this.canceled,
    required this.bestResponse,
    required List<AnytimeStageTelemetry> stages,
    required this.firstFeasibleMs,
    required this.totalElapsedMs,
    required this.cancelLatencyMs,
    required this.preFilterCacheHit,
    required this.removedChoicesByPreFilter,
  }) : stages = List<AnytimeStageTelemetry>.unmodifiable(stages);

  /// `'optimal'` ONLY when Stage 2 ran exact un-batched exhaustive search;
  /// `'candidate'` whenever feasible via bounded beam or macro-batching;
  /// `'infeasible'` ONLY when exact un-batched exhaustive search proved none;
  /// `'unknown'` otherwise.
  final String status;
  final bool exhaustive;
  final bool isHeuristicAccelerated;
  final bool canceled;
  final SolverSolveResponse? bestResponse;
  final List<AnytimeStageTelemetry> stages;
  final int? firstFeasibleMs;
  final int totalElapsedMs;
  final int? cancelLatencyMs;
  final bool preFilterCacheHit;
  final int removedChoicesByPreFilter;
}

/// Two-stage anytime solver accelerator over [SolverWorkerPort]:
/// - Pre-filters invalid/excluded choices (cached by `inputHash`).
/// - **Stage 1**: fast narrow-beam (plus safe macro-batching on long horizons)
///   for rapid first-feasible UI feedback.
/// - **Stage 2**: wider/finer background search (or exact `beam=0` on small
///   inputs) that NEVER overwrites a better feasible incumbent and NEVER
///   claims `optimal` when truncated, pruned, or macro-batched.
/// - Cleanly honors [AnytimeCancellationToken], preserving the best verified
///   incumbent.
final class AnytimeSolverAccelerator {
  AnytimeSolverAccelerator({
    required this.worker,
    ChoicePreFilter? preFilter,
  }) : _preFilter = preFilter ?? ChoicePreFilter();

  final SolverWorkerPort worker;
  final ChoicePreFilter _preFilter;
  int _seq = 0;

  Future<AnytimeSolveResult> run({
    required AccountKey accountKey,
    required SolverRequest request,
    required SolverOptions baseOptions,
    String? snapshotId,
    int planRevision = 1,
    String dataVersion = 'local',
    String ruleVersion = 'v1',
    int stage1Beam = 16,
    int stage1MaxNodes = 8000,
    int stage1BlockSize = 50,
    int stage2Beam = 64,
    int stage2MaxNodes = 60000,
    int stage2BlockSize = 10,
    bool allowExactStage2 = false,
    AnytimeCancellationToken? cancelToken,
    void Function(AnytimeStageTelemetry stage, SolverSolveResponse? incumbent)?
        onStageComplete,
  }) async {
    final totalWatch = Stopwatch()..start();
    final pre = _preFilter.filter(request);
    final filtered = pre.filteredRequest;
    final totalHorizon =
        filtered.windows.fold<int>(0, (sum, w) => sum + w.maxRuns);
    final isLongHorizon = totalHorizon >= 80;

    final stages = <AnytimeStageTelemetry>[];
    SolverSolveResponse? bestIncumbent;
    int? firstFeasibleMs;
    int? cancelLatencyMs;
    var heuristicUsed = false;

    void onCancelTriggered() {
      unawaited(worker.cancelActive());
    }

    cancelToken?.addListener(onCancelTriggered);

    Future<SolverSolveResponse?> executeStage({
      required int stageIndex,
      required String label,
      required int beam,
      required int maxNodes,
      required int targetBlockSize,
    }) async {
      if (cancelToken?.isCanceled ?? false) {
        return null;
      }
      final stageWatch = Stopwatch()..start();
      final compilation = MacroBatchCompiler.compile(
        request: filtered,
        targetBlockSize: isLongHorizon ? targetBlockSize : 1,
        disallowBatching: baseOptions.appleCountLimit != null,
      );
      if (compilation.isBatched || beam > 0) {
        heuristicUsed = true;
      }

      final canonical = compilation.batchedRequest.toCanonicalJson();
      final stageHash = sha256.convert(utf8.encode(canonical)).toString();
      final stageStamp = SolverJobStamp(
        requestId: ++_seq,
        accountKey: accountKey,
        snapshotId: snapshotId,
        planRevision: planRevision,
        dataVersion: dataVersion,
        ruleVersion: ruleVersion,
        inputHash: stageHash,
      );
      final stageOpts = SolverOptions(
        mode: baseOptions.mode,
        beam: beam,
        maxNodes: maxNodes,
        grossLimit: baseOptions.grossLimit,
        appleCountLimit: baseOptions.appleCountLimit,
        stonesFirst: baseOptions.stonesFirst,
        weights: baseOptions.weights,
        switchLoss: baseOptions.switchLoss,
      );

      SolverSolveResponse rawResp;
      try {
        rawResp = await worker.solve(
          SolverJobRequest(
            stamp: stageStamp,
            inputJson: Map<String, Object?>.from(
              jsonDecode(canonical) as Map,
            ),
            options: stageOpts,
          ),
        );
      } catch (_) {
        stageWatch.stop();
        if (cancelToken != null &&
            cancelToken.isCanceled &&
            cancelToken.canceledAtUtc != null) {
          cancelLatencyMs ??= DateTime.now()
              .toUtc()
              .difference(cancelToken.canceledAtUtc!)
              .inMilliseconds
              .abs();
        }
        return null;
      }

      stageWatch.stop();
      if (cancelToken?.isCanceled ?? false) {
        if (cancelToken!.canceledAtUtc != null) {
          cancelLatencyMs ??= DateTime.now()
              .toUtc()
              .difference(cancelToken.canceledAtUtc!)
              .inMilliseconds
              .abs();
        }
        return null;
      }

      final expanded = MacroBatchCompiler.expandResponse(
        batchedResponse: rawResp,
        compilation: compilation,
      );

      // Enforce honesty: never allow optimal if beam > 0 or batched or pruned.
      final honestStatus = expanded.plan != null
          ? (!compilation.isBatched &&
                  beam == 0 &&
                  expanded.exhaustive &&
                  !expanded.truncated &&
                  !expanded.pruned)
              ? 'optimal'
              : 'candidate'
          : (!compilation.isBatched &&
                  beam == 0 &&
                  expanded.exhaustive &&
                  !expanded.truncated &&
                  !expanded.pruned)
              ? 'infeasible'
              : 'unknown';

      final honestResp = SolverSolveResponse(
        stamp: expanded.stamp,
        status: honestStatus,
        exhaustive: honestStatus == 'optimal' || honestStatus == 'infeasible',
        truncated: expanded.truncated,
        pruned: expanded.pruned || compilation.isBatched || beam > 0,
        visited: expanded.visited,
        skipped: expanded.skipped,
        plan: expanded.plan,
        closest: expanded.closest,
        beforeSwitchReduction: expanded.beforeSwitchReduction,
        frontier: expanded.frontier,
        rawResult: <String, Object?>{
          ...expanded.rawResult,
          'status': honestStatus,
          'exhaustive':
              honestStatus == 'optimal' || honestStatus == 'infeasible',
        },
      );

      // Independently verify every feasible plan against original 1-run request!
      var verifiedValid = true;
      if (honestResp.plan != null) {
        final report = IndependentPlanVerifier.verifySolverResponse(
          request: request,
          response: honestResp,
          options: baseOptions,
        );
        verifiedValid = report.isValid;
      }

      var improved = false;
      if (honestResp.plan != null && verifiedValid) {
        firstFeasibleMs ??= totalWatch.elapsedMilliseconds;
        if (bestIncumbent == null || bestIncumbent!.plan == null) {
          bestIncumbent = honestResp;
          improved = true;
        } else {
          final cmp = IndependentPlanVerifier.comparePlans(
            request: request,
            planA: honestResp.plan!,
            planB: bestIncumbent!.plan!,
            options: baseOptions,
          );
          if (cmp > 0) {
            bestIncumbent = honestResp;
            improved = true;
          } else if (cmp == 0 &&
              honestResp.status == 'optimal' &&
              bestIncumbent!.status != 'optimal') {
            // Same best objective, now proven optimal by exact exhaustive Stage 2.
            bestIncumbent = honestResp;
            improved = true;
          }
        }
      } else if (bestIncumbent == null && honestResp.status == 'infeasible') {
        bestIncumbent = honestResp;
      }

      final telemetry = AnytimeStageTelemetry(
        stageIndex: stageIndex,
        label: label,
        blockSizes: compilation.blockSizeByWindowId,
        beam: beam,
        maxNodes: maxNodes,
        elapsedMs: stageWatch.elapsedMilliseconds,
        visited: honestResp.visited,
        status: honestResp.status,
        hasFeasiblePlan: honestResp.plan != null && verifiedValid,
        improvedIncumbent: improved,
        verifiedValid: verifiedValid,
      );
      stages.add(telemetry);
      onStageComplete?.call(telemetry, bestIncumbent);
      return honestResp;
    }

    try {
      // Stage 1: Fast narrow-beam (with safe macro-batching on long horizons).
      final stage1Resp = await executeStage(
        stageIndex: 1,
        label: isLongHorizon ? 'stage1_fast_macro_narrow' : 'stage1_fast_narrow',
        beam: stage1Beam,
        maxNodes: stage1MaxNodes,
        targetBlockSize: stage1BlockSize,
      );

      // Automatic un-batched fallback if Stage 1 macro-batch failed verification.
      if (bestIncumbent == null &&
          isLongHorizon &&
          stage1Resp != null &&
          !(cancelToken?.isCanceled ?? false)) {
        await executeStage(
          stageIndex: 1,
          label: 'stage1_fallback_unit_narrow',
          beam: stage1Beam,
          maxNodes: stage1MaxNodes,
          targetBlockSize: 1,
        );
      }

      // Stage 2: Wider/finer background search (or exact beam=0 when allowed).
      if (!(cancelToken?.isCanceled ?? false)) {
        final useExact = allowExactStage2 && !isLongHorizon;
        await executeStage(
          stageIndex: 2,
          label: useExact
              ? 'stage2_exact_exhaustive'
              : (isLongHorizon
                  ? 'stage2_wide_refined_macro'
                  : 'stage2_wide_beam'),
          beam: useExact ? 0 : stage2Beam,
          maxNodes: stage2MaxNodes,
          targetBlockSize: useExact ? 1 : stage2BlockSize,
        );
      } else if (cancelToken != null && cancelToken.canceledAtUtc != null) {
        cancelLatencyMs ??= DateTime.now()
            .toUtc()
            .difference(cancelToken.canceledAtUtc!)
            .inMilliseconds
            .abs();
      }
    } finally {
      cancelToken?.removeListener(onCancelTriggered);
      totalWatch.stop();
    }

    final finalStatus = bestIncumbent?.status ?? 'unknown';
    final finalExhaustive =
        bestIncumbent != null &&
        bestIncumbent!.exhaustive &&
        (finalStatus == 'optimal' || finalStatus == 'infeasible');

    return AnytimeSolveResult(
      status: finalStatus,
      exhaustive: finalExhaustive,
      isHeuristicAccelerated: heuristicUsed && !finalExhaustive,
      canceled: cancelToken?.isCanceled ?? false,
      bestResponse: bestIncumbent,
      stages: stages,
      firstFeasibleMs: firstFeasibleMs,
      totalElapsedMs: totalWatch.elapsedMilliseconds,
      cancelLatencyMs: cancelLatencyMs,
      preFilterCacheHit: pre.fromCache,
      removedChoicesByPreFilter: pre.removedChoiceCount,
    );
  }
}
