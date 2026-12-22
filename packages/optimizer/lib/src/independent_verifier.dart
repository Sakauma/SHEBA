// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'models.dart';
import 'worker.dart';

/// Single discrepancy or invariant violation detected during independent plan
/// verification (`docs/handoff/02-OPTIMIZER.md` § P4.06).
final class IndependentVerificationIssue {
  const IndependentVerificationIssue({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => '[$code] $message';
}

/// Result of independently replaying and verifying a [SolverSolveResponse]
/// without sharing any search or payment code with `sheba.js`.
final class PlanVerificationReport {
  PlanVerificationReport({
    required this.isValid,
    required List<IndependentVerificationIssue> issues,
    required this.replayedRuns,
    required this.replayedUsedAp,
    required this.replayedGrossAppleAp,
    required this.replayedNetAppleAp,
    required this.replayedTotalBond,
    required this.replayedWeightedBond,
    required this.replayedStones,
    required this.replayedSwitches,
  }) : issues = List<IndependentVerificationIssue>.unmodifiable(issues);

  final bool isValid;
  final List<IndependentVerificationIssue> issues;
  final int replayedRuns;
  final int replayedUsedAp;
  final int replayedGrossAppleAp;
  final int replayedNetAppleAp;
  final int replayedTotalBond;
  final int replayedWeightedBond;
  final int replayedStones;
  final int replayedSwitches;
}

/// Summary of an independently enumerated exact optimal solution.
final class IndependentExactPlan {
  IndependentExactPlan({
    required this.runs,
    required this.usedAp,
    required this.grossAppleAp,
    required this.netAppleAp,
    required this.leftAp,
    required this.totalBond,
    required this.weightedBond,
    required this.stones,
    required this.switches,
    required this.materialUtility,
    required List<double> materialVector,
    required Map<String, int> materials,
    required Map<String, int> bond,
  })  : materialVector = List<double>.unmodifiable(materialVector),
        materials = Map<String, int>.unmodifiable(materials),
        bond = Map<String, int>.unmodifiable(bond);

  final int runs;
  final int usedAp;
  final int grossAppleAp;
  final int netAppleAp;
  final int leftAp;
  final int totalBond;
  final int weightedBond;
  final int stones;
  final int switches;
  final double materialUtility;
  final List<double> materialVector;
  final Map<String, int> materials;
  final Map<String, int> bond;
}

/// Output of [IndependentPlanVerifier.enumerateExact].
final class IndependentExactResult {
  const IndependentExactResult({
    required this.status,
    required this.statesExplored,
    required this.feasibleFrontierSize,
    this.bestPlan,
  });

  /// `'optimal'` or `'infeasible'`.
  final String status;
  final int statesExplored;
  final int feasibleFrontierSize;
  final IndependentExactPlan? bestPlan;
}

/// Combined step-replay + exact-enumeration cross-check result against `sheba.js`.
final class CrossCheckResult {
  CrossCheckResult({
    required this.passed,
    required this.replayReport,
    required this.exactResult,
    required List<String> mismatches,
  }) : mismatches = List<String>.unmodifiable(mismatches);

  final bool passed;
  final PlanVerificationReport replayReport;
  final IndependentExactResult exactResult;
  final List<String> mismatches;
}

/// Pure-Dart independent plan verifier and exact enumerator sharing zero search
/// or payment implementation with `packages/optimizer/src/sheba.js`
/// (`docs/handoff/02-OPTIMIZER.md` § P4.06).
abstract final class IndependentPlanVerifier {
  static const double _gridScale = 1e12;

  static double _grid(double x) => (x * _gridScale).roundToDouble() / _gridScale;

  /// Independently replays [response.plan] run-by-run and checks for false
  /// optimality claims, AP liquidity, apple conservation, tea expiry, bond
  /// caps, stone non-duplication, track rewards, locks, and hard targets.
  static PlanVerificationReport verifySolverResponse({
    required SolverRequest request,
    required SolverSolveResponse response,
    required SolverOptions options,
  }) {
    final issues = <IndependentVerificationIssue>[];

    // 1. False optimality claim guard.
    if (response.status == 'optimal' &&
        (response.truncated || response.pruned || !response.exhaustive)) {
      issues.add(
        const IndependentVerificationIssue(
          code: 'false_optimal_claim',
          message:
              'Solver claimed optimal while truncated, pruned, or non-exhaustive.',
        ),
      );
    }
    if (response.status == 'infeasible' &&
        (response.truncated || response.pruned || !response.exhaustive)) {
      issues.add(
        const IndependentVerificationIssue(
          code: 'false_infeasible_claim',
          message:
              'Solver claimed infeasible while search was truncated or pruned.',
        ),
      );
    }

    final plan = response.plan;
    if (plan == null) {
      return PlanVerificationReport(
        isValid: issues.isEmpty,
        issues: issues,
        replayedRuns: 0,
        replayedUsedAp: 0,
        replayedGrossAppleAp: 0,
        replayedNetAppleAp: 0,
        replayedTotalBond: 0,
        replayedWeightedBond: 0,
        replayedStones: 0,
        replayedSwitches: 0,
      );
    }

    final selectedSet = request.selectedEvents.toSet();
    final windowIndexById = <String, int>{
      for (var i = 0; i < request.windows.length; i++) request.windows[i].id: i,
    };
    final choiceById = <String, SolverChoice>{
      for (final c in request.choices) c.id: c,
    };
    final appleIndexById = <String, int>{
      for (var i = 0; i < request.apples.length; i++) request.apples[i].id: i,
    };
    final targetIndexById = <String, int>{
      for (var i = 0; i < request.targets.length; i++) request.targets[i].id: i,
    };
    final personIndexById = <String, int>{
      for (var i = 0; i < request.people.length; i++) request.people[i].id: i,
    };
    final trackIndexById = <String, int>{
      for (var i = 0; i < request.tracks.length; i++) request.tracks[i].id: i,
    };

    // Independent simulation state.
    final stock = <int>[for (final a in request.apples) a.stock];
    final used = List<int>.filled(request.apples.length, 0);
    final refunded = List<int>.filled(request.apples.length, 0);
    final winAppleUsed = List<List<int>>.generate(
      request.windows.length,
      (_) => List<int>.filled(request.apples.length, 0),
    );
    final teaBuckets = List<int>.filled(request.windows.length, 0);
    final items = List<int>.filled(request.targets.length, 0);
    final bond = List<int>.filled(request.people.length, 0);
    final tracks = List<int>.filled(request.tracks.length, 0);
    final lockCounts = List<int>.filled(request.locks.length, 0);

    var curWindow = -1;
    var curAp = 0;
    var runsInWindow = 0;
    var totalRuns = 0;
    var usedAp = 0;
    var grossAppleAp = 0;
    var switches = 0;
    String? lastSetup;

    void enterWindow(int targetW) {
      while (curWindow < targetW) {
        final nextW = curWindow + 1;
        final win = request.windows[nextW];
        if (curWindow >= 0 && win.carryCap != null && curAp > win.carryCap!) {
          curAp = win.carryCap!;
        }
        curAp += win.ap;
        if (win.tea > 0) {
          final untilW =
              win.teaUntil == null ? nextW : (windowIndexById[win.teaUntil!] ?? nextW);
          if (untilW >= nextW) {
            teaBuckets[untilW] += win.tea;
          }
        }
        // Discard expired teas strictly before nextW.
        for (var i = 0; i < nextW; i++) {
          teaBuckets[i] = 0;
        }
        curWindow = nextW;
        runsInWindow = 0;
      }
    }

    final rawSteps = (plan['steps'] as List<Object?>?) ?? const <Object?>[];
    var prevStepApples = List<int>.filled(request.apples.length, 0);

    for (var sIdx = 0; sIdx < rawSteps.length; sIdx++) {
      final stepMap = _asMap(rawSteps[sIdx]);
      final choiceId = (stepMap['choice'] as String?) ?? '';
      final stepRuns = _asInt(stepMap['runs']);
      final choice = choiceById[choiceId];
      if (choice == null) {
        issues.add(
          IndependentVerificationIssue(
            code: 'unknown_choice',
            message: 'Step $sIdx references unknown choice "$choiceId".',
          ),
        );
        continue;
      }
      if (!selectedSet.contains(choice.event) ||
          !choice.approved ||
          choice.source != 'chaldea' ||
          choice.samples <= 0) {
        issues.add(
          IndependentVerificationIssue(
            code: 'ineligible_choice',
            message: 'Step $sIdx executes ineligible choice "$choiceId".',
          ),
        );
      }
      final wIdx = windowIndexById[choice.window];
      if (wIdx == null) {
        issues.add(
          IndependentVerificationIssue(
            code: 'unknown_window',
            message: 'Step $sIdx references unknown window "${choice.window}".',
          ),
        );
        continue;
      }
      if (wIdx < curWindow) {
        issues.add(
          IndependentVerificationIssue(
            code: 'backward_window',
            message:
                'Step $sIdx moves backward from window $curWindow to $wIdx.',
          ),
        );
      }
      enterWindow(wIdx);

      // Determine apples reported consumed during this merged step block.
      final afterMap = _asMap(stepMap['after']);
      final afterApplesMap = _asIntMap(afterMap['apples']);
      final stepAppleDelta = List<int>.filled(request.apples.length, 0);
      for (var a = 0; a < request.apples.length; a++) {
        final curTotal = afterApplesMap[request.apples[a].id] ?? 0;
        stepAppleDelta[a] = curTotal - prevStepApples[a];
        if (stepAppleDelta[a] < 0) {
          issues.add(
            IndependentVerificationIssue(
              code: 'negative_apple_delta',
              message:
                  'Step $sIdx has negative apple delta for "${request.apples[a].id}".',
            ),
          );
        }
      }
      prevStepApples = <int>[
        for (var a = 0; a < request.apples.length; a++)
          afterApplesMap[request.apples[a].id] ?? 0,
      ];

      // Check step-level apple consumption against run-by-run AP liquidity.
      final pendingStepApples = List<int>.from(stepAppleDelta);
      for (var r = 0; r < stepRuns; r++) {
        if (runsInWindow >= request.windows[wIdx].maxRuns) {
          issues.add(
            IndependentVerificationIssue(
              code: 'max_runs_exceeded',
              message:
                  'Window "${request.windows[wIdx].id}" exceeded maxRuns.',
            ),
          );
        }

        // Check passive bond range & requireRoom before run.
        for (final pid in choice.requireRoom) {
          final pIdx = personIndexById[pid];
          if (pIdx != null && bond[pIdx] >= request.people[pIdx].remaining) {
            issues.add(
              IndependentVerificationIssue(
                code: 'require_room_violated',
                message: 'Step $sIdx ran choice "$choiceId" after "$pid" capped.',
              ),
            );
          }
        }
        for (final e in choice.minBond.entries) {
          final pIdx = personIndexById[e.key];
          if (pIdx != null && bond[pIdx] < e.value) {
            issues.add(
              IndependentVerificationIssue(
                code: 'min_bond_violated',
                message:
                    'Step $sIdx violated minBond for "${e.key}" (${bond[pIdx]} < ${e.value}).',
              ),
            );
          }
        }
        for (final e in choice.beforeBond.entries) {
          final pIdx = personIndexById[e.key];
          if (pIdx != null && bond[pIdx] >= e.value) {
            issues.add(
              IndependentVerificationIssue(
                code: 'before_bond_violated',
                message:
                    'Step $sIdx violated beforeBond for "${e.key}" (${bond[pIdx]} >= ${e.value}).',
              ),
            );
          }
        }

        // Consume earliest-expiring tea if required.
        if (choice.tea) {
          var consumedTea = false;
          for (var b = wIdx; b < teaBuckets.length; b++) {
            if (teaBuckets[b] > 0) {
              teaBuckets[b]--;
              consumedTea = true;
              break;
            }
          }
          if (!consumedTea) {
            issues.add(
              IndependentVerificationIssue(
                code: 'missing_tea',
                message:
                    'Step $sIdx used tea in window "${choice.window}" with no valid tea.',
              ),
            );
          }
        }

        // Eat apples from pendingStepApples ONLY if needed to reach choice.ap,
        // or on the last run of the step block for any mandatory window appleMin.
        final isLastRunInStep = r == stepRuns - 1;
        while (curAp < choice.ap) {
          var ate = false;
          for (var a = 0; a < request.apples.length; a++) {
            if (pendingStepApples[a] > 0 &&
                stock[a] > request.apples[a].reserve) {
              pendingStepApples[a]--;
              stock[a]--;
              used[a]++;
              winAppleUsed[wIdx][a]++;
              curAp += request.apples[a].ap;
              grossAppleAp += request.apples[a].ap;
              ate = true;
              break;
            }
          }
          if (!ate) {
            issues.add(
              IndependentVerificationIssue(
                code: 'ap_liquidity_deficit',
                message:
                    'Step $sIdx run ${r + 1} lacks AP liquidity ($curAp < ${choice.ap}) without future borrowing.',
              ),
            );
            break;
          }
        }
        if (isLastRunInStep) {
          for (var a = 0; a < request.apples.length; a++) {
            while (pendingStepApples[a] > 0) {
              if (stock[a] <= request.apples[a].reserve) {
                issues.add(
                  IndependentVerificationIssue(
                    code: 'apple_reserve_violated',
                    message:
                        'Step $sIdx consumed apple "${request.apples[a].id}" below reserve.',
                  ),
                );
                break;
              }
              pendingStepApples[a]--;
              stock[a]--;
              used[a]++;
              winAppleUsed[wIdx][a]++;
              curAp += request.apples[a].ap;
              grossAppleAp += request.apples[a].ap;
            }
          }
        }

        // Deduct AP cost & apply direct drops.
        curAp -= choice.ap;
        usedAp += choice.ap;
        runsInWindow++;
        totalRuns++;
        if (lastSetup != null && lastSetup != choice.setup) {
          switches++;
        }
        lastSetup = choice.setup;

        for (final e in choice.items.entries) {
          final tIdx = targetIndexById[e.key];
          if (tIdx != null) {
            items[tIdx] += e.value;
          }
        }

        // Apply track increments and settle newly crossed thresholds AFTER run.
        final prevTracks = List<int>.from(tracks);
        for (final e in choice.tracks.entries) {
          final trIdx = trackIndexById[e.key];
          if (trIdx != null) {
            tracks[trIdx] += e.value;
          }
        }
        for (final rew in request.rewards) {
          final trIdx = trackIndexById[rew.track];
          if (trIdx == null) {
            continue;
          }
          final beforeHits = _rewardHits(prevTracks[trIdx], rew);
          final afterHits = _rewardHits(tracks[trIdx], rew);
          final times = afterHits - beforeHits;
          if (times > 0) {
            for (final e in rew.items.entries) {
              final tIdx = targetIndexById[e.key];
              if (tIdx != null) {
                items[tIdx] += e.value * times;
              }
            }
            for (final e in rew.apples.entries) {
              final aIdx = appleIndexById[e.key];
              if (aIdx != null) {
                stock[aIdx] += e.value * times;
                refunded[aIdx] += e.value * times;
              }
            }
          }
        }

        // Apply capped bond increments.
        for (final e in choice.bond.entries) {
          final pIdx = personIndexById[e.key];
          if (pIdx != null) {
            bond[pIdx] = math.min<int>(
              request.people[pIdx].remaining,
              bond[pIdx] + e.value,
            );
          }
        }

        // Update lock counters.
        for (var l = 0; l < request.locks.length; l++) {
          if (request.locks[l].choices.contains(choiceId)) {
            lockCounts[l]++;
          }
        }
      }
    }

    // Verify apple global limits, grossLimit, and segmented window bounds.
    if (options.grossLimit != null && grossAppleAp > options.grossLimit!) {
      issues.add(
        IndependentVerificationIssue(
          code: 'gross_limit_exceeded',
          message:
              'Replayed grossAppleAp ($grossAppleAp) exceeds grossLimit (${options.grossLimit}).',
        ),
      );
    }
    final int usedAppleCount = used.fold<int>(0, (sum, count) => sum + count);
    if (options.appleCountLimit != null &&
        usedAppleCount > options.appleCountLimit!) {
      issues.add(
        IndependentVerificationIssue(
          code: 'apple_count_limit_exceeded',
          message:
              'Replayed apple count ($usedAppleCount) exceeds appleCountLimit (${options.appleCountLimit}).',
        ),
      );
    }
    for (var a = 0; a < request.apples.length; a++) {
      final lim = request.apples[a].limit;
      if (lim != null && used[a] > lim) {
        issues.add(
          IndependentVerificationIssue(
            code: 'apple_limit_exceeded',
            message:
                'Apple "${request.apples[a].id}" used ${used[a]} > limit $lim.',
          ),
        );
      }
    }
    for (var w = 0; w < request.windows.length; w++) {
      final win = request.windows[w];
      for (final e in win.appleMin.entries) {
        final aIdx = appleIndexById[e.key];
        if (aIdx != null && winAppleUsed[w][aIdx] < e.value) {
          issues.add(
            IndependentVerificationIssue(
              code: 'window_apple_min_unmet',
              message:
                  'Window "${win.id}" apple "${e.key}" used ${winAppleUsed[w][aIdx]} < min ${e.value}.',
            ),
          );
        }
      }
      for (final e in win.appleMax.entries) {
        final aIdx = appleIndexById[e.key];
        if (aIdx != null && winAppleUsed[w][aIdx] > e.value) {
          issues.add(
            IndependentVerificationIssue(
              code: 'window_apple_max_exceeded',
              message:
                  'Window "${win.id}" apple "${e.key}" used ${winAppleUsed[w][aIdx]} > max ${e.value}.',
            ),
          );
        }
      }
    }

    // Verify hard targets and locks.
    for (var i = 0; i < request.targets.length; i++) {
      if (request.targets[i].hard && items[i] < request.targets[i].need) {
        issues.add(
          IndependentVerificationIssue(
            code: 'hard_target_unmet',
            message:
                'Hard target "${request.targets[i].id}" got ${items[i]} < ${request.targets[i].need}.',
          ),
        );
      }
    }
    for (var l = 0; l < request.locks.length; l++) {
      final lock = request.locks[l];
      if (lockCounts[l] < lock.min) {
        issues.add(
          IndependentVerificationIssue(
            code: 'lock_min_unmet',
            message:
                'Lock "${lock.id}" count ${lockCounts[l]} < min ${lock.min}.',
          ),
        );
      }
      if (lock.max != null && lockCounts[l] > lock.max!) {
        issues.add(
          IndependentVerificationIssue(
            code: 'lock_max_exceeded',
            message:
                'Lock "${lock.id}" count ${lockCounts[l]} > max ${lock.max}.',
          ),
        );
      }
    }

    // Compute exact replayed netAppleAp, totalBond, weightedBond, stones.
    var refundedAp = 0;
    for (var a = 0; a < request.apples.length; a++) {
      refundedAp += refunded[a] * request.apples[a].ap;
    }
    final netAppleAp = grossAppleAp - refundedAp;
    var totalBond = 0;
    var weightedBond = 0;
    var stones = 0;
    for (var p = 0; p < request.people.length; p++) {
      totalBond += bond[p];
      weightedBond += bond[p] * request.people[p].weight;
      for (final ms in request.people[p].stones) {
        if (bond[p] >= ms.at) {
          stones += ms.amount;
        }
      }
    }

    // Cross-verify against solver's reported summary fields.
    void checkIntField(String name, int replayed) {
      final reported = _asInt(plan[name]);
      if (reported != replayed) {
        issues.add(
          IndependentVerificationIssue(
            code: 'summary_mismatch_$name',
            message:
                'Reported plan.$name=$reported != independently replayed $replayed.',
          ),
        );
      }
    }

    checkIntField('runs', totalRuns);
    checkIntField('usedAp', usedAp);
    checkIntField('grossAppleAp', grossAppleAp);
    checkIntField('netAppleAp', netAppleAp);
    checkIntField('leftAp', totalRuns == 0 ? 0 : curAp);
    checkIntField('totalBond', totalBond);
    checkIntField('weightedBond', weightedBond);
    checkIntField('stones', stones);
    checkIntField('switches', switches);

    return PlanVerificationReport(
      isValid: issues.isEmpty,
      issues: issues,
      replayedRuns: totalRuns,
      replayedUsedAp: usedAp,
      replayedGrossAppleAp: grossAppleAp,
      replayedNetAppleAp: netAppleAp,
      replayedTotalBond: totalBond,
      replayedWeightedBond: weightedBond,
      replayedStones: stones,
      replayedSwitches: switches,
    );
  }

  /// Completely independent pure-Dart exact DFS enumerator (zero shared search
  /// or payment code with `sheba.js`) for small/medium verification instances.
  static IndependentExactResult enumerateExact(
    SolverRequest request, {
    SolverOptions? options,
  }) {
    final opts = options ?? SolverOptions();
    final selectedSet = request.selectedEvents.toSet();
    final windowIndexById = <String, int>{
      for (var i = 0; i < request.windows.length; i++) request.windows[i].id: i,
    };
    final appleIndexById = <String, int>{
      for (var i = 0; i < request.apples.length; i++) request.apples[i].id: i,
    };
    final targetIndexById = <String, int>{
      for (var i = 0; i < request.targets.length; i++) request.targets[i].id: i,
    };
    final personIndexById = <String, int>{
      for (var i = 0; i < request.people.length; i++) request.people[i].id: i,
    };
    final trackIndexById = <String, int>{
      for (var i = 0; i < request.tracks.length; i++) request.tracks[i].id: i,
    };

    final eligibleChoices = <SolverChoice>[
      for (final c in request.choices)
        if (selectedSet.contains(c.event) &&
            c.approved &&
            c.source == 'chaldea' &&
            c.samples > 0 &&
            windowIndexById.containsKey(c.window))
          c,
    ];

    final numW = request.windows.length;
    final numA = request.apples.length;
    final numT = request.targets.length;
    final numP = request.people.length;
    final numTr = request.tracks.length;
    final numL = request.locks.length;

    final winMin = List<List<int>>.generate(
      numW,
      (w) => <int>[
        for (var a = 0; a < numA; a++)
          request.windows[w].appleMin[request.apples[a].id] ?? 0,
      ],
    );
    final winMax = List<List<int?>>.generate(
      numW,
      (w) => <int?>[
        for (var a = 0; a < numA; a++)
          request.windows[w].appleMax[request.apples[a].id],
      ],
    );
    final hasSegApple = request.windows.any(
      (w) => w.appleMin.isNotEmpty || w.appleMax.isNotEmpty,
    );

    final tiers = request.targets.map((t) => t.priority).toSet().toList()
      ..sort((a, b) => b.compareTo(a));

    final bestSwitchByState = <String, int>{};
    final frontier = <_ExactCandidate>[];
    var statesExplored = 0;

    _ExactCandidate scoreState(_ExactState s) {
      final rates = <double>[
        for (var i = 0; i < numT; i++)
          s.items[i] >= request.targets[i].need
              ? 1.0
              : math.min<double>(
                  1.0 - 1e-12,
                  _grid(s.items[i] / request.targets[i].need),
                ),
      ];
      final matVec = <double>[];
      for (final tier in tiers) {
        final grp = <double>[
          for (var i = 0; i < numT; i++)
            if (request.targets[i].priority == tier) rates[i],
        ]..sort();
        final avg = grp.reduce((a, b) => a + b) / grp.length;
        matVec.add(grp.first);
        matVec.add(_grid(avg));
      }
      double utility;
      if (matVec.isEmpty) {
        utility = 1.0;
      } else {
        var acc = 0.0;
        for (var i = 0; i < matVec.length; i++) {
          acc += matVec[i] / math.pow(2, i ~/ 2);
        }
        utility = _grid(acc / (4.0 * (1.0 - math.pow(0.5, tiers.length))));
      }

      var segOk = true;
      if (hasSegApple) {
        for (var w = 0; w < numW && segOk; w++) {
          for (var a = 0; a < numA; a++) {
            if (s.winUsed[w * numA + a] < winMin[w][a]) {
              segOk = false;
              break;
            }
          }
        }
      }
      var hardOk = segOk;
      for (var i = 0; i < numT && hardOk; i++) {
        if (request.targets[i].hard && s.items[i] < request.targets[i].need) {
          hardOk = false;
        }
      }
      for (var l = 0; l < numL && hardOk; l++) {
        if (s.locks[l] < request.locks[l].min) {
          hardOk = false;
        }
      }

      var totalBond = 0;
      var weightedBond = 0;
      var stones = 0;
      for (var p = 0; p < numP; p++) {
        totalBond += s.bond[p];
        weightedBond += s.bond[p] * request.people[p].weight;
        for (final ms in request.people[p].stones) {
          if (s.bond[p] >= ms.at) {
            stones += ms.amount;
          }
        }
      }
      final gain = opts.stonesFirst
          ? <int>[stones, weightedBond]
          : <int>[weightedBond, stones];
      return _ExactCandidate(
        state: s,
        feasible: hardOk,
        materialVec: matVec,
        utility: utility,
        gain: gain,
        totalBond: totalBond,
        weightedBond: weightedBond,
        stones: stones,
      );
    }

    List<num> rankOf(_ExactCandidate c) {
      final s = c.state;
      return switch (opts.mode) {
        SolverMode.bond => <num>[
            ...c.gain,
            ...c.materialVec,
            -s.gross,
            -s.runs,
            -s.switches,
          ],
        SolverMode.save => <num>[
            ...c.materialVec,
            -s.gross,
            -s.spentAp,
            -s.runs,
            ...c.gain,
            -s.switches,
          ],
        SolverMode.material || SolverMode.balanced => <num>[
            ...c.materialVec,
            -s.gross,
            ...c.gain,
            -s.runs,
            -s.switches,
          ],
      };
    }

    int order(_ExactCandidate a, _ExactCandidate b) =>
        _compareNumLists(rankOf(a), rankOf(b));

    bool dominates(_ExactCandidate a, _ExactCandidate b) {
      for (var i = 0; i < a.materialVec.length; i++) {
        if (a.materialVec[i] < b.materialVec[i]) {
          return false;
        }
      }
      if (_compareIntLists(a.gain, b.gain) < 0) {
        return false;
      }
      if (a.state.gross > b.state.gross) {
        return false;
      }
      final o = order(a, b);
      return o > 0 || (o == 0 && a.state.switches <= b.state.switches);
    }

    void recordFeasible(_ExactCandidate cand) {
      if (!cand.feasible) {
        return;
      }
      for (final existing in frontier) {
        if (dominates(existing, cand)) {
          return;
        }
      }
      frontier.removeWhere((existing) => dominates(cand, existing));
      frontier.add(cand);
    }

    _ExactState? enterWindowState(_ExactState s, int targetW) {
      if (targetW < s.w) {
        return null;
      }
      if (targetW == s.w) {
        return s;
      }
      var ap = s.ap;
      final tea = List<int>.from(s.tea);
      for (var nextW = s.w + 1; nextW <= targetW; nextW++) {
        if (hasSegApple && nextW > 0) {
          final prevW = nextW - 1;
          for (var a = 0; a < numA; a++) {
            if (s.winUsed[prevW * numA + a] < winMin[prevW][a]) {
              return null;
            }
          }
        }
        final win = request.windows[nextW];
        if (nextW > 0 && win.carryCap != null && ap > win.carryCap!) {
          ap = win.carryCap!;
        }
        ap += win.ap;
        if (win.tea > 0) {
          final untilW =
              win.teaUntil == null ? nextW : windowIndexById[win.teaUntil!]!;
          tea[untilW] += win.tea;
        }
        for (var i = 0; i < nextW; i++) {
          tea[i] = 0;
        }
      }
      return _ExactState(
        w: targetW,
        turn: 0,
        ap: ap,
        tea: tea,
        items: s.items,
        bond: s.bond,
        stock: s.stock,
        used: s.used,
        refunded: s.refunded,
        locks: s.locks,
        tracks: s.tracks,
        winUsed: s.winUsed,
        gross: s.gross,
        spentAp: s.spentAp,
        switches: s.switches,
        lastSetup: s.lastSetup,
        runs: s.runs,
      );
    }

    // Independent recursive payment enumerator generating minimal apple combos
    // satisfying both `ap >= cost` and any mandatory per-window `appleMin`.
    List<_ExactPayment> enumeratePayments(_ExactState now, int cost) {
      final w = now.w;
      final out = <_ExactPayment>[];
      final spendable = <int>[
        for (var a = 0; a < numA; a++)
          () {
            var cap = math.max<int>(0, now.stock[a] - request.apples[a].reserve);
            final lim = request.apples[a].limit;
            if (lim != null) {
              cap = math.min<int>(cap, math.max<int>(0, lim - now.used[a]));
            }
            final wMax = winMax[w][a];
            if (wMax != null) {
              cap = math.min<int>(
                cap,
                math.max<int>(0, wMax - now.winUsed[w * numA + a]),
              );
            }
            return cap;
          }(),
      ];
      final needMin = <int>[
        for (var a = 0; a < numA; a++)
          math.max<int>(0, winMin[w][a] - now.winUsed[w * numA + a]),
      ];

      final eaten = List<int>.filled(numA, 0);

      void dfsPay(int aIdx, int curAp, int curGross, int lastAddedAp) {
        if (opts.grossLimit != null && curGross > opts.grossLimit!) {
          return;
        }
        if (opts.appleCountLimit != null) {
          final currentCount =
              now.used.fold<int>(0, (sum, count) => sum + count) +
              eaten.fold<int>(0, (sum, count) => sum + count);
          if (currentCount > opts.appleCountLimit!) {
            return;
          }
        }
        if (aIdx == numA) {
          if (curAp < cost) {
            return;
          }
          // Reject strictly redundant non-mandatory apples (would still cover
          // cost if removed AND not needed for mandatory window appleMin).
          for (var a = 0; a < numA; a++) {
            if (eaten[a] > needMin[a] &&
                curAp - request.apples[a].ap >= cost) {
              return;
            }
          }
          final nextStock = List<int>.from(now.stock);
          final nextUsed = List<int>.from(now.used);
          final nextWinUsed = List<int>.from(now.winUsed);
          for (var a = 0; a < numA; a++) {
            nextStock[a] -= eaten[a];
            nextUsed[a] += eaten[a];
            nextWinUsed[w * numA + a] += eaten[a];
          }
          out.add(
            _ExactPayment(
              ap: curAp,
              gross: curGross,
              stock: nextStock,
              used: nextUsed,
              winUsed: nextWinUsed,
            ),
          );
          return;
        }

        final apVal = request.apples[aIdx].ap;
        final cap = spendable[aIdx];
        // Upper count: enough to meet cost OR enough to fulfill window appleMin.
        final deficit = math.max<int>(0, cost - curAp);
        final maxForCost =
            deficit == 0 ? 0 : (deficit + apVal - 1) ~/ apVal;
        final maxTry = math.min<int>(
          cap,
          math.max<int>(maxForCost, needMin[aIdx]),
        );

        for (var k = 0; k <= maxTry; k++) {
          eaten[aIdx] = k;
          dfsPay(
            aIdx + 1,
            curAp + k * apVal,
            curGross + k * apVal,
            k > 0 ? apVal : lastAddedAp,
          );
        }
        eaten[aIdx] = 0;
      }

      dfsPay(0, now.ap, now.gross, 0);
      return out;
    }

    String stateMemoKey(_ExactState s) {
      final buf = StringBuffer()
        ..write(s.w)
        ..write('|')
        ..write(s.turn)
        ..write('|')
        ..write(s.ap)
        ..write('|')
        ..write(s.spentAp)
        ..write('|')
        ..write(s.lastSetup ?? '')
        ..write('|')
        ..write(s.tea.join(','))
        ..write('|')
        ..write(s.items.join(','))
        ..write('|')
        ..write(s.bond.join(','))
        ..write('|')
        ..write(s.stock.join(','))
        ..write('|')
        ..write(s.used.join(','))
        ..write('|')
        ..write(s.refunded.join(','))
        ..write('|')
        ..write(s.locks.join(','))
        ..write('|')
        ..write(s.tracks.join(','));
      if (hasSegApple) {
        buf
          ..write('|')
          ..write(s.winUsed.join(','));
      }
      return buf.toString();
    }

    void dfs(_ExactState s) {
      final k = stateMemoKey(s);
      final prevBestSw = bestSwitchByState[k];
      if (prevBestSw != null && prevBestSw <= s.switches) {
        return;
      }
      bestSwitchByState[k] = s.switches;
      statesExplored++;

      recordFeasible(scoreState(s));

      for (final c in eligibleChoices) {
        final targetW = windowIndexById[c.window]!;
        if (targetW < s.w) {
          continue;
        }
        // Check room & passive bond range.
        var ok = true;
        for (final pid in c.requireRoom) {
          final pIdx = personIndexById[pid];
          if (pIdx != null && s.bond[pIdx] >= request.people[pIdx].remaining) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
        for (final e in c.minBond.entries) {
          final pIdx = personIndexById[e.key];
          if (pIdx != null && s.bond[pIdx] < e.value) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
        for (final e in c.beforeBond.entries) {
          final pIdx = personIndexById[e.key];
          if (pIdx != null && s.bond[pIdx] >= e.value) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;

        final now = enterWindowState(s, targetW);
        if (now == null || now.turn >= request.windows[targetW].maxRuns) {
          continue;
        }

        // Check lock max.
        final nextLocks = List<int>.from(s.locks);
        var lockOk = true;
        for (var l = 0; l < numL; l++) {
          if (request.locks[l].choices.contains(c.id)) {
            nextLocks[l]++;
            final mx = request.locks[l].max;
            if (mx != null && nextLocks[l] > mx) {
              lockOk = false;
              break;
            }
          }
        }
        if (!lockOk) continue;

        // Check tea.
        final nextTea = List<int>.from(now.tea);
        if (c.tea) {
          var found = -1;
          for (var b = targetW; b < numW; b++) {
            if (nextTea[b] > 0) {
              found = b;
              break;
            }
          }
          if (found < 0) continue;
          nextTea[found]--;
        }

        for (final pay in enumeratePayments(now, c.ap)) {
          final nextItems = List<int>.from(s.items);
          for (final e in c.items.entries) {
            final tIdx = targetIndexById[e.key];
            if (tIdx != null) {
              nextItems[tIdx] += e.value;
            }
          }
          final nextTracks = List<int>.from(s.tracks);
          for (final e in c.tracks.entries) {
            final trIdx = trackIndexById[e.key];
            if (trIdx != null) {
              nextTracks[trIdx] += e.value;
            }
          }
          final nextStock = List<int>.from(pay.stock);
          final nextRefunded = List<int>.from(s.refunded);
          for (final rew in request.rewards) {
            final trIdx = trackIndexById[rew.track];
            if (trIdx == null) continue;
            final times =
                _rewardHits(nextTracks[trIdx], rew) - _rewardHits(s.tracks[trIdx], rew);
            if (times > 0) {
              for (final e in rew.items.entries) {
                final tIdx = targetIndexById[e.key];
                if (tIdx != null) {
                  nextItems[tIdx] += e.value * times;
                }
              }
              for (final e in rew.apples.entries) {
                final aIdx = appleIndexById[e.key];
                if (aIdx != null) {
                  nextStock[aIdx] += e.value * times;
                  nextRefunded[aIdx] += e.value * times;
                }
              }
            }
          }
          final nextBond = List<int>.from(s.bond);
          for (final e in c.bond.entries) {
            final pIdx = personIndexById[e.key];
            if (pIdx != null) {
              nextBond[pIdx] = math.min<int>(
                request.people[pIdx].remaining,
                nextBond[pIdx] + e.value,
              );
            }
          }

          dfs(
            _ExactState(
              w: targetW,
              turn: now.turn + 1,
              ap: pay.ap - c.ap,
              tea: nextTea,
              items: nextItems,
              bond: nextBond,
              stock: nextStock,
              used: pay.used,
              refunded: nextRefunded,
              locks: nextLocks,
              tracks: nextTracks,
              winUsed: pay.winUsed,
              gross: pay.gross,
              spentAp: s.spentAp + c.ap,
              switches:
                  s.switches + (s.lastSetup != null && s.lastSetup != c.setup ? 1 : 0),
              lastSetup: c.setup,
              runs: s.runs + 1,
            ),
          );
        }
      }
    }

    final initial = _ExactState(
      w: -1,
      turn: 0,
      ap: 0,
      tea: List<int>.filled(numW, 0),
      items: List<int>.filled(numT, 0),
      bond: List<int>.filled(numP, 0),
      stock: <int>[for (final a in request.apples) a.stock],
      used: List<int>.filled(numA, 0),
      refunded: List<int>.filled(numA, 0),
      locks: List<int>.filled(numL, 0),
      tracks: List<int>.filled(numTr, 0),
      winUsed: List<int>.filled(numW * numA, 0),
      gross: 0,
      spentAp: 0,
      switches: 0,
      lastSetup: null,
      runs: 0,
    );

    dfs(initial);

    if (frontier.isEmpty) {
      return IndependentExactResult(
        status: 'infeasible',
        statesExplored: statesExplored,
        feasibleFrontierSize: 0,
      );
    }

    // Select best candidate (supporting balanced minimax regret on frontier).
    final maxima = <double>[0, 0, 0, 0];
    for (final a in frontier) {
      final vals = <double>[
        a.utility,
        a.gain[0].toDouble(),
        a.gain[1].toDouble(),
        a.state.gross.toDouble(),
      ];
      for (var i = 0; i < 4; i++) {
        maxima[i] = math.max<double>(maxima[i], vals[i]);
      }
    }
    final column = maxima[1] > 0 ? 0 : 1;
    final weights = opts.weights;

    List<double> regret(_ExactCandidate a) {
      final d0 = (maxima[0] > 0 ? 1.0 - a.utility / maxima[0] : 0.0) * weights[0];
      final d1 = (maxima[1 + column] > 0
              ? 1.0 - a.gain[column] / maxima[1 + column]
              : 0.0) *
          weights[1];
      final d2 =
          (maxima[3] > 0 ? a.state.gross / maxima[3] : 0.0) * weights[2];
      return <double>[
        _grid(math.max<double>(d0, math.max<double>(d1, d2))),
        _grid(d0 + d1 + d2),
      ];
    }

    int compareFinal(_ExactCandidate a, _ExactCandidate b) {
      if (opts.mode == SolverMode.balanced) {
        final rCmp = _compareNumLists(regret(b), regret(a));
        if (rCmp != 0) {
          return rCmp;
        }
      }
      return order(a, b);
    }

    var best = frontier.first;
    for (final c in frontier.skip(1)) {
      if (compareFinal(c, best) > 0) {
        best = c;
      }
    }

    var refundedAp = 0;
    for (var a = 0; a < numA; a++) {
      refundedAp += best.state.refunded[a] * request.apples[a].ap;
    }

    return IndependentExactResult(
      status: 'optimal',
      statesExplored: statesExplored,
      feasibleFrontierSize: frontier.length,
      bestPlan: IndependentExactPlan(
        runs: best.state.runs,
        usedAp: best.state.spentAp,
        grossAppleAp: best.state.gross,
        netAppleAp: best.state.gross - refundedAp,
        leftAp: best.state.runs == 0 ? 0 : best.state.ap,
        totalBond: best.totalBond,
        weightedBond: best.weightedBond,
        stones: best.stones,
        switches: best.state.switches,
        materialUtility: best.utility,
        materialVector: best.materialVec,
        materials: <String, int>{
          for (var i = 0; i < numT; i++)
            request.targets[i].id: best.state.items[i],
        },
        bond: <String, int>{
          for (var i = 0; i < numP; i++)
            request.people[i].id: best.state.bond[i],
        },
      ),
    );
  }

  /// Cross-checks a [SolverSolveResponse] against BOTH independent step replay
  /// AND [enumerateExact].
  static CrossCheckResult crossCheckAgainstExact({
    required SolverRequest request,
    required SolverSolveResponse response,
    required SolverOptions options,
  }) {
    final replay = verifySolverResponse(
      request: request,
      response: response,
      options: options,
    );
    final exact = enumerateExact(request, options: options);
    final mismatches = <String>[
      for (final issue in replay.issues) issue.toString(),
    ];

    if (response.status != exact.status) {
      mismatches.add(
        'Status mismatch: solver=${response.status} vs exact=${exact.status}',
      );
    } else if (exact.bestPlan != null && response.plan != null) {
      final ex = exact.bestPlan!;
      final pl = response.plan!;
      void cmpInt(String field, int expected) {
        final actual = _asInt(pl[field]);
        if (actual != expected) {
          mismatches.add(
            '$field mismatch: solver=$actual vs exact=$expected',
          );
        }
      }

      final actualUtil = _grid((pl['materialUtility'] as num?)?.toDouble() ?? 0);
      if ((actualUtil - ex.materialUtility).abs() > 1e-11) {
        mismatches.add(
          'materialUtility mismatch: solver=$actualUtil vs exact=${ex.materialUtility}',
        );
      }
      cmpInt('grossAppleAp', ex.grossAppleAp);
      cmpInt('stones', ex.stones);
      cmpInt('weightedBond', ex.weightedBond);
      cmpInt('runs', ex.runs);
      cmpInt('switches', ex.switches);
      if (options.mode == SolverMode.save) {
        cmpInt('usedAp', ex.usedAp);
      }
    }

    return CrossCheckResult(
      passed: mismatches.isEmpty,
      replayReport: replay,
      exactResult: exact,
      mismatches: mismatches,
    );
  }

  /// Compares two feasible solver plans on ONE unified objective scale
  /// (`> 0` means [planA] is strictly better than [planB]).
  static int comparePlans({
    required SolverRequest request,
    required Map<String, Object?> planA,
    required Map<String, Object?> planB,
    required SolverOptions options,
  }) {
    List<num> rankPlan(Map<String, Object?> plan) {
      final tiers = request.targets.map((t) => t.priority).toSet().toList()
        ..sort((a, b) => b.compareTo(a));
      final mats = _asIntMap(plan['materials']);
      final rates = <double>[
        for (final t in request.targets)
          (mats[t.id] ?? 0) >= t.need
              ? 1.0
              : math.min<double>(
                  1.0 - 1e-12,
                  _grid((mats[t.id] ?? 0) / t.need),
                ),
      ];
      final matVec = <double>[];
      for (final tier in tiers) {
        final grp = <double>[
          for (var i = 0; i < request.targets.length; i++)
            if (request.targets[i].priority == tier) rates[i],
        ]..sort();
        matVec.add(grp.first);
        matVec.add(_grid(grp.reduce((a, b) => a + b) / grp.length));
      }
      final stones = _asInt(plan['stones']);
      final weightedBond = _asInt(plan['weightedBond']);
      final gross = _asInt(plan['grossAppleAp']);
      final usedAp = _asInt(plan['usedAp']);
      final runs = _asInt(plan['runs']);
      final switches = _asInt(plan['switches']);
      final gain = options.stonesFirst
          ? <int>[stones, weightedBond]
          : <int>[weightedBond, stones];
      return switch (options.mode) {
        SolverMode.bond => <num>[...gain, ...matVec, -gross, -runs, -switches],
        SolverMode.save => <num>[
            ...matVec,
            -gross,
            -usedAp,
            -runs,
            ...gain,
            -switches,
          ],
        SolverMode.material || SolverMode.balanced => <num>[
            ...matVec,
            -gross,
            ...gain,
            -runs,
            -switches,
          ],
      };
    }

    return _compareNumLists(rankPlan(planA), rankPlan(planB));
  }

  static int _rewardHits(int trackValue, SolverReward rew) {
    if (trackValue < rew.first) {
      return 0;
    }
    final hits = 1 + ((trackValue - rew.first) ~/ rew.every);
    return math.min<int>(rew.limit, hits);
  }

  static int _compareNumLists(List<num> a, List<num> b) {
    final len = math.min<int>(a.length, b.length);
    for (var i = 0; i < len; i++) {
      if (a[i] != b[i]) {
        return a[i] > b[i] ? 1 : -1;
      }
    }
    return 0;
  }

  static int _compareIntLists(List<int> a, List<int> b) {
    final len = math.min<int>(a.length, b.length);
    for (var i = 0; i < len; i++) {
      if (a[i] != b[i]) {
        return a[i] > b[i] ? 1 : -1;
      }
    }
    return 0;
  }

  static Map<String, Object?> _asMap(Object? value) {
    if (value is Map<Object?, Object?>) {
      return <String, Object?>{
        for (final e in value.entries) e.key.toString(): e.value,
      };
    }
    return const <String, Object?>{};
  }

  static Map<String, int> _asIntMap(Object? value) {
    final m = _asMap(value);
    return <String, int>{
      for (final e in m.entries) e.key: _asInt(e.value),
    };
  }

  static int _asInt(Object? value) => value is num ? value.toInt() : 0;
}

final class _ExactState {
  const _ExactState({
    required this.w,
    required this.turn,
    required this.ap,
    required this.tea,
    required this.items,
    required this.bond,
    required this.stock,
    required this.used,
    required this.refunded,
    required this.locks,
    required this.tracks,
    required this.winUsed,
    required this.gross,
    required this.spentAp,
    required this.switches,
    required this.lastSetup,
    required this.runs,
  });

  final int w;
  final int turn;
  final int ap;
  final List<int> tea;
  final List<int> items;
  final List<int> bond;
  final List<int> stock;
  final List<int> used;
  final List<int> refunded;
  final List<int> locks;
  final List<int> tracks;
  final List<int> winUsed;
  final int gross;
  final int spentAp;
  final int switches;
  final String? lastSetup;
  final int runs;
}

final class _ExactPayment {
  const _ExactPayment({
    required this.ap,
    required this.gross,
    required this.stock,
    required this.used,
    required this.winUsed,
  });

  final int ap;
  final int gross;
  final List<int> stock;
  final List<int> used;
  final List<int> winUsed;
}

final class _ExactCandidate {
  const _ExactCandidate({
    required this.state,
    required this.feasible,
    required this.materialVec,
    required this.utility,
    required this.gain,
    required this.totalBond,
    required this.weightedBond,
    required this.stones,
  });

  final _ExactState state;
  final bool feasible;
  final List<double> materialVec;
  final double utility;
  final List<int> gain;
  final int totalBond;
  final int weightedBond;
  final int stones;
}
