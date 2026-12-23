// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/p6_lock_test_support.dart';

const String _wholeRange = '2026-12-01 08:00–2026-12-15 08:00';

final class _Env {
  _Env({
    required this.dir,
    required this.deps,
    required this.ctrl,
    required this.key,
    required this.t1Name,
    required this.t2Name,
  });

  final Directory dir;
  AppDependencies deps;
  WorkspaceController ctrl;
  final AccountKey key;
  final String t1Name;
  final String t2Name;
  bool _disposed = false;

  void disposeDepsOnce() {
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
    await tester.runAsync(() async => disposeDepsOnce());
    final reopened = await p6ReopenSameDb(tester, dir, key);
    deps = reopened.deps;
    ctrl = reopened.ctrl;
    _disposed = false;
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    disposeDepsOnce();
  }
}

_Env _wrapEnv(
  ({
    Directory dir,
    AppDependencies deps,
    WorkspaceController ctrl,
    AccountKey key,
    String t1Name,
    String t2Name,
    String rawPath,
  })
  built,
) => _Env(
  dir: built.dir,
  deps: built.deps,
  ctrl: built.ctrl,
  key: built.key,
  t1Name: built.t1Name,
  t2Name: built.t2Name,
);

Future<void> _flipB(
  WidgetTester tester,
  _Env env,
  bool selected,
) async {
  final c = env.ctrl;
  await p6TapVisible(tester, find.byKey(const Key('nav_events')));
  final box = find.byKey(const Key('event_checkbox_8002'));
  expect(tester.widget<Checkbox>(box).value, !selected);
  await p6TapVisible(tester, box);
  expect(tester.widget<Checkbox>(box).value, selected);
  await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
  await p6Settle(tester, c);
}

Future<
  ({
    _Env env,
    String planId,
    String rawChoiceId,
    String eventId,
    String stepId,
    String stepQuestName,
    String stepTeamName,
    String earlyChoiceId,
    String lateChoiceId,
  })
>
_prepareSplit(
  WidgetTester tester, {
  required bool lockBoth,
}) async {
  p6BothDrops = true;
  p6ClosingQuest = false;
  addTearDown(() {
    p6BothDrops = false;
    p6ClosingQuest = false;
  });
  p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
  final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
  final env = _wrapEnv(built);
  addTearDown(env.disposeDepsOnce);
  final c = env.ctrl;
  final planId = c.activeTab!.key.instanceUuid;
  await _flipB(tester, env, false);
  final onlyA = c.plannerProblemForAccount(env.key)!;
  expect(onlyA.request.windows, hasLength(1));
  final steps = c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
  final step = steps.singleWhere(
    (s) => s.questId == '910101' && s.teamName == env.t2Name,
  );
  expect(step.windowLabel, contains(_wholeRange));
  expect(PlannerWindowIdentity.parse(step.windowId), isNotNull);
  await p6RecordViaUi(
    tester,
    c,
    stepIndex: steps.indexOf(step),
    questName: step.questName,
    teamName: step.teamName,
    runs: 1,
    expectedCompleted: 1,
  );
  final original = env.deps.accountStore!
      .listExecutions(accountKey: env.key, planId: planId)
      .single;
  expect(original.actualChoiceId, step.choiceId);
  await _flipB(tester, env, true);
  final problem = c.plannerProblemForAccount(env.key)!;
  final aChoices = plannerLegalChoiceOptions(problem)
      .where(
        (o) =>
            o.questId == '910101' &&
            problem.choiceFormationById[o.choiceId]!.templateName ==
                env.t2Name,
      )
      .toList();
  expect(aChoices, hasLength(2));
  final early = aChoices.singleWhere(
    (o) => o.groupLabel.contains(p6EarlyRangeLabel),
  );
  final late = aChoices.singleWhere(
    (o) => o.groupLabel.contains(p6LateRangeLabel),
  );
  await p6Enter(tester, 'planner_lock_id_field', 'newA');
  await p6Enter(tester, 'planner_lock_min_field', '1');
  await p6Enter(tester, 'planner_lock_max_field', '1');
  for (final range in <String>[
    p6EarlyRangeLabel,
    if (lockBoth) p6LateRangeLabel,
  ]) {
    await p6SelectLockChoiceByVisibleGroup(
      tester,
      (s) =>
          s.startsWith('A关卡') &&
          s.contains(env.t2Name) &&
          s.contains(range),
    );
  }
  await p6TapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await p6Settle(tester, c);
  expect(
    c.activeTab!.planDraft!.userLocks.single.choiceIds,
    contains(early.choiceId),
  );
  if (lockBoth) {
    expect(
      c.activeTab!.planDraft!.userLocks.single.choiceIds,
      contains(late.choiceId),
    );
  }
  return (
    env: env,
    planId: planId,
    rawChoiceId: original.actualChoiceId,
    eventId: original.eventId,
    stepId: original.stepId,
    stepQuestName: step.questName,
    stepTeamName: step.teamName,
    earlyChoiceId: early.choiceId,
    lateChoiceId: late.choiceId,
  );
}

Future<void> _selectReviewOption(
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

Future<void> _saveReview(
  WidgetTester tester,
  WorkspaceController ctrl,
  String eventId,
) async {
  await p6TapVisible(
    tester,
    find.byKey(Key('planner_execution_review_save_$eventId')),
  );
  await p6Settle(tester, ctrl);
}

List<PlanExecutionEventRecord> _rows(_Env env, String planId) =>
    env.deps.accountStore!.listExecutions(
      accountKey: env.key,
      planId: planId,
    );

int _net(List<PlanExecutionEventRecord> rows) =>
    rows.fold<int>(0, (sum, row) => sum + row.runsDelta);

List<PlanRevisionRow> _revisions(_Env env, String planId) =>
    env.deps.accountStore!
        .listPlanRevisions(accountKey: env.key, planId: planId)
        .map(
          (row) => PlanRevisionRow(
            revision: row.revision,
            meta: jsonDecode(row.inputsJson) as Map<String, Object?>,
          ),
        )
        .toList();

final class PlanRevisionRow {
  const PlanRevisionRow({required this.revision, required this.meta});
  final int revision;
  final Map<String, Object?> meta;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.509 G0: both split pieces locked settle automatically, adopt and stay stable across cold reopen',
    (tester) async {
      final h = await _prepareSplit(tester, lockBoth: true);
      var c = h.env.ctrl;
      void verify(String stage) {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(
          problem.executionSettlement!.pendingReviewEventIds,
          isEmpty,
          reason: stage,
        );
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
        expect(c.activeUnreconciledExecutionEventIds, isEmpty, reason: stage);
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 1, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[0, 0], reason: stage);
        final rows = _rows(h.env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
        expect(c.adoptActivePlan(), isTrue, reason: stage);
      }

      verify('live');
      await h.env.cold(tester);
      c = h.env.ctrl;
      verify('cold');
      await h.env.finish(tester);
    },
  );

  testWidgets(
    'P4.509 G1 early: pending blocks adoption and writes, cancel keeps review, confirm early persists through save, cold reopen and single revert',
    (tester) async {
      final h = await _prepareSplit(tester, lockBoth: false);
      var c = h.env.ctrl;
      void verifyPending(String stage) {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        expect(
          problem.hardConstraintError?.causeCode,
          'optimizer.execution_attribution_review_required',
          reason: stage,
        );
        expect(
          c.activeUnreconciledExecutionEventIds,
          <String>[h.eventId],
          reason: stage,
        );
        final reviews = c.activeLegacyExecutionReviews;
        expect(reviews, hasLength(1), reason: stage);
        expect(reviews.single.choices, hasLength(2), reason: stage);
        expect(
          reviews.single.choices.map((choice) => choice.label).join('\n'),
          allOf(contains(p6EarlyRangeLabel), contains(p6LateRangeLabel)),
          reason: stage,
        );
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 0, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[1, 1], reason: stage);
        final rows = _rows(h.env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
        expect(c.adoptActivePlan(), isFalse, reason: stage);
      }

      verifyPending('before-confirm');
      final blockedWrite = await tester.runAsync(() async {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        final op = c.allocateExecutionOperationId();
        return c.recordActivePlanProgress(
          operationId: op,
          stepId: h.stepId,
          runsDelta: 1,
          actualChoiceId: h.earlyChoiceId,
          planRevision: problem.planRevision,
        );
      });
      expect(blockedWrite, isFalse);
      expect(_rows(h.env, h.planId), hasLength(1));

      await _selectReviewOption(tester, h.eventId, p6EarlyRangeLabel);
      await p6TapVisible(
        tester,
        find.byKey(Key('planner_execution_review_cancel_${h.eventId}')),
      );
      await p6Settle(tester, c);
      expect(
        find.byKey(Key('planner_execution_review_message_${h.eventId}')),
        findsOneWidget,
      );
      verifyPending('after-cancel');

      await _selectReviewOption(tester, h.eventId, p6EarlyRangeLabel);
      await _saveReview(tester, c, h.eventId);
      void verifyConfirmed(String stage) {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(
          problem.executionSettlement!.pendingReviewEventIds,
          isEmpty,
          reason: stage,
        );
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
        expect(c.activeUnreconciledExecutionEventIds, isEmpty, reason: stage);
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 1, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[0, 0], reason: stage);
        final rows = _rows(h.env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
        final evidence = c
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId[h.eventId]!;
        expect(evidence.sourceChoiceId, h.rawChoiceId, reason: stage);
        expect(
          evidence.possibleChoiceIds,
          <String>[h.earlyChoiceId, h.lateChoiceId]..sort(),
          reason: stage,
        );
        expect(evidence.confirmedChoiceId, h.earlyChoiceId, reason: stage);
        expect(c.adoptActivePlan(), isTrue, reason: stage);
        final payload = c.activeTab!.evaluation!.solverPayload;
        if (payload != null) {
          final extraEarly = payload.stepBreakdowns
              .where((step) => step.choiceId == h.earlyChoiceId)
              .fold<int>(0, (sum, step) => sum + step.runs);
          expect(extraEarly, 0, reason: stage);
        }
      }

      verifyConfirmed('after-confirm-early');
      await h.env.cold(tester);
      c = h.env.ctrl;
      verifyConfirmed('after-cold');

      final revisionsBeforeUndo = _revisions(h.env, h.planId).length;
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_revert_progress_button')),
      );
      await p6WaitCompleted(tester, c, 0);
      await p6Settle(tester, c);
      void verifyUndone(String stage) {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(c.activePlanCompletedRuns, 0, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 0, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[1, 1], reason: stage);
        final rows = _rows(h.env, h.planId);
        expect(rows, hasLength(2), reason: stage);
        expect(_net(rows), 0, reason: stage);
        expect(rows.first.actualChoiceId, h.rawChoiceId, reason: stage);
        expect(rows.where((row) => row.runsDelta < 0), hasLength(1));
        expect(
          c.activeTab!.planDraft!
              .executionChoiceEvidenceByEventId[h.eventId]!
              .confirmedChoiceId,
          h.earlyChoiceId,
          reason: stage,
        );
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
      }

      verifyUndone('after-undo');
      final rowsBeforeRetry = _rows(h.env, h.planId).length;
      final revisionsBeforeRetry = _revisions(h.env, h.planId).length;
      final secondUndo = await tester.runAsync(
        () => c.revertLastActivePlanProgress(),
      );
      expect(secondUndo, isFalse);
      expect(_rows(h.env, h.planId), hasLength(rowsBeforeRetry));
      expect(_revisions(h.env, h.planId), hasLength(revisionsBeforeRetry));
      expect(revisionsBeforeUndo, greaterThan(0));

      await h.env.cold(tester);
      c = h.env.ctrl;
      verifyUndone('after-undo-cold');
      final thirdUndo = await tester.runAsync(
        () => c.revertLastActivePlanProgress(),
      );
      expect(thirdUndo, isFalse);
      expect(_rows(h.env, h.planId), hasLength(2));
      await h.env.finish(tester);
    },
  );

  testWidgets(
    'P4.509 G1 late: confirming the outside-lock later piece clears review, counts zero on the early lock and keeps 1..1 without forcing adoption',
    (tester) async {
      final h = await _prepareSplit(tester, lockBoth: false);
      var c = h.env.ctrl;
      await _selectReviewOption(tester, h.eventId, p6LateRangeLabel);
      await _saveReview(tester, c, h.eventId);
      void verifyLate(String stage) {
        final problem = c.plannerProblemForAccount(h.env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(
          problem.executionSettlement!.pendingReviewEventIds,
          isEmpty,
          reason: stage,
        );
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 0, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[1, 1], reason: stage);
        final rows = _rows(h.env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
        final evidence = c
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId[h.eventId]!;
        expect(evidence.confirmedChoiceId, h.lateChoiceId, reason: stage);
        final payload = c.activeTab!.evaluation!.solverPayload;
        if (payload != null) {
          final lateWindow = PlannerChoiceIdentity.windowIdFromChoiceId(
            h.lateChoiceId,
          );
          for (final step in payload.stepBreakdowns.where(
            (step) => step.choiceId == h.lateChoiceId,
          )) {
            expect(step.windowId, lateWindow, reason: stage);
          }
        }
      }

      verifyLate('after-confirm-late');
      await h.env.cold(tester);
      c = h.env.ctrl;
      verifyLate('after-cold');
      await h.env.finish(tester);
    },
  );

  testWidgets(
    'P4.509 G1 expired: an expired earlier piece stays a factual review option and late confirmation settles only after explicit choice',
    (tester) async {
      p6BothDrops = true;
      p6ClosingQuest = false;
      addTearDown(() {
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      final env = _wrapEnv(built);
      addTearDown(env.disposeDepsOnce);
      var c = env.ctrl;
      final planId = c.activeTab!.key.instanceUuid;
      await _flipB(tester, env, false);
      final onlyA = c.plannerProblemForAccount(env.key)!;
      expect(onlyA.request.windows, hasLength(1));
      final steps = c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final step = steps.singleWhere(
        (s) => s.questId == '910101' && s.teamName == env.t2Name,
      );
      expect(step.windowLabel, contains(_wholeRange));
      await p6RecordViaUi(
        tester,
        c,
        stepIndex: steps.indexOf(step),
        questName: step.questName,
        teamName: step.teamName,
        runs: 1,
        expectedCompleted: 1,
      );
      final original = env.deps.accountStore!
          .listExecutions(accountKey: env.key, planId: planId)
          .single;
      final rawChoiceId = original.actualChoiceId;
      // Move past the early split boundary, then select B: the early piece is
      // expired and cannot be a current solver choice anymore.
      p6ProbeNow = DateTime.utc(2026, 12, 10, 2);
      await _flipB(tester, env, true);
      final problem = c.plannerProblemForAccount(env.key)!;
      final aChoices = plannerLegalChoiceOptions(problem)
          .where(
            (o) =>
                o.questId == '910101' &&
                problem.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .toList();
      expect(aChoices, hasLength(1));
      final lateChoiceId = aChoices.single.choiceId;
      expect(aChoices.single.groupLabel, contains(p6LateRangeLabel));
      await p6Enter(tester, 'planner_lock_id_field', 'newA');
      await p6Enter(tester, 'planner_lock_min_field', '1');
      await p6Enter(tester, 'planner_lock_max_field', '1');
      await p6SelectLockChoiceByVisibleGroup(
        tester,
        (s) =>
            s.startsWith('A关卡') &&
            s.contains(env.t2Name) &&
            s.contains(p6LateRangeLabel),
      );
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await p6Settle(tester, c);
      final before = c.plannerProblemForAccount(env.key)!;
      expect(
        before.hardConstraintError?.causeCode,
        'optimizer.execution_attribution_review_required',
      );
      expect(c.activeUnreconciledExecutionEventIds, <String>[
        original.eventId,
      ]);
      final reviews = c.activeLegacyExecutionReviews;
      expect(reviews, hasLength(1));
      expect(reviews.single.choices, hasLength(2));
      final labels = reviews.single.choices
          .map((choice) => choice.label)
          .join('\n');
      expect(labels, contains(p6EarlyRangeLabel));
      expect(labels, contains(p6LateRangeLabel));
      final earlyCandidate = reviews.single.choices.singleWhere(
        (choice) => choice.label.contains(p6EarlyRangeLabel),
      );
      expect(earlyCandidate.choiceId, isNot(lateChoiceId));
      expect(
        PlannerWindowIdentity.labelForChoiceWindow(earlyCandidate.choiceId),
        contains(p6EarlyRangeLabel),
      );
      expect(c.activeCompletedRunsByLockId['newA'], 0);
      expect(c.activePlanCompletedRuns, 1);
      expect(c.adoptActivePlan(), isFalse);
      final lockBefore = before.request.locks.single;
      expect(<int?>[lockBefore.min, lockBefore.max], <int?>[1, 1]);

      await _selectReviewOption(
        tester,
        original.eventId,
        p6LateRangeLabel,
      );
      await _saveReview(tester, c, original.eventId);
      final after = c.plannerProblemForAccount(env.key)!;
      expect(after.hardConstraintError, isNull);
      expect(after.executionSettlement!.pendingReviewEventIds, isEmpty);
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(c.activeCompletedRunsByLockId['newA'], 1);
      expect(c.activePlanCompletedRuns, 1);
      final lockAfter = after.request.locks.single;
      expect(<int?>[lockAfter.min, lockAfter.max], <int?>[0, 0]);
      final rows = _rows(env, planId);
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, rawChoiceId);
      final evidence = c
          .activeTab!
          .planDraft!
          .executionChoiceEvidenceByEventId[original.eventId]!;
      expect(evidence.confirmedChoiceId, lateChoiceId);
      expect(evidence.possibleChoiceIds, hasLength(2));

      await env.cold(tester);
      c = env.ctrl;
      final cold = c.plannerProblemForAccount(env.key)!;
      expect(cold.hardConstraintError, isNull);
      expect(c.activePlanCompletedRuns, 1);
      expect(c.activeCompletedRunsByLockId['newA'], 1);
      expect(
        <int?>[
          cold.request.locks.single.min,
          cold.request.locks.single.max,
        ],
        <int?>[0, 0],
      );
      expect(_rows(env, planId), hasLength(1));
      await env.finish(tester);
    },
  );

  for (final sameId in <bool>[false, true]) {
    final tag = sameId ? 'G3 shared event id' : 'G2 distinct event ids';
    testWidgets(
      'P4.509 $tag: stored rows in different steps count independently and do not adopt an extra locked B run',
      (tester) async {
        p6BothDrops = false;
        p6ClosingQuest = false;
        addTearDown(() {
          p6BothDrops = false;
          p6ClosingQuest = false;
        });
        p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
        final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
        final env = _wrapEnv(built);
        addTearDown(env.disposeDepsOnce);
        var c = env.ctrl;
        final planId = c.activeTab!.key.instanceUuid;
        await p6CreateLockThroughVisibleGroup(
          tester,
          c,
          lockId: 'Bcap',
          minRuns: '1',
          maxRuns: '1',
          label: 'B一次',
          matchesGroup: (s) =>
              s.startsWith('B关卡') && s.contains(p6LateRangeLabel),
        );
        final problem = c.plannerProblemForAccount(env.key)!;
        final options = plannerLegalChoiceOptions(problem);
        final a = options.singleWhere(
          (o) =>
              o.questId == '910101' &&
              problem.choiceFormationById[o.choiceId]!.templateName ==
                  env.t2Name,
        );
        final b = options.singleWhere((o) => o.questId == '920201');
        expect(problem.request.locks.single.choices, <String>[b.choiceId]);
        for (final i in <int>[0, 1]) {
          expect(
            env.deps.accountStore!.recordExecution(
              event: PlanExecutionEventRecord(
                accountKey: env.key,
                planId: planId,
                stepId: 'step_$i',
                eventId: sameId ? 'old_shared' : 'old_$i',
                runsDelta: 1,
                recordedAtUtc: p6ProbeNow.subtract(
                  Duration(minutes: 10 - i),
                ),
                planRevision: problem.planRevision,
                actualChoiceId: i == 0 ? a.choiceId : b.choiceId,
                applicableLockIds: i == 0
                    ? const <String>[]
                    : const <String>['Bcap'],
              ),
              requestContext: RequestContext(
                accountKey: env.key,
                planId: planId,
                requestId: 900811 + i,
              ),
            ),
            isTrue,
          );
        }
        expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async => env.disposeDepsOnce());
        final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
        env.deps = reopened.deps;
        env.ctrl = reopened.ctrl;
        c = env.ctrl;
        final h = _Env(
          dir: env.dir,
          deps: env.deps,
          ctrl: c,
          key: env.key,
          t1Name: env.t1Name,
          t2Name: env.t2Name,
        );
        void verify(String stage) {
          final rows = _rows(h, planId);
          expect(rows, hasLength(2), reason: stage);
          expect(_net(rows), 2, reason: stage);
          expect(c.activePlanCompletedRuns, 2, reason: stage);
          expect(c.activeCompletedRunsByLockId['Bcap'], 1, reason: stage);
          final q = c.plannerProblemForAccount(env.key)!;
          final lock = q.request.locks.single;
          expect(<int?>[lock.min, lock.max], <int?>[0, 0], reason: stage);
          expect(q.hardConstraintError, isNull, reason: stage);
          final payload = c.activeTab!.evaluation!.solverPayload;
          final extraB = payload == null
              ? 0
              : p6RunsOf(payload.stepBreakdowns, '920201', env.t1Name);
          debugPrintSynchronously(
            'P4.509 G2/G3 $sameId $stage rows=${rows.length} net=${_net(rows)} total=${c.activePlanCompletedRuns} Bdone=${c.activeCompletedRunsByLockId['Bcap']} Brequest=${lock.min}..${lock.max} extraB=$extraB adopt=${c.adoptActivePlan()}',
          );
          expect(c.adoptActivePlan(), isFalse, reason: stage);
          expect(extraB, 0, reason: stage);
        }

        verify('live');
        if (sameId) {
          final revisionsBefore = _revisions(h, planId).length;
          final undone = await tester.runAsync(
            () => c.revertLastActivePlanProgress(stepId: 'step_1'),
          );
          expect(undone, isTrue);
          await tester.pump();
          await p6Settle(tester, c);
          final rows = _rows(h, planId);
          expect(rows, hasLength(3), reason: 'one compensating row for step_1');
          expect(_net(rows), 1, reason: 'only the step_1 execution is undone');
          expect(
            rows.where(
              (row) => row.stepId == 'step_0' && row.runsDelta == 1,
            ),
            hasLength(1),
          );
          expect(c.activePlanCompletedRuns, 1);
          expect(c.activeCompletedRunsByLockId['Bcap'], 0);
          final q = c.plannerProblemForAccount(env.key)!;
          final lock = q.request.locks.single;
          expect(<int?>[lock.min, lock.max], <int?>[1, 1]);
          final revisionsAfterUndo = _revisions(h, planId).length;
          expect(revisionsAfterUndo, revisionsBefore + 1);
          final duplicateUndo = await tester.runAsync(
            () => c.revertLastActivePlanProgress(stepId: 'step_1'),
          );
          expect(duplicateUndo, isFalse);
          expect(_rows(h, planId), hasLength(3));
          expect(_revisions(h, planId), hasLength(revisionsAfterUndo));
          await h.cold(tester);
          c = h.ctrl;
          expect(_rows(h, planId), hasLength(3));
          expect(_net(_rows(h, planId)), 1);
          expect(c.activeCompletedRunsByLockId['Bcap'], 0);
          final coldQ = c.plannerProblemForAccount(env.key)!;
          expect(
            <int?>[
              coldQ.request.locks.single.min,
              coldQ.request.locks.single.max,
            ],
            <int?>[1, 1],
          );
          final duplicateCold = await tester.runAsync(
            () => c.revertLastActivePlanProgress(stepId: 'step_1'),
          );
          expect(duplicateCold, isFalse);
          expect(_rows(h, planId), hasLength(3));
        } else {
          await h.cold(tester);
          c = h.ctrl;
          verify('cold');
        }
        await h.finish(tester);
      },
    );
  }

  testWidgets(
    'P4.509 G3 compatibility: old bare event-id evidence on two steps keeps only the affected lock under review and resolves via a structured confirmation',
    (tester) async {
      p6BothDrops = false;
      p6ClosingQuest = false;
      addTearDown(() {
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      final env = _wrapEnv(built);
      addTearDown(env.disposeDepsOnce);
      var c = env.ctrl;
      final planId = c.activeTab!.key.instanceUuid;
      await p6CreateLockThroughVisibleGroup(
        tester,
        c,
        lockId: 'Bcap',
        minRuns: '1',
        maxRuns: '1',
        label: 'B一次',
        matchesGroup: (s) =>
            s.startsWith('B关卡') && s.contains(p6LateRangeLabel),
      );
      final problem = c.plannerProblemForAccount(env.key)!;
      final options = plannerLegalChoiceOptions(problem);
      final a = options.singleWhere(
        (o) =>
            o.questId == '910101' &&
            problem.choiceFormationById[o.choiceId]!.templateName ==
                env.t2Name,
      );
      final b = options.singleWhere((o) => o.questId == '920201');
      for (final i in <int>[0, 1]) {
        expect(
          env.deps.accountStore!.recordExecution(
            event: PlanExecutionEventRecord(
              accountKey: env.key,
              planId: planId,
              stepId: 'step_$i',
              eventId: 'old_shared',
              runsDelta: 1,
              recordedAtUtc: p6ProbeNow.subtract(
                Duration(minutes: 10 - i),
              ),
              planRevision: problem.planRevision,
              actualChoiceId: i == 0 ? a.choiceId : b.choiceId,
              applicableLockIds: i == 0
                  ? const <String>[]
                  : const <String>['Bcap'],
            ),
            requestContext: RequestContext(
              accountKey: env.key,
              planId: planId,
              requestId: 900821 + i,
            ),
          ),
          isTrue,
        );
      }
      await tester.runAsync(
        () => c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            executionChoiceEvidenceByEventId:
                <String, PlannerExecutionChoicesEvidence>{
                  'old_shared': PlannerExecutionChoicesEvidence(
                    sourceChoiceId: a.choiceId,
                    possibleChoiceIds: <String>[a.choiceId, b.choiceId],
                    confirmedChoiceId: a.choiceId,
                  ),
                },
          ),
        ),
      );
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => env.disposeDepsOnce());
      final reopened = await p6ReopenSameDb(tester, env.dir, env.key);
      env.deps = reopened.deps;
      env.ctrl = reopened.ctrl;
      c = env.ctrl;
      final h = _Env(
        dir: env.dir,
        deps: env.deps,
        ctrl: c,
        key: env.key,
        t1Name: env.t1Name,
        t2Name: env.t2Name,
      );
      final before = c.plannerProblemForAccount(env.key)!;
      expect(
        before.hardConstraintError?.causeCode,
        'optimizer.execution_attribution_review_required',
      );
      expect(_rows(h, planId), hasLength(2));
      expect(c.activeCompletedRunsByLockId['Bcap'], 0);
      final lockBefore = before.request.locks.single;
      expect(<int?>[lockBefore.min, lockBefore.max], <int?>[1, 1]);
      expect(c.adoptActivePlan(), isFalse);
      final reviews = c.activeLegacyExecutionReviews;
      expect(reviews, hasLength(1));
      final review = reviews.single;
      expect(review.stepId, 'step_1');
      expect(review.eventId, 'old_shared');
      expect(
        review.uiKey,
        PlannerExecutionKeys.encode('step_1', 'old_shared'),
      );
      expect(review.choices, hasLength(1));
      expect(review.choices.single.choiceId, b.choiceId);
      expect(before.executionSettlement!.decisionFor('step_0', 'old_shared')!
          .evidenceAmbiguous, isTrue);
      expect(before.executionSettlement!.decisionFor('step_1', 'old_shared')!
          .evidenceAmbiguous, isTrue);
      expect(
        before.executionSettlement!.decisionFor('step_0', 'old_shared')!
            .needsReview,
        isFalse,
      );
      expect(
        before.executionSettlement!.decisionFor('step_1', 'old_shared')!
            .needsReview,
        isTrue,
      );
      await p6TapVisible(
        tester,
        find.byKey(Key('planner_execution_review_choice_${review.uiKey}')),
      );
      await tester.tap(find.text(review.choices.single.label).last);
      await tester.pumpAndSettle();
      await _saveReview(tester, c, review.uiKey);
      final after = c.plannerProblemForAccount(env.key)!;
      expect(after.hardConstraintError, isNull);
      expect(after.executionSettlement!.pendingReviewEventIds, isEmpty);
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(c.activeCompletedRunsByLockId['Bcap'], 1);
      final lockAfter = after.request.locks.single;
      expect(<int?>[lockAfter.min, lockAfter.max], <int?>[0, 0]);
      expect(_rows(h, planId), hasLength(2));
      final draftEvidence =
          c.activeTab!.planDraft!.executionChoiceEvidenceByEventId;
      expect(draftEvidence['old_shared']!.confirmedChoiceId, a.choiceId);
      expect(
        draftEvidence[PlannerExecutionKeys.encode('step_1', 'old_shared')]!
            .confirmedChoiceId,
        b.choiceId,
      );
      expect(c.adoptActivePlan(), isFalse);
      await h.cold(tester);
      c = h.ctrl;
      final cold = c.plannerProblemForAccount(env.key)!;
      expect(cold.hardConstraintError, isNull);
      expect(c.activeCompletedRunsByLockId['Bcap'], 1);
      expect(
        <int?>[
          cold.request.locks.single.min,
          cold.request.locks.single.max,
        ],
        <int?>[0, 0],
      );
      expect(_rows(h, planId), hasLength(2));
      await h.finish(tester);
    },
  );

  testWidgets(
    'P4.509 G4: record, retry, revert and cold reopen keep ledger, live solve, returned replan and persisted revisions aligned',
    (tester) async {
      p6BothDrops = false;
      p6ClosingQuest = false;
      addTearDown(() {
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      final env = _wrapEnv(built);
      addTearDown(env.disposeDepsOnce);
      var c = env.ctrl;
      final planId = c.activeTab!.key.instanceUuid;
      await p6CreateLockThroughVisibleGroup(
        tester,
        c,
        lockId: 'capA',
        minRuns: '1',
        maxRuns: '1',
        label: 'A一次',
        matchesGroup: (s) =>
            s.startsWith('A关卡') &&
            s.contains(env.t2Name) &&
            s.contains(p6LateRangeLabel),
      );
      final steps = c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final step = steps.singleWhere(
        (s) => s.questId == '910101' && s.teamName == env.t2Name,
      );
      bool verify(String stage, int expectedPortable) {
        final live = c.plannerProblemForAccount(env.key)!;
        final latest = c.lastReplanCompilation!;
        expect(live.planRevision, latest.planRevision, reason: stage);
        final rows = _rows(env, planId);
        final dbNet = _net(rows);
        final rev = _revisions(env, planId).singleWhere(
          (row) => row.revision == latest.planRevision,
        );
        final savedLocks = (rev.meta['completedRunsByLockId'] as Map)
            .cast<String, Object?>();
        final savedLock = savedLocks['capA'];
        final done = c.activeCompletedRunsByLockId['capA'];
        final actual = live.request.locks.single;
        final compiled = latest.replannedRequest.locks.single;
        final payload = c.activeTab!.evaluation?.solverPayload;
        final planRuns = payload == null
            ? -1
            : p6RunsOf(payload.stepBreakdowns, '910101', env.t2Name);
        debugPrintSynchronously(
          'P4.509 G4 $stage v${rev.revision}: net=$dbNet done=$done actual=${actual.min}..${actual.max} A_T2=$planRuns lastReplan=${compiled.min}..${compiled.max} savedTotal=${rev.meta['completedRuns']} savedLock=$savedLock',
        );
        expect(dbNet, expectedPortable, reason: stage);
        expect(done, expectedPortable, reason: stage);
        expect(
          <int?>[actual.min, actual.max],
          <int?>[1 - expectedPortable, 1 - expectedPortable],
          reason: stage,
        );
        expect(
          <int?>[compiled.min, compiled.max],
          <int?>[actual.min, actual.max],
          reason: stage,
        );
        expect(
          planRuns,
          payload == null ? -1 : 1 - expectedPortable,
          reason: stage,
        );
        return savedLock == expectedPortable &&
            rev.meta['completedRuns'] == expectedPortable;
      }

      await p6RecordViaUi(
        tester,
        c,
        stepIndex: steps.indexOf(step),
        questName: step.questName,
        teamName: step.teamName,
        runs: 1,
        expectedCompleted: 1,
      );
      final post = verify('post-record', 1);
      final eventsAfterRecord = _rows(env, planId);
      expect(eventsAfterRecord, hasLength(1));
      final revsAfterRecord = _revisions(env, planId).length;
      final retry = await tester.runAsync(
        () => c.recordActivePlanProgress(
          operationId: eventsAfterRecord.single.eventId,
          stepId: eventsAfterRecord.single.stepId,
          runsDelta: eventsAfterRecord.single.runsDelta,
          actualChoiceId: eventsAfterRecord.single.actualChoiceId,
          applicableLockIds: eventsAfterRecord.single.applicableLockIds,
          planRevision: eventsAfterRecord.single.planRevision,
        ),
      );
      expect(retry, isFalse);
      expect(_rows(env, planId), hasLength(1));
      expect(_revisions(env, planId), hasLength(revsAfterRecord));
      final postAfterRetry = verify('post-record-retry', 1);

      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_revert_progress_button')),
      );
      await p6WaitCompleted(tester, c, 0);
      await p6Settle(tester, c);
      final undone = verify('post-undo', 0);
      final revsAfterUndo = _revisions(env, planId);
      expect(revsAfterUndo, hasLength(revsAfterRecord + 1));
      final rowsAfterUndo = _rows(env, planId);
      final retryUndo = await tester.runAsync(
        () => c.revertLastActivePlanProgress(),
      );
      expect(retryUndo, isFalse);
      expect(_rows(env, planId), hasLength(rowsAfterUndo.length));
      expect(_revisions(env, planId), hasLength(revsAfterUndo.length));

      final recordedRevision = revsAfterUndo
          .singleWhere((row) => row.revision == revsAfterUndo[revsAfterUndo.length - 2].revision)
          .revision;
      expect(recordedRevision, lessThan(revsAfterUndo.last.revision));
      final beforeCold = <({int revision, Object? lock, Object? total})>[
        for (final row in revsAfterUndo)
          (
            revision: row.revision,
            lock: (row.meta['completedRunsByLockId'] as Map)['capA'],
            total: row.meta['completedRuns'],
          ),
      ];
      expect(<Object?>[post, postAfterRetry, undone], <Object?>[
        true,
        true,
        true,
      ]);
      await env.cold(tester);
      c = env.ctrl;
      final coldRevs = _revisions(env, planId);
      expect(coldRevs, hasLength(beforeCold.length));
      for (var i = 0; i < coldRevs.length; i++) {
        expect(coldRevs[i].revision, beforeCold[i].revision);
        expect(
          (coldRevs[i].meta['completedRunsByLockId'] as Map)['capA'],
          beforeCold[i].lock,
        );
        expect(coldRevs[i].meta['completedRuns'], beforeCold[i].total);
      }
      expect(_rows(env, planId), hasLength(2));
      expect(_net(_rows(env, planId)), 0);
      expect(c.activeCompletedRunsByLockId['capA'], 0);
      final coldProblem = c.plannerProblemForAccount(env.key)!;
      expect(
        <int?>[
          coldProblem.request.locks.single.min,
          coldProblem.request.locks.single.max,
        ],
        <int?>[1, 1],
      );
      await env.finish(tester);
    },
  );

  test('P4.509 G3 settlement layer: reversed event order, independent revocation and duplicate revert protection',
      () {
    const earlyWindow = 'w2_cn_1796083200000_1796688000000';
    const lateWindow = 'w2_cn_1796688000000_1797292800000';
    String choose({
      required String window,
      required String event,
      required String quest,
      required String template,
    }) => PlannerChoiceIdentity.stableId(
      windowId: window,
      eventId: event,
      questId: quest,
      phase: 1,
      enemyVersion: 'default',
      templateId: template,
      templateRevision: 1,
      formationFingerprint: 'cfg',
      teaBatchId: null,
      teaMultiplier: 0,
    );

    final a = choose(
      window: earlyWindow,
      event: '8001',
      quest: '910101',
      template: 'tplA',
    );
    final b = choose(
      window: lateWindow,
      event: '8002',
      quest: '920201',
      template: 'tplB',
    );
    final aLock = RunLockSpec(
      lockId: 'lockA',
      choiceIds: <String>[a],
      minTotalRuns: 1,
      maxTotalRuns: 1,
    );
    final bLock = RunLockSpec(
      lockId: 'lockB',
      choiceIds: <String>[b],
      minTotalRuns: 1,
      maxTotalRuns: 1,
    );
    final accountKey = AccountKey('synthetic-p4509');
    final base = DateTime.utc(2026, 12, 8, 2);
    ExecutionProgressEvent row({
      required String step,
      required String eventId,
      required int delta,
      required String choice,
      String? revertedEventId,
      int minute = 0,
    }) => ExecutionProgressEvent(
      accountKey: accountKey,
      planId: 'plan-p4509',
      stepId: step,
      eventId: eventId,
      runsDelta: delta,
      recordedAtUtc: base.add(Duration(minutes: minute)),
      revertedEventId: revertedEventId,
      actualChoiceId: choice,
    );
    final events = <ExecutionProgressEvent>[
      row(step: 'step_0', eventId: 'old_shared', delta: 1, choice: a),
      row(step: 'step_1', eventId: 'old_shared', delta: 1, choice: b),
    ];
    for (final ordered in <List<ExecutionProgressEvent>>[
      events,
      events.reversed.toList(),
    ]) {
      final settled = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[aLock, bLock],
        events: ordered,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(settled.completedByLockId['lockA'], 1);
      expect(settled.completedByLockId['lockB'], 1);
      expect(
        settled.decisionFor('step_0', 'old_shared')!.byLockId['lockA'],
        PlannerExecutionLockCoverage.covered,
      );
      expect(
        settled.decisionFor('step_0', 'old_shared')!.byLockId['lockB'],
        PlannerExecutionLockCoverage.notCovered,
      );
      expect(
        settled.decisionFor('step_1', 'old_shared')!.byLockId['lockB'],
        PlannerExecutionLockCoverage.covered,
      );
      expect(
        settled.decisionFor('step_1', 'old_shared')!.byLockId['lockA'],
        PlannerExecutionLockCoverage.notCovered,
      );
      expect(settled.decisionsByEventId.containsKey('old_shared'), isFalse);
      expect(settled.pendingReviewEventIds, isEmpty);
    }

    for (final undoStep in <String>['step_0', 'step_1']) {
      final withRevert = <ExecutionProgressEvent>[
        ...events,
        row(
          step: undoStep,
          eventId: 'revert_shared_1',
          delta: -1,
          choice: undoStep == 'step_0' ? a : b,
          revertedEventId: 'old_shared',
          minute: 1,
        ),
      ];
      final settled = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[aLock, bLock],
        events: withRevert.reversed.toList(),
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(
        settled.completedByLockId['lockA'],
        undoStep == 'step_0' ? 0 : 1,
      );
      expect(
        settled.completedByLockId['lockB'],
        undoStep == 'step_1' ? 0 : 1,
      );
      expect(settled.pendingReviewEventIds, isEmpty);
    }

    // Two B executions; reverting one and repeating the same compensating
    // revert may subtract only once, leaving one completed B run.
    final bLockWhole = RunLockSpec(
      lockId: 'lockWholeB',
      choiceIds: <String>[b],
      minTotalRuns: 0,
      maxTotalRuns: 10,
    );
    final multi = <ExecutionProgressEvent>[
      row(step: 'step_0', eventId: 'old_shared', delta: 1, choice: a),
      row(step: 'step_1', eventId: 'old_shared', delta: 1, choice: b),
      row(step: 'step_2', eventId: 'second_b', delta: 1, choice: b),
      row(
        step: 'step_1',
        eventId: 'revert_one',
        delta: -1,
        choice: b,
        revertedEventId: 'old_shared',
        minute: 2,
      ),
      row(
        step: 'step_1',
        eventId: 'revert_one_retry',
        delta: -1,
        choice: b,
        revertedEventId: 'old_shared',
        minute: 3,
      ),
    ];
    for (final ordered in <List<ExecutionProgressEvent>>[
      multi,
      multi.reversed.toList(),
    ]) {
      final settled = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[
          aLock,
          bLockWhole,
        ],
        events: ordered,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(settled.completedByLockId['lockWholeB'], 1);
      expect(settled.completedByLockId['lockA'], 1);
    }
  });

  test('P4.509 G3 old bare-event-id evidence is never given to the first row or copied to both, and can be resolved per step',
      () {
    const earlyWindow = 'w2_cn_1796083200000_1796688000000';
    const lateWindow = 'w2_cn_1796688000000_1797292800000';
    String choose({
      required String window,
      required String event,
      required String quest,
      required String template,
    }) => PlannerChoiceIdentity.stableId(
      windowId: window,
      eventId: event,
      questId: quest,
      phase: 1,
      enemyVersion: 'default',
      templateId: template,
      templateRevision: 1,
      formationFingerprint: 'cfg',
      teaBatchId: null,
      teaMultiplier: 0,
    );

    final a = choose(
      window: earlyWindow,
      event: '8001',
      quest: '910101',
      template: 'tplA',
    );
    final b = choose(
      window: lateWindow,
      event: '8002',
      quest: '920201',
      template: 'tplB',
    );
    final locks = <RunLockSpec>[
      RunLockSpec(
        lockId: 'lockA',
        choiceIds: <String>[a],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      RunLockSpec(
        lockId: 'lockB',
        choiceIds: <String>[b],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
    ];
    final accountKey = AccountKey('synthetic-p4509-amb');
    final recordedAt = DateTime.utc(2026, 12, 8, 2);
    final events = <ExecutionProgressEvent>[
      ExecutionProgressEvent(
        accountKey: accountKey,
        planId: 'plan-amb',
        stepId: 'step_0',
        eventId: 'old_shared',
        runsDelta: 1,
        recordedAtUtc: recordedAt,
        actualChoiceId: a,
      ),
      ExecutionProgressEvent(
        accountKey: accountKey,
        planId: 'plan-amb',
        stepId: 'step_1',
        eventId: 'old_shared',
        runsDelta: 1,
        recordedAtUtc: recordedAt.add(const Duration(seconds: 1)),
        actualChoiceId: b,
      ),
    ];
    // One old single-key entry cannot say which step's execution it was
    // about. It must not be applied to the first row, copied to both, or
    // silently discarded.
    final oldPlain = <String, PlannerExecutionChoicesEvidence>{
      'old_shared': PlannerExecutionChoicesEvidence(
        sourceChoiceId: a,
        possibleChoiceIds: <String>[a, b],
        confirmedChoiceId: a,
      ),
    };
    final ambiguous = PlannerLockAccounting.settle(
      locks: locks,
      events: events,
      evidenceByEventId: oldPlain,
    );
    expect(ambiguous.completedByLockId['lockA'], 0);
    expect(ambiguous.completedByLockId['lockB'], 0);
    expect(ambiguous.decisionsByEventId.containsKey('old_shared'), isFalse);
    expect(ambiguous.evidenceByEventId.containsKey('old_shared'), isFalse);
    expect(
      ambiguous.decisionFor('step_0', 'old_shared')!.evidenceAmbiguous,
      isTrue,
    );
    expect(
      ambiguous.decisionFor('step_1', 'old_shared')!.evidenceAmbiguous,
      isTrue,
    );
    expect(
      ambiguous.pendingReviewExecutionKeys,
      contains(PlannerExecutionKeys.encode('step_0', 'old_shared')),
    );
    expect(
      ambiguous.pendingReviewExecutionKeys,
      contains(PlannerExecutionKeys.encode('step_1', 'old_shared')),
    );

    // Confirming one exact step adds a structured entry. That row's lock is
    // settled; the other colliding row remains under review, unaffected.
    final oneResolvedEvidence =
        <String, PlannerExecutionChoicesEvidence>{
          ...oldPlain,
          PlannerExecutionKeys.encode('step_1', 'old_shared'):
              PlannerExecutionChoicesEvidence(
                sourceChoiceId: b,
                possibleChoiceIds: <String>[a, b],
                confirmedChoiceId: b,
              ),
        };
    final oneResolved = PlannerLockAccounting.settle(
      locks: locks,
      events: events.reversed.toList(),
      evidenceByEventId: oneResolvedEvidence,
    );
    expect(oneResolved.completedByLockId['lockA'], 0);
    expect(oneResolved.completedByLockId['lockB'], 1);
    expect(
      oneResolved.pendingReviewExecutionKeys,
      <String>[PlannerExecutionKeys.encode('step_0', 'old_shared')],
    );
    expect(
      oneResolved.decisionFor('step_1', 'old_shared')!.evidenceAmbiguous,
      isFalse,
    );
    expect(
      oneResolved.decisionFor('step_0', 'old_shared')!.evidenceAmbiguous,
      isTrue,
    );

    final bothResolved = PlannerLockAccounting.settle(
      locks: locks,
      events: events,
      evidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
        ...oneResolvedEvidence,
        PlannerExecutionKeys.encode('step_0', 'old_shared'):
            PlannerExecutionChoicesEvidence(
              sourceChoiceId: a,
              possibleChoiceIds: <String>[a, b],
              confirmedChoiceId: a,
            ),
      },
    );
    expect(bothResolved.completedByLockId['lockA'], 1);
    expect(bothResolved.completedByLockId['lockB'], 1);
    expect(bothResolved.pendingReviewEventIds, isEmpty);
  });
}
