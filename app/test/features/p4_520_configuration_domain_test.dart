// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';

String _choice(String config) => PlannerChoiceIdentity.withWindowId(
  'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:$config',
  PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, 1),
    endUtc: DateTime.utc(2026, 12, 15),
  ),
);

final List<RunLockSpec> _locks = <RunLockSpec>[
  for (final entry in <String, List<String>>{
    'a': <String>['A'],
    'b': <String>['B'],
    'both': <String>['A', 'B'],
    'unrelated': <String>['C'],
  }.entries)
    RunLockSpec(
      lockId: entry.key,
      choiceIds: <String>[for (final config in entry.value) _choice(config)],
      minTotalRuns: 0,
      maxTotalRuns: 10,
    ),
];

const Map<String, List<String>> _lockConfigs = <String, List<String>>{
  'a': <String>['A'],
  'b': <String>['B'],
  'both': <String>['A', 'B'],
  'unrelated': <String>['C'],
};

final class _Row {
  const _Row(this.stepId, this.eventId, this.delta, this.revertedEventId,
      this.config);

  final String stepId;
  final String eventId;
  final int delta;
  final String? revertedEventId;
  final String? config;

  List<Object?> raw() => <Object?>[
    stepId,
    eventId,
    delta,
    revertedEventId,
    config,
  ];
}

final class _Outcome {
  const _Outcome({
    required this.conflict,
    required this.unresolved,
    required this.done,
    required this.ambiguous,
    required this.net,
    required this.matchingCount,
  });

  final bool conflict;
  final String unresolved;
  final String done;
  final String ambiguous;
  final int net;
  final int matchingCount;

  String get signature =>
      'conflict=$conflict unresolved=$unresolved done=$done '
      'ambiguous=$ambiguous net=$net';
}

String _stableMap(Map<String, int> input) {
  final keys = input.keys.toList()..sort();
  return '{${keys.map((key) => '$key:${input[key]}').join(',')}}';
}

String _stableSet(Set<String> input) {
  final values = input.toList()..sort();
  return '{${values.join(',')}}';
}

_Outcome _production(List<_Row> rows) {
  final settlement = PlannerLockAccounting.settle(
    locks: _locks,
    evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    events: <ExecutionProgressEvent>[
      for (var i = 0; i < rows.length; i++)
        ExecutionProgressEvent(
          accountKey: AccountKey('synthetic-p4520-domain'),
          planId: 'plan-p4520',
          stepId: rows[i].stepId,
          eventId: rows[i].eventId,
          runsDelta: rows[i].delta,
          recordedAtUtc: DateTime.utc(2026, 12, 1, 0, 0, i),
          revertedEventId: rows[i].revertedEventId,
          actualChoiceId: rows[i].config == null
              ? ''
              : _choice(rows[i].config!),
        ),
    ],
  );
  return _Outcome(
    conflict: settlement.reversalConflict,
    unresolved: _stableSet(settlement.unresolvedLockIds),
    done: _stableMap(settlement.completedByLockId),
    ambiguous: _stableSet(settlement.ambiguousReversalEventIds),
    net: settlement.rawNetRuns,
    matchingCount: 0,
  );
}

_Outcome _reference(List<_Row> rows) {
  final outcome = refSettleLedger(
    rows: <RefLedgerRow>[
      for (final row in rows) refRow(row.raw()),
    ],
    locks: _lockConfigs,
  );
  return _Outcome(
    conflict: outcome.conflict,
    unresolved: _stableSet(outcome.unresolvedLocks),
    done: _stableMap(
      outcome.conflict
          ? const <String, int>{}
          : <String, int>{
              'a': 0,
              'b': 0,
              'both': 0,
              'unrelated': 0,
              ...outcome.doneCertain,
            },
    ),
    ambiguous: '',
    net: rows.fold<int>(0, (sum, row) => sum + row.delta) < 0
        ? 0
        : rows.fold<int>(0, (sum, row) => sum + row.delta),
    matchingCount: outcome.matchingCount,
  );
}

Iterable<String> _words(int n, String alphabet) sync* {
  if (n == 0) {
    yield '';
    return;
  }
  for (final c in alphabet.split('')) {
    for (final suffix in _words(n - 1, alphabet)) {
      yield c + suffix;
    }
  }
}

// Independent oracle: each undo consumes one unused compatible original; A
// and B are the only known configurations and '?' is missing evidence.
Set<int> _remainingACounts(String free, String undo) {
  if (undo.isEmpty) return {free.split('').where((x) => x == 'A').length};
  final totals = <int>{};
  for (var i = 0; i < free.length; i++) {
    if (undo[0] != '?' && undo[0] != free[i]) continue;
    totals.addAll(
      _remainingACounts(
        free.replaceRange(i, i + 1, ''),
        undo.substring(1),
      ),
    );
  }
  return totals;
}

String _gridExpected(String sources, String undo) {
  final totals = _remainingACounts(sources, undo);
  if (totals.isEmpty) return 'conflict';
  if (totals.length > 1) return 'pending';
  return 'done${totals.single}';
}

List<List<Object?>> _rawGridRows(String sources, String undo) => <List<Object?>>[
  for (var i = 0; i < sources.length; i++)
    <Object?>['s$i', 'same', 1, null, sources[i]],
  for (var i = 0; i < undo.length; i++)
    <Object?>[
      'r$i',
      'u$i',
      -1,
      'same',
      undo[i] == '?' ? null : undo[i],
    ],
];

List<_Row> _rowsFromRaw(List<List<Object?>> raw) => <_Row>[
  for (final row in raw)
    _Row(
      row[0]! as String,
      row[1]! as String,
      row[2]! as int,
      row[3] as String?,
      row[4] as String?,
    ),
];

String _gridActual(_RowOutcome outcome) =>
    outcome.conflict
        ? 'conflict'
        : outcome.unresolved.contains('a')
        ? 'pending'
        : 'done${outcome.doneA}';

final class _RowOutcome {
  const _RowOutcome({
    required this.conflict,
    required this.unresolved,
    required this.doneA,
  });

  final bool conflict;
  final Set<String> unresolved;
  final int doneA;
}

_RowOutcome _gridSettle(List<_Row> rows) {
  final settlement = PlannerLockAccounting.settle(
    locks: <RunLockSpec>[
      RunLockSpec(
        lockId: 'a',
        choiceIds: <String>[_choice('A')],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
    ],
    evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    events: <ExecutionProgressEvent>[
      for (var i = 0; i < rows.length; i++)
        ExecutionProgressEvent(
          accountKey: AccountKey('synthetic-p4520-grid'),
          planId: 'grid',
          stepId: rows[i].stepId,
          eventId: rows[i].eventId,
          runsDelta: rows[i].delta,
          recordedAtUtc: DateTime.utc(2026, 12, 1, 0, 0, i),
          revertedEventId: rows[i].revertedEventId,
          actualChoiceId: rows[i].config == null
              ? ''
              : _choice(rows[i].config!),
        ),
    ],
  );
  return _RowOutcome(
    conflict: settlement.reversalConflict,
    unresolved: settlement.unresolvedLockIds,
    doneA: settlement.completedByLockId['a'] ?? 0,
  );
}

_RowOutcome _gridReference(List<_Row> rows) {
  final outcome = refSettleLedger(
    rows: <RefLedgerRow>[
      for (final row in rows) refRow(row.raw()),
    ],
    locks: const <String, List<String>>{
      'a': <String>['A'],
    },
  );
  return _RowOutcome(
    conflict: outcome.conflict,
    unresolved: outcome.unresolvedLocks,
    doneA: outcome.doneCertain['a'] ?? 0,
  );
}

List<List<_Row>> _permutations(List<_Row> rows) {
  if (rows.length <= 1) return <List<_Row>>[List<_Row>.of(rows)];
  final result = <List<_Row>>[];
  for (var i = 0; i < rows.length; i++) {
    final rest = List<_Row>.of(rows)..removeAt(i);
    for (final tail in _permutations(rest)) {
      result.add(<_Row>[rows[i], ...tail]);
    }
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.520 hand configuration mixtures match explicit expectations under every row order', () {
    final cases = <({String name, List<_Row> rows, String expected})>[
      (
        name: 'known+unknown unresolved',
        rows: const <_Row>[
          _Row('s0', 'shared', 1, null, 'A'),
          _Row('s1', 'shared', 1, null, 'B'),
          _Row('s2', 'undo', -1, 'shared', null),
        ],
        expected:
            'conflict=false unresolved={a,b} done={a:1,b:1,both:1,unrelated:0} '
            'ambiguous={shared} net=1',
      ),
      (
        name: 'known configuration restricts source',
        rows: const <_Row>[
          _Row('s0', 'shared', 1, null, 'A'),
          _Row('s1', 'shared', 1, null, 'B'),
          _Row('s2', 'undo', -1, 'shared', 'A'),
        ],
        expected:
            'conflict=false unresolved={} done={a:0,b:1,both:1,unrelated:0} '
            'ambiguous={} net=1',
      ),
      (
        name: 'known and unknown compose deterministically',
        rows: const <_Row>[
          _Row('s0', 'shared', 1, null, 'A'),
          _Row('s1', 'shared', 1, null, 'B'),
          _Row('u0', 'undo1', -1, 'shared', null),
          _Row('u1', 'undo2', -1, 'shared', 'A'),
        ],
        expected:
            'conflict=false unresolved={} done={a:0,b:0,both:0,unrelated:0} '
            'ambiguous={} net=0',
      ),
      (
        name: 'known contradictions have no legal pairing',
        rows: const <_Row>[
          _Row('s0', 'shared', 1, null, 'A'),
          _Row('s1', 'shared', 1, null, 'B'),
          _Row('u0', 'undo1', -1, 'shared', 'A'),
          _Row('u1', 'undo2', -1, 'shared', 'A'),
        ],
        expected: 'conflict=true',
      ),
      (
        name: 'empty reference is explicit conflict',
        rows: const <_Row>[
          _Row('s0', 'shared', 1, null, 'A'),
          _Row('s1', 'shared', 1, null, 'B'),
          _Row('u0', 'undo1', -1, null, 'A'),
        ],
        expected: 'conflict=true',
      ),
    ];
    for (final item in cases) {
      final permutations = _permutations(item.rows);
      expect(permutations.length, greaterThan(1));
      for (var p = 0; p < permutations.length; p++) {
        final rows = permutations[p];
        final production = _production(rows);
        if (item.expected == 'conflict=true') {
          expect(
            production.conflict,
            isTrue,
            reason: '${item.name} permutation=$p',
          );
          final reference = _reference(rows);
          expect(
            reference.conflict,
            isTrue,
            reason: '${item.name} reference permutation=$p',
          );
        } else {
          expect(
            production.signature,
            item.expected,
            reason: '${item.name} permutation=$p rows=${rows.map((r) => r.raw()).toList()}',
          );
          final reference = _reference(rows);
          expect(reference.conflict, isFalse, reason: '${item.name} ref conflict');
          final refUnresolved = _parseSet(reference.unresolved);
          expect(
            refUnresolved,
            _parseSet(_expectedUnresolved(item.expected)),
            reason: '${item.name} ref unresolved permutation=$p',
          );
          final expectedDone = _parseMap(_expectedDoneMap(item.expected));
          final refDone = _parseMap(reference.done);
          for (final entry in expectedDone.entries) {
            if (refUnresolved.contains(entry.key)) continue;
            expect(
              refDone[entry.key],
              entry.value,
              reason: '${item.name} ref done ${entry.key} permutation=$p',
            );
          }
        }
      }
    }
  });

  test('P4.520 366 configuration grid holds under non-time row order permutations', () {
    var cases = 0;
    var permutationsChecked = 0;
    var productionErrors = 0;
    var referenceErrors = 0;
    var missingOnly = 0;
    var missingErrors = 0;
    final firstDeviations = <String>[];
    final failures = <Map<String, Object?>>[];

    for (var n = 1; n <= 3; n++) {
      for (final sources in _words(n, 'AB')) {
        for (var k = 1; k <= n; k++) {
          for (final undo in _words(k, '?AB')) {
            cases++;
            final baseRaw = _rawGridRows(sources, undo);
            final baseRows = _rowsFromRaw(baseRaw);
            final expected = _gridExpected(sources, undo);
            final caseMissingOnly = undo.replaceAll('?', '').isEmpty;
            if (caseMissingOnly) {
              missingOnly++;
            }
            final variants = <({int seed, List<_Row> rows})>[
              (seed: 0, rows: baseRows),
              (
                seed: 1,
                rows: List<_Row>.of(baseRows.reversed),
              ),
              for (var seed = 2; seed <= 4; seed++)
                (
                  seed: seed,
                  rows: List<_Row>.of(baseRows)
                    ..shuffle(math.Random(cases * 97 + seed)),
                ),
            ];
            for (final variant in variants) {
              permutationsChecked++;
              final production = _gridActual(_gridSettle(variant.rows));
              final reference = _gridActual(_gridReference(variant.rows));
              if (production != expected) {
                productionErrors++;
                if (caseMissingOnly) {
                  missingErrors++;
                }
                final deviation =
                    'case=$cases seed=${variant.seed} sources=$sources '
                    'undo=$undo expected=$expected production=$production '
                    'rows=${baseRaw.map(jsonEncode).join(';')}';
                if (firstDeviations.isEmpty) firstDeviations.add(deviation);
                failures.add(<String, Object?>{
                  'seed': cases * 97 + variant.seed,
                  'expected': expected,
                  'production': production,
                  'firstDeviation': deviation,
                  'shortestReplay': baseRaw,
                });
              }
              if (reference != expected) {
                referenceErrors++;
                if (firstDeviations.isEmpty) {
                  firstDeviations.add(
                    'reference case=$cases seed=${variant.seed} '
                    'sources=$sources undo=$undo expected=$expected '
                    'reference=$reference',
                  );
                }
              }
            }
          }
        }
      }
    }
    final failureDirectory = Directory(
      '../artifacts/P4.520/config_failures',
    );
    if (failures.isNotEmpty) {
      failureDirectory.createSync(recursive: true);
      File('${failureDirectory.path}/failure.json').writeAsStringSync(
        jsonEncode(<String, Object?>{
          'seed': cases,
          'firstDeviation': firstDeviations.first,
          'count': failures.length,
          'replays': failures.take(8).toList(),
        }),
      );
    }
    debugPrintSynchronously(
      'P4.520 grid: cases=$cases permutations=$permutationsChecked '
      'productionErrors=$productionErrors referenceErrors=$referenceErrors '
      'missingOnly=$missingOnly missingErrors=$missingErrors '
      'first=${firstDeviations.isEmpty ? 'none' : firstDeviations.first}',
    );
    expect(cases, 366);
    expect(permutationsChecked, 366 * 5);
    expect(<int>[productionErrors, referenceErrors, missingErrors], <int>[0, 0, 0]);
  });
}

String _expectedDoneMap(String signature) {
  final match = RegExp(r'done=\{([^}]*)\}').firstMatch(signature);
  if (match == null) return '';
  final entries = match.group(1)!.split(',').where((item) => item.isNotEmpty);
  final values = <String, int>{
    for (final entry in entries)
      entry.split(':')[0]: int.parse(entry.split(':')[1]),
  };
  return _stableMap(values);
}

String _expectedUnresolved(String signature) {
  final match = RegExp(r'unresolved=\{([^}]*)\}').firstMatch(signature);
  if (match == null) return '';
  return '{${match.group(1)!}}';
}

Set<String> _parseSet(String braces) {
  final inner = braces.trim();
  if (!inner.startsWith('{') || !inner.endsWith('}')) return <String>{};
  final body = inner.substring(1, inner.length - 1);
  if (body.isEmpty) return <String>{};
  return body.split(',').map((item) => item.trim()).toSet();
}

Map<String, int> _parseMap(String braces) {
  final inner = braces.trim();
  if (!inner.startsWith('{') || !inner.endsWith('}')) return <String, int>{};
  final body = inner.substring(1, inner.length - 1);
  if (body.isEmpty) return <String, int>{};
  return <String, int>{
    for (final item in body.split(','))
      item.split(':')[0]: int.parse(item.split(':')[1]),
  };
}
