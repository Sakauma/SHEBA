// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/p6_lock_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.506 E2: one execution on a proven legacy B lock reduces the real solver request and blocks over-limit adoption before/after cold reopen',
    (tester) async {
      p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(
        initial,
      ).singleWhere((o) => o.questId == '920201');
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_2',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      final before = c.plannerProblemForAccount(env.key)!;
      expect(before.hardConstraintError, isNull);
      expect(before.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      expect(before.request.locks.single.choices, <String>[bOption.choiceId]);
      expect(before.request.locks.single.min, 1);
      expect(before.request.locks.single.max, 1);
      expect(c.activeTab!.evaluation!.solverPayload!.totalBond, 300);

      // Move past the opening instant; the proven unique binding survives.
      p6ProbeNow = DateTime.utc(2026, 12, 8).add(const Duration(seconds: 11));
      c.handleAppResumed();
      await tester.pump();
      await p6Settle(tester, c);
      final beforeRecord = c.activeTab!.evaluation!.solverPayload!;
      final steps = beforeRecord.stepBreakdowns;
      final bStep = steps.firstWhere((s) => s.questId == '920201');
      expect(
        p6RunsOf(steps, '920201', env.t1Name),
        1,
      );
      await p6RecordViaUi(
        tester,
        c,
        stepIndex: steps.indexOf(bStep),
        questName: bStep.questName,
        teamName: bStep.teamName,
        runs: 1,
        expectedCompleted: 1,
      );
      final planId = c.activeTab!.key.instanceUuid;
      final rows = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, bOption.choiceId);
      expect(rows.single.runsDelta, 1);

      void inspect(WorkspaceController ctrl, String stage) {
        final problem = ctrl.plannerProblemForAccount(env.key)!;
        final lock = problem.request.locks.singleWhere(
          (l) => l.id == 'legacyB',
        );
        expect(lock.choices, <String>[bOption.choiceId], reason: stage);
        expect(lock.min, 0, reason: stage);
        expect(lock.max, 0, reason: stage);
        expect(ctrl.activeCompletedRunsByLockId['legacyB'], 1, reason: stage);
        final evaluation = ctrl.activeTab!.evaluation!;
        final payload = evaluation.solverPayload;
        expect(payload?.hasPlan ?? false, isFalse, reason: stage);
        expect(payload?.canAdopt ?? false, isFalse, reason: stage);
        expect(
          payload == null
              ? 0
              : p6RunsOf(payload.stepBreakdowns, '920201', env.t1Name),
          0,
          reason: stage,
        );
        expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse, reason: stage);
        expect(ctrl.adoptActivePlan(), isFalse, reason: stage);
        expect(
          ctrl.activeTab!.planDraft!.userLocks.single.choiceIds,
          <String>[legacyChoiceId],
          reason: stage,
        );
        final persisted = ctrl == c
            ? env.deps.accountStore!.listExecutions(
                accountKey: env.key,
                planId: planId,
              )
            : null;
        if (persisted != null) {
          expect(persisted, hasLength(1), reason: stage);
        }
      }

      inspect(c, 'post-record');
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeEnv());
      final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.deps.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.ctrl;
      expect(other.activeTab!.key.instanceUuid, planId);
      inspect(other, 'cold-reopen');
      expect(
        reopened.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );

  testWidgets(
    'P4.506 E2 extension: duplicate import, one revert and duplicate revert keep net facts idempotent',
    (tester) async {
      p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(
        initial,
      ).singleWhere((o) => o.questId == '920201');
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_2',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      p6ProbeNow = DateTime.utc(2026, 12, 8).add(const Duration(seconds: 11));
      c.handleAppResumed();
      await tester.pump();
      await p6Settle(tester, c);
      final steps = c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final bStep = steps.firstWhere((s) => s.questId == '920201');
      await p6RecordViaUi(
        tester,
        c,
        stepIndex: steps.indexOf(bStep),
        questName: bStep.questName,
        teamName: bStep.teamName,
        runs: 1,
        expectedCompleted: 1,
      );
      final planId = c.activeTab!.key.instanceUuid;
      expect(c.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[
        legacyChoiceId,
      ]);
      expect(c.activeCompletedRunsByLockId['legacyB'], 1);
      final problemAfterRecord = c.plannerProblemForAccount(env.key)!;
      expect(problemAfterRecord.request.locks.single.min, 0);
      expect(problemAfterRecord.request.locks.single.max, 0);

      // Re-importing the exact same raw export must not duplicate the snapshot,
      // progress, AP or reward facts.
      final snapshotCountBefore = c.activeAccountSnapshots.length;
      await p6ImportRawViaPage(
        tester,
        env.rawPath,
        coldAccountsButton: false,
      );
      await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
      await p6Settle(tester, c);
      expect(c.activeAccountSnapshots.length, snapshotCountBefore);
      expect(c.activeCompletedRunsByLockId['legacyB'], 1);
      expect(
        env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );

      // One valid revert restores the full 1..1 requirement and the 300 plan.
      await tester.tap(find.byKey(const Key('planner_revert_progress_button')));
      await p6WaitCompleted(tester, c, 0);
      await p6Settle(tester, c);
      expect(c.activeCompletedRunsByLockId['legacyB'], 0);
      final reverted = c.plannerProblemForAccount(env.key)!;
      final revertedLock = reverted.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(revertedLock.choices, <String>[bOption.choiceId]);
      expect(revertedLock.min, 1);
      expect(revertedLock.max, 1);
      final revertedPayload = c.activeTab!.evaluation!.solverPayload!;
      expect(revertedPayload.totalBond, 300);
      expect(p6RunsOf(revertedPayload.stepBreakdowns, '920201', env.t1Name), 1);
      final rowsAfterRevert = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      final rowCountAfterRevert = rowsAfterRevert.length;
      expect(
        rowsAfterRevert.where((r) => r.runsDelta > 0),
        hasLength(1),
      );
      expect(
        rowsAfterRevert.where((r) => r.runsDelta < 0),
        hasLength(1),
      );

      // A second revert has no extra original event to compensate.
      final second = await tester.runAsync(
        () => c.revertLastActivePlanProgress(),
      );
      expect(second, isFalse);
      await p6Settle(tester, c);
      expect(c.activeCompletedRunsByLockId['legacyB'], 0);
      expect(
        env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(rowCountAfterRevert),
      );
      final afterSecond = c.plannerProblemForAccount(env.key)!;
      expect(afterSecond.request.locks.single.choices, <String>[
        bOption.choiceId,
      ]);
      expect(afterSecond.request.locks.single.min, 1);
      expect(afterSecond.request.locks.single.max, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeEnv();
    },
  );

  testWidgets(
    'P4.506 E3: renaming only the label keeps the historical legacy-window execution and its 0..0 request through cold restart',
    (tester) async {
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(
        initial,
      ).singleWhere((o) => o.questId == '920201');
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_1',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      final planId = c.activeTab!.key.instanceUuid;
      final initialProblem = c.plannerProblemForAccount(env.key)!;
      expect(initialProblem.hardConstraintError, isNull);
      expect(
        initialProblem.legacyChoiceIdAliases[legacyChoiceId],
        bOption.choiceId,
      );
      expect(
        env.deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'legacy_window_alias_exec_1',
            runsDelta: 1,
            recordedAtUtc: p6ProbeNow,
            planRevision: initialProblem.planRevision,
            actualChoiceId: legacyChoiceId,
            applicableLockIds: const <String>['legacyB'],
          ),
          requestContext: RequestContext(
            accountKey: env.key,
            requestId: 900506,
            planId: planId,
          ),
        ),
        isTrue,
      );
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeEnv());
      final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.deps.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.ctrl;
      expect(other.activeTab!.key.instanceUuid, planId);
      final restored = other.plannerProblemForAccount(env.key)!;
      expect(restored.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      final restoredLock = restored.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(restoredLock.choices, <String>[bOption.choiceId]);
      expect(restoredLock.min, 0);
      expect(restoredLock.max, 0);
      expect(
        reopened.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );

      await p6TapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyB')));
      await p6Enter(tester, 'planner_lock_label_field', '仅更名');
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, other);
      final updated = other.plannerProblemForAccount(env.key)!;
      final updatedLock = updated.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(updated.hardConstraintError, isNull);
      expect(updatedLock.choices, <String>[bOption.choiceId]);
      expect(updatedLock.min, 0);
      expect(updatedLock.max, 0);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      expect(other.activeTab!.planDraft!.userLocks.single.label, '仅更名');
      expect(other.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[
        bOption.choiceId,
      ]);
      expect(updated.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      expect(
        other.activeTab!.planDraft!.legacyChoiceIdAliases[legacyChoiceId],
        bOption.choiceId,
      );
      final rowsAfterRename = reopened.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(rowsAfterRename, hasLength(1));
      expect(rowsAfterRename.single.actualChoiceId, legacyChoiceId);
      expect(rowsAfterRename.single.runsDelta, 1);

      // Save and cold reopen again after the original legacy lock text is gone.
      expect(await tester.runAsync(() => other.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeReopened());
      final reopened2 = await p6ReopenSameDb(tester, env.dir, env.key);
      var reopened2Disposed = false;
      void disposeReopened2() {
        if (reopened2Disposed) return;
        reopened2Disposed = true;
        reopened2.deps.dispose();
      }

      addTearDown(disposeReopened2);
      final third = reopened2.ctrl;
      expect(third.activeTab!.key.instanceUuid, planId);
      final afterReopen = third.plannerProblemForAccount(env.key)!;
      final afterLock = afterReopen.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(afterLock.choices, <String>[bOption.choiceId]);
      expect(afterLock.min, 0);
      expect(afterLock.max, 0);
      expect(afterReopen.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      expect(third.activeCompletedRunsByLockId['legacyB'], 1);
      expect(third.activeTab!.planDraft!.userLocks.single.label, '仅更名');
      expect(
        reopened2.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened2();
    },
  );

  testWidgets(
    'P4.506 E3 extension: bounds edit retains facts, overlap counts once per lock, real rebind never transfers, other draft is isolated',
    (tester) async {
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(
        initial,
      ).singleWhere((o) => o.questId == '920201');
      final t2Options = plannerLegalChoiceOptions(initial)
          .where(
            (o) =>
                o.questId == '910101' &&
                initial.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .toList();
      final lateOption = t2Options.singleWhere(
        (o) => o.groupLabel.contains(p6LateRangeLabel),
      );
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_1',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      final planId = c.activeTab!.key.instanceUuid;
      final problem0 = c.plannerProblemForAccount(env.key)!;
      expect(
        env.deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'legacy_window_alias_ext_1',
            runsDelta: 1,
            recordedAtUtc: p6ProbeNow,
            planRevision: problem0.planRevision,
            actualChoiceId: legacyChoiceId,
            applicableLockIds: const <String>['legacyB'],
          ),
          requestContext: RequestContext(
            accountKey: env.key,
            requestId: 900507,
            planId: planId,
          ),
        ),
        isTrue,
      );
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeEnv());
      final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.deps.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.ctrl;
      expect(other.activeTab!.key.instanceUuid, planId);
      // Rename only -> stable lock text with persisted alias evidence.
      await p6TapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyB')));
      await p6Enter(tester, 'planner_lock_label_field', '仅更名');
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, other);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      expect(
        other.plannerProblemForAccount(env.key)!.request.locks
            .singleWhere((l) => l.id == 'legacyB')
            .max,
        0,
      );

      // Same-name different draft (same account) has its own ledger scope.
      final originalIndex = other.tabs.indexWhere(
        (t) => t.key.instanceUuid == planId,
      );
      expect(originalIndex, greaterThanOrEqualTo(0));
      final copy = other.duplicateActiveTab();
      expect(copy, isNotNull);
      expect(copy!.key.instanceUuid, isNot(planId));
      await p6Settle(tester, other);
      expect(other.activeCompletedRunsByLockId['legacyB'] ?? 0, 0);
      final copyLock = other
          .plannerProblemForAccount(env.key)!
          .request
          .locks
          .singleWhere((l) => l.id == 'legacyB');
      expect(copyLock.choices, <String>[bOption.choiceId]);
      expect(copyLock.min, 1);
      expect(copyLock.max, 1);
      other.activateTab(originalIndex);
      await p6Settle(tester, other);
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      expect(
        other.plannerProblemForAccount(env.key)!.request.locks
            .singleWhere((l) => l.id == 'legacyB')
            .max,
        0,
      );

      // Bounds edit: upper 1 -> 2 keeps the one completed run.
      await p6TapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyB')));
      await p6Enter(tester, 'planner_lock_max_field', '2');
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, other);
      final boundsEdited = other.plannerProblemForAccount(env.key)!;
      final boundsLock = boundsEdited.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(boundsLock.choices, <String>[bOption.choiceId]);
      expect(boundsLock.min, 0);
      expect(boundsLock.max, 1);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      expect(
        reopened.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );

      // Overlapping lock counts the same execution once, never twice.
      expect(
        await tester.runAsync(
          () => other.saveActiveRunLock(
            lockId: 'overlapB',
            choiceIds: <String>[bOption.choiceId],
            minTotalRuns: 1,
            maxTotalRuns: 3,
            label: '重叠B锁',
          ),
        ),
        isTrue,
      );
      await p6Settle(tester, other);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      expect(other.activeCompletedRunsByLockId['overlapB'], 1);
      final overlapProblem = other.plannerProblemForAccount(env.key)!;
      final overlapLock = overlapProblem.request.locks.singleWhere(
        (l) => l.id == 'overlapB',
      );
      expect(overlapLock.choices, <String>[bOption.choiceId]);
      expect(overlapLock.min, 0);
      expect(overlapLock.max, 2);

      // Rebind legacyB to A x T2 early window: the B execution must not transfer.
      await p6TapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyB')));
      final editor = find.byKey(const Key('planner_run_lock_editor'));
      final remove = find.descendant(
        of: editor,
        matching: find.widgetWithText(TextButton, '移除'),
      );
      expect(remove, findsOneWidget);
      await p6TapVisible(tester, remove);
      await p6SelectLockChoiceByVisibleGroup(
        tester,
        (text) =>
            text.contains('A关卡') &&
            text.contains(env.t2Name) &&
            text.contains(p6LateRangeLabel),
      );
      await p6Enter(tester, 'planner_lock_min_field', '1');
      await p6Enter(tester, 'planner_lock_max_field', '1');
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, other);
      final rebound = other.plannerProblemForAccount(env.key)!;
      expect(rebound.hardConstraintError, isNull);
      final reboundLock = rebound.request.locks.singleWhere(
        (l) => l.id == 'legacyB',
      );
      expect(reboundLock.choices, <String>[lateOption.choiceId]);
      expect(reboundLock.min, 1);
      expect(reboundLock.max, 1);
      expect(other.activeCompletedRunsByLockId['legacyB'], 0);
      expect(other.activeCompletedRunsByLockId['overlapB'], 1);
      expect(rebound.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      final reboundPayload = other.activeTab!.evaluation!.solverPayload!;
      expect(reboundPayload.hasPlan, isTrue);
      expect(reboundPayload.canAdopt, isTrue);
      expect(other.isTabAdopted(other.activeTab!.key), isFalse);
      expect(other.adoptActivePlan(), isTrue);
      expect(other.isTabAdopted(other.activeTab!.key), isTrue);
      expect(
        reopened.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );
}
