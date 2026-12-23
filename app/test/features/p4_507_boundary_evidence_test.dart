// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/p6_lock_test_support.dart';

void _expectAdoptRefused(WorkspaceController ctrl, String reason) {
  expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse, reason: reason);
  expect(ctrl.adoptActivePlan(), isFalse, reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.507 E1: closing a sibling quest preserves B late-window identity, request, bond and adoption at the boundary, +7s and cold restart',
    (tester) async {
      p6ClosingQuest = true;
      addTearDown(() => p6ClosingQuest = false);
      final edge = DateTime.utc(2026, 12, 10);
      p6ProbeNow = edge.subtract(const Duration(seconds: 20));
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      var c = env.ctrl;
      const lateRange = '2026-12-10 08:00–2026-12-15 08:00';
      final initial = c.plannerProblemForAccount(env.key)!;
      final beforeB = plannerLegalChoiceOptions(initial)
          .where((o) => o.questId == '920201')
          .toList();
      expect(beforeB, hasLength(2));
      expect(
        beforeB.where((o) => o.groupLabel.contains(lateRange)),
        hasLength(1),
      );
      final late = beforeB.singleWhere(
        (o) => o.groupLabel.contains(lateRange),
      );
      await p6CreateLockThroughVisibleGroup(
        tester,
        c,
        lockId: 'lateB',
        minRuns: '1',
        maxRuns: '1',
        label: 'B后半段',
        matchesGroup: (text) =>
            text.contains('B关卡') && text.contains(lateRange),
      );
      final ready = c.plannerProblemForAccount(env.key)!;
      expect(ready.hardConstraintError, isNull);
      expect(ready.request.locks.single.choices, <String>[late.choiceId]);
      expect(c.activeTab!.evaluation!.status, WorkspaceJobStatus.provenOptimal);
      expect(c.activeTab!.evaluation!.solverPayload!.totalBond, 300);
      final planId = c.activeTab!.key.instanceUuid;
      final snapshotCount = c.activeAccountSnapshots.length;

      void verify(String stage) {
        final problem = c.plannerProblemForAccount(env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(problem.request.locks, hasLength(1), reason: stage);
        final lock = problem.request.locks.single;
        expect(lock.id, 'lateB', reason: stage);
        expect(lock.choices, <String>[late.choiceId], reason: stage);
        expect(lock.min, 1, reason: stage);
        expect(lock.max, 1, reason: stage);
        final options = plannerLegalChoiceOptions(problem);
        final bOptions = options
            .where((o) => o.questId == '920201')
            .toList();
        expect(bOptions, hasLength(1), reason: stage);
        final currentLate = bOptions.singleWhere(
          (o) => o.windowId == late.windowId,
        );
        expect(currentLate.choiceId, late.choiceId, reason: stage);
        expect(currentLate.groupLabel, contains(lateRange), reason: stage);
        expect(
          options.where((o) => o.questId == '910102'),
          isEmpty,
          reason: '$stage: the closed C quest must not become farmable again',
        );
        final evaluation = c.activeTab!.evaluation!;
        expect(evaluation.status, WorkspaceJobStatus.provenOptimal, reason: stage);
        final payload = evaluation.solverPayload!;
        expect(payload.hasPlan, isTrue, reason: stage);
        expect(payload.canAdopt, isTrue, reason: stage);
        expect(payload.totalBond, 300, reason: stage);
        expect(payload.grossAppleAp, 80, reason: stage);
        expect(payload.returnedAppleAp, 0, reason: stage);
        expect(payload.netAppleAp, 80, reason: stage);
        expect(
          p6RunsOf(payload.stepBreakdowns, '920201', env.t1Name),
          1,
          reason: stage,
        );
        expect(
          p6RunsOf(payload.stepBreakdowns, '910101', env.t2Name),
          2,
          reason: stage,
        );
        expect(
          payload.stepBreakdowns.any((s) => s.questId == '910102'),
          isFalse,
          reason: stage,
        );
        expect(
          problem.request.windows.fold<int>(
            0,
            (sum, window) => sum + window.ap,
          ),
          40,
          reason: '$stage: natural AP must be booked once',
        );
        expect(
          problem.request.windows.firstWhere(
            (window) => window.id == late.windowId,
          ).ap,
          40,
          reason: stage,
        );
        expect(
          problem.request.apples.fold<int>(
            0,
            (sum, apple) => sum + apple.stock,
          ),
          2,
          reason: '$stage: apple inventory must not be duplicated',
        );
        expect(c.activeAccountSnapshots.length, snapshotCount, reason: stage);
        expect(c.adoptActivePlan(), isTrue, reason: stage);
        expect(c.isTabAdopted(c.activeTab!.key), isTrue, reason: stage);
      }

      // Exact closing instant of the sibling C quest.
      p6ProbeNow = edge;
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      await p6Settle(tester, c);
      verify('close-instant');

      // +7 seconds through lifecycle resume, no draft edit or manual refresh.
      p6ProbeNow = edge.add(const Duration(seconds: 7));
      c.handleAppResumed();
      await tester.pump();
      await tester.pumpAndSettle();
      await p6Settle(tester, c);
      verify('close+7s');

      // Cold reopen the same portable database at +7s.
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
      expect(reopened.ctrl.activeTab!.key.instanceUuid, planId);
      c = reopened.ctrl;
      verify('cold-reopen');

      // Tick another 7s with the timer after cold reopen: still the same fact.
      p6ProbeNow = edge.add(const Duration(seconds: 14));
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      await p6Settle(tester, c);
      verify('cold-reopen+7s');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );

  testWidgets(
    'P4.507 E4: deselecting B merges A but keeps the ambiguous legacy lock blocked across drafts, save, cold restart until explicit visible-time reselection',
    (tester) async {
      p6BothDrops = true;
      addTearDown(() => p6BothDrops = false);
      p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      var c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final t2Options = plannerLegalChoiceOptions(initial)
          .where(
            (o) =>
                o.questId == '910101' &&
                initial.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .toList();
      final early = t2Options.singleWhere(
        (o) => o.groupLabel.contains(p6EarlyRangeLabel),
      );
      final late = t2Options.singleWhere(
        (o) => o.groupLabel.contains(p6LateRangeLabel),
      );
      expect(t2Options, hasLength(2));
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        late.choiceId,
        'w_cn_1',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyLock',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 0,
                maxTotalRuns: 0,
                label: '旧版时段锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      final planId = c.activeTab!.key.instanceUuid;

      void expectBlocked(WorkspaceController ctrl, String stage) {
        final problem = ctrl.plannerProblemForAccount(env.key)!;
        expect(
          problem.hardConstraintError?.causeCode,
          'optimizer.lock_legacy_window_reselect_required',
          reason: stage,
        );
        expect(problem.request.locks, isEmpty, reason: stage);
        expect(
          problem.pendingLegacyChoiceIds,
          contains(legacyChoiceId),
          reason: stage,
        );
        expect(
          ctrl.activeTab!.planDraft!.userLocks.single.choiceIds,
          <String>[legacyChoiceId],
          reason: stage,
        );
        expect(
          ctrl.activeTab!.planDraft!.pendingLegacyChoiceIds,
          contains(legacyChoiceId),
          reason: stage,
        );
        expect(
          ctrl.activeTab!.evaluation!.status,
          WorkspaceJobStatus.conflict,
          reason: stage,
        );
        expect(
          ctrl.activeTab!.evaluation!.solverPayload?.canAdopt ?? false,
          isFalse,
          reason: stage,
        );
        _expectAdoptRefused(ctrl, stage);
        expect(ctrl.activeCompletedRunsByLockId['legacyLock'] ?? 0, 0);
      }

      final blockedBefore = c.plannerProblemForAccount(env.key)!;
      expect(
        blockedBefore.hardConstraintError?.causeCode,
        'optimizer.lock_legacy_window_reselect_required',
      );
      expect(
        plannerLegalChoiceOptions(blockedBefore)
            .where((o) => o.questId == '910101' && o.choiceId == early.choiceId),
        hasLength(1),
      );
      expectBlocked(c, 'initial-ambiguous');

      // Deselect B on the real events page. A's two windows merge into one.
      await p6TapVisible(tester, find.byKey(const Key('nav_events')));
      final box = find.byKey(const Key('event_checkbox_8002'));
      expect(tester.widget<Checkbox>(box).value, isTrue);
      await p6TapVisible(tester, box);
      expect(tester.widget<Checkbox>(box).value, isFalse);
      await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
      await p6Settle(tester, c);
      final merged = c.plannerProblemForAccount(env.key)!;
      final mergedOptions = plannerLegalChoiceOptions(merged)
          .where(
            (o) =>
                o.questId == '910101' &&
                merged.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .toList();
      expect(mergedOptions, hasLength(1));
      final mergedChoice = mergedOptions.single;
      expect(
        mergedChoice.groupLabel,
        contains('2026-12-01 08:00–2026-12-15 08:00'),
      );
      expect(
        merged.legacyChoiceIdAliases[legacyChoiceId] ?? '',
        isNot(contains('_1796083200000_1797292800000')),
      );
      expectBlocked(c, 'after-deselect-B-merge');

      // Save and cold reopen the same portable DB while still blocked.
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
      expect(reopened.ctrl.activeTab!.key.instanceUuid, planId);
      c = reopened.ctrl;
      expect(
        c.activeTab!.planDraft!.events
            .singleWhere((e) => e.eventId == '8002')
            .selected,
        isFalse,
      );
      expectBlocked(c, 'cold-reopen-while-blocked');

      // Switch to a separate draft and back without touching the lock.
      final originalIndex = c.tabs.indexWhere(
        (t) => t.key.instanceUuid == planId,
      );
      final otherDraft = c.createBlankPlanDraft(title: '另一份草稿');
      expect(otherDraft, isNotNull);
      await p6Settle(tester, c);
      expect(c.activeTab!.key.instanceUuid, isNot(planId));
      c.activateTab(originalIndex);
      await p6Settle(tester, c);
      expect(c.activeTab!.key.instanceUuid, planId);
      expectBlocked(c, 'after-draft-switch');

      // Explicit reselection through the real lock editor using visible text.
      await p6TapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyLock')));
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
            text.contains('2026-12-01 08:00–2026-12-15 08:00'),
      );
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, c);
      final confirmed = c.plannerProblemForAccount(env.key)!;
      expect(confirmed.hardConstraintError, isNull);
      expect(confirmed.pendingLegacyChoiceIds, isEmpty);
      expect(c.activeTab!.planDraft!.pendingLegacyChoiceIds, isEmpty);
      expect(
        c.activeTab!.planDraft!.userLocks.single.choiceIds,
        <String>[mergedChoice.choiceId],
      );
      final confirmedLock = confirmed.request.locks.single;
      expect(confirmedLock.id, 'legacyLock');
      expect(confirmedLock.choices, <String>[mergedChoice.choiceId]);
      expect(confirmedLock.min, 0);
      expect(confirmedLock.max, 0);
      expect(confirmed.pendingLegacyChoiceIds, isEmpty);
      final confirmedEval = c.activeTab!.evaluation!;
      expect(
        confirmedEval.status,
        anyOf(
          WorkspaceJobStatus.provenOptimal,
          WorkspaceJobStatus.currentBest,
        ),
      );
      final confirmedPayload = confirmedEval.solverPayload!;
      expect(confirmedPayload.hasPlan, isTrue);
      expect(confirmedPayload.canAdopt, isTrue);
      expect(
        p6RunsOf(confirmedPayload.stepBreakdowns, '910101', env.t2Name),
        0,
        reason: 'the explicitly confirmed exclusion must remain effective',
      );
      expect(c.adoptActivePlan(), isTrue);
      expect(c.isTabAdopted(c.activeTab!.key), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );

  testWidgets(
    'P4.507 E4 reverse: a genuinely unique legacy lock auto-binds while only A is selected, then a later split by selecting B requires explicit reselection',
    (tester) async {
      p6BothDrops = true;
      addTearDown(() => p6BothDrops = false);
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
      // Only A selected: the original business range is a single A window.
      await p6TapVisible(tester, find.byKey(const Key('nav_events')));
      final box = find.byKey(const Key('event_checkbox_8002'));
      expect(tester.widget<Checkbox>(box).value, isTrue);
      await p6TapVisible(tester, box);
      expect(tester.widget<Checkbox>(box).value, isFalse);
      await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
      await p6Settle(tester, c);
      final onlyA = c.plannerProblemForAccount(env.key)!;
      final wholeWindow = plannerLegalChoiceOptions(onlyA)
          .where(
            (o) =>
                o.questId == '910101' &&
                onlyA.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .single;
      expect(onlyA.request.windows, hasLength(1));
      expect(
        wholeWindow.groupLabel,
        contains('2026-12-01 08:00–2026-12-15 08:00'),
      );
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        wholeWindow.choiceId,
        'w_cn_1',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'uniqueLegacy',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版唯一锁',
              ),
            ],
          ),
        );
      });
      await p6Settle(tester, c);
      final bound = c.plannerProblemForAccount(env.key)!;
      expect(bound.hardConstraintError, isNull);
      expect(
        bound.legacyChoiceIdAliases[legacyChoiceId],
        wholeWindow.choiceId,
      );
      expect(
        bound.request.locks.single.choices,
        <String>[wholeWindow.choiceId],
      );
      expect(bound.request.locks.single.min, 1);
      expect(bound.request.locks.single.max, 1);
      expect(bound.pendingLegacyChoiceIds, isEmpty);
      expect(
        c.activeTab!.planDraft!.pendingLegacyChoiceIds,
        isEmpty,
      );
      final payload = c.activeTab!.evaluation!.solverPayload!;
      expect(payload.hasPlan, isTrue);
      expect(payload.canAdopt, isTrue);
      expect(c.adoptActivePlan(), isTrue);

      // Selecting B splits A into two business ranges again. The old proof was
      // for the whole range and may not be silently transferred to either half.
      await p6TapVisible(tester, find.byKey(const Key('nav_events')));
      await p6TapVisible(tester, box);
      expect(tester.widget<Checkbox>(box).value, isTrue);
      await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
      await p6Settle(tester, c);
      final split = c.plannerProblemForAccount(env.key)!;
      expect(
        split.hardConstraintError?.causeCode,
        'optimizer.lock_legacy_window_reselect_required',
      );
      expect(split.request.locks, isEmpty);
      expect(split.pendingLegacyChoiceIds, contains(legacyChoiceId));
      expect(
        c.activeTab!.planDraft!.pendingLegacyChoiceIds,
        contains(legacyChoiceId),
      );
      expect(
        c.activeTab!.planDraft!.userLocks.single.choiceIds,
        <String>[legacyChoiceId],
      );
      expect(
        plannerLegalChoiceOptions(split)
            .where(
              (o) =>
                  o.questId == '910101' &&
                  o.groupLabel.contains(p6EarlyRangeLabel),
            )
            .where(
              (o) =>
                  split.choiceFormationById[o.choiceId]!.templateName ==
                  env.t2Name,
            ),
        hasLength(1),
      );
      expect(
        c.activeTab!.evaluation!.status,
        WorkspaceJobStatus.conflict,
      );
      expect(
        c.activeTab!.evaluation!.solverPayload?.canAdopt ?? false,
        isFalse,
      );
      expect(c.isTabAdopted(c.activeTab!.key), isFalse);
      expect(c.adoptActivePlan(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeEnv();
    },
  );
}
