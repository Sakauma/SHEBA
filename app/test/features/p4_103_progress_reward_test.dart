// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

PlannerProblemContext _lockProblem({List<BondStoneLike> stones = const []}) {
  final request = SolverRequest(
    selectedEvents: const <String>['E'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'X', need: 100, priority: 1, hard: true),
    ],
    people: <SolverPerson>[
      SolverPerson(
        id: '702',
        remaining: 1000,
        stones: <SolverStoneMilestone>[
          for (final stone in stones)
            SolverStoneMilestone(
              at: stone.at,
              amount: stone.amount,
              rewardId: stone.rewardId,
            ),
        ],
      ),
    ],
    apples: const <SolverApple>[],
    windows: <SolverWindow>[SolverWindow(id: 'W', ap: 100, maxRuns: 100)],
    choices: <SolverChoice>[
      for (final id in <String>['cA', 'cB', 'cAB'])
        SolverChoice(
          id: id,
          event: 'E',
          window: 'W',
          quest: 'Q-$id',
          team: 'T@r1',
          setup: 'setup-$id',
          approved: true,
          ap: 40,
          source: 'chaldea',
          samples: 100,
          items: const <String, int>{'X': 10},
        ),
    ],
    locks: const <SolverLock>[],
    tracks: const <SolverTrack>[],
    rewards: const <SolverReward>[],
  );
  return PlannerProblemContext(
    request: request,
    materialBaselines: const <ReplanMaterialBaseline>[
      ReplanMaterialBaseline(
        targetId: 'X',
        requestedQuantity: 100,
        baselineStock: 80,
        hard: true,
      ),
    ],
    userLocks: <RunLockSpec>[
      RunLockSpec.fixed(
        lockId: 'lockA',
        choiceIds: const <String>['cA', 'cAB'],
        totalRuns: 5,
      ),
      RunLockSpec.fixed(
        lockId: 'lockB',
        choiceIds: const <String>['cB', 'cAB'],
        totalRuns: 5,
      ),
    ],
  );
}

final class BondStoneLike {
  const BondStoneLike({
    required this.at,
    required this.amount,
    required this.rewardId,
  });
  final int at;
  final int amount;
  final String rewardId;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'progress charges only covering locks, is idempotent, survives restart, and overlapping locks each receive full coverage',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'sheba_p4103_progress_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final dbPath = '${tempDir.path}/userdata/sheba.db';
      final deps1 = AppDependencies.createPortable(databasePath: dbPath);
      final ctrl1 = deps1.workspaceController;
      final account = ctrl1.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '41031',
        alias: '进度台账',
      )!;
      final key = account.accountKey;
      Future<void> settleEval() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      await tester.runAsync(() async {
        ctrl1.createBlankPlanDraft(title: '锁进度计划');
        await ctrl1.setPlannerProblemForAccount(key, _lockProblem());
        await settleEval();
        expect(
          await ctrl1.recordActivePlanProgress(
            stepId: 'step_0',
            runsDelta: 2,
            eventId: 'evt-lock-a-1',
            actualChoiceId: 'cA',
          ),
          isTrue,
        );
        expect(
          ctrl1.lastReplanCompilation!.remainingRunsByLockId,
          <String, int>{'lockA': 3, 'lockB': 5},
        );
        expect(ctrl1.activeCompletedRunsByLockId, <String, int>{
          'lockA': 2,
          'lockB': 0,
        });
        expect(
          ctrl1.activeExecutionProgressAggregates.single.actualChoiceId,
          'cA',
        );
        // Replay same event is idempotent.
        expect(
          await ctrl1.recordActivePlanProgress(
            stepId: 'step_0',
            runsDelta: 2,
            eventId: 'evt-lock-a-1',
            actualChoiceId: 'cA',
          ),
          isFalse,
        );
        await ctrl1.replanActiveTabFromLatestSnapshot();
        expect(
          ctrl1.lastReplanCompilation!.remainingRunsByLockId,
          <String, int>{'lockA': 3, 'lockB': 5},
        );
        expect(await ctrl1.saveActiveTab(), isTrue);
      });
      deps1.dispose();

      final deps2 = AppDependencies.createPortable(databasePath: dbPath);
      final ctrl2 = deps2.workspaceController;
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(key);
        }
        await ctrl2.setPlannerProblemForAccount(key, _lockProblem());
        await settleEval();
        expect(ctrl2.activePlanCompletedRuns, greaterThanOrEqualTo(2));
        expect(ctrl2.activeCompletedRunsByLockId, <String, int>{
          'lockA': 2,
          'lockB': 0,
        });
        final afterRestart = await ctrl2.replanActiveTabFromLatestSnapshot();
        expect(afterRestart!.remainingRunsByLockId, <String, int>{
          'lockA': 3,
          'lockB': 5,
        });
        expect(afterRestart.requestedByTargetId['X'], 100);
        expect(afterRestart.remainingByTargetId['X'], 100);
        expect(afterRestart.replannedRequest.targets.single.need, 100);
        expect(
          await ctrl2.recordActivePlanProgress(
            stepId: 'step_0',
            runsDelta: 2,
            eventId: 'evt-lock-a-1',
            actualChoiceId: 'cA',
          ),
          isFalse,
        );
        expect(ctrl2.lastReplanCompilation!.remainingRunsByLockId['lockA'], 3);
        // Revert restores original 5/5.
        expect(await ctrl2.revertLastActivePlanProgress(), isTrue);
        expect(
          ctrl2.lastReplanCompilation!.remainingRunsByLockId,
          <String, int>{'lockA': 5, 'lockB': 5},
        );
        expect(ctrl2.activeCompletedRunsByLockId, <String, int>{
          'lockA': 0,
          'lockB': 0,
        });
        // Overlapping lock coverage: running cAB counts full 2 toward BOTH
        // lockA and lockB, never split 1/1 to all locks.
        expect(
          await ctrl2.recordActivePlanProgress(
            stepId: 'step_overlap',
            runsDelta: 2,
            eventId: 'evt-overlap-1',
            actualChoiceId: 'cAB',
          ),
          isTrue,
        );
        expect(
          ctrl2.lastReplanCompilation!.remainingRunsByLockId,
          <String, int>{'lockA': 3, 'lockB': 3},
        );
        expect(ctrl2.activeCompletedRunsByLockId, <String, int>{
          'lockA': 2,
          'lockB': 2,
        });
        // ignore: avoid_print
        print(
          'P4.103 progress locks after-overlap=${ctrl2.lastReplanCompilation!.remainingRunsByLockId} '
          'completed=${ctrl2.activeCompletedRunsByLockId} '
          'aggregates=${ctrl2.activeExecutionProgressAggregates.map((a) => 'r${a.planRevision}/${a.actualChoiceId}/${a.applicableLockIds}:${a.netRuns}').toList()}',
        );
        deps2.dispose();
      });
    },
  );

  testWidgets(
    'stable bond reward ID compiles through planner and is deduplicated across two replans while other ranks remain',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'sheba_p4103_reward_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final dbPath = '${tempDir.path}/userdata/sheba.db';
      final deps = AppDependencies.createPortable(databasePath: dbPath);
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '41032',
        alias: '发石幂等',
      )!;
      final key = account.accountKey;
      final growth = <int>[
        0,
        0,
        0,
        0,
        800,
        1008,
        1500,
        2000,
        3000,
        4000,
        5000,
        6000,
        7000,
        8000,
        9000,
      ];
      final catalogServant = BondServantCatalog(
        svtId: DecimalId('702'),
        collectionNo: 702,
        name: '组702',
        rarity: 5,
        cost: 16,
        growthThresholds: growth,
      );
      final projected = BondRewardCalculator.computeRewardsInRange(
        servant: catalogServant,
        currentRank: 5,
        currentPoints: 1000,
        fromRankInclusive: 6,
        toRankInclusive: 7,
        isConfirmedUnlocked: true,
        reliableUpperBoundUtc: DateTime.utc(2026, 12, 20),
      );
      expect(projected.map((e) => e.rewardId).toList(), <String>[
        'bond/702/6',
        'bond/702/7',
      ]);
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: '发石计划');
        await ctrl.setPlannerProblemForAccount(
          key,
          _lockProblem(
            stones: const <BondStoneLike>[
              BondStoneLike(at: 8, amount: 3, rewardId: 'bond/702/6'),
              BondStoneLike(at: 500, amount: 3, rewardId: 'bond/702/7'),
            ],
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        // Adopting the real confirmed event records the canonical reward ID in
        // the quartz plan ledger, which the replan path consumes by default.
        ctrl.adoptVerifiedBondEvents(<ProjectedBondRewardEvent>[
          projected.firstWhere((e) => e.rewardId == 'bond/702/6'),
        ]);
        final first = await ctrl.replanActiveTabFromLatestSnapshot();
        expect(first!.deduplicatedRewardIds, contains('bond/702/6'));
        expect(
          first.replannedRequest.people.single.stones
              .map((s) => s.rewardId)
              .toList(),
          <String>['bond/702/7'],
        );
        final second = await ctrl.replanActiveTabFromLatestSnapshot();
        expect(
          second!.replannedRequest.people.single.stones
              .map((s) => s.rewardId)
              .toList(),
          <String>['bond/702/7'],
        );
        expect(
          ctrl
              .plannerProblemForAccount(key)!
              .request
              .people
              .single
              .stones
              .map((s) => s.rewardId)
              .toList(),
          <String>['bond/702/7'],
        );
        // ignore: avoid_print
        print(
          'P4.103 reward stableIds=${projected.map((e) => e.rewardId).toList()} '
          'firstDedup=${first.deduplicatedRewardIds} '
          'remaining=${second.replannedRequest.people.single.stones.map((s) => s.rewardId).toList()}',
        );
        expect(await ctrl.saveActiveTab(), isTrue);
      });
      deps.dispose();

      final deps2 = AppDependencies.createPortable(databasePath: dbPath);
      final ctrl2 = deps2.workspaceController;
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(key);
        }
        await ctrl2.setPlannerProblemForAccount(
          key,
          _lockProblem(
            stones: const <BondStoneLike>[
              BondStoneLike(at: 8, amount: 3, rewardId: 'bond/702/6'),
              BondStoneLike(at: 500, amount: 3, rewardId: 'bond/702/7'),
            ],
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final afterRestart = await ctrl2.replanActiveTabFromLatestSnapshot();
        expect(afterRestart!.deduplicatedRewardIds, contains('bond/702/6'));
        expect(
          afterRestart.replannedRequest.people.single.stones
              .map((s) => s.rewardId)
              .toList(),
          <String>['bond/702/7'],
        );
        expect(
          ctrl2.activeQuartzPlanState.adoptedBondEvents.any(
            (e) => e.rewardId == 'bond/702/6',
          ),
          isTrue,
        );
        // ignore: avoid_print
        print(
          'P4.103 reward after-restart dedup=${afterRestart.deduplicatedRewardIds} '
          'remaining=${afterRestart.replannedRequest.people.single.stones.map((s) => s.rewardId).toList()} '
          'adopted=${ctrl2.activeQuartzPlanState.adoptedBondEvents.map((e) => e.rewardId).toList()}',
        );
        deps2.dispose();
      });
    },
  );
}
