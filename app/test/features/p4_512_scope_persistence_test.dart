// SPDX-License-Identifier: AGPL-3.0-only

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

import 'support/p6_lock_test_support.dart';

const String _wholeRange = '2026-12-01 08:00–2026-12-15 08:00';
const String _firstRange = '2026-12-01 08:00–2026-12-07 08:00';
const String _middleRange = '2026-12-07 08:00–2026-12-08 08:00';

final class _Env {
  _Env({
    required this.dir,
    required this.deps,
    required this.ctrl,
    required this.key,
    required this.t2Name,
  });

  final Directory dir;
  AppDependencies deps;
  WorkspaceController ctrl;
  final AccountKey key;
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
  final env = _Env(
    dir: built.dir,
    deps: built.deps,
    ctrl: built.ctrl,
    key: built.key,
    t2Name: built.t2Name,
  );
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

List<PlanExecutionEventRecord> _rows(_Env env, String planId) =>
    env.deps.accountStore!.listExecutions(accountKey: env.key, planId: planId);

int _net(List<PlanExecutionEventRecord> rows) =>
    rows.fold<int>(0, (sum, row) => sum + row.runsDelta);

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
  final selectedValue =
      tester.widget<DropdownButton<String>>(dropdown).value;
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

Future<_Split> _legacy(WidgetTester tester) async {
  p6ThirdEvent = true;
  p6BothDrops = true;
  p6ClosingQuest = false;
  addTearDown(() {
    p6ThirdEvent = false;
    p6BothDrops = false;
  });
  p6ProbeNow = DateTime.utc(2026, 12, 6, 10);
  final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
  final env = _Env(
    dir: built.dir,
    deps: built.deps,
    ctrl: built.ctrl,
    key: built.key,
    t2Name: built.t2Name,
  );
  addTearDown(env.disposeDepsOnce);
  final c = env.ctrl;
  final planId = c.activeTab!.key.instanceUuid;
  await p6CreateLockThroughVisibleGroup(
    tester,
    c,
    lockId: 'newA',
    minRuns: '1',
    maxRuns: '1',
    label: '前段',
    matchesGroup: (s) =>
        s.startsWith('A关卡') &&
        s.contains(env.t2Name) &&
        s.contains(p6EarlyRangeLabel),
  );
  final problem = c.plannerProblemForAccount(env.key)!;
  final early = problem.request.locks.single.choices.single;
  final raw = PlannerChoiceIdentity.withWindowId(early, 'w_cn_1');
  expect(
    env.deps.accountStore!.recordExecution(
      event: PlanExecutionEventRecord(
        accountKey: env.key,
        planId: planId,
        stepId: 'step_0',
        eventId: 'old_one',
        runsDelta: 1,
        recordedAtUtc: p6ProbeNow.subtract(const Duration(minutes: 3)),
        planRevision: problem.planRevision,
        actualChoiceId: raw,
        applicableLockIds: const <String>['newA'],
      ),
      requestContext: RequestContext(
        accountKey: env.key,
        planId: planId,
        requestId: 101001,
      ),
    ),
    isTrue,
  );
  await env.cold(tester);
  return _Split(
    env: env,
    planId: planId,
    rawChoiceId: raw,
    eventId: 'old_one',
    stepId: 'step_0',
    earlyChoiceId: early,
    lateChoiceId: '',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final tag in <String>['K0', 'K1', 'K2', 'K3']) {
    testWidgets(
      'P4.512 $tag: dynamic intersection is selectable, saveable and survives cold reopen',
      (tester) async {
        final old = tag == 'K3';
        final keepB = tag == 'K0' || old;
        final outside = tag != 'K2';
        final target = outside ? _middleRange : _firstRange;
        final h = old
            ? await _legacy(tester)
            : await _prepareSplit(tester, withThird: true);
        final env = h.env;
        var c = env.ctrl;
        await _confirmReview(tester, c, h.stepId, p6EarlyRangeLabel);
        expect(c.activeCompletedRunsByLockId['newA'], 1);
        expect(c.activeLegacyExecutionReviews, isEmpty);
        final earlyConfirmed = c
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId
            .values
            .first
            .confirmedChoiceId;
        expect(earlyConfirmed, h.earlyChoiceId);
        await p6TapVisible(
          tester,
          find.byKey(const Key('planner_lock_delete_newA')),
        );
        await p6Settle(tester, c);
        expect(c.activeTab!.planDraft!.userLocks, isEmpty);
        if (!keepB) await _flipEvent(tester, env, '8002', false);
        await _flipEvent(tester, env, '8003', true);
        await p6CreateLockThroughVisibleGroup(
          tester,
          c,
          lockId: 'firstOnly',
          minRuns: '1',
          maxRuns: '1',
          label: '第一段',
          matchesGroup: (s) =>
              s.startsWith('A关卡') &&
              s.contains(env.t2Name) &&
              s.contains(_firstRange),
        );
        final review = c.activeLegacyExecutionReviews.single;
        final evidence = c
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId
            .entries
            .firstWhere(
              (entry) =>
                  entry.key.contains(h.eventId) ||
                  entry.key == h.eventId ||
                  entry.key.contains('old_one'),
            )
            .value;
        String windows(Iterable<PlannerExecutionReviewChoice> list) => list
            .map(
              (item) => PlannerChoiceIdentity.windowIdFromChoiceId(item.choiceId),
            )
            .join(',');
        final provided = review.choices
            .where((item) => item.label.contains(target))
            .firstOrNull;
        debugPrintSynchronously(
          '$tag before: legacy=$old keepB=$keepB options=${windows(review.choices)} '
          'offered=${provided != null} known=${evidence.possibleChoiceIds.contains(provided?.choiceId)}',
        );
        expect(provided, isNotNull, reason: '$tag target option must exist');
        final picked = await _chooseReviewOption(tester, review, target);
        expect(picked.choiceId, provided!.choiceId);
        await _saveReview(tester, c, review);
        void check() {
          final problem = c.plannerProblemForAccount(env.key)!;
          final reviews = c.activeLegacyExecutionReviews;
          final ev = c
              .activeTab!
              .planDraft!
              .executionChoiceEvidenceByEventId
              .entries
              .firstWhere(
                (entry) =>
                    entry.key.contains(h.eventId) ||
                    entry.key == h.eventId ||
                    entry.key.contains('old_one'),
              )
              .value;
          final lock = problem.request.locks.single;
          final rows = _rows(env, h.planId);
          expect(rows.single.actualChoiceId, h.rawChoiceId);
          expect(_net(rows), 1);
          final done = c.activeCompletedRunsByLockId['firstOnly'];
          final confirmed = ev.confirmedChoiceId == null
              ? 'none'
              : PlannerChoiceIdentity.windowIdFromChoiceId(ev.confirmedChoiceId!);
          final restoredOutside = reviews.any(
            (r) => r.choices.any((o) => o.label.contains(p6LateRangeLabel)),
          );
          debugPrintSynchronously(
            '$tag check: pending=${reviews.length} '
            'choices=${windows(reviews.expand((r) => r.choices))} '
            'excludedLateBack=$restoredOutside confirmed=$confirmed done=$done '
            'remaining=${lock.min}..${lock.max} error=${problem.hardConstraintError?.causeCode}',
          );
          expect(ev.confirmedChoiceId, provided.choiceId);
          expect(reviews, isEmpty);
          expect(restoredOutside, isFalse);
          expect(done, outside ? 0 : 1);
          expect(lock.min, outside ? 1 : 0);
          expect(lock.max, lock.min);
          expect(problem.hardConstraintError, isNull);
        }
        check();
        await env.cold(tester);
        c = env.ctrl;
        expect(c.activeTab!.key.instanceUuid, h.planId);
        check();
        await env.finish(tester);
      },
    );
  }

  testWidgets(
    'P4.512 replacement sequence: B->C->B keeps excluded ranges inside confirmed upper bound and persists',
    (tester) async {
      final h = await _prepareSplit(tester, withThird: true);
      final env = h.env;
      var c = env.ctrl;
      await _confirmReview(tester, c, h.stepId, p6EarlyRangeLabel);
      expect(c.activeCompletedRunsByLockId['newA'], 1);
      await p6TapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_newA')),
      );
      await p6Settle(tester, c);
      // Replace B with C twice, changing current cuts around the historical
      // confirmation. The confirmed upper bound 1-8 must never expand.
      await _flipEvent(tester, env, '8003', true);
      var currentB = true;
      for (final selectedB in <bool>[false, true, false]) {
        if (currentB != selectedB) {
          await _flipEvent(tester, env, '8002', selectedB);
          currentB = selectedB;
        }
        final evidence = c
            .activeTab!
            .planDraft!
            .executionChoiceEvidenceByEventId
            .values
            .first;
        final choices = PlannerLockAccounting.selectableChoicesFor(
          sourceChoiceId: h.rawChoiceId,
          evidence: evidence,
        );
        expect(choices, isNotEmpty);
        for (final choice in choices) {
          final parsed = PlannerWindowIdentity.parse(
            PlannerChoiceIdentity.windowIdFromChoiceId(choice)!,
          )!;
          expect(parsed.endUtc.isAfter(DateTime.utc(2026, 12, 8)), isFalse);
          expect(parsed.startUtc.isBefore(DateTime.utc(2026, 12, 1)), isFalse);
        }
        expect(
          choices.map(
            (choice) => PlannerWindowIdentity.labelForChoiceWindow(choice),
          ),
          everyElement(isNot(contains(p6LateRangeLabel))),
        );
        await env.cold(tester);
        c = env.ctrl;
      }
      final rows = _rows(env, h.planId);
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, h.rawChoiceId);
      expect(c.activeTab!.planDraft!.userLocks, isEmpty);
      expect(c.activePlanCompletedRuns, 1);
      expect(
        c.activeTab!.planDraft!.executionChoiceEvidenceByEventId.values
            .single
            .confirmedChoiceId,
        h.earlyChoiceId,
      );
      await env.finish(tester);
    },
  );
}
