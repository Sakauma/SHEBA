// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('P0.06 Responsive & DPI Overflow Matrix', () {
    final sizes = <Size>[
      const Size(1440, 900),
      const Size(1280, 720),
      const Size(1024, 768),
      const Size(800, 600),
    ];
    final themes = <ThemePreference>[
      ThemePreference.light,
      ThemePreference.dark,
    ];
    final scales = <double>[1.0, 1.25, 1.5];

    testWidgets(
      'renders active workspace with zero overflow across 4 window sizes x 2 themes x 3 text scales',
      (tester) async {
        for (final size in sizes) {
          for (final theme in themes) {
            for (final scale in scales) {
              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1.0;

              final deps = _buildSyntheticWorkspaceDeps();
              deps.workspaceController.setThemePreference(theme);
              deps.workspaceController.openOrFocusTab(
                _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-main', '合成联合草稿'),
              );

              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: ShebaApp(dependencies: deps),
                ),
              );
              await tester.pumpAndSettle();

              expect(
                tester.takeException(),
                isNull,
                reason:
                    'Overflow or build error at ${size.width.toInt()}x${size.height.toInt()}, '
                    'theme=${theme.name}, textScale=$scale',
              );

              // Unmount cleanly before disposing dependencies.
              await tester.pumpWidget(const SizedBox.shrink());
              deps.dispose();
            }
          }
        }
        tester.view.reset();
      },
    );
  });

  group('P0.06 Multi-Tab Isolation, Dedup, Undo & Save-Failure Guard', () {
    testWidgets('deduplicates open tabs by accountKey + objectType + instanceUuid', (
      tester,
    ) async {
      final deps = _buildSyntheticWorkspaceDeps();
      addTearDown(deps.dispose);

      final tabA = _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-1', '草稿甲');
      deps.workspaceController.openOrFocusTab(tabA);
      deps.workspaceController.openOrFocusTab(
        _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-2', '草稿乙'),
      );
      expect(deps.workspaceController.tabs, hasLength(2));
      expect(deps.workspaceController.activeTabIndex, equals(1));

      // Re-opening tabA activates index 0 instead of duplicating.
      deps.workspaceController.openOrFocusTab(tabA);
      expect(deps.workspaceController.tabs, hasLength(2));
      expect(deps.workspaceController.activeTabIndex, equals(0));
    });

    testWidgets(
      'copy-as-draft keeps two tabs budgets, modes, events, metrics, and scroll fully isolated',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = _buildSyntheticWorkspaceDeps();
        addTearDown(deps.dispose);

        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-1', '基准方案'),
        );
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Scroll Tab 0 slightly and record original settings.
        final tab0Key = deps.workspaceController.tabs[0].key;
        deps.workspaceController.recordTabScrollOffset(tab0Key, 120.0);

        // Click '+' to copy as independent draft (Tab 1).
        await tester.tap(find.byKey(const Key('tab_add_or_duplicate_button')));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, hasLength(2));
        expect(deps.workspaceController.activeTabIndex, equals(1));
        expect(deps.workspaceController.activeTab!.scrollOffset, equals(0));

        // Mutate Tab 1 budget, mode, metric, and event selection.
        await deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(
            budgetUnits: 80,
            mode: PlannerPreferenceMode.bondFirst,
            metric: ChartMetricKind.effectiveBond,
            events: [
              c.events[0].copyWith(selected: false),
              c.events[1],
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Verify Tab 0 remained completely untouched.
        final tab0 = deps.workspaceController.tabs[0];
        final tab1 = deps.workspaceController.tabs[1];
        expect(tab0.planDraft!.budgetUnits, equals(40));
        expect(tab0.planDraft!.mode, equals(PlannerPreferenceMode.balanced));
        expect(
          tab0.planDraft!.metric,
          equals(ChartMetricKind.materialSatisfaction),
        );
        expect(tab0.planDraft!.events[0].selected, isTrue);
        expect(tab0.scrollOffset, equals(120.0));

        expect(tab1.planDraft!.budgetUnits, equals(80));
        expect(tab1.planDraft!.mode, equals(PlannerPreferenceMode.bondFirst));
        expect(tab1.planDraft!.metric, equals(ChartMetricKind.effectiveBond));
        expect(tab1.planDraft!.events[0].selected, isFalse);

        // Switch back to Tab 0 and confirm UI reflects Tab 0 state.
        await tester.tap(find.byKey(const Key('workspace_tab_plan-1')));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTabIndex, equals(0));
        expect(deps.workspaceController.activeTab!.planDraft!.budgetUnits, equals(40));
      },
    );

    testWidgets(
      'closing unsaved tab supports undo restore and handles save failure with retry/discard',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final persistence = _ControllableDraftPersistence();
        final deps = _buildSyntheticWorkspaceDeps(draftPersistence: persistence);
        addTearDown(deps.dispose);

        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-1', '主方案'),
        );
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Make Tab 0 dirty.
        await deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(budgetUnits: 64),
        );
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab!.isDirty, isTrue);
        expect(find.byKey(const Key('tab_dirty_dot_plan-1')), findsOneWidget);

        // Fail persistence on close -> stays on tab with Retry / Discard actions.
        persistence.shouldFailSave = true;
        await tester.tap(find.byKey(const Key('tab_close_plan-1')));
        await tester.pumpAndSettle();

        expect(deps.workspaceController.tabs, hasLength(1));
        expect(find.byKey(const Key('save_error_banner')), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(find.text('放弃更改'), findsOneWidget);

        // Recover persistence and click Retry -> saves, closes, shows undo banner.
        persistence.shouldFailSave = false;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, isEmpty);
        expect(find.byKey(const Key('undo_close_banner')), findsOneWidget);

        // Click Undo -> restores tab with its exact 64 budget.
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, hasLength(1));
        expect(deps.workspaceController.activeTab!.planDraft!.budgetUnits, equals(64));

        // Fail again and choose Discard -> closes without saving, still undoable via Ctrl+Shift+T.
        await deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(budgetUnits: 92),
        );
        await tester.pumpAndSettle();
        persistence.shouldFailSave = true;
        await tester.tap(find.byKey(const Key('tab_close_plan-1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('save_error_banner')), findsOneWidget);

        await tester.tap(find.text('放弃更改'));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, isEmpty);

        // Ctrl+Shift+T restores discarded closed tab in session.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, hasLength(1));
        expect(deps.workspaceController.activeTab!.planDraft!.budgetUnits, equals(92));
      },
    );

    testWidgets(
      'isolates CN and JP same-alias accounts and discards stale async requestId results',
      (tester) async {
        final delayedEvaluator = _ControlledAsyncEvaluator();
        final deps = _buildSyntheticWorkspaceDeps(evaluator: delayedEvaluator);
        addTearDown(deps.dispose);

        final cnKey = AccountKey('acc-cn-1');
        final jpKey = AccountKey('acc-jp-1');

        // Open CN tab (triggers async eval #1).
        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(cnKey, 'cn-plan', '国服计划'),
        );
        expect(delayedEvaluator.pending, hasLength(1));
        final cnPending1 = delayedEvaluator.pending.removeAt(0);
        expect(
          deps.workspaceController.activeTab!.jobStatus,
          equals(WorkspaceJobStatus.computing),
        );

        // Trigger newer edit (#2) on CN tab before #1 resolves.
        final updateFuture = deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(budgetUnits: 88),
        );
        expect(delayedEvaluator.pending, hasLength(1));
        final cnPending2 = delayedEvaluator.pending.removeAt(0);

        // Resolve #2 first, then resolve stale #1 -> #2 MUST win!
        cnPending2.complete(
          _resultFor(cnPending2.context, budget: 88, runs: 22),
        );
        await updateFuture;
        expect(deps.workspaceController.activeTab!.evaluation!.totalRuns, equals(22));

        cnPending1.complete(
          _resultFor(cnPending1.context, budget: 40, runs: 999),
        );
        await tester.pump();
        expect(deps.workspaceController.activeTab!.evaluation!.totalRuns, equals(22));

        // Now start slow edit #3 on CN, switch to JP BEFORE #3 resolves.
        final slowCnEdit = deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(budgetUnits: 100),
        );
        final cnPending3 = delayedEvaluator.pending.removeAt(0);

        deps.workspaceController.setInspectorWidth(340);
        deps.workspaceController.selectAccount(jpKey);
        expect(deps.workspaceController.tabs, isEmpty);
        expect(deps.workspaceController.inspectorWidth, isNot(equals(340)));

        // Open JP tab and resolve JP immediately.
        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(jpKey, 'jp-plan', '日服计划'),
        );
        final jpPending = delayedEvaluator.pending.removeAt(0);
        jpPending.complete(_resultFor(jpPending.context, budget: 40, runs: 11));
        await tester.pump();

        // Late CN result #3 arrives while JP is active -> MUST be discarded!
        cnPending3.complete(
          _resultFor(cnPending3.context, budget: 100, runs: 777),
        );
        await slowCnEdit;
        await tester.pump();

        expect(deps.workspaceController.activeAccountKey, equals(jpKey));
        expect(deps.workspaceController.tabs.single.title, equals('日服计划'));
        expect(deps.workspaceController.activeTab!.evaluation!.totalRuns, equals(11));

        // Switch back to CN -> CN layout & tabs restored, late #3 did not write 777.
        deps.workspaceController.selectAccount(cnKey);
        expect(deps.workspaceController.inspectorWidth, equals(340));
        expect(deps.workspaceController.tabs.single.title, equals('国服计划'));
        expect(deps.workspaceController.activeTab!.evaluation!.totalRuns, equals(22));
      },
    );

    testWidgets(
      'supports Ctrl+K command palette with focus restore, Ctrl+Z undo, empty events, and zero anti-patterns',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = _buildSyntheticWorkspaceDeps();
        addTearDown(deps.dispose);

        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-1', '活动草案'),
        );
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Anti-pattern audit: zero disclaimers, dev jargon, or unbuilt fake nav items.
        for (final forbidden in [
          '仅供参考',
          '使用风险自行承担',
          '本工具不负责',
          '请仔细检查',
          'TODO',
          'P0.06',
          '开发中',
          '敬请期待',
          '示例账号',
        ]) {
          expect(find.textContaining(forbidden), findsNothing);
        }
        // Unimplemented modules must not appear as clickable nav buttons.
        expect(find.text('养成'), findsNothing);
        expect(find.text('召唤'), findsNothing);
        expect(find.text('战斗'), findsNothing);

        // Uncheck both events -> honest empty state, never auto-reselected.
        await tester.tap(find.byKey(const Key('rail_event_ev-a')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('rail_event_ev-b')));
        await tester.pumpAndSettle();
        expect(find.text('未选择参与活动'), findsAtLeastNWidgets(1));
        expect(find.byKey(const Key('empty_select_events_button')), findsOneWidget);

        // Ctrl+Z undoes last event uncheck cleanly when not in a TextField.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab!.planDraft!.selectedEventCount, equals(1));

        // Open Ctrl+K command palette, verify focus moves into search input, Esc restores focus.
        await tester.sendKeyEvent(LogicalKeyboardKey.f6);
        await tester.pump();
        final focusBeforePalette = FocusManager.instance.primaryFocus;
        expect(focusBeforePalette, isNotNull);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('command_palette_dialog')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('command_palette_dialog')), findsNothing);
        expect(FocusManager.instance.primaryFocus, equals(focusBeforePalette));

        // Resizable split pane drag updates and clamps width.
        final beforeWidth = deps.workspaceController.inspectorWidth;
        await tester.drag(
          find.byKey(const Key('split_pane_handle')),
          const Offset(-30, 0),
        );
        await tester.pumpAndSettle();
        expect(deps.workspaceController.inspectorWidth, greaterThan(beforeWidth));
      },
    );

    testWidgets(
      'supports Ctrl+Tab, Ctrl+S, Ctrl+W, F6/Shift+F6 distinct regions, and yields Ctrl+Z inside TextField',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = _buildSyntheticWorkspaceDeps();
        addTearDown(deps.dispose);

        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-1', '方案一'),
        );
        deps.workspaceController.openOrFocusTab(
          _syntheticPlanTab(AccountKey('acc-cn-1'), 'plan-2', '方案二'),
        );
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTabIndex, equals(1));

        // Ctrl+Tab wraps to Tab 0; Ctrl+Shift+Tab returns to Tab 1.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTabIndex, equals(0));

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTabIndex, equals(1));

        // Edit budget, then focus numeric TextField -> Ctrl+Z yields to TextField
        // instead of undoing the workspace draft edit!
        await deps.workspaceController.updateActivePlanDraft(
          (c) => c.copyWith(budgetUnits: 72),
        );
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab!.isDirty, isTrue);

        await tester.tap(find.byKey(const Key('budget_numeric_field')));
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab!.planDraft!.budgetUnits, equals(72));

        // F6 cycles across at least 3 distinct FocusNodes across regions.
        final visitedFocusNodes = <FocusNode>{};
        for (var i = 0; i < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.f6);
          await tester.pump();
          final current = FocusManager.instance.primaryFocus;
          if (current != null) {
            visitedFocusNodes.add(current);
          }
        }
        expect(visitedFocusNodes.length, greaterThanOrEqualTo(3));

        // Ctrl+S saves dirty draft and clears dirty flag.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab!.isDirty, isFalse);

        // Ctrl+W closes active tab cleanly and activates adjacent tab 0.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, hasLength(1));
        expect(deps.workspaceController.activeTabIndex, equals(0));
      },
    );

    testWidgets(
      'default EmptyWorkspaceEvaluator shows waitingData and missing labels with zero fake numbers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest(
          accountSummaries: _StaticAccountsPort([
            AccountSummary(
              accountKey: AccountKey('acc-empty-1'),
              region: Region.cn,
              alias: '空白测试号',
            ),
          ]),
        );
        addTearDown(deps.dispose);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('create_plan_draft_button')));
        await tester.pumpAndSettle();

        expect(find.text('等待数据'), findsAtLeastNWidgets(1));
        expect(find.text('待补充'), findsAtLeastNWidgets(1));
        expect(find.textContaining('凶骨'), findsNothing);
        expect(find.textContaining('龙牙'), findsNothing);
      },
    );
  });
}

AppDependencies _buildSyntheticWorkspaceDeps({
  WorkspaceEvaluatorPort? evaluator,
  WorkspaceDraftPersistencePort? draftPersistence,
}) {
  return AppDependencies.forTest(
    accountSummaries: _StaticAccountsPort([
      AccountSummary(
        accountKey: AccountKey('acc-cn-1'),
        region: Region.cn,
        alias: '同行者',
        activeSnapshotId: 'snap-cn-1',
      ),
      AccountSummary(
        accountKey: AccountKey('acc-jp-1'),
        region: Region.jp,
        alias: '同行者',
        activeSnapshotId: 'snap-jp-1',
      ),
    ]),
    evaluator: evaluator ?? const _DeterministicSyntheticEvaluator(),
    draftPersistence: draftPersistence,
  );
}

WorkspaceTab _syntheticPlanTab(
  AccountKey accountKey,
  String instanceUuid,
  String title,
) {
  return WorkspaceTab(
    key: WorkspaceTabKey(
      accountKey: accountKey,
      objectType: WorkspaceObjectType.planDraft,
      instanceUuid: instanceUuid,
      revisionOrDraftId: 'rev-1',
    ),
    title: title,
    planDraft: PlanDraftConfig(
      mode: PlannerPreferenceMode.balanced,
      metric: ChartMetricKind.materialSatisfaction,
      budgetUnits: 40,
      maxBudgetUnits: 120,
      budgetStep: 4,
      events: const [
        PlanEventToggle(eventId: 'ev-a', name: '活动甲', selected: true),
        PlanEventToggle(eventId: 'ev-b', name: '活动乙', selected: true),
      ],
      targets: const [
        PlanTargetLine(
          itemId: 'mat-1',
          name: '素材甲',
          stock: DataPresence<int>.present(0),
          requested: 30,
          projectedGain: 21.5,
          colorSlot: 0,
        ),
        PlanTargetLine(
          itemId: 'mat-2',
          name: '素材乙',
          stock: DataPresence<int>.missing(),
          requested: 20,
          projectedGain: 15.0,
          colorSlot: 1,
        ),
      ],
      baseSnapshotId: 'snap-1',
    ),
  );
}

PlanEvaluationResult _resultFor(
  RequestContext stamp, {
  required int budget,
  required int runs,
}) {
  return PlanEvaluationResult(
    stamp: stamp,
    status: WorkspaceJobStatus.provenOptimal,
    curve: [
      for (var b = 0; b <= 120; b += 20)
        PlanCurvePoint(
          budgetUnits: b,
          totalRuns: runs + (b ~/ 20),
          totalAp: (runs + (b ~/ 20)) * 40,
          materialRate: (0.3 + b / 200).clamp(0.0, 1.0),
          effectiveBond: (runs + (b ~/ 20)) * 3000,
          bondQuartz: (b ~/ 40) * 3,
        ),
    ],
    rows: [
      PlanSegmentRow(
        eventName: '活动甲',
        stageName: '90++',
        teamName: '模板一',
        runs: runs,
        apCost: runs * 40,
        effectiveBond: runs * 3000,
      ),
    ],
    naturalAp: const DataPresence<int>.present(800),
    actualSpent: DataPresence<int>.present(budget),
    remainingBudget: const DataPresence<int>.present(0),
  );
}

final class _StaticAccountsPort implements AccountSummaryPort {
  _StaticAccountsPort(this._accounts);

  final List<AccountSummary> _accounts;
  AccountKey? _active;

  @override
  List<AccountSummary> listAccounts() => _accounts;

  @override
  AccountKey? loadActiveAccountKey() => _active;

  @override
  void saveActiveAccountKey(AccountKey? accountKey) {
    _active = accountKey;
  }
}

final class _DeterministicSyntheticEvaluator implements WorkspaceEvaluatorPort {
  const _DeterministicSyntheticEvaluator();

  @override
  Future<PlanEvaluationResult> evaluate({
    required RequestContext context,
    required PlanDraftConfig draft,
  }) async {
    final enabled = draft.events.where((e) => e.selected && e.hasStats).length;
    if (enabled == 0) {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
      );
    }
    final runs = 10 + (draft.budgetUnits ~/ 4);
    return PlanEvaluationResult(
      stamp: context,
      status: WorkspaceJobStatus.currentBest,
      curve: [
        for (var b = 0; b <= draft.maxBudgetUnits; b += 20)
          PlanCurvePoint(
            budgetUnits: b,
            totalRuns: 10 + (b ~/ 4),
            totalAp: (10 + (b ~/ 4)) * 40,
            materialRate: ((b + 20) / (draft.maxBudgetUnits + 20)).clamp(0.0, 1.0),
            effectiveBond: (10 + (b ~/ 4)) * 3500,
            bondQuartz: (b ~/ 40) * 3,
          ),
      ],
      rows: [
        PlanSegmentRow(
          eventName: '活动甲',
          stageName: '90++',
          teamName: '模板一',
          runs: runs,
          apCost: runs * 40,
          effectiveBond: runs * 3500,
        ),
      ],
      targets: draft.targets,
      naturalAp: const DataPresence<int>.present(800),
      actualSpent: DataPresence<int>.present(draft.budgetUnits),
      remainingBudget: const DataPresence<int>.present(0),
    );
  }
}

final class _PendingEval {
  _PendingEval(this.context, this._completer);

  final RequestContext context;
  final Completer<PlanEvaluationResult> _completer;

  void complete(PlanEvaluationResult result) => _completer.complete(result);
}

final class _ControlledAsyncEvaluator implements WorkspaceEvaluatorPort {
  final List<_PendingEval> pending = [];

  @override
  Future<PlanEvaluationResult> evaluate({
    required RequestContext context,
    required PlanDraftConfig draft,
  }) {
    final completer = Completer<PlanEvaluationResult>();
    pending.add(_PendingEval(context, completer));
    return completer.future;
  }
}

final class _ControllableDraftPersistence
    implements WorkspaceDraftPersistencePort {
  bool shouldFailSave = false;
  final Map<AccountKey, double> _widths = {};
  final Map<String, WorkspaceTab> _saved = {};

  @override
  Future<void> saveDraft(WorkspaceTab tab) async {
    if (shouldFailSave) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '保存草稿失败',
        nextAction: '重试或放弃更改',
        causeCode: 'simulated_save_failure',
      );
    }
    _saved[tab.key.storageKey] = tab;
  }

  @override
  List<WorkspaceTab> loadDraftsForAccount(AccountKey accountKey) => const [];

  @override
  void saveInspectorWidth({
    required AccountKey accountKey,
    required double width,
  }) {
    _widths[accountKey] = width;
  }

  @override
  double? loadInspectorWidth(AccountKey accountKey) => _widths[accountKey];
}
