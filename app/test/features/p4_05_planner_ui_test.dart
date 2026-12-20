// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

/// Builds the canonical `winter.json` schema-v1 problem (`02-OPTIMIZER.md`)
/// with verified unlocked bond-stone threshold (ZERO unconfirmed dreamfires)
/// and an off-solver byproduct for exact step-delta replay verification.
PlannerProblemContext _buildWinterProblem() {
  final request = SolverRequest(
    selectedEvents: const <String>['winter'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'X', need: 4000, priority: 2, hard: true),
      SolverTarget(id: 'Y', need: 2000, priority: 1, hard: false),
    ],
    people: <SolverPerson>[
      SolverPerson(
        id: 'A',
        remaining: 1000,
        weight: 1,
        stones: const <SolverStoneMilestone>[
          SolverStoneMilestone(at: 400, amount: 3),
        ],
      ),
      SolverPerson(id: 'B', remaining: 1000, weight: 1),
    ],
    apples: const <SolverApple>[
      SolverApple(id: 'gold', ap: 120, stock: 2, reserve: 1),
      SolverApple(id: 'bronze', ap: 40, stock: 0),
    ],
    windows: <SolverWindow>[
      SolverWindow(id: 'W1', ap: 40, maxRuns: 5, tea: 1, teaUntil: 'W1'),
      SolverWindow(id: 'W2', ap: 40, maxRuns: 5),
    ],
    choices: <SolverChoice>[
      SolverChoice(
        id: 'w1_t1_plain',
        event: 'winter',
        window: 'W1',
        quest: 'Q1',
        team: 'TeamI',
        setup: 'S1',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 1000},
        tracks: const <String, int>{'ribbon': 1},
        bond: const <String, int>{'A': 100},
      ),
      SolverChoice(
        id: 'w1_t1_tea',
        event: 'winter',
        window: 'W1',
        quest: 'Q1',
        team: 'TeamI',
        setup: 'S1',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 1000},
        tracks: const <String, int>{'ribbon': 1},
        bond: const <String, int>{'A': 200},
        tea: true,
      ),
      SolverChoice(
        id: 'w2_t2',
        event: 'winter',
        window: 'W2',
        quest: 'Q2',
        team: 'TeamII',
        setup: 'S2',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 500, 'Y': 500},
        bond: const <String, int>{'B': 100},
      ),
      SolverChoice(
        id: 'w2_t3',
        event: 'winter',
        window: 'W2',
        quest: 'Q2',
        team: 'TeamIII',
        setup: 'S3',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 500, 'Y': 500},
        bond: const <String, int>{'B': 80},
      ),
    ],
    locks: <SolverLock>[
      SolverLock(
        id: 'w1_min2',
        choices: const <String>['w1_t1_plain', 'w1_t1_tea'],
        min: 2,
      ),
    ],
    tracks: const <SolverTrack>[SolverTrack(id: 'ribbon')],
    rewards: <SolverReward>[
      SolverReward(
        id: 'r1',
        track: 'ribbon',
        first: 2,
        every: 2,
        limit: 1,
        items: const <String, int>{'Y': 1000},
        apples: const <String, int>{'bronze': 1},
      ),
    ],
  );

  return PlannerProblemContext(
    request: request,
    appleUnitAp: 1,
    beam: 0,
    itemScaleById: const <String, int>{'X': 1000, 'Y': 1000},
    itemNames: const <String, String>{'X': '龙牙', 'Y': '凶骨'},
    eventNames: const <String, String>{'winter': '冬日祭'},
    questNames: const <String, String>{'Q1': '初雪关卡', 'Q2': '霜降关卡'},
    teamNames: const <String, String>{
      'TeamI': 'I 队',
      'TeamII': 'II 队',
      'TeamIII': 'III 队',
    },
    personNames: const <String, String>{'A': '从者A', 'B': '从者B'},
    windowDateUtcById: <String, DateTime>{
      'W1': DateTime.utc(2026, 12, 1),
      'W2': DateTime.utc(2026, 12, 5),
    },
    byproducts: <ByproductProjection>[
      ByproductProjection(
        itemId: DecimalId('6501'),
        zeroDemandLine: true,
        ratePerRunByChoiceId: <String, RationalQuantity>{
          'w1_t1_plain': RationalQuantity(1, 2),
          'w1_t1_tea': RationalQuantity(1, 2),
        },
      ),
    ],
  );
}

/// Builds a 2-team switch-reduction problem where `switchLoss = 0.01` allows
/// staying on Team A (0 swaps) instead of switching to Team B (1 swap) with
/// <= 1% bond tradeoff, populating `beforeSwitchReduction`.
PlannerProblemContext _buildSwitchReductionProblem() {
  final request = SolverRequest(
    selectedEvents: const <String>['ev_sw'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'M', need: 2000, priority: 1, hard: true),
    ],
    people: <SolverPerson>[
      SolverPerson(id: 'P1', remaining: 5000, weight: 1),
    ],
    apples: const <SolverApple>[
      SolverApple(id: 'gold', ap: 120, stock: 1),
    ],
    windows: <SolverWindow>[
      SolverWindow(id: 'W1', ap: 80, maxRuns: 2),
    ],
    choices: <SolverChoice>[
      SolverChoice(
        id: 'c_a',
        event: 'ev_sw',
        window: 'W1',
        quest: 'Q1',
        team: 'TeamA',
        setup: 'SA',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'M': 1000},
        bond: const <String, int>{'P1': 1000},
      ),
      SolverChoice(
        id: 'c_b',
        event: 'ev_sw',
        window: 'W1',
        quest: 'Q1',
        team: 'TeamB',
        setup: 'SB',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'M': 1000},
        bond: const <String, int>{'P1': 1010},
      ),
    ],
    locks: <SolverLock>[
      SolverLock(id: 'lock_a1', choices: const <String>['c_a'], min: 1),
    ],
  );
  return PlannerProblemContext(
    request: request,
    appleUnitAp: 1,
    beam: 0,
    itemScaleById: const <String, int>{'M': 1000},
    itemNames: const <String, String>{'M': '英雄之证'},
    eventNames: const <String, String>{'ev_sw': '换队测试活动'},
    questNames: const <String, String>{'Q1': '周回本'},
    teamNames: const <String, String>{'TeamA': '主刷队A', 'TeamB': '微调队B'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P4.05 Desktop Planner UI — 4 Modes, Curve Cache, Switch Delta, Comparison & Conflict', () {
    testWidgets(
      'runs real QuickJsSolverWorker end-to-end on winter example, verifies 4 modes, curve cache hit, non-forced budget spend, adoption, and comparison',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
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
          rawGameUserId: '10001',
          alias: '国服规划号',
        )!.accountKey;
        expect(ctrl.activeAccountKey, cnKey);

        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            stonesFirst: true,
            budgetUnits: 120,
            maxBudgetUnits: 160,
            budgetStep: 40,
            budgetUnitLabel: 'AP',
            events: const <PlanEventToggle>[
              PlanEventToggle(eventId: 'winter', name: '冬日祭', selected: true),
            ],
          ),
        );

        await tester.runAsync(() async {
          await ctrl.setPlannerProblemForAccount(cnKey, _buildWinterProblem());
        });

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        final eval = ctrl.activeTab!.evaluation!;
        final payload = eval.solverPayload!;
        expect(payload.solverStatus, 'optimal');
        expect(payload.hasPlan, isTrue);
        expect(eval.totalRuns, 5);
        expect(eval.totalAp, 200);
        expect(payload.grossAppleAp, 120);
        expect(payload.returnedAppleAp, 40);
        expect(payload.netAppleAp, 80);
        expect(payload.stones, 3);
        expect(payload.swaps, 1);
        expect(payload.curveFromCache, isFalse);
        expect(eval.curve.map((p) => p.budgetUnits), containsAll(<int>[0, 40, 80, 120, 160]));
        // Verified bond-stone threshold date & byproduct rendered from step deltas.
        expect(
          payload.stepBreakdowns.any((s) => s.crossedStones.isNotEmpty),
          isTrue,
        );
        expect(
          payload.stepBreakdowns.any((s) => s.byproductDeltas.isNotEmpty),
          isTrue,
        );
        expect(find.byKey(const Key('planner_step_detail_list')), findsOneWidget);
        expect(find.textContaining('2026-12-01'), findsAtLeastNWidgets(1));
        expect(find.textContaining('副产物'), findsAtLeastNWidgets(1));

        // Increasing budget to 160 hits the cached curve and does NOT force spending 160.
        await tester.runAsync(() async {
          await ctrl.updateActivePlanDraft((c) => c.copyWith(budgetUnits: 160));
        });
        await tester.pumpAndSettle();
        final eval160 = ctrl.activeTab!.evaluation!;
        expect(eval160.solverPayload!.grossAppleAp, 120);
        expect(eval160.solverPayload!.curveFromCache, isTrue);
        expect(ctrl.optimizerEvaluator!.curveCacheHits, greaterThanOrEqualTo(1));

        // Adopt a single segment and the full plan when feasible.
        expect(ctrl.adoptStepOnActiveTab(0), isTrue);
        expect(ctrl.adoptActivePlan(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('planner_adopted_badge')), findsOneWidget);

        // Switch across all 4 modes cleanly.
        for (final mode in PlannerPreferenceMode.values) {
          await tester.runAsync(() async {
            await ctrl.updateActivePlanDraft((c) => c.copyWith(mode: mode));
          });
          expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
        }

        // Open side-by-side comparison panel and compare against another mode.
        ctrl.toggleComparisonPanel();
        await tester.runAsync(() async {
          await ctrl.selectComparisonMode(PlannerPreferenceMode.saveApples);
        });
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('planner_comparison_panel')), findsOneWidget);
        expect(ctrl.comparisonSnapshot, isNotNull);
        expect(ctrl.comparisonSnapshot!.hasPlan, isTrue);

        // Duplicate tab and compare against the second tab in the same account.
        ctrl.duplicateActiveTab();
        await tester.pumpAndSettle();
        expect(ctrl.tabs.length, 2);
        final firstTabKey = ctrl.tabs.first.key;
        ctrl.selectComparisonTab(firstTabKey);
        await tester.pumpAndSettle();
        expect(ctrl.comparisonTabKey, firstTabKey);
        expect(ctrl.comparisonSnapshot, isNotNull);
      },
    );

    testWidgets(
      'displays beforeSwitchReduction delta when switchLoss=0.01 reduces swaps',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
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
        final key = ctrl.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '10002',
          alias: '换队验证号',
        )!.accountKey;
        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.bondFirst,
            switchLoss: 0.01,
            budgetUnits: 0,
            maxBudgetUnits: 120,
            budgetStep: 40,
            budgetUnitLabel: 'AP',
            events: const <PlanEventToggle>[
              PlanEventToggle(eventId: 'ev_sw', name: '换队测试活动', selected: true),
            ],
          ),
        );

        await tester.runAsync(() async {
          await ctrl.setPlannerProblemForAccount(
            key,
            _buildSwitchReductionProblem(),
          );
        });

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        final payload = ctrl.activeTab!.evaluation!.solverPayload!;
        expect(payload.hasPlan, isTrue);
        expect(payload.swaps, 0);
        expect(payload.switchDelta, isNotNull);
        expect(payload.switchDelta!.previousSwaps, 1);
        expect(payload.switchDelta!.reducedSwaps, 0);
        expect(find.byKey(const Key('planner_switch_delta_card')), findsOneWidget);
      },
    );

    testWidgets(
      'disables adopt & export on infeasible budget=0, shows closest gap hint & ConflictExplainer, isolates CN/JP, and fits 800x600 with zero overflow',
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
          rawGameUserId: '10003',
          alias: '国服冲突号',
        )!.accountKey;
        final jpKey = ctrl.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '10003',
          alias: '日服空白号',
        )!.accountKey;
        ctrl.selectAccount(cnKey);

        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 0,
            maxBudgetUnits: 160,
            budgetStep: 40,
            budgetUnitLabel: 'AP',
            events: const <PlanEventToggle>[
              PlanEventToggle(eventId: 'winter', name: '冬日祭', selected: true),
            ],
          ),
        );

        await tester.runAsync(() async {
          await ctrl.setPlannerProblemForAccount(cnKey, _buildWinterProblem());
        });

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        final payload = ctrl.activeTab!.evaluation!.solverPayload!;
        expect(payload.solverStatus, 'infeasible');
        expect(payload.hasPlan, isFalse);
        expect(payload.canAdopt, isFalse);
        expect(payload.conflictAnalysis, isNotNull);
        expect(payload.conflictAnalysis!.isProvenInfeasible, isTrue);
        expect(payload.conflictAnalysis!.theoreticalApDeficit, greaterThan(0));
        expect(ctrl.adoptActivePlan(), isFalse);

        final adoptBtn = tester.widget<FilledButton>(
          find.byKey(const Key('planner_adopt_button')),
        );
        expect(adoptBtn.onPressed, isNull);
        final exportBtn = tester.widget<OutlinedButton>(
          find.byKey(const Key('planner_export_button')),
        );
        expect(exportBtn.onPressed, isNull);
        expect(find.byKey(const Key('planner_conflict_panel')), findsOneWidget);
        expect(find.textContaining('最接近差距提示（不可采用）'), findsOneWidget);
        expect(find.textContaining('理论 AP 缺口'), findsAtLeastNWidgets(1));

        // Zero overflow at 800x600.
        expect(tester.takeException(), isNull);

        // Switch to JP account: strict isolation, no CN conflict or winter data leaks.
        ctrl.selectAccount(jpKey);
        ctrl.createBlankPlanDraft();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('planner_conflict_panel')), findsNothing);
        expect(find.text('等待数据'), findsAtLeastNWidgets(1));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
