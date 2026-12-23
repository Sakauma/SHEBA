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
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';
import 'support/p6_lock_test_support.dart';

const String _wholeRange = '2026-12-01 08:00–2026-12-15 08:00';

String _choice(String config) => PlannerChoiceIdentity.withWindowId(
  'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
  PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, 1),
    endUtc: DateTime.utc(2026, 12, 15),
  ),
);

String _legacyChoice(String config) => PlannerChoiceIdentity.withWindowId(
  'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
  'w_cn_1',
);

String _stablePiece(String config, int startDay, int endDay) =>
    PlannerChoiceIdentity.withWindowId(
      'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
      PlannerWindowIdentity.stableId(
        region: Region.cn,
        startUtc: DateTime.utc(2026, 12, startDay),
        endUtc: DateTime.utc(2026, 12, endDay),
      ),
    );

ExecutionProgressEvent _event(
  int index, {
  required String step,
  required String eventId,
  required int delta,
  String? config,
  String? revers,
  List<String> applicableLockIds = const <String>[],
}) => ExecutionProgressEvent(
  accountKey: AccountKey('synthetic-p4516'),
  planId: 'plan-p4516',
  stepId: step,
  eventId: eventId,
  runsDelta: delta,
  recordedAtUtc: DateTime.utc(2026, 12, 8, 2).add(Duration(seconds: index)),
  revertedEventId: revers,
  actualChoiceId: config == null ? '' : _choice(config),
  applicableLockIds: applicableLockIds,
);

RunLockSpec _lock(
  String id,
  String config, {
  int min = 0,
  int max = 10,
}) => RunLockSpec(
  lockId: id,
  choiceIds: <String>[_choice(config)],
  minTotalRuns: min,
  maxTotalRuns: max,
);

List<String>? _nextUndo(List<ExecutionProgressEvent> events) {
  final index = PlannerLockAccounting.lastRevertableSourceIndex(
    events.map(PlannerLockAccounting.identityFact).toList(growable: false),
  );
  if (index == null) return null;
  return <String>[events[index].stepId, events[index].eventId];
}

RefLedgerOutcome _reference(
  List<ExecutionProgressEvent> events,
  Map<String, String> lockConfigs,
) => refSettleLedger(
  rows: <RefLedgerRow>[
    for (final event in events)
      refRow(<Object?>[
        event.stepId,
        event.eventId,
        event.runsDelta,
        event.revertedEventId,
        _configOf(event.actualChoiceId),
      ]),
  ],
  locks: <String, List<String>>{
    for (final entry in lockConfigs.entries)
      entry.key: <String>[entry.value],
  },
);

String? _configOf(String choiceId) {
  for (final token in choiceId.split('|')) {
    if (token.startsWith('b:')) {
      final value = token.substring(2);
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

void _expectReferenceAgreement(
  PlannerExecutionSettlement settlement,
  List<ExecutionProgressEvent> events,
  RefLedgerOutcome reference, {
  required String context,
}) {
  expect(
    settlement.reversalConflict,
    reference.conflict,
    reason: '$context conflict',
  );
  expect(settlement.rawNetRuns, reference.net, reason: '$context raw net');
  expect(
    settlement.unresolvedLockIds,
    reference.unresolvedLocks,
    reason: '$context unresolved locks',
  );
  expect(
    settlement.ambiguousReversalEventIds.isNotEmpty,
    reference.ambiguousSource,
    reason: '$context source ambiguity',
  );
  if (!reference.conflict) {
    expect(_nextUndo(events), reference.nextUndo, reason: '$context next undo');
  }
  if (!reference.conflict) {
    for (final entry in reference.doneCertain.entries) {
      expect(
        settlement.completedByLockId[entry.key],
        entry.value,
        reason: '$context certain done ${entry.key}',
      );
    }
  }
}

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

_Env _wrap(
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

Future<void> _undo(WidgetTester tester, WorkspaceController c) async {
  expect(c.canRevertActivePlanProgress, true);
  await p6TapVisible(
    tester,
    find.byKey(const Key('planner_revert_progress_button')),
  );
  await p6WaitCompleted(tester, c, 0);
  await p6Settle(tester, c);
}

Future<void> _confirmEarlyReview(
  WidgetTester tester,
  WorkspaceController ctrl,
  String stepId,
) async {
  final item = ctrl.activeLegacyExecutionReviews.singleWhere(
    (row) => row.stepId == stepId,
  );
  final dropdown = find.byKey(
    Key('planner_execution_review_choice_${item.uiKey}'),
  );
  await p6TapVisible(tester, dropdown);
  final option = find.textContaining(p6EarlyRangeLabel);
  expect(option, findsWidgets);
  await tester.tap(option.last);
  await tester.pumpAndSettle();
  final selectedValue = tester.widget<DropdownButton<String>>(dropdown).value;
  expect(selectedValue, isNotNull);
  final selected = item.choices.singleWhere(
    (choice) => choice.choiceId == selectedValue,
  );
  expect(selected.label, contains(p6EarlyRangeLabel));
  await p6TapVisible(
    tester,
    find.byKey(Key('planner_execution_review_save_${item.uiKey}')),
  );
  await p6Settle(tester, ctrl);
}

Future<({_Env env, String planId, String rawChoiceId, String stepId})>
_prepareSplit(
  WidgetTester tester, {
  required bool undoBeforeSplit,
}) async {
  p6ThirdEvent = false;
  p6BothDrops = true;
  p6ClosingQuest = false;
  addTearDown(() {
    p6ThirdEvent = false;
    p6BothDrops = false;
    p6ClosingQuest = false;
  });
  p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
  final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
  final env = _wrap(built);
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
  if (undoBeforeSplit) await _undo(tester, c);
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
  await p6CreateLockThroughVisibleGroup(
    tester,
    c,
    lockId: 'newA',
    minRuns: '1',
    maxRuns: '1',
    label: '早段一场',
    matchesGroup: (s) =>
        s.startsWith('A关卡') &&
        s.contains(env.t2Name) &&
        s.contains(p6EarlyRangeLabel),
  );
  expect(
    c.activeTab!.planDraft!.userLocks.single.choiceIds,
    contains(early.choiceId),
  );
  expect(late.choiceId, isNot(early.choiceId));
  return (
    env: env,
    planId: planId,
    rawChoiceId: original.actualChoiceId,
    stepId: original.stepId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'P4.516 whole-row reversal validates quantity, retries and unrelated locks',
    () {
      final locks = <RunLockSpec>[_lock('a', 'A'), _lock('b', 'B')];
      final lockConfigs = <String, String>{'a': 'A', 'b': 'B'};
      final exact = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 2, config: 'A'),
        _event(1, step: 's1', eventId: 'b', delta: 1, config: 'B'),
        _event(
          2,
          step: 's0',
          eventId: 'undo_a',
          delta: -2,
          config: 'A',
          revers: 'a',
        ),
      ];
      final exactSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: exact,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(exactSettlement.reversalConflict, isFalse);
      expect(exactSettlement.unresolvedLockIds, isEmpty);
      expect(exactSettlement.pendingReviewExecutionKeys, isEmpty);
      expect(exactSettlement.completedByLockId, <String, int>{'a': 0, 'b': 1});
      expect(exactSettlement.rawNetRuns, 1);
      _expectReferenceAgreement(
        exactSettlement,
        exact,
        _reference(exact, lockConfigs),
        context: 'multi-run exact cancellation',
      );

      for (final partialDelta in <int>[-1, -3]) {
        final anomaly = <ExecutionProgressEvent>[
          _event(0, step: 's0', eventId: 'a', delta: 2, config: 'A'),
          _event(1, step: 's1', eventId: 'b', delta: 1, config: 'B'),
          _event(
            2,
            step: 's0',
            eventId: 'undo_a_$partialDelta',
            delta: partialDelta,
            config: 'A',
            revers: 'a',
          ),
        ];
        final settlement = PlannerLockAccounting.settle(
          locks: locks,
          events: anomaly,
          evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
        );
        expect(settlement.reversalConflict, isTrue);
        expect(settlement.unresolvedLockIds, <String>{'a', 'b'});
        expect(settlement.hasBlockingUncertainty, isTrue);
        expect(
          settlement.completedByLockId,
          <String, int>{'a': 2, 'b': 1},
          reason: 'an invalid negative row is retained but never silently subtracted',
        );
        _expectReferenceAgreement(
          settlement,
          anomaly,
          _reference(anomaly, lockConfigs),
          context: 'invalid whole reversal $partialDelta',
        );
      }

      // The exact same operation key is an idempotent retry. It adds no
      // second effect even when a caller supplies the duplicate row directly.
      final retryEvents = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 2, config: 'A'),
        _event(
          1,
          step: 's0',
          eventId: 'undo_a',
          delta: -2,
          config: 'A',
          revers: 'a',
        ),
        _event(
          2,
          step: 's0',
          eventId: 'undo_a',
          delta: -2,
          config: 'A',
          revers: 'a',
        ),
      ];
      final retrySettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: retryEvents,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(retrySettlement.reversalConflict, isFalse);
      expect(retrySettlement.completedByLockId, <String, int>{'a': 0, 'b': 0});
      _expectReferenceAgreement(
        retrySettlement,
        retryEvents,
        _reference(retryEvents, lockConfigs),
        context: 'same operation retry',
      );

      // A distinct negative operation id is not a retry. It cannot consume the
      // same positive row twice, even though the first pair cancels it.
      final overReversal = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 1, config: 'A'),
        _event(
          1,
          step: 's0',
          eventId: 'undo1',
          delta: -1,
          config: 'A',
          revers: 'a',
        ),
        _event(
          2,
          step: 's0',
          eventId: 'undo2',
          delta: -1,
          config: 'A',
          revers: 'a',
        ),
      ];
      final overSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: overReversal,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(overSettlement.reversalConflict, isTrue);
      expect(overSettlement.unresolvedLockIds, <String>{'a', 'b'});
      expect(overSettlement.completedByLockId['a'], 0);
      _expectReferenceAgreement(
        overSettlement,
        overReversal,
        _reference(overReversal, lockConfigs),
        context: 'independent over-reversal',
      );

      final chain = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 1, config: 'A'),
        _event(
          1,
          step: 's0',
          eventId: 'undo1',
          delta: -1,
          config: 'A',
          revers: 'a',
        ),
        _event(
          2,
          step: 's0',
          eventId: 'undo2',
          delta: -1,
          config: 'A',
          revers: 'undo1',
        ),
      ];
      final chainSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: chain,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(chainSettlement.reversalConflict, isTrue);
      _expectReferenceAgreement(
        chainSettlement,
        chain,
        _reference(chain, lockConfigs),
        context: 'negative row chain',
      );

      final missing = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 1, config: 'A'),
        _event(
          1,
          step: 's0',
          eventId: 'undo_missing',
          delta: -1,
          config: 'A',
          revers: 'not_there',
        ),
      ];
      final missingSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: missing,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(missingSettlement.reversalConflict, isTrue);
      _expectReferenceAgreement(
        missingSettlement,
        missing,
        _reference(missing, lockConfigs),
        context: 'missing original',
      );
    },
  );

  test(
    'P4.516 exact cancellation removes time review while an unreversed ambiguous row stays pending',
    () {
      final raw = _legacyChoice('A');
      final early = _stablePiece('A', 1, 8);
      final late = _stablePiece('A', 8, 15);
      final lock = RunLockSpec(
        lockId: 'earlyLock',
        choiceIds: <String>[early],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      );
      final evidence = PlannerExecutionChoicesEvidence(
        sourceChoiceId: raw,
        possibleChoiceIds: <String>[early, late],
      );
      final source = ExecutionProgressEvent(
        accountKey: AccountKey('synthetic-p4516-time'),
        planId: 'plan-p4516-time',
        stepId: 's0',
        eventId: 'amb',
        runsDelta: 1,
        recordedAtUtc: DateTime.utc(2026, 12, 8, 2),
        actualChoiceId: raw,
      );
      final stillPending = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[lock],
        events: <ExecutionProgressEvent>[source],
        evidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
          'amb': evidence,
        },
      );
      expect(stillPending.pendingReviewExecutionKeys, isNotEmpty);
      expect(stillPending.hasBlockingUncertainty, isTrue);
      expect(stillPending.completedByLockId['earlyLock'], 0);

      final reversedEvents = <ExecutionProgressEvent>[
        source,
        ExecutionProgressEvent(
          accountKey: source.accountKey,
          planId: source.planId,
          stepId: 's0',
          eventId: 'undo_amb',
          runsDelta: -1,
          recordedAtUtc: DateTime.utc(2026, 12, 8, 2, 1),
          revertedEventId: 'amb',
          actualChoiceId: raw,
        ),
      ];
      final reversed = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[lock],
        events: reversedEvents,
        evidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
          'amb': evidence,
        },
      );
      expect(reversed.reversalConflict, isFalse);
      expect(reversed.pendingReviewExecutionKeys, isEmpty);
      expect(reversed.unresolvedLockIds, isEmpty);
      expect(reversed.completedByLockId['earlyLock'], 0);
      expect(reversed.hasBlockingUncertainty, isFalse);
      // Original rows and evidence remain observable for diagnosis.
      expect(reversed.decisionsByExecutionKey.length, 1);
      expect(
        reversed
            .decisionsByExecutionKey[PlannerExecutionKeys.encode('s0', 'amb')]!
            .byLockId['earlyLock'],
        PlannerExecutionLockCoverage.reviewRequired,
      );
      expect(
        reversed.evidenceByStorageKey['amb']?.possibleChoiceIds,
        containsAll(<String>[early, late]),
      );
    },
  );

  for (final tag in <String>['M0', 'M1', 'M2']) {
    testWidgets(
      'P4.516 $tag exact complete undo neutralizes both rows on live and cold page paths',
      (tester) async {
        final h = await _prepareSplit(
          tester,
          undoBeforeSplit: tag == 'M2',
        );
        var c = h.env.ctrl;
        if (tag != 'M2') {
          expect(c.activeLegacyExecutionReviews, hasLength(1));
          if (tag == 'M0') {
            await _confirmEarlyReview(tester, c, h.stepId);
            expect(c.activeCompletedRunsByLockId['newA'], 1);
          }
          await _undo(tester, c);
        }
        void check(String phase) {
          final problem = c.plannerProblemForAccount(h.env.key)!;
          final settlement = problem.executionSettlement!;
          final rows = h.env.deps.accountStore!.listExecutions(
            accountKey: h.env.key,
            planId: h.planId,
          );
          expect(rows, hasLength(2), reason: '$tag $phase raw rows retained');
          expect(
            rows.fold<int>(0, (sum, row) => sum + row.runsDelta),
            0,
            reason: '$tag $phase net',
          );
          final pos = rows.singleWhere((row) => row.runsDelta == 1);
          final neg = rows.singleWhere((row) => row.runsDelta < 0);
          expect(pos.actualChoiceId, h.rawChoiceId);
          expect(neg.stepId, pos.stepId);
          expect(neg.revertedEventId, pos.eventId);
          expect(neg.runsDelta, -pos.runsDelta);
          expect(neg.actualChoiceId, pos.actualChoiceId);

          final lock = problem.request.locks.single;
          expect(<int?>[lock.min, lock.max], <int?>[1, 1]);
          expect(settlement.rawNetRuns, 0);
          expect(settlement.reversalConflict, isFalse);
          expect(settlement.hasBlockingUncertainty, isFalse);
          expect(settlement.pendingReviewExecutionKeys, isEmpty);
          expect(settlement.unresolvedLockIds, isEmpty);
          expect(settlement.completedByLockId['newA'], 0);
          expect(c.activeCompletedRunsByLockId['newA'], 0);
          expect(c.activeLegacyExecutionReviews, isEmpty);
          final payload = c.activeTab!.evaluation!.solverPayload!;
          final lockedChoice = lock.choices.single;
          final plannedLocked = payload.stepBreakdowns
              .where((step) => step.choiceId == lockedChoice)
              .fold<int>(0, (sum, step) => sum + step.runs);
          expect(
            plannedLocked,
            1,
            reason: '$tag $phase real solve must re-plan one locked field',
          );
          final accepted = c.adoptActivePlan();
          debugPrintSynchronously(
            '$tag $phase net=${settlement.rawNetRuns} '
            'pending=${settlement.pendingReviewExecutionKeys.length} '
            'unresolved=${settlement.unresolvedLockIds} '
            'done=${settlement.completedByLockId['newA']} '
            'requestLock=${lock.min}..${lock.max} error=${problem.hardConstraintError?.causeCode} adopted=$accepted',
          );
          expect(
            accepted,
            isTrue,
            reason: '$tag $phase must adopt after neutralization',
          );
          expect(
            problem.hardConstraintError,
            isNull,
            reason: '$tag $phase no unrelated hard error',
          );
        }

        check('live');
        await h.env.cold(tester);
        c = h.env.ctrl;
        check('cold');
        await h.env.finish(tester);
      },
    );
  }

  for (final tag in <String>['M3', 'M4']) {
    testWidgets(
      'P4.516 $tag one exact positive source cannot justify an over- or partial reversal',
      (tester) async {
        p6ThirdEvent = false;
        p6BothDrops = true;
        p6ClosingQuest = false;
        addTearDown(() => p6BothDrops = false);
        p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
        final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
        final env = _wrap(built);
        addTearDown(env.disposeDepsOnce);
        var c = env.ctrl;
        final planId = c.activeTab!.key.instanceUuid;
        await p6CreateLockThroughVisibleGroup(
          tester,
          c,
          lockId: 'cap',
          minRuns: '1',
          maxRuns: '1',
          label: 'A 一场',
          matchesGroup: (s) =>
              s.startsWith('A关卡') &&
              s.contains(env.t2Name) &&
              s.contains(p6LateRangeLabel),
        );
        final problem = c.plannerProblemForAccount(env.key)!;
        final a = problem.request.locks.single.choices.single;
        final b = plannerLegalChoiceOptions(problem)
            .firstWhere((item) => item.questId == '920201')
            .choiceId;
        final negativeDelta = tag == 'M3' ? -1 : -2;
        for (var i = 0; i < 3; i++) {
          final negative = i == 2;
          expect(
            env.deps.accountStore!.recordExecution(
              event: PlanExecutionEventRecord(
                accountKey: env.key,
                planId: planId,
                stepId: i == 1 ? 'step_1' : 'step_0',
                eventId: <String>['a', 'b', 'undo_a'][i],
                runsDelta: negative ? negativeDelta : 1,
                recordedAtUtc: p6ProbeNow.subtract(
                  Duration(minutes: 10 - i),
                ),
                planRevision: problem.planRevision,
                revertedEventId: negative ? 'a' : null,
                actualChoiceId: i == 1 ? b : a,
                applicableLockIds: i == 1 ? const [] : const ['cap'],
              ),
              requestContext: RequestContext(
                accountKey: env.key,
                planId: planId,
                requestId: 110900 + i,
              ),
            ),
            isTrue,
          );
        }
        await env.cold(tester);
        c = env.ctrl;
        final current = c.plannerProblemForAccount(env.key)!;
        final settlement = current.executionSettlement!;
        final rowsBefore = env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        );
        final revisionsBefore = env.deps.accountStore!.listPlanRevisions(
          accountKey: env.key,
          planId: planId,
        );
        final reference = refSettleLedger(
          rows: <RefLedgerRow>[
            refRow(<Object?>['step_0', 'a', 1, null, 'A']),
            refRow(<Object?>['step_1', 'b', 1, null, 'B']),
            refRow(<Object?>['step_0', 'undo_a', negativeDelta, 'a', 'A']),
          ],
          locks: const <String, List<String>>{
            'cap': <String>['A'],
          },
        );
        expect(rowsBefore, hasLength(3));
        expect(
          rowsBefore.map((row) => row.runsDelta).toList(),
          <int>[1, 1, negativeDelta],
        );
        if (tag == 'M3') {
          expect(reference.conflict, isFalse);
          expect(reference.doneCertain, <String, int>{'cap': 0});
          expect(settlement.reversalConflict, isFalse);
          expect(settlement.unresolvedLockIds, isEmpty);
          expect(settlement.completedByLockId['cap'], 0);
          expect(settlement.rawNetRuns, 1);
          expect(current.hardConstraintError, isNull);
          final accepted = c.adoptActivePlan();
          expect(accepted, isTrue);
        } else {
          expect(reference.conflict, isTrue);
          expect(reference.adoptionAllowed, isFalse);
          expect(settlement.reversalConflict, isTrue);
          expect(settlement.unresolvedLockIds, contains('cap'));
          expect(settlement.hasBlockingUncertainty, isTrue);
          expect(
            current.hardConstraintError?.causeCode,
            'optimizer.execution_net_impact_unresolved',
          );
          expect(c.adoptActivePlan(), isFalse);
          final writeRejected = await tester.runAsync(
            () => c.recordActivePlanProgress(
              eventId: 'attempt_write',
              stepId: 'step_0',
              runsDelta: 1,
              actualChoiceId: a,
              applicableLockIds: const <String>['cap'],
              planRevision: current.planRevision,
              expectedPlanId: planId,
            ),
          );
          expect(writeRejected, isFalse);
          final revertRejected = await tester.runAsync(
            () => c.revertLastActivePlanProgress(stepId: 'step_0'),
          );
          expect(revertRejected, isFalse);
        }
        final rowsAfter = env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        );
        final revisionsAfter = env.deps.accountStore!.listPlanRevisions(
          accountKey: env.key,
          planId: planId,
        );
        expect(rowsAfter, hasLength(rowsBefore.length));
        for (var i = 0; i < rowsBefore.length; i++) {
          expect(rowsAfter[i].stepId, rowsBefore[i].stepId);
          expect(rowsAfter[i].eventId, rowsBefore[i].eventId);
          expect(rowsAfter[i].runsDelta, rowsBefore[i].runsDelta);
          expect(rowsAfter[i].revertedEventId, rowsBefore[i].revertedEventId);
          expect(rowsAfter[i].actualChoiceId, rowsBefore[i].actualChoiceId);
          expect(rowsAfter[i].recordedAtUtc, rowsBefore[i].recordedAtUtc);
        }
        expect(revisionsAfter.length, revisionsBefore.length);
        if (revisionsBefore.isNotEmpty) {
          expect(
            revisionsAfter.last.revision,
            revisionsBefore.last.revision,
          );
        }
        debugPrintSynchronously(
          '$tag reference: conflict=${reference.conflict} '
          'done=${reference.doneCertain} adoption=${reference.adoptionAllowed}; '
          'cold: net=${settlement.rawNetRuns} '
          'done=${settlement.completedByLockId} conflict=${settlement.reversalConflict} '
          'unresolved=${settlement.unresolvedLockIds} '
          'error=${current.hardConstraintError?.causeCode} '
          'rows=${rowsBefore.length}->${rowsAfter.length} '
          'revisions=${revisionsBefore.length}->${revisionsAfter.length}',
        );
        await env.finish(tester);
      },
    );
  }
}
