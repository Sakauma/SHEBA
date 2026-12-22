// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

import 'models.dart';
import 'worker.dart';

/// Per-step segment audit delta produced by [CashflowReplayVerifier.verify].
final class ReplayStepRecord {
  ReplayStepRecord({
    required this.stepIndex,
    required this.windowId,
    required this.choiceId,
    required this.runs,
    required this.segmentApSpent,
    required this.endingApAfterStep,
    required Map<String, int> segmentApplesReturned,
    required List<String> triggeredRewardIds,
  })  : segmentApplesReturned =
            Map<String, int>.unmodifiable(segmentApplesReturned),
        triggeredRewardIds = List<String>.unmodifiable(triggeredRewardIds);

  final int stepIndex;
  final String windowId;
  final String choiceId;
  final int runs;
  final int segmentApSpent;
  final int endingApAfterStep;
  final Map<String, int> segmentApplesReturned;
  final List<String> triggeredRewardIds;
}

/// Independent verification report comparing raw-rational cashflow replay
/// against a solver response (`docs/handoff/02-OPTIMIZER.md` § P4.03).
final class CashflowReplayReport {
  CashflowReplayReport({
    required List<String> violations,
    required this.totalRuns,
    required this.totalApSpent,
    required this.grossAppleAp,
    required this.returnedAppleAp,
    required this.netAppleAp,
    required this.endingAp,
    required Map<String, int> returnedApplesById,
    required Map<DecimalId, RationalQuantity> exactTargetedDrops,
    required Map<DecimalId, RationalQuantity> exactByproductDrops,
    required Set<String> claimedRewardIds,
    required List<ReplayStepRecord> stepRecords,
    this.totalBond = 0,
    this.weightedBond = 0,
    this.stones = 0,
  })  : violations = List<String>.unmodifiable(violations),
        returnedApplesById = Map<String, int>.unmodifiable(returnedApplesById),
        exactTargetedDrops =
            Map<DecimalId, RationalQuantity>.unmodifiable(exactTargetedDrops),
        exactByproductDrops =
            Map<DecimalId, RationalQuantity>.unmodifiable(exactByproductDrops),
        claimedRewardIds = Set<String>.unmodifiable(claimedRewardIds),
        stepRecords = List<ReplayStepRecord>.unmodifiable(stepRecords);

  final List<String> violations;
  final int totalRuns;
  final int totalApSpent;
  final int grossAppleAp;
  final int returnedAppleAp;
  final int netAppleAp;
  final int endingAp;
  final Map<String, int> returnedApplesById;
  final Map<DecimalId, RationalQuantity> exactTargetedDrops;
  final Map<DecimalId, RationalQuantity> exactByproductDrops;
  final Set<String> claimedRewardIds;
  final List<ReplayStepRecord> stepRecords;
  final int totalBond;
  final int weightedBond;
  final int stones;

  bool get isValid => violations.isEmpty;
}

/// Independent step-by-step cashflow & raw-rational drop replay verifier
/// (`docs/handoff/02-OPTIMIZER.md` § P4.03).
///
/// Never trusts solver summary fields blindly: replays every step chronologically
/// against raw `RationalQuantity` drops, enforces zero negative liquidity (no
/// borrowing future window AP or same-run returns), deduplicates canonical
/// reward IDs, computes exact byproducts, and asserts exact AP/apple conservation.
abstract final class CashflowReplayVerifier {
  static CashflowReplayReport verify({
    required CompiledSolverBundle bundle,
    required SolverSolveResponse response,
    required Map<String, QuestProfile> questProfileByChoiceId,
    SolverRequest? requestOverride,
    int? grossLimit,
    int? appleCountLimit,
  }) {
    final List<String> violations = <String>[];
    final SolverRequest req = requestOverride ?? bundle.request;
    final Map<String, Object?>? plan = response.plan;

    if (plan == null) {
      return CashflowReplayReport(
        violations: const <String>[],
        totalRuns: 0,
        totalApSpent: 0,
        grossAppleAp: 0,
        returnedAppleAp: 0,
        netAppleAp: 0,
        endingAp: 0,
        returnedApplesById: const <String, int>{},
        exactTargetedDrops: const <DecimalId, RationalQuantity>{},
        exactByproductDrops: const <DecimalId, RationalQuantity>{},
        claimedRewardIds: const <String>{},
        stepRecords: const <ReplayStepRecord>[],
      );
    }

    final Map<String, int> windowIdxById = <String, int>{
      for (int i = 0; i < req.windows.length; i++) req.windows[i].id: i,
    };
    final Map<String, SolverChoice> choiceById = <String, SolverChoice>{
      for (final SolverChoice c in req.choices) c.id: c,
    };
    final Map<String, SolverApple> appleById = <String, SolverApple>{
      for (final SolverApple a in req.apples) a.id: a,
    };
    final Set<String> targetedIds = <String>{
      for (final SolverTarget t in req.targets) t.id,
    };

    // Initial spendable apple stocks (after reserve), gross limits, and AP values.
    final Map<String, int> spendableApples = <String, int>{
      for (final SolverApple a in req.apples) a.id: a.stock - a.reserve,
    };
    final Map<String, int> usedApples = <String, int>{
      for (final SolverApple a in req.apples) a.id: 0,
    };
    final Map<String, int> returnedApples = <String, int>{
      for (final SolverApple a in req.apples) a.id: 0,
    };
    final Map<String, int> trackTotals = <String, int>{
      for (final SolverTrack t in req.tracks) t.id: 0,
    };
    final Map<String, int> rewardTriggerCount = <String, int>{
      for (final SolverReward r in req.rewards) r.id: 0,
    };
    final Map<String, int> lockCounts = <String, int>{
      for (final SolverLock lock in req.locks) lock.id: 0,
    };

    final Map<DecimalId, RationalQuantity> exactTargeted =
        <DecimalId, RationalQuantity>{};
    final Map<DecimalId, RationalQuantity> exactByproducts =
        <DecimalId, RationalQuantity>{};
    final Set<String> claimedRewardIds = <String>{};
    final List<ReplayStepRecord> stepRecords = <ReplayStepRecord>[];
    final Map<String, int> bondGained = <String, int>{
      for (final SolverPerson p in req.people) p.id: 0,
    };

    // Reconstruct exact per-step apple consumption from solver's cumulative
    // `step.after.apples` so we verify the solver's exact payment choices
    // (never inventing a different payment sequence than what `sheba.js` chose!).
    final Map<String, int> prevReportedUsedApples = <String, int>{
      for (final SolverApple a in req.apples) a.id: 0,
    };

    final List<Object?> rawSteps =
        (plan['steps'] as List<Object?>?) ?? const <Object?>[];
    final List<int> teaBuckets = List<int>.filled(req.windows.length, 0);

    int currentWindowIdx = -1;
    int currentAp = 0;
    int totalNaturalAp = 0;
    int carryLossAp = 0;
    int totalRuns = 0;
    int totalApSpent = 0;
    int grossAppleAp = 0;
    int returnedAppleAp = 0;

    for (int sIdx = 0; sIdx < rawSteps.length; sIdx++) {
      final Map<String, Object?> step = _asMap(rawSteps[sIdx]);
      final String winId = (step['window'] as String?) ?? '';
      final String choiceId = (step['choice'] as String?) ?? '';
      final int runs = (step['runs'] as num?)?.toInt() ?? 0;
      if (runs <= 0) {
        violations.add('step[$sIdx]: non-positive runs $runs');
      }

      final int? targetWinIdx = windowIdxById[winId];
      final SolverChoice? choice = choiceById[choiceId];
      if (targetWinIdx == null) {
        violations.add('step[$sIdx]: unknown window $winId');
        continue;
      }
      if (choice == null) {
        violations.add('step[$sIdx]: unknown choice $choiceId');
        continue;
      }
      if (step.containsKey('tea') &&
          (step['tea'] == true) != choice.tea) {
        violations.add(
          'step[$sIdx]: reported tea ${step['tea']} != choice tea ${choice.tea}',
        );
      }
      if (targetWinIdx < currentWindowIdx) {
        violations.add(
          'step[$sIdx]: backward window transition $currentWindowIdx -> $targetWinIdx',
        );
      }

      // Advance windows chronologically, applying carryCap and natural AP ONCE.
      for (int w = currentWindowIdx + 1; w <= targetWinIdx; w++) {
        final SolverWindow win = req.windows[w];
        if (win.carryCap != null) {
          if (currentAp > win.carryCap!) {
            carryLossAp += currentAp - win.carryCap!;
            currentAp = win.carryCap!;
          }
        }
        currentAp += win.ap;
        totalNaturalAp += win.ap;
        if (w > 0) {
          teaBuckets[w - 1] = 0;
        }
        final int? expiryIdx = win.teaUntil == null
            ? w
            : windowIdxById[win.teaUntil];
        if (expiryIdx == null || expiryIdx < w || expiryIdx >= req.windows.length) {
          if (win.tea != 0) {
            violations.add(
              'step[$sIdx]: tea invalid/expired at window $winId',
            );
          }
        } else if (win.tea > 0) {
          teaBuckets[expiryIdx] += win.tea;
        }
      }
      currentWindowIdx = targetWinIdx;

      // Determine how many apples the solver reports consuming by end of step.
      final Map<String, Object?> afterMap = _asMap(step['after']);
      final Map<String, Object?> afterApplesRaw = _asMap(afterMap['apples']);
      final Map<String, int> stepAppleBudget = <String, int>{};
      for (final SolverApple a in req.apples) {
        final int afterUsed = (afterApplesRaw[a.id] as num?)?.toInt() ?? 0;
        final int deltaUsed = afterUsed - (prevReportedUsedApples[a.id] ?? 0);
        if (deltaUsed < 0) {
          violations.add(
            'step[$sIdx]: non-monotone apple usage for ${a.id} ($deltaUsed)',
          );
        }
        stepAppleBudget[a.id] = math.max<int>(0, deltaUsed);
        prevReportedUsedApples[a.id] = afterUsed;
      }

      int segApSpent = 0;
      final Map<String, int> segReturnedApples = <String, int>{};
      final List<String> segRewardIds = <String>[];
      final QuestProfile? profile = questProfileByChoiceId[choiceId];

      for (int r = 0; r < runs; r++) {
        // 0. Tea must already be available/unexpired before this run; a later
        // window's tea or an expired bucket can never fund the current run.
        if (choice.tea) {
          final int teaBucket = teaBuckets.indexWhere((qty) => qty > 0);
          if (teaBucket < 0) {
            violations.add(
              'step[$sIdx] run $r: tea unavailable or expired',
            );
            break;
          }
          teaBuckets[teaBucket] -= 1;
        }
        // 1. Pay AP strictly from ALREADY-AVAILABLE AP + ALREADY-AVAILABLE
        // spendable apples allocated to this step (NEVER borrowing future returns!).
        if (currentAp < choice.ap) {
          for (final SolverApple a in req.apples) {
            while (currentAp < choice.ap &&
                (stepAppleBudget[a.id] ?? 0) > 0 &&
                (spendableApples[a.id] ?? 0) > 0) {
              if (a.limit != null && (usedApples[a.id] ?? 0) >= a.limit!) {
                violations.add(
                  'step[$sIdx] run $r: apple ${a.id} exceeded gross limit ${a.limit}',
                );
                break;
              }
              stepAppleBudget[a.id] = stepAppleBudget[a.id]! - 1;
              spendableApples[a.id] = spendableApples[a.id]! - 1;
              usedApples[a.id] = (usedApples[a.id] ?? 0) + 1;
              currentAp += a.ap;
              grossAppleAp += a.ap;
            }
          }
        }
        if (currentAp < choice.ap) {
          violations.add(
            'step[$sIdx] run $r: insufficient AP liquidity ($currentAp < ${choice.ap}) — cannot borrow future return',
          );
          break;
        }

        // 2. Spend AP for this run.
        currentAp -= choice.ap;
        totalApSpent += choice.ap;
        segApSpent += choice.ap;
        totalRuns++;
        for (final SolverLock lock in req.locks) {
          if (lock.choices.contains(choiceId)) {
            lockCounts[lock.id] = (lockCounts[lock.id] ?? 0) + 1;
          }
        }

        // 3b. Accumulate bond per shared group up to its verified cap.
        for (final SolverPerson p in req.people) {
          final int delta = choice.bond[p.id] ?? 0;
          if (delta > 0) {
            bondGained[p.id] = math.min<int>(
              p.remaining,
              (bondGained[p.id] ?? 0) + delta,
            );
          }
        }

        // 3. Accumulate exact raw RationalQuantity drops for targeted items & byproducts.
        if (profile != null) {
          for (final MapEntry<DecimalId, EffectiveDropRate> drop
              in profile.effectiveRatesByItem.entries) {
            final DecimalId itemId = drop.key;
            final RationalQuantity rate = drop.value.effectivePerRun;
            if (targetedIds.contains(itemId.value)) {
              exactTargeted[itemId] =
                  (exactTargeted[itemId] ?? RationalQuantity(0, 1)) + rate;
            } else {
              exactByproducts[itemId] =
                  (exactByproducts[itemId] ?? RationalQuantity(0, 1)) + rate;
            }
          }
        }

        // 4. Advance tracks and evaluate indivisible reward thresholds.
        for (final MapEntry<String, int> tr in choice.tracks.entries) {
          trackTotals[tr.key] = (trackTotals[tr.key] ?? 0) + tr.value;
        }
        for (final SolverReward rew in req.rewards) {
          final int trackVal = trackTotals[rew.track] ?? 0;
          final int reachedCount = trackVal < rew.first
              ? 0
              : math.min<int>(
                  rew.limit,
                  1 + ((trackVal - rew.first) ~/ rew.every),
                );
          final int prevCount = rewardTriggerCount[rew.id] ?? 0;
          final int newlyTriggered = reachedCount - prevCount;
          if (newlyTriggered <= 0) {
            continue;
          }
          rewardTriggerCount[rew.id] = reachedCount;

          for (int k = 1; k <= newlyTriggered; k++) {
            final int occurrence = prevCount + k;
            final String canonicalKey =
                rew.limit == 1 ? rew.id : '${rew.id}#$occurrence';
            if (!claimedRewardIds.add(canonicalKey)) {
              violations.add('duplicate reward trigger: $canonicalKey');
              continue;
            }
            segRewardIds.add(canonicalKey);

            // Credit reward items (raw integer units) into exactTargeted.
            for (final MapEntry<String, int> itemEntry in rew.items.entries) {
              final DecimalId? domainItem =
                  bundle.lookupTable.itemBySolverId[itemEntry.key];
              final FixedScaleEntry? scaleEntry =
                  bundle.scaleTable[itemEntry.key];
              if (domainItem != null && scaleEntry != null) {
                final RationalQuantity rawDelta =
                    RationalQuantity(itemEntry.value, scaleEntry.scale);
                exactTargeted[domainItem] =
                    (exactTargeted[domainItem] ?? RationalQuantity(0, 1)) +
                        rawDelta;
              }
            }

            // Credit returned apples STRICTLY AFTER this run completes!
            for (final MapEntry<String, int> appEntry in rew.apples.entries) {
              final SolverApple? appleSpec = appleById[appEntry.key];
              if (appleSpec == null || appEntry.value <= 0) {
                continue;
              }
              spendableApples[appEntry.key] =
                  (spendableApples[appEntry.key] ?? 0) + appEntry.value;
              returnedApples[appEntry.key] =
                  (returnedApples[appEntry.key] ?? 0) + appEntry.value;
              segReturnedApples[appEntry.key] =
                  (segReturnedApples[appEntry.key] ?? 0) + appEntry.value;
              returnedAppleAp += appEntry.value * appleSpec.ap;
            }
          }
        }
      }

      // If the solver spent any extra step-allocated apples (e.g. different
      // denomination packing on the final run of a step), account for them cleanly.
      for (final SolverApple a in req.apples) {
        final int leftover = stepAppleBudget[a.id] ?? 0;
        if (leftover > 0) {
          if (a.limit != null && (usedApples[a.id] ?? 0) + leftover > a.limit!) {
            violations.add(
              'step[$sIdx]: apple ${a.id} exceeded gross limit ${a.limit}',
            );
          } else if ((spendableApples[a.id] ?? 0) < leftover) {
            violations.add(
              'step[$sIdx]: solver spent $leftover ${a.id} beyond spendable stock',
            );
          } else {
            spendableApples[a.id] = spendableApples[a.id]! - leftover;
            usedApples[a.id] = (usedApples[a.id] ?? 0) + leftover;
            currentAp += leftover * a.ap;
            grossAppleAp += leftover * a.ap;
          }
        }
      }

      // P4.205: verify the cumulative after-step snapshot as well as the whole
      // plan. Real solver plans always carry these fields; synthetic legacy
      // fixtures that omit a field are still accepted, but every supplied
      // field is checked against the independent replay.
      final Map<String, Object?> afterCheck = _asMap(step['after']);
      void checkInt(String key, int expected) {
        final Object? raw = afterCheck[key];
        if (raw is num && raw.toInt() != expected) {
          violations.add(
            'step[$sIdx]: $key mismatch: replayed $expected != reported ${raw.toInt()}',
          );
        }
      }

      checkInt('runs', totalRuns);
      checkInt('usedAp', totalApSpent);
      checkInt('grossAppleAp', grossAppleAp);
      checkInt('netAppleAp', grossAppleAp - returnedAppleAp);
      checkInt('leftAp', endingApCheck(totalRuns, currentAp));
      final int stepTotalBond =
          bondGained.values.fold<int>(0, (a, b) => a + b);
      final int stepWeightedBond = req.people.fold<int>(
        0,
        (sum, p) => sum + (bondGained[p.id] ?? 0) * p.weight,
      );
      final int stepStones = req.people.fold<int>(
        0,
        (sum, p) =>
            sum +
            p.stones
                .where((ms) => (bondGained[p.id] ?? 0) >= ms.at)
                .fold<int>(0, (s, ms) => s + ms.amount),
      );
      checkInt('totalBond', stepTotalBond);
      checkInt('weightedBond', stepWeightedBond);
      checkInt('stones', stepStones);

      final Map<String, Object?> afterBond = _asMap(afterCheck['bond']);
      for (final entry in afterBond.entries) {
        final Object? raw = entry.value;
        if (raw is num && raw.toInt() != (bondGained[entry.key] ?? 0)) {
          violations.add(
            'step[$sIdx]: bond[${entry.key}] mismatch: replayed ${bondGained[entry.key] ?? 0} != reported ${raw.toInt()}',
          );
        }
      }
      final Map<String, Object?> afterUsed =
          _asMap(afterCheck['apples']);
      for (final entry in afterUsed.entries) {
        final Object? raw = entry.value;
        if (raw is num && raw.toInt() != (usedApples[entry.key] ?? 0)) {
          violations.add(
            'step[$sIdx]: apples[${entry.key}] mismatch: replayed ${usedApples[entry.key] ?? 0} != reported ${raw.toInt()}',
          );
        }
      }
      final Map<String, Object?> afterReturned =
          _asMap(afterCheck['returned']);
      for (final entry in afterReturned.entries) {
        final Object? raw = entry.value;
        if (raw is num &&
            raw.toInt() != (returnedApples[entry.key] ?? 0)) {
          violations.add(
            'step[$sIdx]: returned[${entry.key}] mismatch: replayed ${returnedApples[entry.key] ?? 0} != reported ${raw.toInt()}',
          );
        }
      }
      final Map<String, Object?> afterMaterials =
          _asMap(afterCheck['materials']);
      if (afterMaterials.isNotEmpty) {
        for (final SolverTarget t in req.targets) {
          if (!afterMaterials.containsKey(t.id)) continue;
          final DecimalId? itemId =
              bundle.lookupTable.itemBySolverId[t.id];
          final FixedScaleEntry? scaleEntry = bundle.scaleTable[t.id];
          if (itemId == null || scaleEntry == null) continue;
          final RationalQuantity replayed =
              exactTargeted[itemId] ?? RationalQuantity(0, 1);
          final int reportedScaled =
              (afterMaterials[t.id] as num?)?.toInt() ?? 0;
          final RationalQuantity reported =
              RationalQuantity(reportedScaled, scaleEntry.scale);
          if (scaleEntry.isExact) {
            if (replayed != reported) {
              violations.add(
                'step[$sIdx]: material[${t.id}] mismatch: replayed $replayed != reported $reported',
              );
            }
          } else {
            final double diff =
                (replayed.toDisplayDouble() - reported.toDisplayDouble())
                    .abs();
            final double bound =
                scaleEntry.maxPerRunRoundingError.toDisplayDouble() *
                        totalRuns +
                    1e-9;
            if (diff > bound) {
              violations.add(
                'step[$sIdx]: material[${t.id}] rounding drift $diff > $bound',
              );
            }
          }
        }
      }

      stepRecords.add(
        ReplayStepRecord(
          stepIndex: sIdx,
          windowId: winId,
          choiceId: choiceId,
          runs: runs,
          segmentApSpent: segApSpent,
          endingApAfterStep: currentAp,
          segmentApplesReturned: segReturnedApples,
          triggeredRewardIds: segRewardIds,
        ),
      );
    }

    final int netAppleAp = grossAppleAp - returnedAppleAp;
    for (final SolverLock lock in req.locks) {
      final int count = lockCounts[lock.id] ?? 0;
      if (count < lock.min) {
        violations.add(
          'lock ${lock.id} under-run: replayed $count < min ${lock.min}',
        );
      }
      if (lock.max != null && count > lock.max!) {
        violations.add(
          'lock ${lock.id} over-run: replayed $count > max ${lock.max}',
        );
      }
    }
    if (grossLimit != null && grossAppleAp > grossLimit) {
      violations.add(
        'grossAppleAp $grossAppleAp exceeds gross budget limit $grossLimit',
      );
    }
    final int usedAppleCount = usedApples.values.fold<int>(
      0,
      (sum, count) => sum + count,
    );
    if (appleCountLimit != null && usedAppleCount > appleCountLimit) {
      violations.add(
        'used apple count $usedAppleCount exceeds apple count limit $appleCountLimit',
      );
    }
    int usedAppleAp = 0;
    for (final SolverApple a in req.apples) {
      usedAppleAp += (usedApples[a.id] ?? 0) * a.ap;
    }
    if (usedAppleAp != grossAppleAp) {
      violations.add(
        'grossAppleAp mismatch: used apples contribute $usedAppleAp != $grossAppleAp',
      );
    }
    int replayedReturnedAp = 0;
    for (final SolverApple a in req.apples) {
      replayedReturnedAp += (returnedApples[a.id] ?? 0) * a.ap;
    }
    if (replayedReturnedAp != returnedAppleAp) {
      violations.add(
        'returnedAppleAp mismatch: $replayedReturnedAp != $returnedAppleAp',
      );
    }
    // Budget conservation: every injected natural AP and gross apple AP is
    // either spent on runs, left over, or explicitly lost to carry caps.
    final int beforeCarryEndAp = currentAp;
    if (totalApSpent + beforeCarryEndAp + carryLossAp !=
        totalNaturalAp + grossAppleAp) {
      violations.add(
        'AP conservation violated: spent=$totalApSpent left=$beforeCarryEndAp '
        'carryLoss=$carryLossAp natural=$totalNaturalAp grossAppleAp=$grossAppleAp',
      );
    }

    // Cross-check solver summary against independently replayed totals.
    final int reportedRuns = (plan['runs'] as num?)?.toInt() ?? 0;
    final int reportedUsedAp = (plan['usedAp'] as num?)?.toInt() ?? 0;
    final int reportedGross = (plan['grossAppleAp'] as num?)?.toInt() ?? 0;
    final int reportedNet = (plan['netAppleAp'] as num?)?.toInt() ?? 0;
    final int reportedLeftAp = (plan['leftAp'] as num?)?.toInt() ?? 0;

    if (totalRuns != reportedRuns) {
      violations.add('runs mismatch: replayed $totalRuns != solver $reportedRuns');
    }
    if (totalApSpent != reportedUsedAp) {
      violations.add(
        'usedAp mismatch: replayed $totalApSpent != solver $reportedUsedAp',
      );
    }
    if (grossAppleAp != reportedGross) {
      violations.add(
        'grossAppleAp mismatch: replayed $grossAppleAp != solver $reportedGross',
      );
    }
    if (netAppleAp != reportedNet) {
      violations.add(
        'netAppleAp mismatch: replayed $netAppleAp != solver $reportedNet',
      );
    }
    if (endingApCheck(totalRuns, currentAp) != reportedLeftAp) {
      violations.add(
        'leftAp mismatch: replayed ${endingApCheck(totalRuns, currentAp)} != solver $reportedLeftAp',
      );
    }

    int replayedStones = 0;
    int weightedBond = 0;
    for (final SolverPerson p in req.people) {
      final gained = bondGained[p.id] ?? 0;
      weightedBond += gained * p.weight;
      for (final ms in p.stones) {
        if (gained >= ms.at) {
          replayedStones += ms.amount;
        }
      }
    }
    final replayedTotalBond = bondGained.values.fold<int>(0, (a, b) => a + b);
    if ((plan['totalBond'] as num?)?.toInt() != replayedTotalBond) {
      violations.add(
        'totalBond mismatch: replayed $replayedTotalBond != solver ${plan['totalBond']}',
      );
    }
    if ((plan['weightedBond'] as num?)?.toInt() != weightedBond) {
      violations.add(
        'weightedBond mismatch: replayed $weightedBond != solver ${plan['weightedBond']}',
      );
    }
    if ((plan['stones'] as num?)?.toInt() != replayedStones) {
      violations.add(
        'stones mismatch: replayed $replayedStones != solver ${plan['stones']}',
      );
    }

    // Verify per-apple conservation: `initialSpendable - used + returned == endingSpendable`.
    final Map<String, Object?> reportedUsedApples =
        _asMap(plan['apples']);
    for (final SolverApple a in req.apples) {
      final int initialSpend = a.stock - a.reserve;
      final int used = usedApples[a.id] ?? 0;
      final int ret = returnedApples[a.id] ?? 0;
      final int end = spendableApples[a.id] ?? 0;
      if (initialSpend - used + ret != end) {
        violations.add(
          'apple conservation violated for ${a.id}: $initialSpend - $used + $ret != $end',
        );
      }
      final int reportedUsed =
          (reportedUsedApples[a.id] as num?)?.toInt() ?? 0;
      if (used != reportedUsed) {
        violations.add(
          'used apple mismatch for ${a.id}: replayed $used != solver $reportedUsed',
        );
      }
      final Map<String, Object?> reportedRet = _asMap(plan['returned']);
      final int solverRet = (reportedRet[a.id] as num?)?.toInt() ?? 0;
      if (ret != solverRet) {
        violations.add(
          'returned apple mismatch for ${a.id}: replayed $ret != solver $solverRet',
        );
      }
    }

    // Verify raw rational drops vs solver scaled materials within exact error bound.
    final Map<String, Object?> reportedMats = _asMap(plan['materials']);
    for (final SolverTarget t in req.targets) {
      final DecimalId? itemId = bundle.lookupTable.itemBySolverId[t.id];
      final FixedScaleEntry? scaleEntry = bundle.scaleTable[t.id];
      if (itemId == null || scaleEntry == null) {
        continue;
      }
      final RationalQuantity replayed =
          exactTargeted[itemId] ?? RationalQuantity(0, 1);
      final int solverScaled = (reportedMats[t.id] as num?)?.toInt() ?? 0;
      final RationalQuantity solverRational =
          RationalQuantity(solverScaled, scaleEntry.scale);

      if (scaleEntry.isExact) {
        if (replayed != solverRational) {
          violations.add(
            'exact material mismatch for ${t.id}: replayed $replayed != solver $solverRational',
          );
        }
      } else {
        final double diff =
            (replayed.toDisplayDouble() - solverRational.toDisplayDouble()).abs();
        final double bound =
            scaleEntry.maxPerRunRoundingError.toDisplayDouble() * totalRuns +
                1e-9;
        if (diff > bound) {
          violations.add(
            'rounded material drift for ${t.id}: diff=$diff exceeds bound=$bound',
          );
        }
      }
    }

    return CashflowReplayReport(
      violations: violations,
      totalRuns: totalRuns,
      totalApSpent: totalApSpent,
      grossAppleAp: grossAppleAp,
      returnedAppleAp: returnedAppleAp,
      netAppleAp: netAppleAp,
      endingAp: endingApCheck(totalRuns, currentAp),
      returnedApplesById: returnedApples,
      exactTargetedDrops: exactTargeted,
      exactByproductDrops: exactByproducts,
      claimedRewardIds: claimedRewardIds,
      stepRecords: stepRecords,
      totalBond: replayedTotalBond,
      weightedBond: weightedBond,
      stones: replayedStones,
    );
  }

  static int endingApCheck(int totalRuns, int currentAp) =>
      totalRuns == 0 ? 0 : currentAp;

  static Map<String, Object?> _asMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return const <String, Object?>{};
    }
    return <String, Object?>{
      for (final MapEntry<Object?, Object?> e in raw.entries)
        e.key.toString(): e.value,
    };
  }
}
