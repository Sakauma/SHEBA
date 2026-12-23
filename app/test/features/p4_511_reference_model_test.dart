// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';

import 'support/independent_execution_reference.dart';

/// Semantics of the handoff vectors.json are copied into this immutable test
/// fixture. The test never reads the handoff directory or any production
/// settlement implementation.
const List<Map<String, Object?>> _timeCases = <Map<String, Object?>>[
  <String, Object?>{
    'id': 'T1-K1',
    'raw': <Object?>[
      <int>[1, 15],
    ],
    'prior': <int>[1, 8],
    'cuts': <int>[7],
    'lock': <Object?>[
      <int>[1, 7],
    ],
    'answers': <Object?>[
      <int>[1, 7],
      <int>[7, 8],
    ],
    'pick': <int>[7, 8],
    'expect': <String, Object?>{
      'confirmation': <int>[7, 8],
      'done': 0,
      'pending': 0,
      'remaining': <int>[1, 1],
      'lockBounds': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'T2-K2',
    'raw': <Object?>[
      <int>[1, 15],
    ],
    'prior': <int>[1, 8],
    'cuts': <int>[7],
    'lock': <Object?>[
      <int>[1, 7],
    ],
    'answers': <Object?>[
      <int>[1, 7],
      <int>[7, 8],
    ],
    'pick': <int>[1, 7],
    'expect': <String, Object?>{
      'confirmation': <int>[1, 7],
      'done': 1,
      'pending': 0,
      'remaining': <int>[0, 0],
      'lockBounds': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'T3-K3',
    'raw': <Object?>[
      <int>[1, 8],
      <int>[8, 15],
    ],
    'prior': <int>[1, 8],
    'cuts': <int>[7, 8],
    'lock': <Object?>[
      <int>[1, 7],
    ],
    'answers': <Object?>[
      <int>[1, 7],
      <int>[7, 8],
    ],
    'pick': <int>[7, 8],
    'expect': <String, Object?>{
      'confirmation': <int>[7, 8],
      'done': 0,
      'pending': 0,
      'remaining': <int>[1, 1],
      'lockBounds': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'T4-gap',
    'raw': <Object?>[
      <int>[1, 4],
      <int>[7, 10],
    ],
    'prior': null,
    'cuts': <int>[2, 5, 8],
    'lock': <Object?>[
      <int>[1, 4],
    ],
    'answers': <Object?>[
      <int>[1, 2],
      <int>[2, 4],
      <int>[7, 8],
      <int>[8, 10],
    ],
    'reject': <int>[4, 7],
    'expect': <String, Object?>{
      'confirmation': null,
      'pending': 1,
      'adopt': false,
    },
  },
  <String, Object?>{
    'id': 'T5-span',
    'raw': <Object?>[
      <int>[1, 15],
    ],
    'prior': null,
    'cuts': <int>[7, 8],
    'lock': <Object?>[
      <int>[1, 7],
      <int>[7, 8],
      <int>[8, 15],
    ],
    'expect': <String, Object?>{
      'confirmation': null,
      'done': 1,
      'pending': 0,
      'remaining': <int>[0, 0],
      'lockBounds': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'T6-touch',
    'raw': <Object?>[
      <int>[1, 15],
    ],
    'prior': <int>[7, 8],
    'cuts': <int>[7, 8],
    'lock': <Object?>[
      <int>[8, 15],
    ],
    'expect': <String, Object?>{
      'confirmation': <int>[7, 8],
      'done': 0,
      'pending': 0,
      'remaining': <int>[1, 1],
      'lockBounds': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'T7-repeat',
    'raw': <Object?>[
      <int>[1, 15],
    ],
    'prior': <int>[7, 8],
    'cuts': <int>[1, 7, 8, 12],
    'lock': <Object?>[
      <int>[7, 8],
    ],
    'reject': <int>[1, 8],
    'expect': <String, Object?>{
      'confirmation': <int>[7, 8],
      'done': 1,
      'pending': 0,
      'remaining': <int>[0, 0],
      'lockBounds': <int>[1, 1],
    },
  },
];

const List<Map<String, Object?>> _ledgerCases = <Map<String, Object?>>[
  <String, Object?>{
    'id': 'L1-K4',
    'rows': <Object?>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'A'],
      <Object?>['s1', 'u', -1, 'x', 'A'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
    },
    'expect': <String, Object?>{
      'net': 1,
      'done': <String, Object?>{'a': 1},
      'reversedSource': <Object?>['s1', 'x'],
      'nextUndo': <Object?>['s0', 'x'],
    },
  },
  <String, Object?>{
    'id': 'L2-K5',
    'rows': <Object?>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'A'],
      <Object?>['s2', 'u', -1, 'x', 'A'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
    },
    'expect': <String, Object?>{
      'net': 1,
      'done': <String, Object?>{'a': 1},
      'source': 'ambiguous',
      'nextUndo': null,
      'fixedRuns': 2,
      'remaining': <int>[1, 1],
    },
  },
  <String, Object?>{
    'id': 'L3-different',
    'rows': <Object?>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'B'],
      <Object?>['s2', 'u', -1, 'x', null],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
      'b': <Object?>['B'],
      'both': <Object?>['A', 'B'],
      'neither': <Object?>['C'],
    },
    'expect': <String, Object?>{
      'net': 1,
      'done': <String, Object?>{'both': 1, 'neither': 0},
      'unresolved': <Object?>['a', 'b'],
      'adoptWithUnresolvedLocks': false,
      'nextUndo': null,
    },
  },
  <String, Object?>{
    'id': 'L4-H6',
    'rows': <Object?>[
      <Object?>['s1', 'b', 1, null, 'B'],
      <Object?>['s0', 'a', 1, null, 'A'],
      <Object?>['s2', 'u', -1, 'a', 'A'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
      'b': <Object?>['B'],
    },
    'expect': <String, Object?>{
      'net': 1,
      'done': <String, Object?>{'a': 0, 'b': 1},
      'nextUndo': <Object?>['s1', 'b'],
      'afterUndo': <String, Object?>{
        'net': 0,
        'done': <String, Object?>{'a': 0, 'b': 0},
      },
    },
  },
  <String, Object?>{
    'id': 'L5-overlap',
    'rows': <Object?>[
      <Object?>['s0', 'a', 3, null, 'A'],
      <Object?>['s1', 'b', 1, null, 'B'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
      'both': <Object?>['A', 'B'],
    },
    'expect': <String, Object?>{
      'net': 4,
      'done': <String, Object?>{'a': 3, 'both': 4},
    },
  },
  <String, Object?>{
    'id': 'L6-retry',
    'rows': <Object?>[
      <Object?>['s0', 'a', 3, null, 'A'],
      <Object?>['s0', 'u', -3, 'a', 'A'],
    ],
    'retry': <Object?>['s0', 'u', -3, 'a', 'A'],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
    },
    'expect': <String, Object?>{
      'net': 0,
      'done': <String, Object?>{'a': 0},
      'rowCount': 2,
      'nextUndo': null,
      'newRevisionOnRetry': false,
    },
  },
  <String, Object?>{
    'id': 'L7-badChain',
    'rows': <Object?>[
      <Object?>['s0', 'a', 1, null, 'A'],
      <Object?>['s0', 'u', -1, 'a', 'A'],
      <Object?>['s0', 'u2', -1, 'u', 'A'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
    },
    'expect': <String, Object?>{
      'conflict': true,
      'adoptWithUnresolvedLocks': false,
      'writeNewReversal': false,
    },
  },
  <String, Object?>{
    'id': 'L8-linked',
    'rows': <Object?>[
      <Object?>['s0', 'x', 1, null, 'A'],
      <Object?>['s1', 'x', 1, null, 'B'],
      <Object?>['s2', 'u', -1, 'x', null],
      <Object?>['s0', 'v', -1, 'x', 'A'],
    ],
    'locks': <String, Object?>{
      'a': <Object?>['A'],
      'b': <Object?>['B'],
      'both': <Object?>['A', 'B'],
    },
    'expect': <String, Object?>{
      'net': 0,
      'done': <String, Object?>{'a': 0, 'b': 0, 'both': 0},
      'nextUndo': null,
    },
  },
];

List<String>? _stringPair(Object? value) => value == null
    ? null
    : (value as List<Object?>).cast<String>().toList(growable: false);

void main() {
  test('P4.511 reference time model settles all 7 design vectors', () {
    for (final vector in _timeCases) {
      final id = vector['id']! as String;
      final raw = refIntervals(vector['raw']! as List<Object?>);
      final priorRaw = vector['prior'] as List<Object?>?;
      final prior = priorRaw == null ? null : refInterval(priorRaw.cast<int>());
      final cuts = (vector['cuts']! as List<Object?>).cast<int>();
      final lock = refIntervals(vector['lock']! as List<Object?>);
      final pickRaw = vector['pick'] as List<Object?>?;
      final pick = pickRaw == null ? null : refInterval(pickRaw.cast<int>());
      final outcome = refSettleTime(
        raw: raw,
        prior: prior,
        cuts: cuts,
        lockCoverage: lock,
        pick: pick,
      );
      if (vector.containsKey('answers')) {
        final answers = refIntervals(vector['answers']! as List<Object?>);
        for (final answer in answers) {
          expect(
            outcome.choices,
            contains(answer),
            reason: '$id answer $answer',
          );
        }
        expect(
          outcome.choices,
          hasLength(answers.length),
          reason: '$id choices',
        );
      }
      final rejectRaw = vector['reject'] as List<Object?>?;
      if (rejectRaw != null) {
        expect(
          outcome.choices,
          isNot(contains(refInterval(rejectRaw.cast<int>()))),
          reason: '$id reject must stay excluded',
        );
      }
      final expectMap = vector['expect']! as Map<String, Object?>;
      final expectedConfirmation = expectMap['confirmation'] as List<Object?>?;
      expect(
        outcome.confirmation,
        expectedConfirmation == null
            ? null
            : refInterval(expectedConfirmation.cast<int>()),
        reason: '$id confirmation',
      );
      if (expectMap.containsKey('done')) {
        expect(outcome.done, expectMap['done'], reason: '$id done');
      }
      if (expectMap.containsKey('pending')) {
        expect(outcome.pending, expectMap['pending'], reason: '$id pending');
      }
      if (expectMap.containsKey('remaining')) {
        expect(
          <int>[outcome.remainingMin, outcome.remainingMax],
          (expectMap['remaining']! as List<Object?>).cast<int>(),
          reason: '$id remaining',
        );
      }
      if (expectMap.containsKey('adopt')) {
        expect(outcome.adoptable, expectMap['adopt'], reason: '$id adopt');
      }
    }
  });

  test('P4.511 reference ledger model settles all 8 design vectors', () {
    var count = 0;
    for (final vector in _ledgerCases) {
      count++;
      final id = vector['id']! as String;
      final rows = <RefLedgerRow>[
        for (final raw in vector['rows']! as List<Object?>)
          refRow((raw! as List).cast<Object?>()),
      ];
      final locksRaw = vector['locks']! as Map<String, Object?>;
      final locks = <String, List<String>>{
        for (final entry in locksRaw.entries)
          entry.key: (entry.value! as List<Object?>).cast<String>(),
      };
      final outcome = refSettleLedger(rows: rows, locks: locks);
      final expectMap = vector['expect']! as Map<String, Object?>;
      if (expectMap.containsKey('net')) {
        expect(outcome.net, expectMap['net'], reason: '$id net');
      }
      if (expectMap.containsKey('done')) {
        final expectedDone = (expectMap['done']! as Map<String, Object?>).map(
          (key, value) => MapEntry(key, value! as int),
        );
        for (final entry in expectedDone.entries) {
          expect(
            outcome.doneCertain[entry.key],
            entry.value,
            reason: '$id done ${entry.key}',
          );
        }
      }
      if (expectMap.containsKey('source')) {
        expect(
          outcome.ambiguousSource,
          expectMap['source'] == 'ambiguous',
          reason: '$id source',
        );
        expect(outcome.reversedSource, isNull, reason: '$id source omitted');
      }
      if (expectMap.containsKey('reversedSource')) {
        expect(
          outcome.reversedSource,
          _stringPair(expectMap['reversedSource']),
          reason: '$id reversedSource',
        );
      }
      if (expectMap.containsKey('nextUndo')) {
        expect(
          outcome.nextUndo,
          _stringPair(expectMap['nextUndo']),
          reason: '$id nextUndo',
        );
      }
      if (expectMap.containsKey('unresolved')) {
        expect(
          outcome.unresolvedLocks,
          (expectMap['unresolved']! as List<Object?>).cast<String>().toSet(),
          reason: '$id unresolved',
        );
      }
      if (expectMap.containsKey('adoptWithUnresolvedLocks')) {
        expect(
          outcome.adoptionAllowed,
          expectMap['adoptWithUnresolvedLocks'],
          reason: '$id adoption',
        );
      }
      if (expectMap.containsKey('conflict')) {
        expect(
          outcome.conflict,
          expectMap['conflict'],
          reason: '$id conflict',
        );
      }
      if (expectMap.containsKey('newRevisionOnRetry')) {
        final retryRaw = vector['retry']! as List<Object?>;
        final retryRows = <RefLedgerRow>[
          ...rows,
          refRow((retryRaw as List).cast<Object?>()),
        ];
        final afterRetry = refSettleLedger(rows: retryRows, locks: locks);
        expect(afterRetry.rowCount, expectMap['rowCount'], reason: '$id rows');
        expect(
          afterRetry.rowCount == outcome.rowCount,
          !(expectMap['newRevisionOnRetry']! as bool),
          reason: '$id retry revision',
        );
      }
      if (expectMap.containsKey('afterUndo')) {
        final after = expectMap['afterUndo']! as Map<String, Object?>;
        final next = outcome.nextUndo!;
        final afterRows = <RefLedgerRow>[
          ...rows,
          RefLedgerRow(
            stepId: 's_after',
            eventId: 'undo_after',
            delta: -1,
            revertedEventId: next[1],
            config: rows.firstWhere(
              (row) => row.stepId == next[0] && row.eventId == next[1],
            ).config,
          ),
        ];
        final afterOutcome = refSettleLedger(rows: afterRows, locks: locks);
        expect(afterOutcome.net, after['net'], reason: '$id afterUndo net');
        final afterDone = (after['done']! as Map<String, Object?>).map(
          (key, value) => MapEntry(key, value! as int),
        );
        for (final entry in afterDone.entries) {
          expect(
            afterOutcome.doneCertain[entry.key],
            entry.value,
            reason: '$id afterUndo ${entry.key}',
          );
        }
      }
    }
    expect(count, 8);
  });
}
