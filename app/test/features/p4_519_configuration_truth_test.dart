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
  t2Name: built.t2Name,
);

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

// Independent small-world oracle: each undo consumes one unused compatible
// original; '?' carries no configuration evidence and can consume any source.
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
  required String event,
  required int delta,
  String? config,
  String? reverse,
}) => ExecutionProgressEvent(
  accountKey: AccountKey('synthetic-p4519'),
  planId: 'plan-p4519',
  stepId: step,
  eventId: event,
  runsDelta: delta,
  recordedAtUtc: DateTime.utc(2026, 12, 8, 2).add(Duration(seconds: index)),
  revertedEventId: reverse,
  actualChoiceId: config == null ? '' : _choice(config),
);

RunLockSpec _lock(String config) => RunLockSpec(
  lockId: 'cap',
  choiceIds: <String>[_choice(config)],
  minTotalRuns: 0,
  maxTotalRuns: 10,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.519 configuration vectors: conflict, unknown, compatible and undo scope', () {
    final caps = <RunLockSpec>[_lock('A')];
    PlannerExecutionSettlement settle(List<ExecutionProgressEvent> rows) =>
        PlannerLockAccounting.settle(
          locks: caps,
          events: rows,
          evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
        );

    final exactConflict = settle(<ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'a', delta: 1, config: 'A'),
      _event(1, step: 's0', event: 'undo', delta: -1, config: 'B', reverse: 'a'),
    ]);
    expect(exactConflict.reversalConflict, isTrue);
    expect(exactConflict.unresolvedLockIds, contains('cap'));

    final unknownCrossStep = settle(<ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'shared', delta: 1, config: 'A'),
      _event(1, step: 's1', event: 'shared', delta: 1, config: 'B'),
      _event(2, step: 's2', event: 'undo', delta: -1, reverse: 'shared'),
    ]);
    expect(unknownCrossStep.reversalConflict, isFalse);
    expect(unknownCrossStep.unresolvedLockIds, contains('cap'));

    final knownCompatible = settle(<ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'shared', delta: 1, config: 'A'),
      _event(1, step: 's1', event: 'shared', delta: 1, config: 'B'),
      _event(2, step: 's2', event: 'undo', delta: -1, config: 'A', reverse: 'shared'),
    ]);
    expect(knownCompatible.reversalConflict, isFalse);
    expect(knownCompatible.unresolvedLockIds, isEmpty);
    expect(knownCompatible.completedByLockId['cap'], 0);

    final twoNegativesOneASource = settle(<ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'shared', delta: 1, config: 'A'),
      _event(1, step: 's1', event: 'shared', delta: 1, config: 'B'),
      _event(2, step: 's2', event: 'undo1', delta: -1, config: 'A', reverse: 'shared'),
      _event(3, step: 's3', event: 'undo2', delta: -1, config: 'A', reverse: 'shared'),
    ]);
    expect(twoNegativesOneASource.reversalConflict, isTrue);
    expect(twoNegativesOneASource.unresolvedLockIds, contains('cap'));

    final missingReference = settle(<ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'a', delta: 1, config: 'A'),
      _event(1, step: 's1', event: 'b', delta: 1, config: 'B'),
      _event(2, step: 's0', event: 'undo', delta: -1, config: 'A'),
    ]);
    expect(missingReference.reversalConflict, isTrue);

    final selectorRows = <ExecutionProgressEvent>[
      _event(0, step: 's0', event: 'shared', delta: 1, config: 'A'),
      _event(1, step: 's1', event: 'shared', delta: 1, config: 'A'),
      _event(2, step: 's2', event: 'shared', delta: 2, config: 'B'),
      _event(3, step: 's3', event: 'undo', delta: -1, reverse: 'shared'),
    ];
    final selectorSettlement = PlannerLockAccounting.settle(
      locks: <RunLockSpec>[
        RunLockSpec(
          lockId: 'capB',
          choiceIds: <String>[_choice('B')],
          minTotalRuns: 0,
          maxTotalRuns: 10,
        ),
      ],
      events: selectorRows,
      evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
    );
    final facts = selectorRows
        .map(PlannerLockAccounting.identityFact)
        .toList(growable: false);
    expect(selectorSettlement.completedByLockId['capB'], 2);
    expect(
      <int?>[
        PlannerLockAccounting.lastRevertableSourceIndex(facts),
        PlannerLockAccounting.lastRevertableSourceIndex(facts, stepId: 's2'),
      ],
      <int?>[2, 2],
      reason: 'only rows that a legal matching can consume stay protected',
    );
  });

  test('P4.519 N7: 366 configuration combinations match the independent oracle', () {
    var cases = 0;
    var productionErrors = 0;
    var referenceErrors = 0;
    var missingOnly = 0;
    var missingErrors = 0;
    final firstDifference = <String, String>{};
    for (var n = 1; n <= 3; n++) {
      for (final sources in _words(n, 'AB')) {
        for (var k = 1; k <= n; k++) {
          for (final undo in _words(k, '?AB')) {
            cases++;
            final totals = _remainingACounts(sources, undo);
            final expected = totals.isEmpty
                ? 'conflict'
                : totals.length > 1
                ? 'pending'
                : 'done${totals.single}';
            final rawRows = <List<Object?>>[
              for (var i = 0; i < n; i++)
                <Object?>['s$i', 'same', 1, null, sources[i]],
              for (var i = 0; i < k; i++)
                <Object?>[
                  'r$i',
                  'u$i',
                  -1,
                  'same',
                  undo[i] == '?' ? null : undo[i],
                ],
            ];
            final referenceRows = <RefLedgerRow>[
              for (final row in rawRows) refRow(row),
            ];
            final reference = refSettleLedger(
              rows: referenceRows,
              locks: const <String, List<String>>{
                'a': <String>['A'],
              },
            );
            final referenceOutcome = reference.conflict
                ? 'conflict'
                : reference.unresolvedLocks.contains('a')
                ? 'pending'
                : 'done${reference.doneCertain['a']}';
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
                for (var i = 0; i < rawRows.length; i++)
                  ExecutionProgressEvent(
                    accountKey: AccountKey('synthetic-p4519-grid'),
                    planId: 'grid',
                    stepId: rawRows[i][0]! as String,
                    eventId: rawRows[i][1]! as String,
                    runsDelta: rawRows[i][2]! as int,
                    recordedAtUtc: DateTime.utc(2026, 12, 1, 0, 0, i),
                    revertedEventId: rawRows[i][3] as String?,
                    actualChoiceId: rawRows[i][4] == null
                        ? ''
                        : _choice(rawRows[i][4]! as String),
                  ),
              ],
            );
            final actual = settlement.reversalConflict
                ? 'conflict'
                : settlement.unresolvedLockIds.contains('a')
                ? 'pending'
                : 'done${settlement.completedByLockId['a']}';
            if (referenceOutcome != expected) referenceErrors++;
            if (undo.replaceAll('?', '').isNotEmpty) {
              // Explicit configurations are counted separately below.
            } else {
              missingOnly++;
              if (actual != expected) missingErrors++;
            }
            if (actual != expected) {
              productionErrors++;
              firstDifference.putIfAbsent(
                '$expected->$actual',
                () => '$sources/$undo',
              );
            }
          }
        }
      }
    }
    debugPrintSynchronously(
      'P4.519 N7 cases=$cases productionErrors=$productionErrors '
      'referenceErrors=$referenceErrors missingOnly=$missingOnly '
      'missingErrors=$missingErrors first=$firstDifference',
    );
    expect(cases, 366);
    expect(<int>[productionErrors, referenceErrors, missingErrors], <int>[0, 0, 0]);
  });

  for (final tag in <String>['N0', 'N1', 'N2', 'N3', 'N4', 'N5', 'N5R']) {
    testWidgets('P4.519 $tag: persisted configuration evidence and write gates', (
      tester,
    ) async {
      p6ThirdEvent = false;
      p6BothDrops = true;
      p6ClosingQuest = false;
      addTearDown(() {
        p6ThirdEvent = false;
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final env = _wrapEnv(await p6BuildJ0ThroughPage(tester, appleStock: 2));
      addTearDown(env.disposeDepsOnce);
      var controller = env.ctrl;
      final planId = controller.activeTab!.key.instanceUuid;
      await p6CreateLockThroughVisibleGroup(
        tester,
        controller,
        lockId: 'cap',
        minRuns: '1',
        maxRuns: tag == 'N5' || tag == 'N5R' ? '2' : '1',
        label: 'A 一场',
        matchesGroup: (s) =>
            s.startsWith('A关卡') &&
            s.contains(env.t2Name) &&
            s.contains(p6LateRangeLabel),
      );
      final problem = controller.plannerProblemForAccount(env.key)!;
      final choiceA = problem.request.locks.single.choices.single;
      final choiceB = plannerLegalChoiceOptions(problem)
          .firstWhere((item) => item.questId == '920201')
          .choiceId;
      expect(choiceA, isNot(equals(choiceB)));
      final shared = tag == 'N2' || tag == 'N3' || tag == 'N4';
      final target = shared ? 'shared' : 'a';
      final rows = <List<Object?>>[
        <Object?>['step_0', target, 1, null, 'A'],
        <Object?>[
          'step_1',
          shared ? target : 'b',
          1,
          null,
          tag == 'N4' ? 'B' : 'B',
        ],
        if (tag != 'N5R')
          <Object?>[
            shared ? 'step_2' : 'step_0',
            'undo',
            -1,
            tag == 'N5' ? null : target,
            tag == 'N2'
                ? null
                : tag == 'N1'
                ? 'B'
                : 'A',
          ],
        if (tag == 'N4')
          <Object?>['step_3', 'second', -1, target, 'A'],
      ];
      final store = env.deps.accountStore!;
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        expect(
          store.recordExecution(
            event: PlanExecutionEventRecord(
              accountKey: env.key,
              planId: planId,
              stepId: row[0]! as String,
              eventId: row[1]! as String,
              runsDelta: row[2]! as int,
              recordedAtUtc: p6ProbeNow.subtract(Duration(minutes: 10 - i)),
              planRevision: problem.planRevision,
              revertedEventId: row[3] as String?,
              actualChoiceId: row[4] == 'A'
                  ? choiceA
                  : row[4] == 'B'
                  ? choiceB
                  : '',
              applicableLockIds: const <String>[],
            ),
            requestContext: RequestContext(
              accountKey: env.key,
              planId: planId,
              requestId: 151900 + i,
            ),
          ),
          isTrue,
        );
      }
      await env.cold(tester);
      controller = env.ctrl;
      final db = env.deps.accountStore!;
      final stored = db.listExecutions(accountKey: env.key, planId: planId);
      expect(stored.length, rows.length);
      for (var i = 0; i < rows.length; i++) {
        expect(stored[i].actualChoiceId, rows[i][4] == 'A' ? choiceA : rows[i][4] == 'B' ? choiceB : '');
        expect(stored[i].revertedEventId, rows[i][3]);
      }
      final post = controller.plannerProblemForAccount(env.key)!;
      final settlement = post.executionSettlement!;
      final adopted = controller.adoptActivePlan();
      final steps = controller.activeTab!.evaluation?.solverPayload?.stepBreakdowns;
      final index = steps
          ?.where((step) => step.choiceId == choiceA)
          .firstOrNull
          ?.stepIndex;
      final beforeRevisions = db
          .listPlanRevisions(accountKey: env.key, planId: planId)
          .length;
      final wrote = await tester.runAsync(
        () => controller.recordActivePlanProgress(
          eventId: 'audit519_record',
          stepId: 'step_${index ?? 0}',
          runsDelta: 1,
          actualChoiceId: choiceA,
          applicableLockIds: const <String>['cap'],
          planRevision: post.planRevision,
          expectedPlanId: planId,
        ),
      );
      final afterRevisions = db
          .listPlanRevisions(accountKey: env.key, planId: planId)
          .length;
      final afterCount = db.listExecutions(accountKey: env.key, planId: planId).length;
      debugPrintSynchronously(
        '$tag rows=${rows.length}->$afterCount '
        'revisions=$beforeRevisions->$afterRevisions '
        'net=${settlement.rawNetRuns} conflict=${settlement.reversalConflict} '
        'unresolved=${settlement.unresolvedLockIds} '
        'done=${settlement.completedByLockId} '
        'err=${post.hardConstraintError?.causeCode} adopted=$adopted wrote=$wrote',
      );
      await env.finish(tester);
      if (tag == 'N0' || tag == 'N3' || tag == 'N5R') {
        expect(settlement.reversalConflict, isFalse);
        expect(settlement.unresolvedLockIds, isEmpty);
        expect(
          settlement.completedByLockId['cap'],
          tag == 'N5R' ? 1 : 0,
        );
        expect(adopted, isTrue);
        expect(wrote, isTrue);
        expect(afterCount, rows.length + 1);
        expect(afterRevisions, beforeRevisions + 1);
      } else if (tag == 'N2') {
        expect(settlement.reversalConflict, isFalse);
        expect(settlement.unresolvedLockIds, contains('cap'));
        expect(adopted, isFalse);
        expect(wrote, isFalse);
        expect(afterCount, rows.length);
        expect(afterRevisions, beforeRevisions);
      } else {
        expect(settlement.reversalConflict, isTrue);
        expect(adopted, isFalse);
        expect(wrote, isFalse);
        expect(afterCount, rows.length);
        expect(afterRevisions, beforeRevisions);
      }
    });
  }
}
