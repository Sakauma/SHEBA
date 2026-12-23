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

String _choice(String config) => PlannerChoiceIdentity.withWindowId(
  'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
  PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, 1),
    endUtc: DateTime.utc(2026, 12, 15),
  ),
);

ExecutionProgressEvent _event(
  int index, {
  required String step,
  required String eventId,
  required int delta,
  String? config,
  String? revers,
}) => ExecutionProgressEvent(
  accountKey: AccountKey('synthetic-p4517'),
  planId: 'plan-p4517',
  stepId: step,
  eventId: eventId,
  runsDelta: delta,
  recordedAtUtc: DateTime.utc(2026, 12, 8, 2).add(Duration(seconds: index)),
  revertedEventId: revers,
  actualChoiceId: config == null ? '' : _choice(config),
);

RunLockSpec _lock(String id, List<String> configs) => RunLockSpec(
  lockId: id,
  choiceIds: <String>[for (final config in configs) _choice(config)],
  minTotalRuns: 0,
  maxTotalRuns: 10,
);

RefLedgerOutcome _reference(
  List<ExecutionProgressEvent> events,
  Map<String, List<String>> locks,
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
  locks: locks,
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

List<String>? _nextUndo(List<ExecutionProgressEvent> events) {
  final index = PlannerLockAccounting.lastRevertableSourceIndex(
    events.map(PlannerLockAccounting.identityFact).toList(growable: false),
  );
  if (index == null) return null;
  return <String>[events[index].stepId, events[index].eventId];
}

List<List<T>> _permutations<T>(List<T> items) {
  if (items.length <= 1) return <List<T>>[List<T>.of(items)];
  final result = <List<T>>[];
  for (var i = 0; i < items.length; i++) {
    final rest = List<T>.of(items)..removeAt(i);
    for (final tail in _permutations(rest)) {
      result.add(<T>[items[i], ...tail]);
    }
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'P4.517 linked reversal groups separate source identity from certain net impact',
    () {
      final locks = <RunLockSpec>[
        _lock('a', <String>['A']),
        _lock('b', <String>['B']),
        _lock('both', <String>['A', 'B']),
        _lock('unrelated', <String>['C']),
      ];
      final lockMap = <String, List<String>>{
        'a': <String>['A'],
        'b': <String>['B'],
        'both': <String>['A', 'B'],
        'unrelated': <String>['C'],
      };
      List<ExecutionProgressEvent> sourceRows({int negativeCount = 2}) =>
          <ExecutionProgressEvent>[
            _event(0, step: 's0', eventId: 'x', delta: 1, config: 'A'),
            _event(1, step: 's1', eventId: 'x', delta: 1, config: 'B'),
            for (var i = 0; i < negativeCount; i++)
              _event(
                2 + i,
                step: 's${2 + i}',
                eventId: 'u${i + 1}',
                delta: -1,
                revers: 'x',
              ),
          ];

      // Every one-to-one pairing consumes A and B. A's net is therefore 0 in
      // both pairings even though which negative row belonged to A is unknown.
      final exhausted = sourceRows();
      final reference = _reference(exhausted, lockMap);
      expect(reference.conflict, isFalse);
      expect(reference.matchingCount, 2);
      expect(reference.ambiguousSource, isTrue);
      expect(reference.unresolvedLocks, isEmpty);
      expect(reference.doneCertain, <String, int>{
        'a': 0,
        'b': 0,
        'both': 0,
        'unrelated': 0,
      });
      expect(reference.nextUndo, isNull);
      for (final ordered in _permutations(exhausted)) {
        final settlement = PlannerLockAccounting.settle(
          locks: locks,
          events: ordered,
          evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
        );
        expect(settlement.reversalConflict, isFalse);
        expect(settlement.rawNetRuns, 0);
        expect(settlement.unresolvedLockIds, isEmpty);
        expect(settlement.pendingReviewExecutionKeys, isEmpty);
        expect(settlement.hasBlockingUncertainty, isFalse);
        expect(settlement.ambiguousReversalEventIds, <String>{'x'});
        expect(settlement.completedByLockId, <String, int>{
          'a': 0,
          'b': 0,
          'both': 0,
          'unrelated': 0,
        });
        expect(_nextUndo(ordered), isNull);
      }

      // Only one of the two sources is consumed. A and B can each remain at 1,
      // so only those locks are unresolved; an unrelated C lock stays certain.
      final partial = sourceRows(negativeCount: 1);
      final partialRef = _reference(partial, lockMap);
      final partialSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: partial,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(partialRef.conflict, isFalse);
      expect(partialRef.matchingCount, 2);
      expect(partialRef.ambiguousSource, isTrue);
      expect(partialRef.unresolvedLocks, <String>{'a', 'b'});
      expect(partialRef.doneCertain, <String, int>{
        'both': 1,
        'unrelated': 0,
      });
      expect(partialSettlement.reversalConflict, isFalse);
      expect(partialSettlement.unresolvedLockIds, <String>{'a', 'b'});
      expect(partialSettlement.hasBlockingUncertainty, isTrue);
      expect(partialSettlement.completedByLockId['both'], 1);
      expect(partialSettlement.completedByLockId['unrelated'], 0);
      expect(partialSettlement.ambiguousReversalEventIds, <String>{'x'});
      expect(_nextUndo(partial), isNull);
      expect(partialSettlement.completedByLockId['a'], 1);
      expect(partialSettlement.completedByLockId['b'], 1);

      // Two same-config positives with one negative: the identity of the
      // reversed row is unknown, but A's net is certainly 2 - 1 = 1.
      final sameConfig = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'x', delta: 1, config: 'A'),
        _event(1, step: 's1', eventId: 'x', delta: 1, config: 'A'),
        _event(
          2,
          step: 's2',
          eventId: 'u',
          delta: -1,
          revers: 'x',
        ),
      ];
      final sameRef = _reference(sameConfig, lockMap);
      final sameSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: sameConfig,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(sameRef.doneCertain['a'], 1);
      expect(sameRef.unresolvedLocks, isEmpty);
      expect(sameRef.ambiguousSource, isTrue);
      expect(sameRef.nextUndo, isNull);
      expect(sameSettlement.completedByLockId['a'], 1);
      expect(sameSettlement.unresolvedLockIds, isEmpty);
      expect(sameSettlement.ambiguousReversalEventIds, <String>{'x'});
      expect(_nextUndo(sameConfig), isNull);

      // Three positives A, A, B with two negatives: the both-lock sees every
      // source and must leave exactly one run; A-only and B-only can each be
      // the consumed one and are therefore unresolved.
      final overlapping = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'x', delta: 1, config: 'A'),
        _event(1, step: 's1', eventId: 'x', delta: 1, config: 'A'),
        _event(2, step: 's2', eventId: 'x', delta: 1, config: 'B'),
        _event(
          3,
          step: 's3',
          eventId: 'u1',
          delta: -1,
          revers: 'x',
        ),
        _event(
          4,
          step: 's4',
          eventId: 'u2',
          delta: -1,
          revers: 'x',
        ),
      ];
      final overlapRef = _reference(overlapping, lockMap);
      final overlapSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: overlapping,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(overlapRef.matchingCount, 6);
      expect(overlapRef.doneCertain, <String, int>{
        'both': 1,
        'unrelated': 0,
      });
      expect(overlapRef.unresolvedLocks, <String>{'a', 'b'});
      expect(overlapSettlement.completedByLockId['both'], 1);
      expect(overlapSettlement.completedByLockId['unrelated'], 0);
      expect(overlapSettlement.unresolvedLockIds, <String>{'a', 'b'});
      expect(overlapSettlement.ambiguousReversalEventIds, <String>{'x'});
      expect(_nextUndo(overlapping), isNull);

      final threeNegatives = <ExecutionProgressEvent>[
        ...overlapping,
        _event(
          5,
          step: 's5',
          eventId: 'u3',
          delta: -1,
          revers: 'x',
        ),
      ];
      final exhaustedRef = _reference(threeNegatives, lockMap);
      final exhaustedSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: threeNegatives,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(exhaustedRef.matchingCount, 6);
      expect(exhaustedRef.unresolvedLocks, isEmpty);
      expect(exhaustedRef.doneCertain, <String, int>{
        'a': 0,
        'b': 0,
        'both': 0,
        'unrelated': 0,
      });
      expect(exhaustedSettlement.unresolvedLockIds, isEmpty);
      expect(exhaustedSettlement.completedByLockId, <String, int>{
        'a': 0,
        'b': 0,
        'both': 0,
        'unrelated': 0,
      });

      // More independent negative operations than original rows is a conflict,
      // not an invitation to skip the surplus negative row.
      final overReversed = sourceRows(negativeCount: 3);
      final overRef = _reference(overReversed, lockMap);
      final overSettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: overReversed,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(overRef.conflict, isTrue);
      expect(overRef.unresolvedLocks, lockMap.keys.toSet());
      expect(overRef.adoptionAllowed, isFalse);
      expect(overSettlement.reversalConflict, isTrue);
      expect(overSettlement.unresolvedLockIds, lockMap.keys.toSet());
      expect(overSettlement.hasBlockingUncertainty, isTrue);
      expect(overSettlement.ambiguousReversalEventIds, isEmpty);
      expect(overSettlement.rawNetRuns, 0);
    },
  );

  test(
    'P4.517 exact step evidence wins, retries stay idempotent, and every M5 domain case matches hand expectation',
    () {
      final locks = <RunLockSpec>[
        _lock('a', <String>['A']),
        _lock('b', <String>['B']),
        _lock('both', <String>['A', 'B']),
        _lock('unrelated', <String>['C']),
      ];
      final lockMap = <String, List<String>>{
        'a': <String>['A'],
        'b': <String>['B'],
        'both': <String>['A', 'B'],
        'unrelated': <String>['C'],
      };

      final exactEvents = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'x', delta: 1, config: 'A'),
        _event(1, step: 's1', eventId: 'x', delta: 1, config: 'B'),
        _event(2, step: 's1', eventId: 'u', delta: -1, revers: 'x'),
      ];
      for (final ordered in <List<ExecutionProgressEvent>>[
        exactEvents,
        exactEvents.reversed.toList(),
      ]) {
        final ref = _reference(ordered, lockMap);
        final settlement = PlannerLockAccounting.settle(
          locks: locks,
          events: ordered,
          evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
        );
        expect(ref.doneCertain, <String, int>{
          'a': 1,
          'b': 0,
          'both': 1,
          'unrelated': 0,
        });
        expect(ref.ambiguousSource, isFalse);
        expect(ref.unresolvedLocks, isEmpty);
        expect(ref.nextUndo, <String>['s0', 'x']);
        expect(settlement.completedByLockId, <String, int>{
          'a': 1,
          'b': 0,
          'both': 1,
          'unrelated': 0,
        });
        expect(settlement.unresolvedLockIds, isEmpty);
        expect(settlement.ambiguousReversalEventIds, isEmpty);
        expect(_nextUndo(ordered), <String>['s0', 'x']);
      }

      final retryEvents = <ExecutionProgressEvent>[
        _event(0, step: 's0', eventId: 'a', delta: 1, config: 'A'),
        _event(
          1,
          step: 's0',
          eventId: 'u',
          delta: -1,
          revers: 'a',
        ),
        _event(
          2,
          step: 's0',
          eventId: 'u',
          delta: -1,
          revers: 'a',
        ),
      ];
      final retryRef = _reference(retryEvents, lockMap);
      final retrySettlement = PlannerLockAccounting.settle(
        locks: locks,
        events: retryEvents,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      expect(retryRef.conflict, isFalse);
      expect(retryRef.rowCount, 2);
      expect(retryRef.doneCertain['a'], 0);
      expect(retrySettlement.reversalConflict, isFalse);
      expect(retrySettlement.completedByLockId['a'], 0);
      expect(retrySettlement.unresolvedLockIds, isEmpty);
      expect(retrySettlement.rawNetRuns, 0);

      // Complete M5 domain: n=2..4 sources, 1..n independent negative rows.
      // The expected outcome is derived by hand for this simple A/B lock:
      //   * no A sources -> net 0 certain;
      //   * all sources A -> n-k remains;
      //   * mixed but k == n -> every source is consumed, net 0 certain;
      //   * mixed and k < n -> some legal matching leaves an A source,
      //     another consumes it, so only the A lock is unresolved.
      var compared = 0;
      for (var n = 2; n <= 4; n++) {
        for (var mask = 0; mask < (1 << n); mask++) {
          final aSources = List<int>.generate(n, (i) => i)
              .where((i) => (mask & (1 << i)) == 0)
              .length;
          for (var k = 1; k <= n; k++) {
            final events = <ExecutionProgressEvent>[
              for (var j = 0; j < n; j++)
                _event(
                  j,
                  step: 's$j',
                  eventId: 'shared',
                  delta: 1,
                  config: (mask & (1 << j)) == 0 ? 'A' : 'B',
                ),
              for (var j = 0; j < k; j++)
                _event(
                  n + j,
                  step: 'undo$j',
                  eventId: 'u$j',
                  delta: -1,
                  revers: 'shared',
                ),
            ];
            final settlement = PlannerLockAccounting.settle(
              locks: <RunLockSpec>[_lock('Aonly', <String>['A'])],
              events: events,
              evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
            );
            final ref = refSettleLedger(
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
              locks: const <String, List<String>>{
                'Aonly': <String>['A'],
              },
            );
            final int? expectedDone;
            final bool expectedUnresolved;
            if (aSources == 0) {
              expectedDone = 0;
              expectedUnresolved = false;
            } else if (aSources == n) {
              expectedDone = n - k;
              expectedUnresolved = false;
            } else if (k == n) {
              expectedDone = 0;
              expectedUnresolved = false;
            } else {
              expectedDone = null;
              expectedUnresolved = true;
            }
            expect(ref.conflict, isFalse);
            expect(settlement.reversalConflict, isFalse);
            expect(settlement.unresolvedLockIds.contains('Aonly'),
                expectedUnresolved,
                reason: 'n=$n mask=$mask k=$k')
            ;
            expect(ref.unresolvedLocks.contains('Aonly'), expectedUnresolved,
                reason: 'reference n=$n mask=$mask k=$k');
            if (expectedDone != null) {
              expect(settlement.completedByLockId['Aonly'], expectedDone,
                  reason: 'hand n=$n mask=$mask k=$k');
              expect(ref.doneCertain['Aonly'], expectedDone,
                  reason: 'reference n=$n mask=$mask k=$k');
            } else {
              expect(ref.doneCertain.containsKey('Aonly'), isFalse);
            }
            expect(
              settlement.ambiguousReversalEventIds.isNotEmpty,
              ref.ambiguousSource,
              reason: 'source ambiguity n=$n mask=$mask k=$k',
            );
            expect(
              ref.ambiguousSource,
              n > 1,
              reason: 'complete bipartite group with n>1 has ambiguous identity',
            );
            compared++;
          }
        }
      }
      expect(compared, 96);
      debugPrintSynchronously(
        'P4.517 M5: compared=$compared hand=96/96 mismatches=0',
      );
    },
  );

  testWidgets(
    'P4.517 linked exhausted reversal traverses AccountStore cold open and real adoption',
    (tester) async {
      p6ThirdEvent = false;
      p6BothDrops = true;
      p6ClosingQuest = false;
      addTearDown(() => p6BothDrops = false);
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      final env = _PageEnv(
        dir: built.dir,
        deps: built.deps,
        ctrl: built.ctrl,
        key: built.key,
        t2Name: built.t2Name,
      );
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
      final records = <PlanExecutionEventRecord>[
        PlanExecutionEventRecord(
          accountKey: env.key,
          planId: planId,
          stepId: 'step_0',
          eventId: 'linked',
          runsDelta: 1,
          recordedAtUtc: p6ProbeNow.subtract(const Duration(minutes: 10)),
          planRevision: problem.planRevision,
          actualChoiceId: a,
          applicableLockIds: const <String>['cap'],
        ),
        PlanExecutionEventRecord(
          accountKey: env.key,
          planId: planId,
          stepId: 'step_1',
          eventId: 'linked',
          runsDelta: 1,
          recordedAtUtc: p6ProbeNow.subtract(const Duration(minutes: 9)),
          planRevision: problem.planRevision,
          actualChoiceId: b,
        ),
        for (var i = 0; i < 2; i++)
          PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_${2 + i}',
            eventId: 'undo_$i',
            runsDelta: -1,
            recordedAtUtc: p6ProbeNow.subtract(
              Duration(minutes: 8 - i),
            ),
            planRevision: problem.planRevision,
            revertedEventId: 'linked',
          ),
      ];
      for (var i = 0; i < records.length; i++) {
        expect(
          env.deps.accountStore!.recordExecution(
            event: records[i],
            requestContext: RequestContext(
              accountKey: env.key,
              planId: planId,
              requestId: 117000 + i,
            ),
          ),
          isTrue,
        );
      }
      expect(records, hasLength(4));
      await env.cold(tester);
      c = env.ctrl;
      final current = c.plannerProblemForAccount(env.key)!;
      final settlement = current.executionSettlement!;
      final rows = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(rows, hasLength(4));
      expect(
        rows.map((row) => row.runsDelta).toList(),
        <int>[1, 1, -1, -1],
      );
      expect(rows.fold<int>(0, (sum, row) => sum + row.runsDelta), 0);
      expect(rows[0].actualChoiceId, a);
      expect(rows[1].actualChoiceId, b);
      expect(rows[2].revertedEventId, 'linked');
      expect(rows[3].revertedEventId, 'linked');

      expect(settlement.reversalConflict, isFalse);
      expect(settlement.unresolvedLockIds, isEmpty);
      expect(settlement.pendingReviewExecutionKeys, isEmpty);
      expect(settlement.hasBlockingUncertainty, isFalse);
      expect(settlement.rawNetRuns, 0);
      expect(settlement.completedByLockId['cap'], 0);
      expect(settlement.ambiguousReversalEventIds, <String>{'linked'});
      expect(current.hardConstraintError, isNull);
      expect(c.activeCompletedRunsByLockId['cap'], 0);
      expect(
        _nextUndo(
          rows
              .map(
                (row) => ExecutionProgressEvent(
                  accountKey: row.accountKey,
                  planId: row.planId,
                  stepId: row.stepId,
                  eventId: row.eventId,
                  runsDelta: row.runsDelta,
                  recordedAtUtc: row.recordedAtUtc,
                  revertedEventId: row.revertedEventId,
                  actualChoiceId: row.actualChoiceId,
                  applicableLockIds: row.applicableLockIds,
                ),
              )
              .toList(growable: false),
        ),
        isNull,
      );
      final payload = c.activeTab!.evaluation!.solverPayload!;
      expect(payload.hasPlan, isTrue);
      final plannedA = payload.stepBreakdowns
          .where((step) => step.choiceId == a)
          .fold<int>(0, (sum, step) => sum + step.runs);
      expect(plannedA, 1);
      final lock = current.request.locks.single;
      expect(lock.min, 1);
      expect(lock.max, 1);
      final adopted = c.adoptActivePlan();
      debugPrintSynchronously(
        'P4.517 linked cold: rows=${rows.map((r) => r.runsDelta).toList()} '
        'net=${settlement.rawNetRuns} done=${settlement.completedByLockId} '
        'ambiguous=${settlement.ambiguousReversalEventIds} '
        'pending=${settlement.pendingReviewExecutionKeys} '
        'unresolved=${settlement.unresolvedLockIds} plannedA=$plannedA '
        'errors=${current.hardConstraintError?.causeCode} adopted=$adopted',
      );
      expect(adopted, isTrue);
      await env.finish(tester);
    },
  );
}

final class _PageEnv {
  _PageEnv({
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
