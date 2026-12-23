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
const String _firstRange = '2026-12-01 08:00–2026-12-07 08:00';
const String _middleRange = '2026-12-07 08:00–2026-12-08 08:00';
const String _reviewPanelKey = 'planner_legacy_execution_review_panel';
const String _pendingWarningKey = 'planner_lock_pending_review';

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

final class _Split {
  _Split({
    required this.env,
    required this.planId,
    required this.rawChoiceId,
    required this.eventId,
    required this.stepId,
    required this.earlyChoiceId,
    required this.lateChoiceId,
  });

  final _Env env;
  final String planId;
  final String rawChoiceId;
  final String eventId;
  final String stepId;
  final String earlyChoiceId;
  final String lateChoiceId;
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

Future<void> _flipEvent(
  WidgetTester tester,
  _Env env,
  String eventId,
  bool selected,
) async {
  final c = env.ctrl;
  await p6TapVisible(tester, find.byKey(const Key('nav_events')));
  final box = find.byKey(Key('event_checkbox_$eventId'));
  expect(tester.widget<Checkbox>(box).value, !selected);
  await p6TapVisible(tester, box);
  expect(tester.widget<Checkbox>(box).value, selected);
  await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
  await p6Settle(tester, c);
}

Future<_Split> _prepareSplit(
  WidgetTester tester, {
  required bool withThird,
}) async {
  p6ThirdEvent = withThird;
  p6BothDrops = true;
  p6ClosingQuest = false;
  addTearDown(() {
    p6ThirdEvent = false;
    p6BothDrops = false;
    p6ClosingQuest = false;
  });
  p6ProbeNow = withThird
      ? DateTime.utc(2026, 12, 6, 10)
      : DateTime.utc(2026, 12, 7, 23, 59, 40);
  final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
  final env = _wrapEnv(built);
  addTearDown(env.disposeDepsOnce);
  final c = env.ctrl;
  final planId = c.activeTab!.key.instanceUuid;
  await _flipEvent(tester, env, '8002', false);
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
  await _flipEvent(tester, env, '8002', true);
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
  await p6SelectLockChoiceByVisibleGroup(
    tester,
    (s) =>
        s.startsWith('A关卡') &&
        s.contains(env.t2Name) &&
        s.contains(p6EarlyRangeLabel),
  );
  await p6TapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await p6Settle(tester, c);
  expect(
    c.activeTab!.planDraft!.userLocks.single.choiceIds,
    contains(early.choiceId),
  );
  return _Split(
    env: env,
    planId: planId,
    rawChoiceId: original.actualChoiceId,
    eventId: original.eventId,
    stepId: original.stepId,
    earlyChoiceId: early.choiceId,
    lateChoiceId: late.choiceId,
  );
}

List<PlanExecutionEventRecord> _rows(
  _Env env,
  String planId, {
  AccountKey? accountKey,
}) => env.deps.accountStore!
    .listExecutions(accountKey: accountKey ?? env.key, planId: planId);

int _net(List<PlanExecutionEventRecord> rows) =>
    rows.fold<int>(0, (sum, row) => sum + row.runsDelta);

List<PlanRevisionRow> _revisions(_Env env, String planId) => env.deps.accountStore!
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

Future<PlannerExecutionReviewChoice> _chooseReviewOption(
  WidgetTester tester,
  PlannerExecutionReviewItem item,
  String rangeLabel,
) async {
  final dropdown = find.byKey(
    Key('planner_execution_review_choice_${item.uiKey}'),
  );
  await p6TapVisible(tester, dropdown);
  final option = find.textContaining(rangeLabel);
  expect(option, findsWidgets);
  await tester.tap(option.last);
  await tester.pumpAndSettle();
  final selectedValue = tester
      .widget<DropdownButton<String>>(dropdown)
      .value;
  expect(selectedValue, isNotNull);
  final selected = item.choices.singleWhere(
    (choice) => choice.choiceId == selectedValue,
  );
  expect(selected.label, contains(rangeLabel));
  return selected;
}

Future<void> _saveReview(
  WidgetTester tester,
  WorkspaceController ctrl,
  PlannerExecutionReviewItem item,
) async {
  await p6TapVisible(
    tester,
    find.byKey(Key('planner_execution_review_save_${item.uiKey}')),
  );
  await p6Settle(tester, ctrl);
}

Future<void> _confirmReview(
  WidgetTester tester,
  WorkspaceController ctrl,
  String stepId,
  String rangeLabel,
) async {
  final item = ctrl.activeLegacyExecutionReviews.singleWhere(
    (row) => row.stepId == stepId,
  );
  await _chooseReviewOption(tester, item, rangeLabel);
  await _saveReview(tester, ctrl, item);
}

String? _pendingWarningText(WidgetTester tester) {
  final finder = find.byKey(const Key(_pendingWarningKey));
  if (finder.evaluate().isEmpty) {
    return null;
  }
  return tester.widget<Text>(finder).data;
}

Future<void> _createReviewLocksForIdentity(
  WidgetTester tester,
  _Env env,
  WorkspaceController c,
) async {
  for (final name in <String>['A', 'B']) {
    await p6CreateLockThroughVisibleGroup(
      tester,
      c,
      lockId: name,
      minRuns: '0',
      maxRuns: '2',
      label: name,
      matchesGroup: (s) =>
          s.startsWith('$name关卡') &&
          s.contains(p6LateRangeLabel) &&
          (name == 'B' || s.contains(env.t2Name)),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.510 H0/H1: toggling B keeps parent out of answers; cancel, confirm, cold reopen and undo stay consistent',
    (tester) async {
      final h = await _prepareSplit(tester, withThird: false);
      final env = h.env;
      var c = env.ctrl;
      await _flipEvent(tester, env, '8002', false);
      await _flipEvent(tester, env, '8002', true);

      var problem = c.plannerProblemForAccount(env.key)!;
      var review = c.activeLegacyExecutionReviews.single;
      var labels = review.choices.map((choice) => choice.label).toList();
      expect(labels, hasLength(2));
      expect(labels.every((label) => !label.contains(_wholeRange)), isTrue);
      expect(labels.where((label) => label.contains(p6EarlyRangeLabel)), hasLength(1));
      expect(labels.where((label) => label.contains(p6LateRangeLabel)), hasLength(1));
      expect(
        problem.hardConstraintError?.causeCode,
        'optimizer.execution_attribution_review_required',
      );
      expect(c.activePlanCompletedRuns, 1);
      expect(c.activeCompletedRunsByLockId['newA'], 0);
      expect(c.adoptActivePlan(), isFalse);
      expect(
        await tester.runAsync(
          () => c.confirmLegacyExecutionAttribution(
            stepId: h.stepId,
            eventId: h.eventId,
            choiceId: h.rawChoiceId,
          ),
        ),
        isFalse,
        reason: 'a splittable parent is an upper bound, never a final answer',
      );
      expect(_rows(env, h.planId), hasLength(1));

      await _chooseReviewOption(tester, review, p6EarlyRangeLabel);
      await p6TapVisible(
        tester,
        find.byKey(
          Key('planner_execution_review_cancel_${review.uiKey}'),
        ),
      );
      await p6Settle(tester, c);
      expect(c.activeLegacyExecutionReviews, hasLength(1));
      expect(
        c.activeTab!.planDraft!.executionChoiceEvidenceByEventId[h.eventId]!
            .confirmedChoiceId,
        isNull,
      );
      final blocked = await tester.runAsync(() async {
        final current = c.plannerProblemForAccount(env.key)!;
        final operationId = c.allocateExecutionOperationId();
        return c.recordActivePlanProgress(
          operationId: operationId,
          stepId: h.stepId,
          runsDelta: 1,
          actualChoiceId: h.earlyChoiceId,
          planRevision: current.planRevision,
        );
      });
      expect(blocked, isFalse);
      expect(_rows(env, h.planId), hasLength(1));

      await _confirmReview(tester, c, h.stepId, p6EarlyRangeLabel);
      void verifyConfirmed(String stage) {
        final current = c.plannerProblemForAccount(env.key)!;
        expect(current.hardConstraintError, isNull, reason: stage);
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['newA'], 1, reason: stage);
        final lock = current.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[0, 0], reason: stage);
        final rows = _rows(env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
        expect(c.adoptActivePlan(), isTrue, reason: stage);
      }

      verifyConfirmed('live');
      await env.cold(tester);
      c = env.ctrl;
      verifyConfirmed('cold');

      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_revert_progress_button')),
      );
      await p6WaitCompleted(tester, c, 0);
      await p6Settle(tester, c);
      final rows = _rows(env, h.planId);
      expect(rows, hasLength(2));
      expect(_net(rows), 0);
      expect(rows.first.actualChoiceId, h.rawChoiceId);
      expect(rows.where((row) => row.runsDelta < 0), hasLength(1));
      expect(c.activeCompletedRunsByLockId['newA'], 0);
      expect(c.activeLegacyExecutionReviews, isEmpty);
      await env.finish(tester);
    },
  );

  testWidgets(
    'P4.510 H1 old draft: a saved confirmed parent with preserved child evidence is recoverable after cold reopen',
    (tester) async {
      final h = await _prepareSplit(tester, withThird: false);
      final env = h.env;
      var c = env.ctrl;
      await _flipEvent(tester, env, '8002', false);
      await _flipEvent(tester, env, '8002', true);
      await tester.runAsync(
        () => c.updateActivePlanDraft((draft) {
          final existing =
              draft.executionChoiceEvidenceByEventId[h.eventId]!;
          return draft.copyWith(
            executionChoiceEvidenceByEventId:
                <String, PlannerExecutionChoicesEvidence>{
                  ...draft.executionChoiceEvidenceByEventId,
                  h.eventId: existing.copyWith(
                    possibleChoiceIds: <String>{
                      ...existing.possibleChoiceIds,
                      h.rawChoiceId,
                    },
                    confirmedChoiceId: h.rawChoiceId,
                  ),
                },
          );
        }),
      );
      await p6Settle(tester, c);
      expect(
        c.plannerProblemForAccount(env.key)!.hardConstraintError?.causeCode,
        'optimizer.execution_attribution_review_required',
      );

      await env.cold(tester);
      c = env.ctrl;
      var review = c.activeLegacyExecutionReviews.single;
      var labels = review.choices.map((choice) => choice.label).toList();
      expect(labels, hasLength(2));
      expect(labels.any((label) => label.contains(_wholeRange)), isFalse);
      expect(labels.any((label) => label.contains(p6EarlyRangeLabel)), isTrue);
      expect(labels.any((label) => label.contains(p6LateRangeLabel)), isTrue);
      expect(
        await tester.runAsync(
          () => c.confirmLegacyExecutionAttribution(
            stepId: h.stepId,
            eventId: h.eventId,
            choiceId: h.rawChoiceId,
          ),
        ),
        isFalse,
        reason: 'the old parent confirmation must not remain an idempotent success',
      );
      expect(c.activeLegacyExecutionReviews.single.stepId, h.stepId);

      await _confirmReview(tester, c, h.stepId, p6EarlyRangeLabel);
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(c.activePlanCompletedRuns, 1);
      expect(c.activeCompletedRunsByLockId['newA'], 1);
      final lock = c.plannerProblemForAccount(env.key)!.request.locks.single;
      expect(<int?>[lock.min, lock.max], <int?>[0, 0]);
      expect(c.adoptActivePlan(), isTrue);
      final rows = _rows(env, h.planId);
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, h.rawChoiceId);
      final evidence =
          c.activeTab!.planDraft!.executionChoiceEvidenceByEventId[h.eventId]!;
      expect(evidence.confirmedChoiceId, h.earlyChoiceId);

      await env.cold(tester);
      c = env.ctrl;
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(c.activeCompletedRunsByLockId['newA'], 1);
      expect(
        c.activeTab!.planDraft!.executionChoiceEvidenceByEventId[h.eventId]!
            .confirmedChoiceId,
        h.earlyChoiceId,
      );
      await env.finish(tester);
    },
  );

  testWidgets(
    'P4.510 H2: unconfirmed first-cycle evidence can lock a newly introduced atomic segment and settle/adopt',
    (tester) async {
      final h = await _prepareSplit(tester, withThird: true);
      final env = h.env;
      var c = env.ctrl;
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_newA')),
      );
      await p6Settle(tester, c);
      expect(c.activeTab!.planDraft!.userLocks, isEmpty);
      await _flipEvent(tester, env, '8003', true);
      await p6CreateLockThroughVisibleGroup(
        tester,
        c,
        lockId: 'firstOnly',
        minRuns: '1',
        maxRuns: '1',
        label: '前段第一小段',
        matchesGroup: (s) =>
            s.startsWith('A关卡') &&
            s.contains(env.t2Name) &&
            s.contains(_firstRange),
      );
      var review = c.activeLegacyExecutionReviews.single;
      final labels = review.choices.map((choice) => choice.label).toList();
      expect(labels.any((label) => label.contains(_firstRange)), isTrue);
      expect(labels.any((label) => label.contains(_wholeRange)), isFalse);
      await _confirmReview(tester, c, h.stepId, _firstRange);
      void verify(String stage) {
        final problem = c.plannerProblemForAccount(env.key)!;
        expect(problem.hardConstraintError, isNull, reason: stage);
        expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
        expect(c.activePlanCompletedRuns, 1, reason: stage);
        expect(c.activeCompletedRunsByLockId['firstOnly'], 1, reason: stage);
        final lock = problem.request.locks.single;
        expect(<int?>[lock.min, lock.max], <int?>[0, 0], reason: stage);
        expect(c.adoptActivePlan(), isTrue, reason: stage);
        final rows = _rows(env, h.planId);
        expect(rows, hasLength(1), reason: stage);
        expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
      }

      verify('live');
      await env.cold(tester);
      c = env.ctrl;
      verify('cold');
      await env.finish(tester);
    },
  );

  for (final branch in <String>['first', 'middle']) {
    testWidgets(
      'P4.510 H3 $branch: an already-confirmed parent 1-8 refines only inside 1-8 after C and settles inside/outside the lock',
      (tester) async {
        final h = await _prepareSplit(tester, withThird: true);
        final env = h.env;
        var c = env.ctrl;
        await _confirmReview(tester, c, h.stepId, p6EarlyRangeLabel);
        expect(c.activePlanCompletedRuns, 1);
        expect(c.activeCompletedRunsByLockId['newA'], 1);
        expect(c.activeLegacyExecutionReviews, isEmpty);

        await p6TapVisible(
          tester,
          find.byKey(const Key('planner_lock_delete_newA')),
        );
        await p6Settle(tester, c);
        expect(c.activeTab!.planDraft!.userLocks, isEmpty);
        await _flipEvent(tester, env, '8003', true);
        await p6CreateLockThroughVisibleGroup(
          tester,
          c,
          lockId: 'firstOnly',
          minRuns: '1',
          maxRuns: '1',
          label: '前段第一小段',
          matchesGroup: (s) =>
              s.startsWith('A关卡') &&
              s.contains(env.t2Name) &&
              s.contains(_firstRange),
        );

        final review = c.activeLegacyExecutionReviews.single;
        final labels = review.choices.map((choice) => choice.label).toList();
        expect(labels, hasLength(2));
        expect(labels.any((label) => label.contains(_firstRange)), isTrue);
        expect(labels.any((label) => label.contains(_middleRange)), isTrue);
        expect(labels.any((label) => label.contains(p6LateRangeLabel)), isFalse);
        expect(labels.any((label) => label.contains(p6EarlyRangeLabel)), isFalse);

        final chosenLabel = branch == 'first' ? _firstRange : _middleRange;
        await _confirmReview(tester, c, h.stepId, chosenLabel);
        final expectedDone = branch == 'first' ? 1 : 0;
        void verify(String stage) {
          final problem = c.plannerProblemForAccount(env.key)!;
          expect(problem.hardConstraintError, isNull, reason: stage);
          expect(c.activeLegacyExecutionReviews, isEmpty, reason: stage);
          expect(c.activePlanCompletedRuns, 1, reason: stage);
          expect(
            c.activeCompletedRunsByLockId['firstOnly'],
            expectedDone,
            reason: stage,
          );
          final lock = problem.request.locks.single;
          expect(
            <int?>[lock.min, lock.max],
            expectedDone == 1 ? <int?>[0, 0] : <int?>[1, 1],
            reason: stage,
          );
          final rows = _rows(env, h.planId);
          expect(rows, hasLength(1), reason: stage);
          expect(rows.single.actualChoiceId, h.rawChoiceId, reason: stage);
          final evidence = c
              .activeTab!
              .planDraft!
              .executionChoiceEvidenceByEventId[h.eventId]!;
          expect(evidence.confirmedChoiceId, isNotNull, reason: stage);
          expect(
            PlannerWindowIdentity.labelForChoiceWindow(
              evidence.confirmedChoiceId!,
            ),
            contains(chosenLabel),
            reason: stage,
          );
          if (branch == 'first') {
            expect(c.adoptActivePlan(), isTrue, reason: stage);
          } else {
            debugPrintSynchronously(
              'P4.510 H3 middle $stage: done=$expectedDone lock=${lock.min}..${lock.max} '
              'plan=${c.activeTab!.evaluation?.solverPayload?.hasPlan}',
            );
          }
        }

        verify('live');
        await env.cold(tester);
        c = env.ctrl;
        verify('cold');
        await env.finish(tester);
      },
    );
  }

  testWidgets(
    'P4.510 H4: both visible review counts use actual rows 2 -> 1 -> 0, then cold undo of A keeps B',
    (tester) async {
      p6ThirdEvent = false;
      p6BothDrops = false;
      p6ClosingQuest = false;
      addTearDown(() {
        p6ThirdEvent = false;
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final env = _wrapEnv(await p6BuildJ0ThroughPage(tester, appleStock: 2));
      addTearDown(env.disposeDepsOnce);
      var c = env.ctrl;
      final planId = c.activeTab!.key.instanceUuid;
      await _createReviewLocksForIdentity(tester, env, c);
      final problem = c.plannerProblemForAccount(env.key)!;
      final options = plannerLegalChoiceOptions(problem);
      final a = options
          .singleWhere(
            (o) =>
                o.questId == '910101' &&
                problem.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .choiceId;
      final b = options.singleWhere((o) => o.questId == '920201').choiceId;
      expect(problem.request.locks, hasLength(2));
      var sequence = 0;
      void row(String step, String eventId, String choice) {
        expect(
          env.deps.accountStore!.recordExecution(
            event: PlanExecutionEventRecord(
              accountKey: env.key,
              planId: planId,
              stepId: step,
              eventId: eventId,
              runsDelta: 1,
              recordedAtUtc: p6ProbeNow.subtract(
                Duration(minutes: 10 - sequence++),
              ),
              planRevision: problem.planRevision,
              actualChoiceId: choice,
              applicableLockIds: <String>[choice == a ? 'A' : 'B'],
            ),
            requestContext: RequestContext(
              accountKey: env.key,
              planId: planId,
              requestId: 905100 + sequence,
            ),
          ),
          isTrue,
        );
      }

      row('step_1', 'prior', b);
      row('step_0', 'prior', a);
      await tester.runAsync(
        () => c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            executionChoiceEvidenceByEventId:
                <String, PlannerExecutionChoicesEvidence>{
                  'prior': PlannerExecutionChoicesEvidence(
                    sourceChoiceId: a,
                    possibleChoiceIds: <String>[a, b],
                    confirmedChoiceId: a,
                  ),
                },
          ),
        ),
      );
      await env.cold(tester);
      c = env.ctrl;

      expect(_rows(env, planId), hasLength(2));
      expect(c.activeLegacyExecutionReviews, hasLength(2));
      expect(
        c.activeLegacyExecutionReviews.map((row) => row.stepId).toSet(),
        <String>{'step_0', 'step_1'},
      );
      expect(find.text('旧执行核对（2）'), findsOneWidget);
      expect(
        _pendingWarningText(tester),
        '有 2 条旧执行记录缺少实际配置，未计入次数锁，待核对。',
      );
      for (final item in c.activeLegacyExecutionReviews) {
        expect(
          find.byKey(Key('planner_execution_review_title_${item.uiKey}')),
          findsOneWidget,
        );
      }

      await _confirmReview(tester, c, 'step_0', p6LateRangeLabel);
      expect(c.activeLegacyExecutionReviews, hasLength(1));
      expect(c.activeLegacyExecutionReviews.single.stepId, 'step_1');
      expect(find.text('旧执行核对（1）'), findsOneWidget);
      expect(
        _pendingWarningText(tester),
        '有 1 条旧执行记录缺少实际配置，未计入次数锁，待核对。',
      );
      expect(c.activeCompletedRunsByLockId, <String, int>{'A': 1, 'B': 0});

      await _confirmReview(tester, c, 'step_1', p6LateRangeLabel);
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(find.byKey(const Key(_reviewPanelKey)), findsNothing);
      expect(find.byKey(const Key(_pendingWarningKey)), findsNothing);
      expect(c.activeCompletedRunsByLockId, <String, int>{'A': 1, 'B': 1});

      await env.cold(tester);
      c = env.ctrl;
      expect(c.activeLegacyExecutionReviews, isEmpty);
      expect(find.byKey(const Key(_reviewPanelKey)), findsNothing);
      expect(find.byKey(const Key(_pendingWarningKey)), findsNothing);
      expect(c.activeCompletedRunsByLockId, <String, int>{'A': 1, 'B': 1});
      final undoA = await tester.runAsync(
        () => c.revertLastActivePlanProgress(stepId: 'step_0'),
      );
      await p6Settle(tester, c);
      expect(undoA, isTrue);
      expect(c.activeCompletedRunsByLockId, <String, int>{'A': 0, 'B': 1});
      expect(_net(_rows(env, planId)), 1);
      await env.finish(tester);
    },
  );

  testWidgets(
    'P4.510 H4 multi-lock: one execution row touching two locks still displays one pending row',
    (tester) async {
      p6ThirdEvent = false;
      p6BothDrops = false;
      p6ClosingQuest = false;
      addTearDown(() {
        p6ThirdEvent = false;
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final env = _wrapEnv(await p6BuildJ0ThroughPage(tester, appleStock: 2));
      addTearDown(env.disposeDepsOnce);
      var c = env.ctrl;
      final planId = c.activeTab!.key.instanceUuid;
      await _createReviewLocksForIdentity(tester, env, c);
      final problem = c.plannerProblemForAccount(env.key)!;
      expect(
        env.deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'old_multi_lock',
            runsDelta: 1,
            recordedAtUtc: p6ProbeNow.subtract(const Duration(minutes: 5)),
            planRevision: problem.planRevision,
            actualChoiceId: '',
            applicableLockIds: <String>['A', 'B'],
          ),
          requestContext: RequestContext(
            accountKey: env.key,
            planId: planId,
            requestId: 905200,
          ),
        ),
        isTrue,
      );
      await env.cold(tester);
      c = env.ctrl;
      final reviews = c.activeLegacyExecutionReviews;
      expect(reviews, hasLength(1));
      expect(reviews.single.affectedLockIds, <String>['A', 'B']);
      expect(find.text('旧执行核对（1）'), findsOneWidget);
      expect(
        _pendingWarningText(tester),
        '有 1 条旧执行记录缺少实际配置，未计入次数锁，待核对。',
      );
      await env.finish(tester);
    },
  );

  for (final tag in <String>['H5', 'H6']) {
    testWidgets(
      'P4.510 $tag: page undo resolves the unique legacy source, reverses only remaining B, and blocks duplicate writes',
      (tester) async {
        p6ThirdEvent = false;
        p6BothDrops = false;
        p6ClosingQuest = false;
        addTearDown(() {
          p6ThirdEvent = false;
          p6BothDrops = false;
          p6ClosingQuest = false;
        });
        p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
        final env = _wrapEnv(
          await p6BuildJ0ThroughPage(tester, appleStock: 2),
        );
        addTearDown(env.disposeDepsOnce);
        var c = env.ctrl;
        final planId = c.activeTab!.key.instanceUuid;
        await _createReviewLocksForIdentity(tester, env, c);
        final problem = c.plannerProblemForAccount(env.key)!;
        final options = plannerLegalChoiceOptions(problem);
        final a = options
            .singleWhere(
              (o) =>
                  o.questId == '910101' &&
                  problem.choiceFormationById[o.choiceId]!.templateName ==
                      env.t2Name,
            )
            .choiceId;
        final b = options.singleWhere((o) => o.questId == '920201').choiceId;
        expect(problem.request.locks, hasLength(2));
        var sequence = 0;
        void row(
          String step,
          String eventId,
          String choice, {
          int delta = 1,
          String? reverse,
        }) {
          expect(
            env.deps.accountStore!.recordExecution(
              event: PlanExecutionEventRecord(
                accountKey: env.key,
                planId: planId,
                stepId: step,
                eventId: eventId,
                runsDelta: delta,
                recordedAtUtc: p6ProbeNow.subtract(
                  Duration(minutes: 10 - sequence++),
                ),
                revertedEventId: reverse,
                planRevision: problem.planRevision,
                actualChoiceId: choice,
                applicableLockIds: <String>[choice == a ? 'A' : 'B'],
              ),
              requestContext: RequestContext(
                accountKey: env.key,
                planId: planId,
                requestId: 905300 + sequence,
              ),
            ),
            isTrue,
          );
        }

        row('step_1', 'old_B', b);
        row('step_0', 'old_A', a);
        row(
          tag == 'H5' ? 'step_0' : 'step_2',
          'cancel_A',
          a,
          delta: -1,
          reverse: 'old_A',
        );
        await env.cold(tester);
        c = env.ctrl;
        final beforeRows = _rows(env, planId);
        expect(beforeRows, hasLength(3));
        expect(_net(beforeRows), 1);
        expect(c.activePlanCompletedRuns, 1);
        expect(c.activeCompletedRunsByLockId, <String, int>{'A': 0, 'B': 1});
        expect(c.canRevertActivePlanProgress, isTrue);
        final originalPrefix = beforeRows
            .map(
              (row) => (
                row.stepId,
                row.eventId,
                row.runsDelta,
                row.revertedEventId,
                row.actualChoiceId,
              ),
            )
            .toList();

        await p6TapVisible(
          tester,
          find.byKey(const Key('planner_revert_progress_button')),
        );
        await p6WaitCompleted(tester, c, 0);
        await p6Settle(tester, c);
        final rows = _rows(env, planId);
        expect(rows, hasLength(4));
        expect(_net(rows), 0);
        expect(c.activePlanCompletedRuns, 0);
        expect(c.activeCompletedRunsByLockId, <String, int>{'A': 0, 'B': 0});
        final added = rows.last;
        expect(added.runsDelta, -1);
        expect(added.stepId, 'step_1');
        expect(added.revertedEventId, 'old_B');
        expect(added.actualChoiceId, b);
        expect(added.applicableLockIds, <String>['B']);
        expect(
          rows
              .take(3)
              .map(
                (row) => (
                  row.stepId,
                  row.eventId,
                  row.runsDelta,
                  row.revertedEventId,
                  row.actualChoiceId,
                ),
              )
              .toList(),
          originalPrefix,
        );
        final negatives = rows.where((row) => row.runsDelta < 0).toList();
        expect(negatives, hasLength(2));
        expect(
          negatives.where((row) => row.revertedEventId == 'old_A'),
          hasLength(1),
        );
        expect(
          negatives.where((row) => row.revertedEventId == 'old_B'),
          hasLength(1),
        );
        final revisionsAfterUndo = _revisions(env, planId).length;
        final duplicate = await tester.runAsync(
          () => c.revertLastActivePlanProgress(),
        );
        expect(duplicate, isFalse);
        expect(_rows(env, planId), hasLength(4));
        expect(_net(_rows(env, planId)), 0);
        expect(_revisions(env, planId).length, revisionsAfterUndo);
        final revertButton = tester.widget<OutlinedButton>(
          find.byKey(const Key('planner_revert_progress_button')),
        );
        expect(revertButton.onPressed, isNull);

        await env.cold(tester);
        c = env.ctrl;
        final coldRows = _rows(env, planId);
        expect(coldRows, hasLength(4));
        expect(_net(coldRows), 0);
        expect(c.activePlanCompletedRuns, 0);
        expect(c.activeCompletedRunsByLockId, <String, int>{'A': 0, 'B': 0});
        expect(c.canRevertActivePlanProgress, isFalse);
        expect(
          coldRows.where((row) => row.revertedEventId == 'old_A'),
          hasLength(1),
        );
        expect(
          coldRows.where((row) => row.revertedEventId == 'old_B'),
          hasLength(1),
        );
        final duplicateCold = await tester.runAsync(
          () => c.revertLastActivePlanProgress(),
        );
        expect(duplicateCold, isFalse);
        expect(_rows(env, planId), hasLength(4));
        expect(_revisions(env, planId).length, revisionsAfterUndo);
        await env.finish(tester);
      },
    );
  }

  test('P4.510 reversal rules: exact step identity wins, unique legacy fallback is allowed, ambiguous and negative sources are refused', () {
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
    final accountKey = AccountKey('synthetic-p4510-reversal');
    final recordedAt = DateTime.utc(2026, 12, 8, 2);
    ExecutionProgressEvent row(
      String step,
      String event,
      int delta,
      String choice, {
      String? reverse,
      int second = 0,
    }) => ExecutionProgressEvent(
      accountKey: accountKey,
      planId: 'plan-p4510',
      stepId: step,
      eventId: event,
      runsDelta: delta,
      recordedAtUtc: recordedAt.add(Duration(seconds: second)),
      revertedEventId: reverse,
      actualChoiceId: choice,
    );

    final uniqueFallback = PlannerLockAccounting.settle(
      locks: locks,
      events: <ExecutionProgressEvent>[
        row('step_1', 'old_B', 1, b),
        row('step_0', 'old_A', 1, a),
        row('step_2', 'cancel_A', -1, a, reverse: 'old_A', second: 1),
      ],
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    expect(uniqueFallback.completedByLockId['lockA'], 0);
    expect(uniqueFallback.completedByLockId['lockB'], 1);

    final exactSameEvent = PlannerLockAccounting.settle(
      locks: locks,
      events: <ExecutionProgressEvent>[
        row('step_0', 'old_shared', 1, a),
        row('step_1', 'old_shared', 1, b, second: 1),
        row(
          'step_1',
          'cancel_shared',
          -1,
          b,
          reverse: 'old_shared',
          second: 2,
        ),
      ],
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    expect(exactSameEvent.completedByLockId['lockA'], 1);
    expect(exactSameEvent.completedByLockId['lockB'], 0);

    final ambiguousSource = PlannerLockAccounting.settle(
      locks: locks,
      events: <ExecutionProgressEvent>[
        row('step_0', 'old_shared', 1, a),
        row('step_1', 'old_shared', 1, b, second: 1),
        row(
          'step_2',
          'cancel_shared',
          -1,
          a,
          reverse: 'old_shared',
          second: 2,
        ),
      ],
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    expect(
      ambiguousSource.completedByLockId['lockA'],
      0,
      reason:
          'the recorded A configuration identifies A as the only legal '
          'cross-step source',
    );
    expect(ambiguousSource.completedByLockId['lockB'], 1);

    final negativeSource = PlannerLockAccounting.settle(
      locks: locks,
      events: <ExecutionProgressEvent>[
        row('step_0', 'old_A1', 1, a),
        row('step_1', 'old_A2', 1, a, second: 1),
        row('step_2', 'old_B', 1, b, second: 2),
        row(
          'step_3',
          'cancel_A1',
          -1,
          a,
          reverse: 'old_A1',
          second: 3,
        ),
        row(
          'step_4',
          'cancel_chain',
          -1,
          a,
          reverse: 'cancel_A1',
          second: 4,
        ),
      ],
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    expect(
      negativeSource.completedByLockId['lockA'],
      1,
      reason: 'another negative reversal row is never accepted as an original',
    );
    expect(negativeSource.completedByLockId['lockB'], 1);
  });
}
