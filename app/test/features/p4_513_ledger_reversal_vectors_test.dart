// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

String _choice(String config) {
  final window = PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, 1),
    endUtc: DateTime.utc(2026, 12, 15),
  );
  return PlannerChoiceIdentity.withWindowId(
    'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
    window,
  );
}

final class _VectorCase {
  const _VectorCase({
    required this.id,
    required this.rows,
    required this.locks,
    required this.expect,
    this.fixedTotal,
  });

  final String id;
  final List<List<Object?>> rows;
  final Map<String, List<String>> locks;
  final Map<String, Object?> expect;
  final int? fixedTotal;
}

final List<_VectorCase> _cases = <_VectorCase>[
  const _VectorCase(
    id: 'L1-K4',
    rows: <List<Object?>>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'A'],
      <Object?>['s1', 'u', -1, 'x', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
    },
    expect: <String, Object?>{
      'net': 1,
      'done': <String, int>{'a': 1},
      'reversedSource': <String>['s1', 'x'],
      'nextUndo': <String>['s0', 'x'],
    },
  ),
  const _VectorCase(
    id: 'L2-K5',
    rows: <List<Object?>>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'A'],
      <Object?>['s2', 'u', -1, 'x', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
    },
    fixedTotal: 2,
    expect: <String, Object?>{
      'net': 1,
      'done': <String, int>{'a': 1},
      'sourceAmbiguous': true,
      'nextUndo': null,
      'remaining': <int>[1, 1],
    },
  ),
  const _VectorCase(
    id: 'L3-different',
    rows: <List<Object?>>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'B'],
      <Object?>['s2', 'u', -1, 'x', null],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
      'b': <String>['B'],
      'both': <String>['A', 'B'],
      'neither': <String>['C'],
    },
    expect: <String, Object?>{
      'net': 1,
      'done': <String, int>{'both': 1, 'neither': 0},
      'unresolved': <String>['a', 'b'],
      'adopt': false,
      'nextUndo': null,
    },
  ),
  const _VectorCase(
    id: 'L4-H6',
    rows: <List<Object?>>[
      <Object?>['s1', 'b', 1, null, 'B'],
      <Object?>['s0', 'a', 1, null, 'A'],
      <Object?>['s2', 'u', -1, 'a', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
      'b': <String>['B'],
    },
    expect: <String, Object?>{
      'net': 1,
      'done': <String, int>{'a': 0, 'b': 1},
      'nextUndo': <String>['s1', 'b'],
    },
  ),
  const _VectorCase(
    id: 'L5-overlap',
    rows: <List<Object?>>[
      <Object?>['s0', 'a', 3, null, 'A'],
      <Object?>['s1', 'b', 1, null, 'B'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
      'both': <String>['A', 'B'],
    },
    expect: <String, Object?>{
      'net': 4,
      'done': <String, int>{'a': 3, 'both': 4},
    },
  ),
  const _VectorCase(
    id: 'L6-retry',
    rows: <List<Object?>>[
      <Object?>['s0', 'a', 3, null, 'A'],
      <Object?>['s0', 'u', -3, 'a', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
    },
    expect: <String, Object?>{
      'net': 0,
      'done': <String, int>{'a': 0},
      'nextUndo': null,
      'rowCount': 2,
    },
  ),
  const _VectorCase(
    id: 'L7-badChain',
    rows: <List<Object?>>[
      <Object?>['s0', 'a', 1, null, 'A'],
      <Object?>['s0', 'u', -1, 'a', 'A'],
      <Object?>['s0', 'u2', -1, 'u', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
    },
    expect: <String, Object?>{
      'conflict': true,
      'adopt': false,
    },
  ),
  const _VectorCase(
    id: 'L8-linked',
    rows: <List<Object?>>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'B'],
      <Object?>['s2', 'u', -1, 'x', null],
      <Object?>['s0', 'v', -1, 'x', 'A'],
    ],
    locks: <String, List<String>>{
      'a': <String>['A'],
      'b': <String>['B'],
      'both': <String>['A', 'B'],
    },
    expect: <String, Object?>{
      'net': 0,
      'done': <String, int>{'a': 0, 'b': 0, 'both': 0},
      'nextUndo': null,
    },
  ),
];

ExecutionProgressEvent _event(
  int index,
  List<Object?> row,
) {
  final config = row[4] as String?;
  return ExecutionProgressEvent(
    accountKey: AccountKey('synthetic-p4513'),
    planId: 'plan-p4513',
    stepId: row[0]! as String,
    eventId: row[1]! as String,
    runsDelta: row[2]! as int,
    recordedAtUtc: DateTime.utc(2026, 12, 8, 2).add(Duration(seconds: index)),
    revertedEventId: row[3] as String?,
    actualChoiceId: config == null ? '' : _choice(config),
  );
}

List<RunLockSpec> _locks(_VectorCase vector) => <RunLockSpec>[
  for (final entry in vector.locks.entries)
    RunLockSpec(
      lockId: entry.key,
      choiceIds: <String>[
        for (final config in entry.value) _choice(config),
      ],
      minTotalRuns: vector.fixedTotal ?? 0,
      maxTotalRuns: vector.fixedTotal ?? 10,
    ),
];

List<String>? _nextUndo(PlannerExecutionSettlement settlement, List<ExecutionProgressEvent> events) {
  final index = PlannerLockAccounting.lastRevertableSourceIndex(
    events.map(PlannerLockAccounting.identityFact).toList(growable: false),
  );
  if (index == null) return null;
  return <String>[events[index].stepId, events[index].eventId];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.513 production settlement matches all 8 ledger/reversal design vectors', () {
    for (final vector in _cases) {
      final events = <ExecutionProgressEvent>[
        for (var i = 0; i < vector.rows.length; i++)
          _event(i, vector.rows[i]),
      ];
      final locks = _locks(vector);
      final settlement = PlannerLockAccounting.settle(
        locks: locks,
        events: events,
        evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
      );
      if (vector.expect.containsKey('net')) {
        expect(
          settlement.rawNetRuns,
          vector.expect['net'],
          reason: '${vector.id} net',
        );
      }
      final expectedDone = vector.expect['done'] as Map<String, int>?;
      if (expectedDone != null) {
        for (final entry in expectedDone.entries) {
          expect(
            settlement.completedByLockId[entry.key],
            entry.value,
            reason: '${vector.id} done ${entry.key}',
          );
        }
      }
      if (vector.expect.containsKey('sourceAmbiguous')) {
        expect(
          settlement.ambiguousReversalEventIds,
          contains('x'),
          reason: '${vector.id} source ambiguous',
        );
        expect(
          settlement.completedByLockId,
          <String, int>{'a': 1},
          reason: '${vector.id} same-config net is still certain',
        );
        expect(
          settlement.pendingReviewExecutionKeys,
          isEmpty,
          reason: '${vector.id} source identity ambiguity is not net uncertainty',
        );
        expect(
          settlement.unresolvedLockIds,
          isEmpty,
          reason: '${vector.id} no affected lock is uncertain',
        );
      }
      if (vector.expect.containsKey('unresolved')) {
        expect(
          settlement.unresolvedLockIds,
          (vector.expect['unresolved']! as List<String>).toSet(),
          reason: '${vector.id} unresolved locks',
        );
        expect(
          settlement.completedByLockId['a'],
          isNotNull,
          reason: '${vector.id} conservative count retained',
        );
      }
      if (vector.expect.containsKey('conflict')) {
        expect(
          settlement.reversalConflict,
          vector.expect['conflict'],
          reason: '${vector.id} conflict',
        );
      }
      if (vector.expect.containsKey('adopt')) {
        expect(
          settlement.hasBlockingUncertainty,
          !(vector.expect['adopt']! as bool),
          reason: '${vector.id} adopt',
        );
      }
      if (vector.expect.containsKey('nextUndo')) {
        expect(
          _nextUndo(settlement, events),
          vector.expect['nextUndo'],
          reason: '${vector.id} nextUndo',
        );
      }
      if (vector.fixedTotal != null) {
        final lock = RunLockSpec(
          lockId: 'a',
          choiceIds: <String>[_choice('A')],
          minTotalRuns: vector.fixedTotal,
          maxTotalRuns: vector.fixedTotal,
          completedRuns: settlement.completedByLockId['a'] ?? 0,
        );
        expect(
          <int?>[lock.remainingMinRuns, lock.remainingMaxRuns],
          vector.expect['remaining'],
          reason: '${vector.id} remaining',
        );
      }
      if (vector.id == 'L1-K4') {
        // The unique source is s1:x, not the later/larger candidate order.
        expect(
          settlement.decisionsByExecutionKey.length,
          2,
          reason: 'both positive rows are settled',
        );
      }
      if (vector.id == 'L4-H6') {
        final afterRows = <List<Object?>>[
          ...vector.rows,
          <Object?>['s_after', 'undo_after', -1, 'b', 'B'],
        ];
        final afterEvents = <ExecutionProgressEvent>[
          for (var i = 0; i < afterRows.length; i++) _event(i, afterRows[i]),
        ];
        final after = PlannerLockAccounting.settle(
          locks: locks,
          events: afterEvents,
          evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
        );
        expect(after.rawNetRuns, 0);
        expect(after.completedByLockId, <String, int>{'a': 0, 'b': 0});
      }
      if (vector.id == 'L6-retry') {
        expect(events, hasLength(vector.expect['rowCount']));
        final ledger = ExecutionProgressLedger();
        for (final event in events) {
          expect(ledger.record(event), isTrue);
        }
        // Same operation key retry is rejected without a new ledger row.
        expect(ledger.record(events.last), isFalse);
        expect(
          ledger.netCompletedRuns(
            accountKey: events.first.accountKey,
            planId: events.first.planId,
          ),
          0,
        );
      }
    }
  });
}
