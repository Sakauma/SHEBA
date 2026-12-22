// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

PlannerProblemContext _problem({
  int planRevision = 3,
  bool includeCA = true,
}) {
  final request = SolverRequest(
    selectedEvents: const <String>['ev'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'bone', need: 20, priority: 1, hard: true),
    ],
    people: const <SolverPerson>[],
    apples: <SolverApple>[
      SolverApple(id: 'gold', ap: 40, stock: 5, reserve: 0),
    ],
    windows: <SolverWindow>[
      SolverWindow(id: 'W', ap: 40, maxRuns: 10),
    ],
    choices: <SolverChoice>[
      if (includeCA)
        SolverChoice(
          id: 'cA',
          event: 'ev',
          window: 'W',
          quest: 'Q',
          team: 'T1',
          setup: 'S1',
          approved: true,
          ap: 40,
          source: 'chaldea',
          samples: 100,
          items: const <String, int>{'bone': 10},
        ),
      SolverChoice(
        id: 'cB',
        event: 'ev',
        window: 'W',
        quest: 'Q',
        team: 'T2',
        setup: 'S2',
        approved: true,
        ap: 40,
        source: 'chaldea',
        samples: 100,
        items: const <String, int>{'bone': 10},
      ),
      SolverChoice(
        id: 'cC',
        event: 'ev',
        window: 'W',
        quest: 'Q2',
        team: 'T3',
        setup: 'S3',
        approved: true,
        ap: 40,
        source: 'chaldea',
        samples: 100,
        items: const <String, int>{'bone': 5},
      ),
    ],
  );
  return PlannerProblemContext(
    request: request,
    planRevision: planRevision,
    appleUnitAp: 1,
    itemNames: const <String, String>{'bone': '合成素材'},
    eventNames: const <String, String>{'ev': '合成活动'},
    questNames: const <String, String>{'Q': '同关', 'Q2': '异关'},
    teamNames: const <String, String>{'T1': '甲队', 'T2': '乙队', 'T3': '丙队'},
    userLocks: <RunLockSpec>[
      RunLockSpec(
        lockId: 'lockA',
        choiceIds: const <String>['cA'],
        minTotalRuns: 0,
        maxTotalRuns: 4,
      ),
    ],
  );
}

Future<void> _waitPlan(WorkspaceController ctrl) async {
  for (var i = 0; i < 200; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.planDraft != null &&
        tab.evaluation != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature()) {
      return;
    }
  }
  fail('P4.402 planner evaluation did not settle');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.402 empty/conflict/computing/stale/forged/cross-scope submissions never write progress',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('sheba_p4402_invalid_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final deps = AppDependencies.createPortable(
        databasePath: '${dir.path}/userdata/sheba.db',
      );
      addTearDown(deps.dispose);
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '44021',
        alias: 'P4.402 非法提交',
      )!;
      final key = account.accountKey;
      final planId = '';
      await tester.runAsync(() async {
        ctrl.selectAccount(key);
        ctrl.createBlankPlanDraft(title: '非法提交测试');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 0,
            maxBudgetUnits: 5,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
        await ctrl.setPlannerProblemForAccount(key, _problem(planRevision: 3));
        await _waitPlan(ctrl);
      });
      final activePlanId = ctrl.activeTab!.key.instanceUuid;
      expect(activePlanId, isNot(planId));
      expect(ctrl.activeTab!.evaluation!.status, WorkspaceJobStatus.conflict);
      expect(ctrl.activeTab!.evaluation!.solverPayload?.hasPlan ?? false, isFalse);
      expect(ctrl.activeTab!.evaluation!.solverPayload?.stepBreakdowns ?? const [], isEmpty);
      var rows = deps.accountStore!.listExecutions(
        accountKey: key,
        planId: activePlanId,
      );
      expect(rows, isEmpty);
      final conflictRejected = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: 'conflict-step-999',
          stepId: 'step_999',
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: 3,
        ),
      );
      expect(conflictRejected, isFalse);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: activePlanId),
        isEmpty,
      );
      expect(ctrl.activePlanCompletedRuns, 0);
      expect(ctrl.plannerProblemForAccount(key)!.planRevision, 3);
      expect(deps.accountStore!.listSnapshots(key), isEmpty);

      // Make the exact same manual problem feasible with one apple.
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 1));
        await _waitPlan(ctrl);
      });
      expect(ctrl.activeTab!.evaluation!.solverPayload?.hasPlan, isTrue);
      final steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(steps, isNotEmpty);
      final step = steps.first;
      final stepId = 'step_${step.stepIndex}';
      final inputHash = ctrl.activeTab!.planDraft!.effectiveInputHash!;
      final problem = ctrl.plannerProblemForAccount(key)!;
      expect(problem.planRevision, 3);

      Future<bool> rejected(String op, {
        String? stepIdOverride,
        String? choiceOverride = 'cA',
        int? revisionOverride = 3,
        Iterable<String>? locks,
        String? expectedAccountKey,
        String? expectedPlanId,
        String? expectedInputHash,
        String? actualChoiceId,
        bool omitChoice = false,
      }) async {
        final result = await tester.runAsync(
          () => ctrl.recordActivePlanProgress(
            operationId: op,
            stepId: stepIdOverride ?? stepId,
            actualChoiceId: omitChoice ? null : (actualChoiceId ?? choiceOverride),
            runsDelta: 1,
            planRevision: revisionOverride,
            applicableLockIds: locks,
            expectedAccountKey: expectedAccountKey,
            expectedPlanId: expectedPlanId,
            expectedInputHash: expectedInputHash,
          ),
        );
        return result ?? false;
      }

      expect(await rejected('bad-step-999', stepIdOverride: 'step_999'), isFalse);
      expect(await rejected('bad-step-quest', stepIdOverride: 'Q'), isFalse);
      expect(await rejected('bad-step-zero-pad', stepIdOverride: 'step_01'), isFalse);
      expect(await rejected('missing-choice', omitChoice: true), isFalse);
      expect(
        await rejected('different-quest-choice', actualChoiceId: 'cC'),
        isFalse,
      );
      expect(
        await rejected('forged-lock', locks: const <String>['lockFake']),
        isFalse,
      );
      expect(await rejected('stale-revision', revisionOverride: 2), isFalse);
      expect(await rejected('future-revision', revisionOverride: 4), isFalse);
      expect(
        await rejected('wrong-input-hash', expectedInputHash: 'stale-input'),
        isFalse,
      );
      expect(
        await rejected('wrong-plan', expectedPlanId: 'other-plan-id'),
        isFalse,
      );
      expect(
        await rejected('wrong-account', expectedAccountKey: 'other-account-key'),
        isFalse,
      );

      // While a new evaluation is computing, even a well-formed submission is rejected.
      await tester.runAsync(() async {
        final pending = ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 0));
        expect(ctrl.activeTab!.jobStatus, WorkspaceJobStatus.computing);
        final computingRejected = await ctrl.recordActivePlanProgress(
          operationId: 'during-compute',
          stepId: stepId,
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: 3,
        );
        expect(computingRejected, isFalse);
        await pending;
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 1));
        await _waitPlan(ctrl);
      });

      rows = deps.accountStore!.listExecutions(
        accountKey: key,
        planId: activePlanId,
      );
      expect(rows, isEmpty);
      expect(ctrl.activePlanCompletedRuns, 0);
      expect(ctrl.activeCompletedRunsByLockId['lockA'] ?? 0, 0);
      expect(ctrl.plannerProblemForAccount(key)!.planRevision, 3);
      expect(deps.accountStore!.listSnapshots(key), isEmpty);
      expect(inputHash, isNotEmpty);

      // Cross-draft: switch away to a fresh draft, then try the old step.
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: '另一草稿');
        await _waitPlan(ctrl);
        final crossDraft = await ctrl.recordActivePlanProgress(
          operationId: 'cross-draft',
          stepId: stepId,
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: 3,
          expectedPlanId: activePlanId,
          expectedInputHash: inputHash,
        );
        expect(crossDraft, isFalse);
        final oldIdx = ctrl.tabs.indexWhere(
          (t) => t.key.instanceUuid == activePlanId,
        );
        ctrl.activateTab(oldIdx);
        await _waitPlan(ctrl);
      });
      // Cross-account: a same-alias account on another server is isolated.
      final jpAccount = ctrl.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '44021',
        alias: 'P4.402 非法提交',
      )!;
      await tester.runAsync(() async {
        ctrl.selectAccount(jpAccount.accountKey);
        ctrl.createBlankPlanDraft(title: '日服草稿');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 1,
            maxBudgetUnits: 5,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
        await ctrl.setPlannerProblemForAccount(
          jpAccount.accountKey,
          _problem(planRevision: 3),
        );
        await _waitPlan(ctrl);
        final crossAccount = await ctrl.recordActivePlanProgress(
          operationId: 'cross-account',
          stepId: stepId,
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: 3,
          expectedAccountKey: key.value,
          expectedPlanId: activePlanId,
        );
        expect(crossAccount, isFalse);
        ctrl.selectAccount(key);
        await _waitPlan(ctrl);
      });
      // Permission changed: remove cA from the current legal request.
      await tester.runAsync(() async {
        await ctrl.setPlannerProblemForAccount(
          key,
          _problem(planRevision: 3, includeCA: false),
        );
        await _waitPlan(ctrl);
        final removedChoice = await ctrl.recordActivePlanProgress(
          operationId: 'choice-permission-removed',
          stepId: stepId,
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: 3,
        );
        expect(removedChoice, isFalse);
      });
      rows = deps.accountStore!.listExecutions(
        accountKey: key,
        planId: activePlanId,
      );
      expect(rows, isEmpty);
      expect(
        deps.accountStore!.listExecutions(
          accountKey: jpAccount.accountKey,
          planId: ctrl.tabs.first.key.instanceUuid,
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.402 legal same-quest alternative, dedupe/same-id-different-payload, independent operations, restart and undo stay consistent',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('sheba_p4402_valid_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final deps = AppDependencies.createPortable(
        databasePath: '${dir.path}/userdata/sheba.db',
      );
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '44022',
        alias: 'P4.402 合法提交',
      )!;
      final key = account.accountKey;
      await tester.runAsync(() async {
        ctrl.selectAccount(key);
        ctrl.createBlankPlanDraft(title: '合法提交测试');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 1,
            maxBudgetUnits: 5,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
        await ctrl.setPlannerProblemForAccount(key, _problem(planRevision: 3));
        await _waitPlan(ctrl);
      });
      final planId = ctrl.activeTab!.key.instanceUuid;
      expect(ctrl.activeTab!.evaluation!.status, WorkspaceJobStatus.provenOptimal);
      final steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final step = steps.first;
      final stepId = 'step_${step.stepIndex}';
      final alternate = step.choiceId == 'cA' ? 'cB' : 'cA';
      expect(step.questId, 'Q');
      expect(alternate, isNot(step.choiceId));

      // Legal same-quest team alternative is accepted, not just exact step choice.
      final op1 = ctrl.allocateExecutionOperationId();
      final accepted = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: op1,
          stepId: stepId,
          actualChoiceId: alternate,
          runsDelta: 1,
          planRevision: 3,
          expectedAccountKey: key.value,
          expectedPlanId: planId,
          expectedInputHash: ctrl.activeTab!.planDraft!.effectiveInputHash,
        ),
      );
      expect(accepted, isTrue);
      var rows = deps.accountStore!.listExecutions(accountKey: key, planId: planId);
      expect(rows, hasLength(1));
      expect(rows.single.eventId, op1);
      expect(rows.single.stepId, stepId);
      expect(rows.single.actualChoiceId, alternate);
      expect(rows.single.planRevision, 3);
      expect(ctrl.activePlanCompletedRuns, 1);
      final revAfterFirst = ctrl.plannerProblemForAccount(key)!.planRevision;
      expect(revAfterFirst, 4);

      // Same operation + same payload: idempotent false, still one row.
      final retry = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: op1,
          stepId: stepId,
          actualChoiceId: alternate,
          runsDelta: 1,
          planRevision: 3,
        ),
      );
      expect(retry, isFalse);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );
      // Same operation id with a different payload is rejected, no new row.
      final conflictingRetry = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: op1,
          stepId: stepId,
          actualChoiceId: 'cA',
          runsDelta: 2,
          planRevision: 4,
        ),
      );
      expect(conflictingRetry, isFalse);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );

      // New independent operation after replan: exact step, actual choice cA.
      final current = ctrl.plannerProblemForAccount(key)!;
      final currentSteps =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final currentStep = currentSteps.firstWhere((s) => s.questId == 'Q');
      final op2 = ctrl.allocateExecutionOperationId();
      final accepted2 = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: op2,
          stepId: 'step_${currentStep.stepIndex}',
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: current.planRevision,
          applicableLockIds: const <String>['lockA'],
        ),
      );
      expect(accepted2, isTrue);
      rows = deps.accountStore!.listExecutions(accountKey: key, planId: planId);
      expect(rows, hasLength(2));
      expect(rows.map((e) => e.eventId).toSet(), <String>{op1, op2});
      expect(rows.last.actualChoiceId, 'cA');
      expect(rows.last.applicableLockIds, <String>['lockA']);
      expect(ctrl.activePlanCompletedRuns, 2);
      final revAfterSecond = ctrl.plannerProblemForAccount(key)!.planRevision;
      expect(revAfterSecond, 5);

      // Save, destroy dependencies and reopen the same portable SQLite root.
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${dir.path}/userdata/sheba.db',
      );
      addTearDown(reopened.dispose);
      final other = reopened.workspaceController;
      await tester.runAsync(() async {
        other.refreshAccounts();
        if (other.tabs.isEmpty) other.selectAccount(key);
        await other.setPlannerProblemForAccount(
          key,
          _problem(planRevision: revAfterSecond),
        );
        await _waitPlan(other);
      });
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activePlanCompletedRuns, 2);
      final persisted = reopened.accountStore!.listExecutions(
        accountKey: key,
        planId: planId,
      );
      expect(persisted, hasLength(2));
      expect(persisted.map((e) => e.eventId).toSet(), <String>{op1, op2});

      // Second independent operation after restart accumulates to 3.
      final reopenedSteps =
          other.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final reopenedStep = reopenedSteps.firstWhere((s) => s.questId == 'Q');
      final op3 = other.allocateExecutionOperationId();
      final accepted3 = await tester.runAsync(
        () => other.recordActivePlanProgress(
          operationId: op3,
          stepId: 'step_${reopenedStep.stepIndex}',
          actualChoiceId: 'cA',
          runsDelta: 1,
          planRevision: revAfterSecond,
        ),
      );
      expect(accepted3, isTrue);
      expect(other.activePlanCompletedRuns, 3);
      expect(
        reopened.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(3),
      );

      // Revert last operation: net completed returns to 2, rejected ops never
      // appear as positive executions, and no snapshot was mutated.
      expect(await tester.runAsync(() => other.revertLastActivePlanProgress()), isTrue);
      expect(other.activePlanCompletedRuns, 2);
      expect(
        other.activeCompletedRunsByLockId['lockA'],
        alternate == 'cA' ? 2 : 1,
      );
      expect(
        reopened.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(4), // 3 positive + 1 compensating revert row
      );
      expect(reopened.accountStore!.listSnapshots(key), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
