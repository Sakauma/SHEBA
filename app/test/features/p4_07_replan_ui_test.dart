// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

PlannerProblemContext _buildReplanProblem() {
  final req = SolverRequest(
    selectedEvents: const <String>['ev_replan'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'bone', need: 100, priority: 1, hard: true),
    ],
    people: <SolverPerson>[
      SolverPerson(
        id: 'svt_1',
        remaining: 1000,
        stones: const <SolverStoneMilestone>[
          SolverStoneMilestone(at: 100, amount: 3),
        ],
      ),
    ],
    apples: const <SolverApple>[
      SolverApple(id: 'gold', ap: 120, stock: 50),
    ],
    windows: <SolverWindow>[
      SolverWindow(id: 'W1', ap: 40, maxRuns: 100),
    ],
    choices: <SolverChoice>[
      SolverChoice(
        id: 'c1',
        event: 'ev_replan',
        window: 'W1',
        quest: 'Q1',
        team: 'Team1',
        setup: 'S1',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'bone': 20},
        bond: const <String, int>{'svt_1': 20},
      ),
    ],
  );

  return PlannerProblemContext(
    request: req,
    appleUnitAp: 1,
    beam: 0,
    itemNames: const <String, String>{'bone': '凶骨'},
    eventNames: const <String, String>{'ev_replan': '重排测试活动'},
    questNames: const <String, String>{'Q1': '周回本'},
    teamNames: const <String, String>{'Team1': '主刷队'},
    materialBaselines: const <ReplanMaterialBaseline>[
      ReplanMaterialBaseline(
        targetId: 'bone',
        requestedQuantity: 100,
        baselineStock: 80,
        scale: 1,
        priority: 1,
        hard: true,
      ),
    ],
    userLocks: <RunLockSpec>[
      RunLockSpec.fixed(
        lockId: 'lock_q1',
        choiceIds: const <String>['c1'],
        totalRuns: 5,
      ),
    ],
    scriptAttachments: <PlanScriptAttachment>[
      PlanScriptAttachment(
        attachmentId: 'att-1',
        fileName: 'team1_3t.json',
        boundTemplateRevision: 1,
        attachedAtUtc: DateTime.utc(2026, 12, 20),
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P4.07 Desktop Execution Progress, Snapshot Replanning & Layer-3 Persistence', () {
    testWidgets(
      'logs idempotent progress & revert, replans S02 (80->105->105 => remaining 75) without double-deduction, persists Layer-3 in SQLite, isolates CN/JP, and fits 800x600',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest();
        addTearDown(() async {
          await tester.runAsync(
            () async => deps.workspaceController.optimizerEvaluator?.dispose(),
          );
          deps.dispose();
        });

        final ctrl = deps.workspaceController;
        final cnKey = ctrl.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '20001',
          alias: '国服重排号',
        )!.accountKey;
        final jpKey = ctrl.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '20001',
          alias: '日服隔离号',
        )!.accountKey;
        ctrl.selectAccount(cnKey);

        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 480,
            maxBudgetUnits: 480,
            budgetStep: 120,
            budgetUnitLabel: 'AP',
            events: const <PlanEventToggle>[
              PlanEventToggle(
                eventId: 'ev_replan',
                name: '重排测试活动',
                selected: true,
              ),
            ],
          ),
        );

        await tester.runAsync(() async {
          await ctrl.setPlannerProblemForAccount(cnKey, _buildReplanProblem());
        });

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('planner_execution_replan_panel')),
          findsOneWidget,
        );
        expect(find.textContaining('team1_3t.json'), findsOneWidget);
        expect(ctrl.activePlanCompletedRuns, 0);

        // 1. Record idempotent execution (+2 runs), replay same eventId -> still 2!
        await tester.runAsync(() async {
          expect(
            await ctrl.recordActivePlanProgress(
              stepId: 'step_0',
              actualChoiceId: 'c1',
              runsDelta: 2,
              eventId: 'evt-p407-1',
            ),
            isTrue,
          );
          expect(
            await ctrl.recordActivePlanProgress(
              stepId: 'step_0',
              actualChoiceId: 'c1',
              runsDelta: 2,
              eventId: 'evt-p407-1',
            ),
            isFalse,
          );
        });
        await tester.pumpAndSettle();
        expect(ctrl.activePlanCompletedRuns, 2);
        expect(
          ctrl.lastReplanCompilation!.remainingRunsByLockId['lock_q1'],
          3,
        );

        // 2. Revert execution -> restores 0 completed & 5 remaining!
        await tester.runAsync(() async {
          expect(await ctrl.revertLastActivePlanProgress(), isTrue);
        });
        await tester.pumpAndSettle();
        expect(ctrl.activePlanCompletedRuns, 0);
        expect(
          ctrl.lastReplanCompilation!.remainingRunsByLockId['lock_q1'],
          5,
        );

        // 3. Commit a real Layer-2 snapshot (S=105) and replan S02:
        //    B=80, Q=100, S=105 -> remaining=75, repeated S=105 -> still 75!
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-105',
            accountKey: cnKey,
            importedAtUtc: DateTime.utc(2026, 12, 20, 12, 0),
            sourceKind: SnapshotSourceKind.manualFile,
            sourceVersion: '1.0',
            dataVersion: 'local',
            completeness: SnapshotCompleteness.complete,
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(105),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: cnKey,
            requestId: 100,
          ),
        );
        await tester.runAsync(() async {
          final r1 = await ctrl.replanActiveTabFromLatestSnapshot(
            snapshotStockOverride: const <String, int>{'bone': 105},
            claimedRewardIds: const <String>{'bond/svt_1/100'},
            snapshotIdOverride: 'snap-105',
          );
          expect(r1!.requestedByTargetId['bone'], 100);
          expect(r1.remainingByTargetId['bone'], 75);
          expect(r1.deduplicatedRewardIds, contains('bond/svt_1/100'));

          final r2 = await ctrl.replanActiveTabFromLatestSnapshot(
            snapshotStockOverride: const <String, int>{'bone': 105},
            claimedRewardIds: const <String>{'bond/svt_1/100'},
            snapshotIdOverride: 'snap-105',
          );
          expect(r2!.requestedByTargetId['bone'], 100);
          expect(r2.remainingByTargetId['bone'], 75);
        });
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('planner_replan_summary_text')),
          findsOneWidget,
        );

        // Verify Layer-3 persistence in SQLite AccountStore!
        final planId = ctrl.activeTab!.key.instanceUuid;
        final savedRevs = deps.accountStore!.listPlanRevisions(
          accountKey: cnKey,
          planId: planId,
        );
        expect(savedRevs.length, greaterThanOrEqualTo(3));
        final savedExecs = deps.accountStore!.listExecutions(
          accountKey: cnKey,
          planId: planId,
        );
        expect(savedExecs.length, 2); // +2 and compensating -2

        // 4. Frontline template invalidation notice rendered; budget-only stays clean.
        final budgetNotice = ctrl.checkActiveTemplateInvalidation(
          previousFrontlineRevisionsByTeamId: const <String, int>{'Team1': 1},
          nextFrontlineRevisionsByTeamId: const <String, int>{'Team1': 1},
          timelineTeamIdByTimelineId: const <String, String>{'tl_1': 'Team1'},
        );
        expect(budgetNotice!.requiresBattleReverification, isFalse);

        final frontlineNotice = ctrl.checkActiveTemplateInvalidation(
          previousFrontlineRevisionsByTeamId: const <String, int>{'Team1': 1},
          nextFrontlineRevisionsByTeamId: const <String, int>{'Team1': 2},
          timelineTeamIdByTimelineId: const <String, String>{'tl_1': 'Team1'},
        );
        expect(frontlineNotice!.requiresBattleReverification, isTrue);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('planner_template_invalidation_text')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // 5. Switch to JP account: strict isolation, no CN replan panel/data leaks!
        ctrl.selectAccount(jpKey);
        ctrl.createBlankPlanDraft();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('planner_execution_replan_panel')),
          findsNothing,
        );
        expect(ctrl.activePlanCompletedRuns, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
