// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'models.dart';
import 'worker.dart';

/// Single actionable counterfactual relaxation suggestion computed on a cloned
/// request (NEVER auto-applied or persisted without explicit user confirmation).
final class ConflictRelaxationSuggestion {
  ConflictRelaxationSuggestion({
    required this.suggestionId,
    required this.category,
    required this.summary,
    required this.producesFeasiblePlan,
    required this.counterfactualStatus,
    this.counterfactualRuns,
    Map<String, Object?> parameters = const <String, Object?>{},
  }) : parameters = Map<String, Object?>.unmodifiable(parameters);

  final String suggestionId;
  final String category;
  final String summary;
  final bool producesFeasiblePlan;
  final String counterfactualStatus;
  final int? counterfactualRuns;
  final Map<String, Object?> parameters;
}

/// Complete conflict diagnostic & counterfactual relaxation report for an
/// `infeasible` or `unknown` solver outcome (`docs/handoff/02-OPTIMIZER.md` § P4.04).
final class ConflictAnalysis {
  ConflictAnalysis({
    required this.solverStatus,
    required this.isProvenInfeasible,
    required this.theoreticalMinApRequired,
    required this.maxAvailableApUpper,
    required this.theoreticalApDeficit,
    required Map<String, int> unmetLockRunsByLockId,
    required Map<String, int> unmetHardTargetByItemId,
    required Map<String, Map<String, int>> unmetWindowAppleByWindowId,
    required List<ConflictRelaxationSuggestion> suggestions,
  })  : unmetLockRunsByLockId =
            Map<String, int>.unmodifiable(unmetLockRunsByLockId),
        unmetHardTargetByItemId =
            Map<String, int>.unmodifiable(unmetHardTargetByItemId),
        unmetWindowAppleByWindowId =
            Map<String, Map<String, int>>.unmodifiable(<String, Map<String, int>>{
          for (final MapEntry<String, Map<String, int>> e
              in unmetWindowAppleByWindowId.entries)
            e.key: Map<String, int>.unmodifiable(e.value),
        }),
        suggestions = List<ConflictRelaxationSuggestion>.unmodifiable(
          suggestions,
        );

  /// `'infeasible'` or `'unknown'`.
  final String solverStatus;

  /// Strictly `true` ONLY when `solverStatus == 'infeasible'` AND the solver
  /// exhausted the search space (`exhaustive == true`). Premature beam/node cap
  /// (`unknown`) NEVER claims proven infeasibility!
  final bool isProvenInfeasible;

  /// Deterministic theoretical AP lower bound across hard locks & hard targets.
  final int theoreticalMinApRequired;

  /// Upper bound on available AP (natural AP + spendable apples + proven finite
  /// reward apple returns).
  final int maxAvailableApUpper;

  /// `max(0, theoreticalMinApRequired - maxAvailableApUpper)`.
  final int theoreticalApDeficit;

  final Map<String, int> unmetLockRunsByLockId;
  final Map<String, int> unmetHardTargetByItemId;
  final Map<String, Map<String, int>> unmetWindowAppleByWindowId;
  final List<ConflictRelaxationSuggestion> suggestions;
}

/// Callback invoked by [ConflictExplainer] to run isolated counterfactual probes
/// on cloned [SolverRequest]s.
typedef CounterfactualProbeFn = Future<SolverSolveResponse> Function(
  SolverRequest counterfactualRequest,
  SolverOptions options,
);

/// Computes theoretical AP/resource lower-bound shortfalls FIRST, then runs
/// single-constraint counterfactual relaxation probes on cloned inputs without
/// ever mutating the caller's original request or locks (`02-OPTIMIZER.md` § P4.04).
abstract final class ConflictExplainer {
  static Future<ConflictAnalysis> analyze({
    required SolverRequest originalRequest,
    required SolverSolveResponse response,
    required SolverOptions options,
    required CounterfactualProbeFn probeSolve,
  }) async {
    final bool isProvenInfeasible =
        response.status == 'infeasible' && response.exhaustive;

    // 1. Deterministic theoretical AP lower bound across locks and hard targets.
    final Map<String, SolverChoice> choiceById = <String, SolverChoice>{
      for (final SolverChoice c in originalRequest.choices) c.id: c,
    };
    final Map<String, SolverApple> appleById = <String, SolverApple>{
      for (final SolverApple a in originalRequest.apples) a.id: a,
    };

    int minApForLocks = 0;
    for (final SolverLock lock in originalRequest.locks) {
      if (lock.min <= 0) {
        continue;
      }
      int? cheapestAp;
      for (final String cid in lock.choices) {
        final SolverChoice? c = choiceById[cid];
        if (c != null) {
          cheapestAp = cheapestAp == null ? c.ap : math.min<int>(cheapestAp, c.ap);
        }
      }
      if (cheapestAp != null) {
        // Conservative lower bound: at least max individual lock AP requirement.
        minApForLocks = math.max<int>(minApForLocks, lock.min * cheapestAp);
      }
    }

    int minApForHardTargets = 0;
    for (final SolverTarget t in originalRequest.targets) {
      if (!t.hard) {
        continue;
      }
      // Subtract maximum finite reward contributions for this target first.
      int rewardMax = 0;
      for (final SolverReward r in originalRequest.rewards) {
        final int perTrigger = r.items[t.id] ?? 0;
        if (perTrigger > 0) {
          rewardMax += perTrigger * r.limit;
        }
      }
      final int remainingNeed = math.max<int>(0, t.need - rewardMax);
      if (remainingNeed == 0) {
        continue;
      }
      double bestApPerUnit = double.infinity;
      for (final SolverChoice c in originalRequest.choices) {
        final int drop = c.items[t.id] ?? 0;
        if (drop > 0) {
          final double ratio = c.ap / drop;
          if (ratio < bestApPerUnit) {
            bestApPerUnit = ratio;
          }
        }
      }
      if (bestApPerUnit.isFinite) {
        minApForHardTargets = math.max<int>(
          minApForHardTargets,
          (remainingNeed * bestApPerUnit).ceil(),
        );
      }
    }

    final int theoreticalMinApRequired =
        math.max<int>(minApForLocks, minApForHardTargets);

    // Upper bound on available AP: natural AP + spendable apples (bounded by
    // global limit & grossLimit) + finite reward apple returns.
    int naturalApTotal = 0;
    for (final SolverWindow w in originalRequest.windows) {
      naturalApTotal += w.ap;
    }
    int spendableAppleAp = 0;
    for (final SolverApple a in originalRequest.apples) {
      final int spendable = math.max<int>(0, a.stock - a.reserve);
      final int capped =
          a.limit == null ? spendable : math.min<int>(spendable, a.limit!);
      spendableAppleAp += capped * a.ap;
    }
    int finiteReturnAppleAp = 0;
    for (final SolverReward r in originalRequest.rewards) {
      for (final MapEntry<String, int> e in r.apples.entries) {
        final SolverApple? a = appleById[e.key];
        if (a != null && e.value > 0) {
          finiteReturnAppleAp += e.value * r.limit * a.ap;
        }
      }
    }
    final int grossCap = options.grossLimit ?? (spendableAppleAp + finiteReturnAppleAp);
    int availableAppleApUpper = spendableAppleAp + finiteReturnAppleAp;
    if (options.appleCountLimit != null) {
      final piecesById = <String, ({int ap, int count})>{};
      for (final SolverApple a in originalRequest.apples) {
        final spendable = math.max<int>(0, a.stock - a.reserve);
        final capped =
            a.limit == null ? spendable : math.min<int>(spendable, a.limit!);
        piecesById[a.id] = (ap: a.ap, count: capped);
      }
      for (final SolverReward r in originalRequest.rewards) {
        for (final e in r.apples.entries) {
          final a = appleById[e.key];
          if (a == null || e.value <= 0) continue;
          final prior = piecesById[a.id];
          piecesById[a.id] = (
            ap: a.ap,
            count: (prior?.count ?? 0) + e.value * r.limit,
          );
        }
      }
      final pieces = piecesById.values.toList()
        ..sort((a, b) => b.ap.compareTo(a.ap));
      var remaining = options.appleCountLimit!;
      var apUpper = 0;
      for (final piece in pieces) {
        if (remaining <= 0) break;
        final take = math.min<int>(remaining, piece.count);
        apUpper += take * piece.ap;
        remaining -= take;
      }
      availableAppleApUpper = apUpper;
    }
    final int maxAvailableApUpper =
        naturalApTotal + math.min<int>(availableAppleApUpper, grossCap);
    final int theoreticalApDeficit =
        math.max<int>(0, theoreticalMinApRequired - maxAvailableApUpper);

    // 2. Extract exact per-category shortfalls from `response.closest`.
    final Map<String, Object?> closest = response.closest ?? const <String, Object?>{};
    final Map<String, int> unmetLocks = <String, int>{};
    final Object? rawLockShort = closest['lockShortfall'];
    if (rawLockShort is Map<Object?, Object?>) {
      for (final MapEntry<Object?, Object?> e in rawLockShort.entries) {
        final int v = (e.value as num?)?.toInt() ?? 0;
        if (v > 0) {
          unmetLocks[e.key.toString()] = v;
        }
      }
    } else {
      for (final SolverLock l in originalRequest.locks) {
        if (l.min > 0) {
          unmetLocks[l.id] = l.min;
        }
      }
    }

    final Map<String, int> unmetHard = <String, int>{};
    final Object? rawMissing = closest['missing'];
    if (rawMissing is Map<Object?, Object?>) {
      for (final SolverTarget t in originalRequest.targets) {
        if (!t.hard) {
          continue;
        }
        final int v = (rawMissing[t.id] as num?)?.toInt() ?? 0;
        if (v > 0) {
          unmetHard[t.id] = v;
        }
      }
    }

    final Map<String, Map<String, int>> unmetWinApples =
        <String, Map<String, int>>{};
    final Object? rawWinShort = closest['windowAppleShortfall'];
    if (rawWinShort is Map<Object?, Object?>) {
      for (final MapEntry<Object?, Object?> we in rawWinShort.entries) {
        if (we.value is Map<Object?, Object?>) {
          final Map<String, int> perApp = <String, int>{};
          for (final MapEntry<Object?, Object?> ae
              in (we.value! as Map<Object?, Object?>).entries) {
            final int v = (ae.value as num?)?.toInt() ?? 0;
            if (v > 0) {
              perApp[ae.key.toString()] = v;
            }
          }
          if (perApp.isNotEmpty) {
            unmetWinApples[we.key.toString()] = perApp;
          }
        }
      }
    }

    // 3. Single-constraint counterfactual relaxation probes (strictly on cloned
    // requests; caller's originalRequest is NEVER mutated!).
    final List<ConflictRelaxationSuggestion> suggestions =
        <ConflictRelaxationSuggestion>[];

    if (response.status == 'unknown') {
      suggestions.add(
        ConflictRelaxationSuggestion(
          suggestionId: 'search_budget',
          category: 'increase_search_budget',
          summary: '搜索因束宽或节点上限提前中止，尚不能证明无解；建议提高搜索节点上限或束宽后重算。',
          producesFeasiblePlan: false,
          counterfactualStatus: 'unknown',
          parameters: <String, Object?>{
            'currentBeam': options.beam,
            'currentMaxNodes': options.maxNodes,
          },
        ),
      );
    }

    // 3a. Probe removing ONE active lock at a time.
    for (final SolverLock lock in originalRequest.locks) {
      final SolverRequest relaxed = SolverRequest(
        version: originalRequest.version,
        selectedEvents: originalRequest.selectedEvents,
        targets: originalRequest.targets,
        people: originalRequest.people,
        apples: originalRequest.apples,
        windows: originalRequest.windows,
        choices: originalRequest.choices,
        locks: <SolverLock>[
          for (final SolverLock other in originalRequest.locks)
            if (other.id != lock.id) other,
        ],
        tracks: originalRequest.tracks,
        rewards: originalRequest.rewards,
      );
      final SolverSolveResponse probe = await probeSolve(relaxed, options);
      if (probe.plan != null) {
        final int runs = (probe.plan!['runs'] as num?)?.toInt() ?? 0;
        suggestions.add(
          ConflictRelaxationSuggestion(
            suggestionId: 'remove_lock_${lock.id}',
            category: 'remove_lock',
            summary:
                '取消或放宽锁定「${lock.id}」（当前剩余要求 ≥${lock.min} 场）后可得可行方案（预计 $runs 场）。',
            producesFeasiblePlan: true,
            counterfactualStatus: probe.status,
            counterfactualRuns: runs,
            parameters: <String, Object?>{
              'lockId': lock.id,
              'currentMin': lock.min,
              'currentMax': lock.max,
            },
          ),
        );
      }
    }

    // 3b. Probe softening ONE hard target at a time.
    for (final SolverTarget target in originalRequest.targets) {
      if (!target.hard) {
        continue;
      }
      final SolverRequest relaxed = SolverRequest(
        version: originalRequest.version,
        selectedEvents: originalRequest.selectedEvents,
        targets: <SolverTarget>[
          for (final SolverTarget other in originalRequest.targets)
            other.id == target.id
                ? SolverTarget(
                    id: other.id,
                    need: other.need,
                    priority: other.priority,
                    hard: false,
                  )
                : other,
        ],
        people: originalRequest.people,
        apples: originalRequest.apples,
        windows: originalRequest.windows,
        choices: originalRequest.choices,
        locks: originalRequest.locks,
        tracks: originalRequest.tracks,
        rewards: originalRequest.rewards,
      );
      final SolverSolveResponse probe = await probeSolve(relaxed, options);
      if (probe.plan != null) {
        final int runs = (probe.plan!['runs'] as num?)?.toInt() ?? 0;
        suggestions.add(
          ConflictRelaxationSuggestion(
            suggestionId: 'soften_target_${target.id}',
            category: 'soften_hard_target',
            summary: '将硬目标「${target.id}」调整为软目标后可得可行方案（预计 $runs 场）。',
            producesFeasiblePlan: true,
            counterfactualStatus: probe.status,
            counterfactualRuns: runs,
            parameters: <String, Object?>{'targetId': target.id},
          ),
        );
      }
    }

    // 3c. Probe relaxing ONE window's segmented apple min/max at a time.
    for (final SolverWindow win in originalRequest.windows) {
      if (win.appleMin.isEmpty && win.appleMax.isEmpty) {
        continue;
      }
      final SolverRequest relaxed = SolverRequest(
        version: originalRequest.version,
        selectedEvents: originalRequest.selectedEvents,
        targets: originalRequest.targets,
        people: originalRequest.people,
        apples: originalRequest.apples,
        windows: <SolverWindow>[
          for (final SolverWindow w in originalRequest.windows)
            w.id == win.id
                ? SolverWindow(
                    id: w.id,
                    ap: w.ap,
                    maxRuns: w.maxRuns,
                    carryCap: w.carryCap,
                    tea: w.tea,
                    teaUntil: w.teaUntil,
                  )
                : w,
        ],
        choices: originalRequest.choices,
        locks: originalRequest.locks,
        tracks: originalRequest.tracks,
        rewards: originalRequest.rewards,
      );
      final SolverSolveResponse probe = await probeSolve(relaxed, options);
      if (probe.plan != null) {
        final int runs = (probe.plan!['runs'] as num?)?.toInt() ?? 0;
        suggestions.add(
          ConflictRelaxationSuggestion(
            suggestionId: 'relax_window_apple_${win.id}',
            category: 'relax_window_apple_cap',
            summary: '放宽时间窗「${win.id}」的分段苹果限制后可得可行方案（预计 $runs 场）。',
            producesFeasiblePlan: true,
            counterfactualStatus: probe.status,
            counterfactualRuns: runs,
            parameters: <String, Object?>{'windowId': win.id},
          ),
        );
      }
    }

    // 3d. Probe relaxing ONE apple's reserve/limit (or adding enough apples to
    // cover theoreticalApDeficit when apples are insufficient).
    for (final SolverApple apple in originalRequest.apples) {
      if (apple.reserve == 0 &&
          apple.limit == null &&
          theoreticalApDeficit == 0) {
        continue;
      }
      final int extraNeeded = theoreticalApDeficit > 0
          ? (theoreticalApDeficit + apple.ap - 1) ~/ apple.ap
          : 0;
      final SolverRequest relaxed = SolverRequest(
        version: originalRequest.version,
        selectedEvents: originalRequest.selectedEvents,
        targets: originalRequest.targets,
        people: originalRequest.people,
        apples: <SolverApple>[
          for (final SolverApple a in originalRequest.apples)
            a.id == apple.id
                ? SolverApple(
                    id: a.id,
                    ap: a.ap,
                    stock: a.stock + extraNeeded,
                    reserve: 0,
                  )
                : a,
        ],
        windows: originalRequest.windows,
        choices: originalRequest.choices,
        locks: originalRequest.locks,
        tracks: originalRequest.tracks,
        rewards: originalRequest.rewards,
      );
      final SolverOptions relaxedOpts = SolverOptions(
        mode: options.mode,
        beam: options.beam,
        maxNodes: options.maxNodes,
        stonesFirst: options.stonesFirst,
        weights: options.weights,
        switchLoss: options.switchLoss,
      );
      final SolverSolveResponse probe = await probeSolve(relaxed, relaxedOpts);
      if (probe.plan != null) {
        final int runs = (probe.plan!['runs'] as num?)?.toInt() ?? 0;
        suggestions.add(
          ConflictRelaxationSuggestion(
            suggestionId: 'relax_apple_${apple.id}',
            category: 'increase_apple_budget',
            summary: extraNeeded > 0
                ? '释放「${apple.id}」保留/上限并补充约 $extraNeeded 枚（补齐约 $theoreticalApDeficit AP 缺口）后可得可行方案（预计 $runs 场）。'
                : '释放「${apple.id}」的保留数量或毛使用上限后可得可行方案（预计 $runs 场）。',
            producesFeasiblePlan: true,
            counterfactualStatus: probe.status,
            counterfactualRuns: runs,
            parameters: <String, Object?>{
              'appleId': apple.id,
              'additionalApplesEstimated': extraNeeded,
              'theoreticalApDeficit': theoreticalApDeficit,
            },
          ),
        );
      }
    }

    return ConflictAnalysis(
      solverStatus: response.status,
      isProvenInfeasible: isProvenInfeasible,
      theoreticalMinApRequired: theoreticalMinApRequired,
      maxAvailableApUpper: maxAvailableApUpper,
      theoreticalApDeficit: theoreticalApDeficit,
      unmetLockRunsByLockId: unmetLocks,
      unmetHardTargetByItemId: unmetHard,
      unmetWindowAppleByWindowId: unmetWinApples,
      suggestions: suggestions,
    );
  }
}
