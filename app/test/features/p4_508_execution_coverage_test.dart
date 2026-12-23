// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/p6_lock_test_support.dart';

final class _Harness {
  _Harness({
    required this.dir,
    required this.deps,
    required this.ctrl,
    required this.key,
    required this.t2Name,
    required this.planId,
    required this.legacyChoiceId,
    required this.earlyChoiceId,
    required this.lateChoiceId,
    required this.bChoiceId,
    required this.recordedAtUtc,
  });

  final Directory dir;
  AppDependencies deps;
  WorkspaceController ctrl;
  final AccountKey key;
  final String t2Name;
  final String planId;
  final String legacyChoiceId;
  final String earlyChoiceId;
  final String lateChoiceId;
  final String bChoiceId;
  final DateTime recordedAtUtc;
  bool _disposed = false;

  void disposeDeps() {
    if (_disposed) return;
    _disposed = true;
    try {
      deps.dispose();
    } catch (_) {}
  }

  Future<void> cold(WidgetTester tester) async {
    expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      disposeDeps();
    });
    final reopened = await p6ReopenSameDb(tester, dir, key);
    deps = reopened.deps;
    ctrl = reopened.ctrl;
    _disposed = false;
    expect(ctrl.activeTab!.key.instanceUuid, planId);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    disposeDeps();
  }
}

Future<_Harness> _prepareLegacyScenario(
  WidgetTester tester, {
  required String lockId,
  int minRuns = 1,
  int maxRuns = 1,
}) async {
  p6BothDrops = false;
  p6ClosingQuest = false;
  addTearDown(() {
    p6BothDrops = false;
    p6ClosingQuest = false;
  });
  p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
  final env = await p6BuildJ0ThroughPage(tester, appleStock: 2);
  var deps = env.deps;
  var ctrl = env.ctrl;
  var depsDisposed = false;
  void disposeEnv() {
    if (depsDisposed) return;
    depsDisposed = true;
    deps.dispose();
  }

  final planId = ctrl.activeTab!.key.instanceUuid;
  final initial = ctrl.plannerProblemForAccount(env.key)!;
  final options = plannerLegalChoiceOptions(initial);
  final t2Options = options
      .where(
        (o) =>
            o.questId == '910101' &&
            initial.choiceFormationById[o.choiceId]!.templateName == env.t2Name,
      )
      .toList();
  expect(t2Options, hasLength(2));
  final early = t2Options.singleWhere(
    (o) => o.groupLabel.contains(p6EarlyRangeLabel),
  );
  final late = t2Options.singleWhere(
    (o) => o.groupLabel.contains(p6LateRangeLabel),
  );
  final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
    early.choiceId,
    'w_cn_1',
  );
  expect(
    PlannerChoiceIdentity.withoutWindowToken(legacyChoiceId),
    PlannerChoiceIdentity.withoutWindowToken(late.choiceId),
  );
  final bOption = options.singleWhere((o) => o.questId == '920201');
  await tester.runAsync(
    () => ctrl.updateActivePlanDraft(
      (draft) => draft.copyWith(
        userLocks: <RunLockSpec>[
          RunLockSpec(
            lockId: lockId,
            choiceIds: <String>[legacyChoiceId],
            minTotalRuns: minRuns,
            maxTotalRuns: maxRuns,
            label: '旧版时段锁',
          ),
        ],
      ),
    ),
  );
  await p6Settle(tester, ctrl);
  final first = ctrl.plannerProblemForAccount(env.key)!;
  expect(
    first.hardConstraintError?.causeCode,
    'optimizer.lock_legacy_window_reselect_required',
  );
  final recorded = p6ProbeNow.subtract(const Duration(minutes: 5));
  expect(
    deps.accountStore!.recordExecution(
      event: PlanExecutionEventRecord(
        accountKey: env.key,
        planId: planId,
        stepId: 'step_0',
        eventId: 'history_one',
        runsDelta: 1,
        recordedAtUtc: recorded,
        planRevision: first.planRevision,
        actualChoiceId: legacyChoiceId,
        applicableLockIds: <String>[lockId],
      ),
      requestContext: RequestContext(
        accountKey: env.key,
        planId: planId,
        requestId: 900801,
      ),
    ),
    isTrue,
  );
  expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.runAsync(() async => disposeEnv());
  final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
  final h = _Harness(
    dir: env.dir,
    deps: reopened.deps,
    ctrl: reopened.ctrl,
    key: env.key,
    t2Name: env.t2Name,
    planId: planId,
    legacyChoiceId: legacyChoiceId,
    earlyChoiceId: early.choiceId,
    lateChoiceId: late.choiceId,
    bChoiceId: bOption.choiceId,
    recordedAtUtc: recorded,
  );
  addTearDown(h.disposeDeps);
  return h;
}

Future<void> _editLockRanges(
  WidgetTester tester,
  _Harness h,
  String lockId,
  List<String> ranges,
) async {
  await p6TapVisible(tester, find.byKey(Key('planner_lock_edit_$lockId')));
  final remove = find.descendant(
    of: find.byKey(const Key('planner_run_lock_editor')),
    matching: find.widgetWithText(TextButton, '移除'),
  );
  expect(remove, findsOneWidget);
  await p6TapVisible(tester, remove);
  for (final range in ranges) {
    await p6SelectLockChoiceByVisibleGroup(
      tester,
      (s) => s.contains('A关卡') && s.contains(h.t2Name) && s.contains(range),
    );
  }
  await p6TapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await p6Settle(tester, h.ctrl);
}

Future<void> _editLockMax(
  WidgetTester tester,
  _Harness h,
  String lockId,
  int maxRuns,
) async {
  await p6TapVisible(tester, find.byKey(Key('planner_lock_edit_$lockId')));
  await p6Enter(tester, 'planner_lock_max_field', '$maxRuns');
  await p6TapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await p6Settle(tester, h.ctrl);
}

Future<void> _selectReviewChoice(
  WidgetTester tester,
  String eventId,
  String rangeLabel,
) async {
  await p6TapVisible(
    tester,
    find.byKey(Key('planner_execution_review_choice_$eventId')),
  );
  final option = find.textContaining(rangeLabel);
  expect(option, findsWidgets);
  await tester.tap(option.last);
  await tester.pumpAndSettle();
}

({PlannerStepBreakdown step, String choiceId, SolverChoice choice})
_validAccountingAttempt(_Harness h, String lockId) {
  final problem = h.ctrl.plannerProblemForAccount(h.key)!;
  final draft = h.ctrl.activeTab!.planDraft!;
  final evaluation = h.ctrl.activeTab!.evaluation!;
  expect(problem.hardConstraintError, isNull);
  expect(evaluation.status, WorkspaceJobStatus.provenOptimal);
  expect(draft.effectiveInputHash, isNotNull);
  expect(evaluation.stamp.inputHash, draft.computeInputSignature());
  final payload = evaluation.solverPayload!;
  final step = payload.stepBreakdowns
      .where((item) => item.questId == '910101')
      .firstOrNull;
  expect(step, isNotNull, reason: 'fixture must schedule an A-quest step');
  final stepRef = problem.request.choices.singleWhere(
    (item) => item.id == step!.choiceId,
  );
  final expectedWindow = step!.windowId.isNotEmpty
      ? step.windowId
      : stepRef.window;
  final expectedEvent = step.eventId.isNotEmpty ? step.eventId : stepRef.event;
  final expectedQuest = step.questId.isNotEmpty ? step.questId : stepRef.quest;
  final lock = problem.userLocks.singleWhere((item) => item.lockId == lockId);
  final choiceId = lock.choiceIds.firstWhere(
    (id) => PlannerChoiceIdentity.windowIdFromChoiceId(id) == expectedWindow,
  );
  final choice = problem.request.choices.singleWhere(
    (item) => item.id == choiceId,
  );
  expect(choice.approved, isTrue);
  expect(choice.quest, expectedQuest);
  expect(choice.event, expectedEvent);
  expect(choice.window, expectedWindow);
  final expectedStage = (step.phase != null && step.enemyVersion != null)
      ? (phase: step.phase!, enemyVersion: step.enemyVersion!)
      : problem.stageForChoice(step.choiceId);
  final actualStage = problem.stageForChoice(choiceId);
  expect(
    PlannerExecutionCompatibility.matches(
      actualWindowId: choice.window,
      actualEventId: choice.event,
      actualQuestId: choice.quest,
      actualPhase: actualStage?.phase,
      actualEnemyVersion: actualStage?.enemyVersion,
      expectedWindowId: expectedWindow,
      expectedEventId: expectedEvent,
      expectedQuestId: expectedQuest,
      expectedPhase: expectedStage?.phase,
      expectedEnemyVersion: expectedStage?.enemyVersion,
    ),
    isTrue,
  );
  return (step: step, choiceId: choiceId, choice: choice);
}

List<PlanExecutionEventRecord> _rows(_Harness h) =>
    h.deps.accountStore!.listExecutions(accountKey: h.key, planId: h.planId);

int _net(_Harness h) =>
    _rows(h).fold<int>(0, (sum, row) => sum + row.runsDelta);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.508 F2: all evidenced windows covered count once, cold reopen keeps 0..0, distinct extra write is rejected without a row',
    (tester) async {
      const lockId = 'p4508_f2_lock';
      final h = await _prepareLegacyScenario(tester, lockId: lockId);

      void verify(String stage) {
        final rows = _rows(h);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.eventId, 'history_one', reason: stage);
        expect(rows.single.actualChoiceId, h.legacyChoiceId, reason: stage);
        expect(rows.single.runsDelta, 1, reason: stage);
        final problem = h.ctrl.plannerProblemForAccount(h.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(problem.pendingLegacyChoiceIds, isEmpty, reason: stage);
        final settlement = problem.executionSettlement!;
        expect(settlement.pendingReviewEventIds, isEmpty, reason: stage);
        expect(h.ctrl.activePlanCompletedRuns, 1, reason: stage);
        expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1, reason: stage);
        final lock = problem.request.locks.singleWhere(
          (item) => item.id == lockId,
        );
        expect(lock.min, 0, reason: stage);
        expect(lock.max, 0, reason: stage);
        final payload = h.ctrl.activeTab!.evaluation!.solverPayload!;
        final selected =
            h.ctrl.activeTab!.planDraft!.userLocks.single.choiceIds;
        final extra = payload.stepBreakdowns
            .where((step) => selected.contains(step.choiceId))
            .fold<int>(0, (sum, step) => sum + step.runs);
        expect(extra, 0, reason: stage);
        expect(h.ctrl.activeUnreconciledExecutionEventIds, isEmpty);
        expect(h.ctrl.activeLegacyExecutionReviews, isEmpty);
        expect(h.ctrl.adoptActivePlan(), isTrue, reason: stage);
        expect(
          h.ctrl.isTabAdopted(h.ctrl.activeTab!.key),
          isTrue,
          reason: stage,
        );
        expect(
          h.ctrl.activeExecutionProgressAggregates.fold<int>(
            0,
            (sum, item) => sum + item.netRuns,
          ),
          1,
          reason: stage,
        );
      }

      await _editLockRanges(tester, h, lockId, <String>[
        p6EarlyRangeLabel,
        p6LateRangeLabel,
      ]);
      verify('after-page-reselection');

      await h.cold(tester);
      final evidence = h
          .ctrl
          .activeTab!
          .planDraft!
          .executionChoiceEvidenceByEventId['history_one']!;
      expect(evidence.sourceChoiceId, h.legacyChoiceId);
      expect(
        evidence.possibleChoiceIds,
        <String>[h.earlyChoiceId, h.lateChoiceId]..sort(),
      );
      expect(evidence.confirmedChoiceId, isNull);
      verify('after-cold-reopen');

      final attempt = _validAccountingAttempt(h, lockId);
      final rowsBefore = _rows(h);
      final accepted = await tester.runAsync(
        () => h.ctrl.recordActivePlanProgress(
          stepId: 'step_${attempt.step.stepIndex}',
          actualChoiceId: attempt.choiceId,
          eventId: 'p4508_f2_extra_reject',
          runsDelta: 1,
        ),
      );
      expect(accepted, isFalse);
      await p6Settle(tester, h.ctrl);
      final rowsAfter = _rows(h);
      expect(rowsAfter, hasLength(1));
      expect(rowsAfter.single.eventId, rowsBefore.single.eventId);
      expect(rowsAfter.single.actualChoiceId, h.legacyChoiceId);
      expect(_net(h), 1);
      expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1);
      final afterProblem = h.ctrl.plannerProblemForAccount(h.key)!;
      final afterLock = afterProblem.request.locks.singleWhere(
        (item) => item.id == lockId,
      );
      expect(afterLock.min, 0);
      expect(afterLock.max, 0);
      expect(afterProblem.hardConstraintError, isNull);
      expect(
        h.ctrl.activeTab!.evaluation!.status,
        WorkspaceJobStatus.provenOptimal,
      );
      expect(h.ctrl.isTabAdopted(h.ctrl.activeTab!.key), isTrue);
      expect(
        h.ctrl.activeExecutionProgressAggregates.fold<int>(
          0,
          (sum, item) => sum + item.netRuns,
        ),
        1,
      );

      await h.cold(tester);
      verify('after-rejected-extra-cold');
      await h.finish(tester);
    },
  );

  testWidgets(
    'P4.508 F2 positive control: relaxing the upper bound to 2 permits one distinct write and retry stays idempotent',
    (tester) async {
      const lockId = 'p4508_f2_pos';
      final h = await _prepareLegacyScenario(tester, lockId: lockId);
      await _editLockRanges(tester, h, lockId, <String>[
        p6EarlyRangeLabel,
        p6LateRangeLabel,
      ]);
      expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1);
      expect(
        h.ctrl.plannerProblemForAccount(h.key)!.request.locks.single.max,
        0,
      );

      await _editLockMax(tester, h, lockId, 2);
      final relaxed = h.ctrl.plannerProblemForAccount(h.key)!;
      expect(relaxed.hardConstraintError, isNull);
      expect(relaxed.request.locks.single.min, 0);
      expect(relaxed.request.locks.single.max, 1);
      final attempt = _validAccountingAttempt(h, lockId);
      final accepted = await tester.runAsync(
        () => h.ctrl.recordActivePlanProgress(
          stepId: 'step_${attempt.step.stepIndex}',
          actualChoiceId: attempt.choiceId,
          eventId: 'p4508_extra_accept',
          runsDelta: 1,
        ),
      );
      expect(accepted, isTrue);
      await p6Settle(tester, h.ctrl);
      var rows = _rows(h);
      expect(rows, hasLength(2));
      expect(_net(h), 2);
      expect(h.ctrl.activeCompletedRunsByLockId[lockId], 2);
      expect(rows.last.eventId, 'p4508_extra_accept');
      expect(rows.last.actualChoiceId, attempt.choiceId);
      expect(rows.last.runsDelta, 1);
      expect(
        h.ctrl.plannerProblemForAccount(h.key)!.request.locks.single.max,
        0,
      );

      final retry = await tester.runAsync(
        () => h.ctrl.recordActivePlanProgress(
          stepId: 'step_${attempt.step.stepIndex}',
          actualChoiceId: attempt.choiceId,
          eventId: 'p4508_extra_accept',
          runsDelta: 1,
        ),
      );
      expect(retry, isFalse);
      rows = _rows(h);
      expect(rows, hasLength(2));
      expect(_net(h), 2);

      final over = await tester.runAsync(
        () => h.ctrl.recordActivePlanProgress(
          stepId: 'step_${attempt.step.stepIndex}',
          actualChoiceId: attempt.choiceId,
          eventId: 'p4508_extra_over_limit',
          runsDelta: 1,
        ),
      );
      expect(over, isFalse);
      rows = _rows(h);
      expect(rows, hasLength(2));
      expect(_net(h), 2);
      expect(h.ctrl.activeCompletedRunsByLockId[lockId], 2);

      await h.cold(tester);
      expect(_rows(h), hasLength(2));
      expect(_net(h), 2);
      expect(h.ctrl.activeCompletedRunsByLockId[lockId], 2);
      final reopenedLock = h.ctrl
          .plannerProblemForAccount(h.key)!
          .request
          .locks
          .single;
      expect(reopenedLock.min, 0);
      expect(reopenedLock.max, 0);
      await h.finish(tester);
    },
  );

  for (final confirmEarly in <bool>[true, false]) {
    testWidgets(
      'P4.508 F1 ${confirmEarly ? 'early' : 'late'}: partial coverage stays blocked until explicit page reconciliation, then settles and survives cold reopen',
      (tester) async {
        const lockId = 'p4508_f1_lock';
        final h = await _prepareLegacyScenario(tester, lockId: lockId);
        await _editLockRanges(tester, h, lockId, <String>[p6EarlyRangeLabel]);

        void verifyPending(String stage) {
          final problem = h.ctrl.plannerProblemForAccount(h.key)!;
          expect(
            problem.hardConstraintError?.causeCode,
            'optimizer.execution_attribution_review_required',
            reason: stage,
          );
          expect(problem.executionSettlement!.pendingReviewEventIds, <String>[
            'history_one',
          ], reason: stage);
          expect(h.ctrl.activeUnreconciledExecutionEventIds, <String>[
            'history_one',
          ], reason: stage);
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0, reason: stage);
          expect(
            h.ctrl.activeTab!.evaluation!.status,
            WorkspaceJobStatus.conflict,
            reason: stage,
          );
          expect(
            h.ctrl.activeTab!.evaluation!.solverPayload?.canAdopt ?? false,
            isFalse,
            reason: stage,
          );
          expect(h.ctrl.adoptActivePlan(), isFalse, reason: stage);
          final rows = _rows(h);
          expect(rows, hasLength(1), reason: stage);
          expect(rows.single.actualChoiceId, h.legacyChoiceId, reason: stage);
          final reviews = h.ctrl.activeLegacyExecutionReviews;
          expect(reviews, hasLength(1), reason: stage);
          expect(reviews.single.eventId, 'history_one', reason: stage);
          expect(reviews.single.runsDelta, 1, reason: stage);
          expect(reviews.single.affectedLockIds, <String>[
            lockId,
          ], reason: stage);
          expect(
            reviews.single.choices.map((choice) => choice.choiceId).toSet(),
            <String>{h.earlyChoiceId, h.lateChoiceId},
            reason: stage,
          );
          expect(
            reviews.single.choices.every(
              (choice) => choice.label.contains('A关卡'),
            ),
            isTrue,
            reason: stage,
          );
          for (final choice in reviews.single.choices) {
            if (choice.choiceId == h.earlyChoiceId) {
              expect(choice.label, contains(p6EarlyRangeLabel), reason: stage);
            } else if (choice.choiceId == h.lateChoiceId) {
              expect(choice.label, contains(p6LateRangeLabel), reason: stage);
            }
          }
          expect(
            find.byKey(const Key('planner_legacy_execution_review_panel')),
            findsOneWidget,
            reason: stage,
          );
          expect(
            find.byKey(const Key('planner_lock_pending_review')),
            findsOneWidget,
            reason: stage,
          );
        }

        verifyPending('initial-partial');
        final blockedWrite = await tester.runAsync(
          () => h.ctrl.recordActivePlanProgress(
            stepId: 'step_0',
            actualChoiceId: h.earlyChoiceId,
            eventId: 'p4508_f1_blocked_write',
            runsDelta: 1,
          ),
        );
        expect(blockedWrite, isFalse);
        expect(_rows(h), hasLength(1));
        expect(_net(h), 1);

        if (confirmEarly) {
          await _selectReviewChoice(tester, 'history_one', p6EarlyRangeLabel);
          await p6TapVisible(
            tester,
            find.byKey(
              const Key('planner_execution_review_cancel_history_one'),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            h
                .ctrl
                .activeTab!
                .planDraft!
                .executionChoiceEvidenceByEventId['history_one']!
                .confirmedChoiceId,
            isNull,
          );
          expect(h.ctrl.activeUnreconciledExecutionEventIds, <String>[
            'history_one',
          ]);
          await h.cold(tester);
          verifyPending('after-cancel-cold');
        }

        final targetRange = confirmEarly ? p6EarlyRangeLabel : p6LateRangeLabel;
        await _selectReviewChoice(tester, 'history_one', targetRange);
        await p6TapVisible(
          tester,
          find.byKey(const Key('planner_execution_review_save_history_one')),
        );
        await p6Settle(tester, h.ctrl);
        final confirmedChoice = confirmEarly ? h.earlyChoiceId : h.lateChoiceId;
        expect(
          h
              .ctrl
              .activeTab!
              .planDraft!
              .executionChoiceEvidenceByEventId['history_one']!
              .confirmedChoiceId,
          confirmedChoice,
        );
        expect(_rows(h), hasLength(1));
        expect(_rows(h).single.actualChoiceId, h.legacyChoiceId);
        expect(h.ctrl.activeUnreconciledExecutionEventIds, isEmpty);
        expect(h.ctrl.activeLegacyExecutionReviews, isEmpty);
        var problem = h.ctrl.plannerProblemForAccount(h.key)!;
        expect(problem.hardConstraintError, isNull);
        expect(problem.executionSettlement!.pendingReviewEventIds, isEmpty);
        if (confirmEarly) {
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1);
          expect(problem.request.locks.single.min, 0);
          expect(problem.request.locks.single.max, 0);
        } else {
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0);
          expect(problem.request.locks.single.min, 1);
          expect(problem.request.locks.single.max, 1);
        }
        expect(h.ctrl.adoptActivePlan(), isTrue);

        final repreatedConfirm = await tester.runAsync(
          () => h.ctrl.confirmLegacyExecutionAttribution(
            eventId: 'history_one',
            choiceId: confirmedChoice,
          ),
        );
        expect(repreatedConfirm, isTrue);
        final invalidConfirm = await tester.runAsync(
          () => h.ctrl.confirmLegacyExecutionAttribution(
            eventId: 'history_one',
            choiceId: 'not-an-evidenced-choice',
          ),
        );
        expect(invalidConfirm, isFalse);
        expect(_rows(h), hasLength(1));

        await h.cold(tester);
        problem = h.ctrl.plannerProblemForAccount(h.key)!;
        expect(
          h
              .ctrl
              .activeTab!
              .planDraft!
              .executionChoiceEvidenceByEventId['history_one']!
              .confirmedChoiceId,
          confirmedChoice,
        );
        expect(problem.hardConstraintError, isNull);
        if (confirmEarly) {
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1);
          expect(problem.request.locks.single.max, 0);
        } else {
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0);
          expect(problem.request.locks.single.min, 1);
          expect(problem.request.locks.single.max, 1);
        }
        expect(_rows(h), hasLength(1));

        if (confirmEarly) {
          final reverted = await tester.runAsync(
            () => h.ctrl.revertLastActivePlanProgress(),
          );
          expect(reverted, isTrue);
          await p6Settle(tester, h.ctrl);
          final rows = _rows(h);
          expect(rows, hasLength(2));
          expect(rows.where((row) => row.runsDelta < 0), hasLength(1));
          expect(
            rows.singleWhere((row) => row.runsDelta > 0).actualChoiceId,
            h.legacyChoiceId,
          );
          expect(_net(h), 0);
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0);
          final afterRevert = h.ctrl.plannerProblemForAccount(h.key)!;
          expect(afterRevert.hardConstraintError, isNull);
          expect(afterRevert.request.locks.single.min, 1);
          expect(afterRevert.request.locks.single.max, 1);
          final secondRevert = await tester.runAsync(
            () => h.ctrl.revertLastActivePlanProgress(),
          );
          expect(secondRevert, isFalse);
          expect(_rows(h), hasLength(2));
          await h.cold(tester);
          expect(_rows(h), hasLength(2));
          expect(_net(h), 0);
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0);
          expect(
            h.ctrl.plannerProblemForAccount(h.key)!.request.locks.single.max,
            1,
          );
        } else {
          final attempt = _validAccountingAttempt(h, lockId);
          final retryEventId = 'p4508_f1_late_new_run';
          final accepted = await tester.runAsync(
            () => h.ctrl.recordActivePlanProgress(
              stepId: 'step_${attempt.step.stepIndex}',
              actualChoiceId: attempt.choiceId,
              eventId: retryEventId,
              runsDelta: 1,
            ),
          );
          expect(accepted, isTrue);
          await p6Settle(tester, h.ctrl);
          expect(_rows(h), hasLength(2));
          expect(_net(h), 2);
          expect(h.ctrl.activeCompletedRunsByLockId[lockId], 1);
          final retry = await tester.runAsync(
            () => h.ctrl.recordActivePlanProgress(
              stepId: 'step_${attempt.step.stepIndex}',
              actualChoiceId: attempt.choiceId,
              eventId: retryEventId,
              runsDelta: 1,
            ),
          );
          expect(retry, isFalse);
          expect(_rows(h), hasLength(2));
        }
        await h.finish(tester);
      },
    );
  }

  testWidgets(
    'P4.508 cross-check: one historical execution is covered by a span lock, review-required by an early lock, and disjoint from an unrelated lock',
    (tester) async {
      const spanLock = 'p4508_span';
      final h = await _prepareLegacyScenario(tester, lockId: spanLock);
      await _editLockRanges(tester, h, spanLock, <String>[
        p6EarlyRangeLabel,
        p6LateRangeLabel,
      ]);
      final earlyLockSaved = await tester.runAsync(
        () => h.ctrl.saveActiveRunLock(
          lockId: 'p4508_early_only',
          choiceIds: <String>[h.earlyChoiceId],
          minTotalRuns: 0,
          maxTotalRuns: 1,
          label: '仅早段',
        ),
      );
      expect(earlyLockSaved, isTrue);
      await p6Settle(tester, h.ctrl);
      final bLockSaved = await tester.runAsync(
        () => h.ctrl.saveActiveRunLock(
          lockId: 'p4508_b_only',
          choiceIds: <String>[h.bChoiceId],
          minTotalRuns: 0,
          maxTotalRuns: 1,
          label: '无关B',
        ),
      );
      expect(bLockSaved, isTrue);
      await p6Settle(tester, h.ctrl);

      final problem = h.ctrl.plannerProblemForAccount(h.key)!;
      expect(
        problem.hardConstraintError?.causeCode,
        'optimizer.execution_attribution_review_required',
      );
      final settlement = problem.executionSettlement!;
      final decision = settlement.decisionsByEventId['history_one']!;
      expect(decision.byLockId[spanLock], PlannerExecutionLockCoverage.covered);
      expect(
        decision.byLockId['p4508_early_only'],
        PlannerExecutionLockCoverage.reviewRequired,
      );
      expect(
        decision.byLockId['p4508_b_only'],
        PlannerExecutionLockCoverage.notCovered,
      );
      expect(settlement.completedByLockId[spanLock], 1);
      expect(settlement.completedByLockId['p4508_early_only'], 0);
      expect(settlement.completedByLockId['p4508_b_only'], 0);
      expect(h.ctrl.activeCompletedRunsByLockId[spanLock], 1);
      expect(h.ctrl.activeCompletedRunsByLockId['p4508_early_only'], 0);
      expect(h.ctrl.activeCompletedRunsByLockId['p4508_b_only'], 0);
      expect(h.ctrl.activeUnreconciledExecutionEventIds, <String>[
        'history_one',
      ]);
      expect(h.ctrl.adoptActivePlan(), isFalse);
      await h.finish(tester);
    },
  );

  testWidgets(
    'P4.508 scope narrowing: deselecting B preserves original possible windows and keeps unresolved history blocked across cold reopen',
    (tester) async {
      const lockId = 'p4508_scope_lock';
      final h = await _prepareLegacyScenario(tester, lockId: lockId);
      await _editLockRanges(tester, h, lockId, <String>[p6EarlyRangeLabel]);
      expect(h.ctrl.activeUnreconciledExecutionEventIds, <String>[
        'history_one',
      ]);

      await p6TapVisible(tester, find.byKey(const Key('nav_events')));
      final box = find.byKey(const Key('event_checkbox_8002'));
      expect(tester.widget<Checkbox>(box).value, isTrue);
      await p6TapVisible(tester, box);
      expect(tester.widget<Checkbox>(box).value, isFalse);
      await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
      await p6Settle(tester, h.ctrl);

      void verify(String stage) {
        final problem = h.ctrl.plannerProblemForAccount(h.key)!;
        expect(problem.hardConstraintError, isNotNull, reason: stage);
        expect(
          problem.executionSettlement!.pendingReviewEventIds,
          contains('history_one'),
          reason: stage,
        );
        expect(
          h.ctrl.activeUnreconciledExecutionEventIds,
          contains('history_one'),
          reason: stage,
        );
        expect(h.ctrl.activeCompletedRunsByLockId[lockId], 0, reason: stage);
        expect(h.ctrl.adoptActivePlan(), isFalse, reason: stage);
        expect(_rows(h), hasLength(1), reason: stage);
        final evidence = h
            .ctrl
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId['history_one']!;
        expect(evidence.possibleChoiceIds, contains(h.earlyChoiceId));
        expect(evidence.possibleChoiceIds, contains(h.lateChoiceId));
        expect(evidence.confirmedChoiceId, isNull);
      }

      verify('after-deselect-B');
      await h.cold(tester);
      verify('after-deselect-B-cold');
      await h.finish(tester);
    },
  );

  test('P4.508 settlement unit: full, partial, disjoint, empty evidence, multi-run, overlap and original-evidence revert semantics', () {
    String choice(
      String window, {
      String config = 'e:1|q:2|p:1|v:default|t:tpl@r1|b:cfg',
    }) => 'w:$window|$config';
    const earlyWindow = 'w2_cn_1000_2000';
    const lateWindow = 'w2_cn_2000_3000';
    const wholeWindow = 'w2_cn_1000_3000';
    const partialWindow = 'w2_cn_1500_2500';
    final early = choice(earlyWindow);
    final late = choice(lateWindow);
    final whole = choice(wholeWindow);
    final partial = choice(partialWindow);
    final unrelated = choice(
      wholeWindow,
      config: 'e:9|q:9|p:1|v:default|t:tpl@r1|b:cfg',
    );
    final locks = <RunLockSpec>[
      RunLockSpec(
        lockId: 'span',
        choiceIds: <String>[early, late],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      RunLockSpec(
        lockId: 'whole',
        choiceIds: <String>[whole],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      RunLockSpec(
        lockId: 'early',
        choiceIds: <String>[early],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      RunLockSpec(
        lockId: 'partial',
        choiceIds: <String>[partial],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      RunLockSpec(
        lockId: 'unrelated',
        choiceIds: <String>[unrelated],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
    ];
    final accountKey = AccountKey('synthetic-p4508');
    final recordedAt = DateTime.utc(2026, 12, 7, 12);
    ExecutionProgressEvent event(
      String id, {
      required int delta,
      required String actualChoice,
      String? revertedEventId,
      String stepId = 'step_0',
    }) => ExecutionProgressEvent(
      accountKey: accountKey,
      planId: 'plan-p4508',
      stepId: stepId,
      eventId: id,
      runsDelta: delta,
      recordedAtUtc: recordedAt,
      revertedEventId: revertedEventId,
      actualChoiceId: actualChoice,
      applicableLockIds: <String>[
        'span',
        'whole',
        'early',
        'partial',
        'unrelated',
      ],
    );
    final baseEvents = <ExecutionProgressEvent>[
      event(
        'history',
        delta: 2,
        actualChoice: 'w:w_cn_1|e:1|q:2|p:1|v:default|t:tpl@r1|b:cfg',
      ),
    ];
    final evidence = <String, PlannerExecutionChoicesEvidence>{
      'history': PlannerExecutionChoicesEvidence(
        sourceChoiceId: baseEvents.single.actualChoiceId,
        possibleChoiceIds: <String>[early, late],
      ),
    };
    final initial = PlannerLockAccounting.settle(
      locks: locks,
      events: baseEvents,
      evidenceByEventId: evidence,
    );
    expect(initial.completedByLockId['span'], 2);
    expect(initial.completedByLockId['whole'], 2);
    expect(initial.completedByLockId['early'], 0);
    expect(initial.completedByLockId['partial'], 0);
    expect(initial.completedByLockId['unrelated'], 0);
    final decision = initial.decisionsByEventId['history']!;
    expect(decision.possibleChoiceIds, <String>[early, late]..sort());
    expect(decision.byLockId['span'], PlannerExecutionLockCoverage.covered);
    expect(decision.byLockId['whole'], PlannerExecutionLockCoverage.covered);
    expect(
      decision.byLockId['early'],
      PlannerExecutionLockCoverage.reviewRequired,
    );
    expect(
      decision.byLockId['partial'],
      PlannerExecutionLockCoverage.reviewRequired,
    );
    expect(
      decision.byLockId['unrelated'],
      PlannerExecutionLockCoverage.notCovered,
    );
    expect(initial.pendingReviewEventIds, <String>['history']);

    final confirmed = PlannerLockAccounting.settle(
      locks: locks,
      events: baseEvents,
      evidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
        'history': evidence['history']!.copyWith(confirmedChoiceId: early),
      },
    );
    expect(confirmed.completedByLockId['span'], 2);
    expect(confirmed.completedByLockId['whole'], 2);
    expect(confirmed.completedByLockId['early'], 2);
    expect(confirmed.completedByLockId['partial'], 0);
    expect(confirmed.completedByLockId['unrelated'], 0);
    expect(confirmed.pendingReviewEventIds, <String>['history']);

    final emptyEvidence = PlannerLockAccounting.settle(
      locks: locks,
      events: baseEvents,
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    expect(emptyEvidence.completedByLockId.values, everyElement(0));
    expect(
      emptyEvidence.decisionsByEventId['history']!.possibleChoiceIds,
      isEmpty,
    );
    expect(emptyEvidence.pendingReviewEventIds, <String>['history']);

    final reverted = PlannerLockAccounting.settle(
      locks: locks,
      events: <ExecutionProgressEvent>[
        ...baseEvents,
        event(
          'revert_history',
          delta: -2,
          actualChoice: '',
          revertedEventId: 'history',
        ),
        event(
          'duplicate_revert_history',
          delta: -2,
          actualChoice: '',
          revertedEventId: 'history',
        ),
      ],
      evidenceByEventId: evidence,
    );
    expect(reverted.completedByLockId['span'], 0);
    expect(reverted.completedByLockId['whole'], 0);
    expect(reverted.pendingReviewEventIds, isEmpty);
  });

  test('P4.508 L1: equivalent draft alias maps compare and hash independently of insertion order', () {
    const a = 'w:w_cn_1|e:8001|q:910101|p:1|v:default';
    const b = 'w:w_cn_2|e:8002|q:920201|p:1|v:default';
    const ta =
        'w:w2_cn_1796083200000_1796688000000|e:8001|q:910101|p:1|v:default';
    const tb =
        'w:w2_cn_1796688000000_1797292800000|e:8002|q:920201|p:1|v:default';
    final left = PlanDraftConfig(legacyChoiceIdAliases: const {a: ta, b: tb});
    final right = PlanDraftConfig(legacyChoiceIdAliases: const {b: tb, a: ta});
    expect(left, equals(right));
    expect(left.hashCode, right.hashCode);
    expect(<PlanDraftConfig>{left}.contains(right), isTrue);
    final different = PlanDraftConfig(
      legacyChoiceIdAliases: const {a: tb, b: ta},
    );
    expect(left == different, isFalse);
  });
}
