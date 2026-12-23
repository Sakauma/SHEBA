// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show debugPrintSynchronously, listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';

const List<String> _kindNames = <String>[
  'event.add',
  'event.remove',
  'window.split_merge',
  'lock.edit',
  'lock.remove',
  'lock.add',
  'time.confirm',
  'time.cancel',
  'time.save_restore',
  'fact.record',
  'fact.retry',
  'fact.reverse',
  'snapshot.scope_update',
];

const List<String> _configLetters = <String>['A', 'B', 'C'];
const List<String> _eventIds = <String>['E0', 'E1', 'E2'];
const List<int> _eventCellMasks = <int>[1, 2, 12];
const int _maxRunsPerLock = 20;

final class _Action {
  const _Action({
    required this.kind,
    this.a = 0,
    this.b = 0,
    this.c = 0,
    this.id = '',
  });

  final String kind;
  final int a;
  final int b;
  final int c;
  final String id;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind,
    'a': a,
    'b': b,
    'c': c,
    'id': id,
  };

  String describe() => '$kind(a=$a,b=$b,c=$c,id=$id)';
}

final class _Fact {
  const _Fact({
    required this.stepId,
    required this.eventId,
    required this.delta,
    required this.config,
    required this.recordedAtUtc,
    required this.planRevision,
    this.revertedEventId,
  });

  final String stepId;
  final String eventId;
  final int delta;
  final String? config;
  final DateTime recordedAtUtc;
  final int planRevision;
  final String? revertedEventId;

  String get operationKey => '$stepId|$eventId';
  String get structuredKey => PlannerExecutionKeys.encode(stepId, eventId);

  Map<String, Object?> snapshot() => <String, Object?>{
    'step': stepId,
    'event': eventId,
    'delta': delta,
    'config': config,
    'reverted': revertedEventId,
    'recordedAt': recordedAtUtc.toIso8601String(),
    'planRevision': planRevision,
  };
}

final class _LockState {
  _LockState({
    required this.configMask,
    required this.timeMask,
    required this.minRuns,
  });

  int configMask;
  int timeMask;
  int minRuns;
}

final class _RunStats {
  final Map<String, int> effective = <String, int>{
    for (final kind in _kindNames) kind: 0,
  };
  final Map<String, int> preconditionFailed = <String, int>{
    for (final kind in _kindNames) kind: 0,
  };
  int totalSteps = 0;
  int insertedRows = 0;
  int retryAttempts = 0;
  int retryRejected = 0;
  int independentAfterRetryInserted = 0;
  int splitActions = 0;
  int splitChangedExistingExecution = 0;
  int m1Orders = 0;
  int m2Orders = 0;
  int confirmations = 0;
  int cancellations = 0;
  int saveRestoreCycles = 0;
  int scopeUpdates = 0;
  int deletePreconditions = 0;
  int negativeCorrectConfig = 0;
  int negativeMissingConfig = 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'effective': effective,
    'preconditionFailed': preconditionFailed,
    'totalSteps': totalSteps,
    'insertedRows': insertedRows,
    'retryAttempts': retryAttempts,
    'retryRejected': retryRejected,
    'independentAfterRetryInserted': independentAfterRetryInserted,
    'splitActions': splitActions,
    'splitChangedExistingExecution': splitChangedExistingExecution,
    'm1Orders': m1Orders,
    'm2Orders': m2Orders,
    'confirmations': confirmations,
    'cancellations': cancellations,
    'saveRestoreCycles': saveRestoreCycles,
    'scopeUpdates': scopeUpdates,
    'negativeCorrectConfig': negativeCorrectConfig,
    'negativeMissingConfig': negativeMissingConfig,
  };
}

DateTime _day(int day) => DateTime.utc(2026, 11, 30).add(Duration(days: day));

String _configToken(String config) =>
    'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:$config';

String _legacyChoice(String config) => PlannerChoiceIdentity.withWindowId(
  _configToken(config),
  'w_cn_1',
);

final Map<String, ({String config, RefInterval interval})> _stableMetaById =
    <String, ({String config, RefInterval interval})>{};
final Map<String, String> _stableIdByConfigInterval = <String, String>{};

String _stableChoice(String config, RefInterval interval) {
  final key = '$config|${interval.start}|${interval.end}';
  final existing = _stableIdByConfigInterval[key];
  if (existing != null) return existing;
  final id = PlannerChoiceIdentity.withWindowId(
    _configToken(config),
    PlannerWindowIdentity.stableId(
      region: Region.cn,
      startUtc: _day(interval.start),
      endUtc: _day(interval.end),
    ),
  );
  _stableIdByConfigInterval[key] = id;
  _stableMetaById[id] = (config: config, interval: interval);
  return id;
}

List<RefInterval> _possibleTimePieces(int rawMask, int boundaryMask) {
  final pieces = <RefInterval>[];
  for (var i = 0; i < 4; i++) {
    if ((rawMask & (1 << i)) == 0) continue;
    var j = i;
    while (j + 1 < 4 && (rawMask & (1 << (j + 1))) != 0) {
      j++;
    }
    var startCell = i;
    for (var boundary = i; boundary < j; boundary++) {
      if ((boundaryMask & (1 << boundary)) != 0) {
        pieces.add(RefInterval(startCell + 1, boundary + 2));
        startCell = boundary + 1;
      }
    }
    pieces.add(RefInterval(startCell + 1, j + 2));
    i = j;
  }
  return pieces;
}

List<RefInterval> _runsForMask(int mask) {
  final result = <RefInterval>[];
  for (var i = 0; i < 4; i++) {
    if ((mask & (1 << i)) == 0) continue;
    var j = i;
    while (j + 1 < 4 && (mask & (1 << (j + 1))) != 0) {
      j++;
    }
    result.add(RefInterval(i + 1, j + 2));
    i = j;
  }
  return result;
}

int _rawMaskForEvents(Set<String> selectedEvents) {
  var mask = 0;
  for (var i = 0; i < _eventIds.length; i++) {
    if (selectedEvents.contains(_eventIds[i])) {
      mask |= _eventCellMasks[i];
    }
  }
  return mask;
}

Set<String> _selectedEventsForSubset(int subsetMask) => <String>{
  for (var i = 0; i < _eventIds.length; i++)
    if ((subsetMask & (1 << i)) != 0) _eventIds[i],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.518 failure recorder minimizes a reproducible sequence', () {
    final original = <int>[3, 9, 1, 5, 2, 7];
    final minimized = _deltaMinimize<int>(
      original,
      (candidate) =>
          candidate.contains(9) && candidate.contains(5),
    );
    expect(minimized.toSet(), <int>{9, 5});
    expect(minimized.length, 2);
    expect(minimized.length, lessThan(original.length));
  });

  test(
    'P4.518 64 fixed seeds x 40 integrated steps advance product and independent oracle from the same state',
    () {
      const seedCount = 64;
      const stepsPerSeed = 40;
      final failureDirectory = Directory('../artifacts/P4.520/random_failures');
      if (failureDirectory.existsSync()) {
        for (final file in failureDirectory.listSync().whereType<File>()) {
          if (file.path.endsWith('.json')) file.deleteSync();
        }
      }
      final totalStats = _RunStats();
      final seedDigests = <String>[];
      for (var seed = 1; seed <= seedCount; seed++) {
        final actions = _generateActions(seed);
        expect(actions, hasLength(stepsPerSeed));
        final stats = _runSequence(seed, actions);
        totalStats.totalSteps += stats.totalSteps;
        totalStats.insertedRows += stats.insertedRows;
        totalStats.retryAttempts += stats.retryAttempts;
        totalStats.retryRejected += stats.retryRejected;
        totalStats.independentAfterRetryInserted +=
            stats.independentAfterRetryInserted;
        totalStats.splitActions += stats.splitActions;
        totalStats.splitChangedExistingExecution +=
            stats.splitChangedExistingExecution;
        totalStats.m1Orders += stats.m1Orders;
        totalStats.m2Orders += stats.m2Orders;
        totalStats.confirmations += stats.confirmations;
        totalStats.cancellations += stats.cancellations;
        totalStats.saveRestoreCycles += stats.saveRestoreCycles;
        totalStats.scopeUpdates += stats.scopeUpdates;
        totalStats.negativeCorrectConfig += stats.negativeCorrectConfig;
        totalStats.negativeMissingConfig += stats.negativeMissingConfig;
        for (final kind in _kindNames) {
          totalStats.effective[kind] =
              (totalStats.effective[kind] ?? 0) + (stats.effective[kind] ?? 0);
          totalStats.preconditionFailed[kind] =
              (totalStats.preconditionFailed[kind] ?? 0) +
              (stats.preconditionFailed[kind] ?? 0);
        }
        seedDigests.add(
          '$seed:${actions.map((action) => action.kind).join(',')}',
        );
      }
      expect(totalStats.totalSteps, 2560);
      final failures = <String, int>{};
      for (final kind in _kindNames) {
        final effective = totalStats.effective[kind] ?? 0;
        if (effective == 0) failures[kind] = effective;
        expect(
          effective,
          greaterThan(0),
          reason: 'action coverage requires a real effective $kind transition',
        );
      }
      expect(failures, isEmpty);
      expect(totalStats.retryAttempts, greaterThan(0));
      expect(totalStats.retryRejected, totalStats.retryAttempts);
      expect(
        totalStats.independentAfterRetryInserted,
        totalStats.retryAttempts,
      );
      expect(totalStats.splitChangedExistingExecution, greaterThan(0));
      expect(totalStats.m1Orders, greaterThan(0));
      expect(totalStats.m2Orders, greaterThan(0));
      expect(totalStats.saveRestoreCycles, greaterThan(0));
      expect(
        failureDirectory.existsSync() &&
            failureDirectory.listSync().whereType<File>().any(
              (file) => file.path.endsWith('.json'),
            ),
        isFalse,
        reason: 'passing run must not leave failure artifacts',
      );
      debugPrintSynchronously(
        'P4.520 random: seeds=$seedCount stepsPerSeed=$stepsPerSeed '
        'total=${totalStats.totalSteps} effective=${totalStats.effective} '
        'preconditionFailed=${totalStats.preconditionFailed} '
        'inserted=${totalStats.insertedRows} '
        'retry=${totalStats.retryRejected}/${totalStats.retryAttempts} '
        'independentAfterRetry=${totalStats.independentAfterRetryInserted} '
        'splitChangedExisting=${totalStats.splitChangedExistingExecution} '
        'm1Orders=${totalStats.m1Orders} m2Orders=${totalStats.m2Orders} '
        'confirms=${totalStats.confirmations} cancels=${totalStats.cancellations} '
        'saveRestore=${totalStats.saveRestoreCycles} '
        'negativeCorrectConfig=${totalStats.negativeCorrectConfig} '
        'negativeMissingConfig=${totalStats.negativeMissingConfig} '
        'uniqueRuns=${seedDigests.toSet().length} failedSeeds=0 '
        'shortestRepro=none',
      );
    },
  );

  test(
    'P4.520 seeded anomaly negatives keep normal configuration controls feasible and isolate conflicts',
    () {
      const seedCount = 32;
      var controlCorrect = 0;
      var controlMissing = 0;
      var contradictoryConfig = 0;
      var emptyReference = 0;
      var blockedContradictoryConfig = 0;
      var blockedEmptyReference = 0;
      final deviations = <String>[];
      final failureDirectory = Directory(
        '../artifacts/P4.520/anomaly_failures',
      );
      if (failureDirectory.existsSync()) {
        for (final file in failureDirectory.listSync().whereType<File>()) {
          if (file.path.endsWith('.json')) file.deleteSync();
        }
      }

      _Fact negativeFor(
        _IntegratedState state,
        _Fact target, {
        required String eventId,
        required String? config,
        required String? reversedEventId,
        required String stepId,
      }) => _Fact(
        stepId: stepId,
        eventId: eventId,
        delta: -target.delta,
        config: config,
        recordedAtUtc: state._recordedAt(state.facts.length),
        planRevision: state.planRevision,
        revertedEventId: reversedEventId,
      );

      for (var seed = 1; seed <= seedCount; seed++) {
        // Control 1: correct configuration on a cross-step reversal.
        final correctState = _IntegratedState(seed);
        final correctTarget = correctState.facts
            .firstWhere((fact) => fact.delta > 0);
        final correctNegative = negativeFor(
          correctState,
          correctTarget,
          eventId: 'undo_correct_$seed',
          config: correctTarget.config,
          reversedEventId: correctTarget.eventId,
          stepId: 's_alt',
        );
        if (!correctState.commitInsert(correctNegative)) {
          throw StateError('correct-configuration negative was rejected');
        }
        controlCorrect++;
        final correctSettlement = correctState.computeSettlement();
        final correctReference = refSettleLedger(
          rows: <RefLedgerRow>[
            for (final fact in correctState.facts)
              refRow(<Object?>[
                fact.stepId,
                fact.eventId,
                fact.delta,
                fact.revertedEventId,
                fact.config,
              ]),
          ],
          locks: <String, List<String>>{'L0': <String>['A']},
        );
        if (correctSettlement.reversalConflict ||
            correctReference.conflict) {
          deviations.add(
            'seed=$seed kind=correct expected=feasible '
            'productionConflict=${correctSettlement.reversalConflict} '
            'referenceConflict=${correctReference.conflict}',
          );
        }

        // Control 2: missing configuration remains compatible.
        final missingState = _IntegratedState(seed);
        final missingTarget = missingState.facts.firstWhere(
          (fact) => fact.delta > 0,
        );
        final missingNegative = negativeFor(
          missingState,
          missingTarget,
          eventId: 'undo_missing_$seed',
          config: null,
          reversedEventId: missingTarget.eventId,
          stepId: 's_alt',
        );
        if (!missingState.commitInsert(missingNegative)) {
          throw StateError('missing-configuration negative was rejected');
        }
        controlMissing++;
        final missingSettlement = missingState.computeSettlement();
        final missingReference = refSettleLedger(
          rows: <RefLedgerRow>[
            for (final fact in missingState.facts)
              refRow(<Object?>[
                fact.stepId,
                fact.eventId,
                fact.delta,
                fact.revertedEventId,
                fact.config,
              ]),
          ],
          locks: <String, List<String>>{'L0': <String>['A']},
        );
        if (missingSettlement.reversalConflict ||
            missingReference.conflict) {
          deviations.add(
            'seed=$seed kind=missing expected=feasible '
            'productionConflict=${missingSettlement.reversalConflict} '
            'referenceConflict=${missingReference.conflict}',
          );
        }

        // Deliberate anomaly 1: known contradictory configuration.
        final conflictState = _IntegratedState(seed);
        final conflictTarget = conflictState.facts.firstWhere(
          (fact) => fact.delta > 0,
        );
        final otherConfig = conflictTarget.config == 'A' ? 'B' : 'A';
        final conflictNegative = negativeFor(
          conflictState,
          conflictTarget,
          eventId: 'undo_bad_config_$seed',
          config: otherConfig,
          reversedEventId: conflictTarget.eventId,
          stepId: conflictTarget.stepId,
        );
        final beforeConflictFacts = conflictState.facts
            .map((fact) => fact.snapshot())
            .toList();
        if (!conflictState.commitInsert(conflictNegative)) {
          throw StateError('contradictory-config negative was not persisted');
        }
        contradictoryConfig++;
        final conflictSettlement = conflictState.computeSettlement();
        final conflictReference = refSettleLedger(
          rows: <RefLedgerRow>[
            for (final fact in conflictState.facts)
              refRow(<Object?>[
                fact.stepId,
                fact.eventId,
                fact.delta,
                fact.revertedEventId,
                fact.config,
              ]),
          ],
          locks: <String, List<String>>{'L0': <String>['A']},
        );
        final conflictPrefixPreserved =
            conflictState.facts.length == beforeConflictFacts.length + 1 &&
            conflictState.facts
                .take(beforeConflictFacts.length)
                .map((fact) => fact.snapshot())
                .toList()
                .toString() ==
            beforeConflictFacts.toString();
        if (conflictSettlement.reversalConflict &&
            conflictSettlement.hasBlockingUncertainty &&
            conflictReference.conflict &&
            conflictPrefixPreserved) {
          blockedContradictoryConfig++;
        } else {
          final minimized = _deltaMinimize<_Fact>(
            conflictState.facts,
            (candidate) {
              final s = PlannerLockAccounting.settle(
                locks: conflictState.runLockSpecs,
                events: candidate.map(conflictState._toEvent).toList(),
                evidenceByEventId:
                    const <String, PlannerExecutionChoicesEvidence>{},
              );
              return !s.reversalConflict;
            },
          );
          deviations.add(
            'seed=$seed kind=contradictory expected=conflict+blocked '
            'productionConflict=${conflictSettlement.reversalConflict} '
            'referenceConflict=${conflictReference.conflict} '
            'prefixPreserved=$conflictPrefixPreserved '
            'shortest=${minimized.map((fact) => fact.snapshot()).toList()}',
          );
        }

        // Deliberate anomaly 2: empty reversal reference.
        final emptyState = _IntegratedState(seed);
        final emptyTarget = emptyState.facts.firstWhere(
          (fact) => fact.delta > 0,
        );
        final emptyNegative = negativeFor(
          emptyState,
          emptyTarget,
          eventId: 'undo_empty_ref_$seed',
          config: emptyTarget.config,
          reversedEventId: null,
          stepId: emptyTarget.stepId,
        );
        final beforeEmptyFacts = emptyState.facts
            .map((fact) => fact.snapshot())
            .toList();
        if (!emptyState.commitInsert(emptyNegative)) {
          throw StateError('empty-reference negative was not persisted');
        }
        emptyReference++;
        final emptySettlement = emptyState.computeSettlement();
        final emptyReferenceOutcome = refSettleLedger(
          rows: <RefLedgerRow>[
            for (final fact in emptyState.facts)
              refRow(<Object?>[
                fact.stepId,
                fact.eventId,
                fact.delta,
                fact.revertedEventId,
                fact.config,
              ]),
          ],
          locks: <String, List<String>>{'L0': <String>['A']},
        );
        final emptyPrefixPreserved =
            emptyState.facts.length == beforeEmptyFacts.length + 1 &&
            emptyState.facts
                .take(beforeEmptyFacts.length)
                .map((fact) => fact.snapshot())
                .toList()
                .toString() ==
            beforeEmptyFacts.toString();
        if (emptySettlement.reversalConflict &&
            emptySettlement.hasBlockingUncertainty &&
            emptyReferenceOutcome.conflict &&
            emptyPrefixPreserved) {
          blockedEmptyReference++;
        } else {
          final minimized = _deltaMinimize<_Fact>(
            emptyState.facts,
            (candidate) {
              final s = PlannerLockAccounting.settle(
                locks: emptyState.runLockSpecs,
                events: candidate.map(emptyState._toEvent).toList(),
                evidenceByEventId:
                    const <String, PlannerExecutionChoicesEvidence>{},
              );
              return !s.reversalConflict;
            },
          );
          deviations.add(
            'seed=$seed kind=emptyRef expected=conflict+blocked '
            'productionConflict=${emptySettlement.reversalConflict} '
            'referenceConflict=${emptyReferenceOutcome.conflict} '
            'prefixPreserved=$emptyPrefixPreserved '
            'shortest=${minimized.map((fact) => fact.snapshot()).toList()}',
          );
        }
      }
      if (deviations.isNotEmpty) {
        failureDirectory.createSync(recursive: true);
        File('${failureDirectory.path}/grid_failures.json').writeAsStringSync(
          jsonEncode(<String, Object?>{
            'seed': seedCount,
            'firstDeviation': deviations.first,
            'count': deviations.length,
          }),
        );
      }
      debugPrintSynchronously(
        'P4.520 anomaly negatives: seeds=$seedCount '
        'controlCorrect=$controlCorrect controlMissing=$controlMissing '
        'contradictoryConfig=$contradictoryConfig '
        'emptyReference=$emptyReference '
        'blockedContradictory=$blockedContradictoryConfig '
        'blockedEmptyReference=$blockedEmptyReference '
        'preconditionFailed=0 deviations=${deviations.length}',
      );
      expect(controlCorrect, seedCount);
      expect(controlMissing, seedCount);
      expect(contradictoryConfig, seedCount);
      expect(emptyReference, seedCount);
      expect(blockedContradictoryConfig, seedCount);
      expect(blockedEmptyReference, seedCount);
      expect(deviations, isEmpty);
    },
  );
}

List<_Action> _generateActions(int seed) {
  final rng = math.Random(seed * 7919 + 4518);
  final kinds = <String>[
    for (final kind in _kindNames)
      for (var repeat = 0; repeat < 3; repeat++) kind,
    _kindNames[seed % _kindNames.length],
  ]..shuffle(rng);
  expect(kinds, hasLength(40));

  void moveKindToFront(String kind, int position) {
    final index = kinds.indexOf(kind, position);
    if (index < 0) throw StateError('missing action kind $kind');
    kinds.removeAt(index);
    kinds.insert(position, kind);
  }

  // Fixed openings guarantee the three exact-reversal orders from AUDIT11
  // M0/M1/M2 are exercised on the same execution state and real evidence:
  //   M1: record -> split -> (unconfirmed) undo
  //   M2: record -> undo -> split -> lock edit
  //   M0: record -> split -> confirm -> undo
  if (seed == 1) {
    moveKindToFront('fact.record', 0);
    moveKindToFront('window.split_merge', 1);
    moveKindToFront('fact.reverse', 2);
  } else if (seed == 2) {
    moveKindToFront('fact.record', 0);
    moveKindToFront('fact.reverse', 1);
    moveKindToFront('window.split_merge', 2);
    moveKindToFront('lock.edit', 3);
  } else if (seed == 3) {
    moveKindToFront('fact.record', 0);
    moveKindToFront('window.split_merge', 1);
    moveKindToFront('time.confirm', 2);
    moveKindToFront('fact.reverse', 3);
  }

  final actions = <_Action>[];
  for (var i = 0; i < kinds.length; i++) {
    final kind = kinds[i];
    if (seed == 1 && i < 3) {
      actions.add(
        switch (i) {
          0 => const _Action(kind: 'fact.record', a: 0, b: 0, c: 0),
          1 => const _Action(kind: 'window.split_merge', a: 0),
          _ => const _Action(kind: 'fact.reverse', a: 0),
        },
      );
      continue;
    }
    if (seed == 2 && i < 4) {
      actions.add(
        switch (i) {
          0 => const _Action(kind: 'fact.record', a: 0, b: 0, c: 0),
          1 => const _Action(kind: 'fact.reverse', a: 0),
          2 => const _Action(kind: 'window.split_merge', a: 0),
          _ => const _Action(kind: 'lock.edit', a: 0, b: 0, c: 0),
        },
      );
      continue;
    }
    if (seed == 3 && i < 4) {
      actions.add(
        switch (i) {
          0 => const _Action(kind: 'fact.record', a: 0, b: 0, c: 0),
          1 => const _Action(kind: 'window.split_merge', a: 0),
          2 => const _Action(kind: 'time.confirm', a: 0, b: 0),
          _ => const _Action(kind: 'fact.reverse', a: 0),
        },
      );
      continue;
    }
    actions.add(
      _Action(
        kind: kind,
        a: rng.nextInt(1000),
        b: rng.nextInt(97),
        c: rng.nextInt(89),
        id: kind == 'fact.record' ? '' : '${kind}_${seed}_$i',
      ),
    );
  }
  return actions;
}

_RunStats _runSequence(
  int seed,
  List<_Action> actions, {
  bool persistFailure = true,
}) {
  final state = _IntegratedState(seed);
  final stats = _RunStats();
  final history = <_Action>[];
  try {
    _validateState(state, stats, context: 'seed=$seed initial');
    for (var index = 0; index < actions.length; index++) {
      final action = actions[index];
      _applyAction(state, action, seed, index, stats);
      stats.totalSteps++;
      _validateState(
        state,
        stats,
        context: 'seed=$seed step=$index ${action.describe()}',
      );
      history.add(action);
    }
    return stats;
  } catch (error, stackTrace) {
    if (persistFailure) {
      final directory = Directory('../artifacts/P4.520/random_failures')
        ..createSync(recursive: true);
      final minimized = _deltaMinimize<_Action>(history, (candidate) {
        try {
          _runSequence(seed, candidate, persistFailure: false);
          return false;
        } catch (_) {
          return true;
        }
      });
      final file = File('${directory.path}/seed_$seed.json');
      file.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'seed': seed,
          'failureAtStep': history.length,
          'error': error.toString(),
          'stack': stackTrace.toString(),
          'history': history.map((action) => action.toJson()).toList(),
          'minimized': minimized.map((action) => action.toJson()).toList(),
          'minimizedLength': minimized.length,
        }),
      );
      debugPrintSynchronously('P4.520 random failure saved to ${file.path}');
    }
    rethrow;
  }
}

List<T> _deltaMinimize<T>(
  List<T> input,
  bool Function(List<T>) fails,
) {
  var current = List<T>.of(input);
  var changed = true;
  while (changed && current.length > 1) {
    changed = false;
    for (var i = 0; i < current.length; i++) {
      final candidate = List<T>.of(current)..removeAt(i);
      if (candidate.isEmpty) continue;
      if (fails(candidate)) {
        current = candidate;
        changed = true;
        break;
      }
    }
    if (!changed) {
      for (var length = current.length - 1; length >= 1; length--) {
        final candidate = current.sublist(0, length);
        if (fails(candidate)) {
          current = candidate;
          changed = true;
          break;
        }
      }
    }
  }
  return current;
}

final class _IntegratedState {
  _IntegratedState(this.seed) {
    ledger = ExecutionProgressLedger();
    if (seed <= 3) {
      selectedEvents = <String>{'E0', 'E1'};
      boundaryMask = 0;
    } else {
      final first = seed % _eventIds.length;
      final second = (seed + 1) % _eventIds.length;
      selectedEvents = <String>{
        _eventIds[first],
        if (seed.isEven) _eventIds[second],
      };
      boundaryMask = seed % 8;
    }
    locks['L0'] = _LockState(configMask: 1, timeMask: 1, minRuns: 0);
    locks['L1'] = _LockState(
      configMask: 6,
      timeMask: (((seed * 3) % 15) + 1),
      minRuns: seed % 3,
    );
    for (var i = 0; i < 2; i++) {
      final config = _configLetters[i == 0 ? 0 : 1];
      final fact = _Fact(
        stepId: 's$i',
        eventId: 'seed${i == 0 ? 'A' : 'B'}_$seed',
        delta: 1,
        config: config,
        recordedAtUtc: _recordedAt(0),
        planRevision: 1,
      );
      final event = _toEvent(fact);
      if (!ledger.record(event)) {
        throw StateError('initial fact was not inserted');
      }
      facts.add(fact);
      evidence[fact.structuredKey] = _initialEvidence(fact.config!);
    }
  }

  final int seed;
  late final ExecutionProgressLedger ledger;
  final List<_Fact> facts = <_Fact>[];
  final Map<String, PlannerExecutionChoicesEvidence> evidence =
      <String, PlannerExecutionChoicesEvidence>{};
  final Map<String, _LockState> locks = <String, _LockState>{};
  late Set<String> selectedEvents;
  late int boundaryMask;
  int planRevision = 1;
  int nextFactSerial = 0;
  int nextLockIndex = 2;
  final List<int> revisions = <int>[1];
  final Set<String> splitChangedKeys = <String>{};
  final Set<String> reversedKeys = <String>{};

  int get rawMask => _rawMaskForEvents(selectedEvents);

  List<RefInterval> get currentPieces =>
      _possibleTimePieces(rawMask, boundaryMask);

  DateTime _recordedAt(int ordinal) =>
      DateTime.utc(2026, 12, 20).add(Duration(seconds: ordinal));

  PlannerExecutionChoicesEvidence _initialEvidence(String config) {
    final pieces = currentPieces;
    return PlannerExecutionChoicesEvidence(
      sourceChoiceId: _legacyChoice(config),
      possibleChoiceIds: <String>[
        for (final piece in pieces) _stableChoice(config, piece),
      ],
    );
  }

  ExecutionProgressEvent _toEvent(_Fact fact) => ExecutionProgressEvent(
    accountKey: AccountKey('synthetic-p4518-random'),
    planId: 'plan-p4518-random',
    stepId: fact.stepId,
    eventId: fact.eventId,
    runsDelta: fact.delta,
    recordedAtUtc: fact.recordedAtUtc,
    revertedEventId: fact.revertedEventId,
    planRevision: fact.planRevision,
    actualChoiceId: fact.config == null ? '' : _legacyChoice(fact.config!),
    applicableLockIds: fact.config == null
        ? const <String>[]
        : <String>[
            for (final entry in locks.entries)
              if ((entry.value.configMask &
                      (1 << _configLetters.indexOf(fact.config!))) !=
                  0)
                entry.key,
          ],
  );

  List<String> _lockChoiceIds(_LockState lock) => <String>[
    for (var configIndex = 0; configIndex < _configLetters.length; configIndex++)
      if ((lock.configMask & (1 << configIndex)) != 0)
        for (final run in _runsForMask(lock.timeMask))
          _stableChoice(_configLetters[configIndex], run),
  ];

  RunLockSpec _runLockSpec(String lockId, _LockState lock) => RunLockSpec(
    lockId: lockId,
    choiceIds: _lockChoiceIds(lock),
    minTotalRuns: lock.minRuns,
    maxTotalRuns: _maxRunsPerLock,
  );

  List<RunLockSpec> get runLockSpecs => <RunLockSpec>[
    for (final lockId in locks.keys.toList()..sort())
      _runLockSpec(lockId, locks[lockId]!),
  ];

  PlannerExecutionSettlement computeSettlement() =>
      PlannerLockAccounting.settle(
        locks: runLockSpecs,
        events: facts.map(_toEvent).toList(growable: false),
        evidenceByEventId: Map<String, PlannerExecutionChoicesEvidence>.of(
          evidence,
        ),
      );

  bool commitInsert(_Fact fact) {
    final inserted = ledger.record(_toEvent(fact));
    if (!inserted) return false;
    facts.add(fact);
    if (fact.delta > 0 && fact.config != null) {
      evidence[fact.structuredKey] = _initialEvidence(fact.config!);
    }
    final settlement = computeSettlement();
    final nextRevision = planRevision + 1;
    final compiled = ExecutionReplanEngine.replan(
      accountKey: AccountKey('synthetic-p4518-random'),
      planId: 'plan-p4518-random',
      newPlanRevision: nextRevision,
      baseRequest: _baseRequest(),
      userLocks: runLockSpecs,
      completedRunsByLockId: settlement.completedByLockId,
    );
    if (compiled.planRevision != nextRevision) {
      throw StateError('replan returned wrong revision ${compiled.planRevision}');
    }
    planRevision = compiled.planRevision;
    revisions.add(planRevision);
    return true;
  }

  void refreshEvidenceForExistingExecutions(Set<String> changedKeys) {
    final pieces = currentPieces;
    for (final fact in facts) {
      if (fact.delta <= 0 || fact.config == null) continue;
      final key = fact.structuredKey;
      final existing = evidence[key];
      if (existing == null) {
        throw StateError('positive execution missing evidence $key');
      }
      final beforeChoices = PlannerLockAccounting.selectableChoicesFor(
        sourceChoiceId: existing.sourceChoiceId,
        evidence: existing,
      );
      final merged = PlannerLockAccounting.mergeEvidence(
        sourceChoiceId: existing.sourceChoiceId,
        existing: existing,
        additionalPossibleChoiceIds: <String>[
          for (final piece in pieces)
            _stableChoice(fact.config!, piece),
        ],
      );
      evidence[key] = merged;
      final afterChoices = PlannerLockAccounting.selectableChoicesFor(
        sourceChoiceId: merged.sourceChoiceId,
        evidence: merged,
      );
      if (!listEquals(beforeChoices, afterChoices)) {
        changedKeys.add(fact.operationKey);
      }
    }
  }
}

SolverRequest _baseRequest() {
  final choices = <SolverChoice>[];
  for (var configIndex = 0; configIndex < _configLetters.length; configIndex++) {
    final config = _configLetters[configIndex];
    for (var start = 1; start <= 4; start++) {
      for (var end = start + 1; end <= 5; end++) {
        final id = _stableChoice(config, RefInterval(start, end));
        choices.add(
          SolverChoice(
            id: id,
            event: 'E',
            window: 'W',
            quest: 'Q',
            team: 'T@r1',
            setup: 'setup',
            approved: true,
            ap: 40,
            source: 'chaldea',
            samples: 100,
            items: const <String, int>{'X': 1},
          ),
        );
      }
    }
  }
  return SolverRequest(
    selectedEvents: const <String>['E'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'X', need: 1, hard: true),
    ],
    people: const <SolverPerson>[],
    apples: const <SolverApple>[
      SolverApple(id: 'gold', ap: 40, stock: 1),
    ],
    windows: <SolverWindow>[SolverWindow(id: 'W', ap: 40, maxRuns: 20)],
    choices: choices,
    locks: const <SolverLock>[],
  );
}

void _applyAction(
  _IntegratedState state,
  _Action action,
  int seed,
  int step,
  _RunStats stats,
) {
  final beforeFacts = state.facts.map((fact) => fact.snapshot()).toList();
  final beforeEvidencePossible = <String, Set<String>>{
    for (final entry in state.evidence.entries)
      entry.key: entry.value.possibleChoiceIds.toSet(),
  };
  var effective = false;
  var acceptedPrecondition = true;

  switch (action.kind) {
    case 'event.add':
      final candidates = <String>[
        for (final id in _eventIds)
          if (!state.selectedEvents.contains(id)) id,
      ];
      if (candidates.isEmpty) {
        acceptedPrecondition = false;
      } else {
        final chosen = candidates[action.a % candidates.length];
        final oldMask = state.rawMask;
        state.selectedEvents.add(chosen);
        if (state.rawMask == oldMask) {
          acceptedPrecondition = false;
        } else {
          final changed = <String>{};
          state.refreshEvidenceForExistingExecutions(changed);
          _recordSplitChanges(state, changed, stats);
          stats.scopeUpdates++;
          effective = true;
        }
      }
    case 'event.remove':
      if (state.selectedEvents.length <= 1) {
        acceptedPrecondition = false;
      } else {
        final selected = state.selectedEvents.toList()..sort();
        final chosen = selected[action.a % selected.length];
        final oldMask = state.rawMask;
        state.selectedEvents.remove(chosen);
        if (state.rawMask == oldMask) {
          acceptedPrecondition = false;
        } else {
          final changed = <String>{};
          state.refreshEvidenceForExistingExecutions(changed);
          _recordSplitChanges(state, changed, stats);
          stats.scopeUpdates++;
          effective = true;
        }
      }
    case 'snapshot.scope_update':
      final alternatives = <int>[
        for (var mask = 1; mask <= 7; mask++)
          if (_rawMaskForEvents(_selectedEventsForSubset(mask)) !=
              state.rawMask)
            mask,
      ];
      if (alternatives.isEmpty) {
        acceptedPrecondition = false;
      } else {
        final chosen = alternatives[action.a % alternatives.length];
        final oldMask = state.rawMask;
        state.selectedEvents = _selectedEventsForSubset(chosen);
        if (state.rawMask == oldMask) {
          acceptedPrecondition = false;
        } else {
          final changed = <String>{};
          state.refreshEvidenceForExistingExecutions(changed);
          _recordSplitChanges(state, changed, stats);
          stats.scopeUpdates++;
          effective = true;
        }
      }
    case 'window.split_merge':
      final oldPieces = state.currentPieces;
      var applied = false;
      for (var offset = 0; offset < 3; offset++) {
        final bit = (action.a + offset) % 3;
        final nextBoundary = state.boundaryMask ^ (1 << bit);
        final nextPieces = _possibleTimePieces(state.rawMask, nextBoundary);
        if (!listEquals(oldPieces, nextPieces)) {
          state.boundaryMask = nextBoundary;
          final changed = <String>{};
          state.refreshEvidenceForExistingExecutions(changed);
          _recordSplitChanges(state, changed, stats);
          if (changed.isNotEmpty) {
            stats.splitChangedExistingExecution++;
          }
          stats.splitActions++;
          applied = true;
          break;
        }
      }
      if (!applied) acceptedPrecondition = false;
      effective = applied;
    case 'lock.edit':
      final ids = state.locks.keys.toList()..sort();
      final lock = state.locks[ids[action.a % ids.length]]!;
      final oldConfig = lock.configMask;
      final oldTime = lock.timeMask;
      final oldMin = lock.minRuns;
      var changed = false;
      final configBit = action.b % 3;
      final nextConfig = lock.configMask ^ (1 << configBit);
      if (nextConfig != 0) {
        lock.configMask = nextConfig;
        changed = true;
      }
      if (!changed) {
        final timeBit = action.c % 4;
        final nextTime = lock.timeMask ^ (1 << timeBit);
        if (nextTime != 0) {
          lock.timeMask = nextTime;
          changed = true;
        }
      }
      if (!changed) {
        lock.minRuns = (lock.minRuns + 1) % 3;
        changed = lock.minRuns != oldMin;
      }
      if (changed ||
          lock.configMask != oldConfig ||
          lock.timeMask != oldTime ||
          lock.minRuns != oldMin) {
        effective = true;
      } else {
        acceptedPrecondition = false;
      }
    case 'lock.add':
      if (state.locks.length >= 3) {
        acceptedPrecondition = false;
      } else {
        final id = 'L${state.nextLockIndex++}';
        state.locks[id] = _LockState(
          configMask: (action.a % 7) + 1,
          timeMask: (action.b % 15) + 1,
          minRuns: action.c % 3,
        );
        effective = true;
      }
    case 'lock.remove':
      if (state.locks.length <= 1) {
        acceptedPrecondition = false;
      } else {
        final ids = state.locks.keys.toList()..sort();
        state.locks.remove(ids[action.a % ids.length]);
        effective = true;
      }
    case 'time.confirm':
      final positives = state.facts
          .where((fact) => fact.delta > 0)
          .toList()
          .reversed;
      for (final fact in positives) {
        final existing = state.evidence[fact.structuredKey];
        if (existing == null) continue;
        final choices = PlannerLockAccounting.selectableChoicesFor(
          sourceChoiceId: existing.sourceChoiceId,
          evidence: existing,
        );
        if (choices.isEmpty) continue;
        var chosen = choices[action.a % choices.length];
        if (chosen == existing.confirmedChoiceId) {
          if (choices.length > 1) {
            chosen = choices[(action.a + 1) % choices.length];
          } else {
            continue;
          }
        }
        final confirmed = PlannerLockAccounting.mergeEvidence(
          sourceChoiceId: existing.sourceChoiceId,
          existing: existing,
          confirmedChoiceId: chosen,
        );
        if (confirmed.confirmedChoiceId != chosen) continue;
        state.evidence[fact.structuredKey] = confirmed;
        stats.confirmations++;
        effective = true;
        break;
      }
      if (!effective) acceptedPrecondition = false;
    case 'time.cancel':
      final positives = state.facts
          .where((fact) => fact.delta > 0)
          .toList()
          .reversed;
      for (final fact in positives) {
        final existing = state.evidence[fact.structuredKey];
        if (existing == null || existing.confirmedChoiceId == null) continue;
        state.evidence[fact.structuredKey] = existing.copyWith(
          clearConfirmedChoiceId: true,
        );
        stats.cancellations++;
        effective = true;
        break;
      }
      if (!effective) acceptedPrecondition = false;
    case 'time.save_restore':
      final draft = PlanDraftConfig(
        userLocks: state.runLockSpecs,
        executionChoiceEvidenceByEventId:
            Map<String, PlannerExecutionChoicesEvidence>.of(state.evidence),
      );
      final encoded = jsonEncode(draft.toJson());
      final loaded = PlanDraftConfig.fromJson(
        (jsonDecode(encoded) as Map).cast<String, Object?>(),
      );
      if (loaded.userLocks.length != state.locks.length ||
          loaded.executionChoiceEvidenceByEventId.length !=
              state.evidence.length) {
        throw StateError('draft round-trip lost persisted items');
      }
      for (var i = 0; i < loaded.userLocks.length; i++) {
        final original = state.runLockSpecs[i];
        final restored = loaded.userLocks[i];
        if (original.lockId != restored.lockId ||
            original.minTotalRuns != restored.minTotalRuns ||
            original.maxTotalRuns != restored.maxTotalRuns ||
            !listEquals(original.choiceIds, restored.choiceIds)) {
          throw StateError('draft round-trip changed a lock');
        }
      }
      for (final entry in state.evidence.entries) {
        if (loaded.executionChoiceEvidenceByEventId[entry.key] != entry.value) {
          throw StateError('draft round-trip changed evidence ${entry.key}');
        }
      }
      state.evidence
        ..clear()
        ..addAll(loaded.executionChoiceEvidenceByEventId);
      stats.saveRestoreCycles++;
      effective = true;
    case 'fact.record':
      final fact = _newPositiveFact(state, action);
      if (!state.commitInsert(fact)) {
        throw StateError('fresh positive operation was rejected');
      }
      stats.insertedRows++;
      effective = true;
    case 'fact.retry':
      if (state.facts.isEmpty) {
        acceptedPrecondition = false;
      } else {
        final existing = state.facts[action.a % state.facts.length];
        final beforeRevision = state.planRevision;
        final beforeRows = state.facts.length;
        final beforeLedgerRows = state.ledger
            .listForPlan(
              accountKey: AccountKey('synthetic-p4518-random'),
              planId: 'plan-p4518-random',
            )
            .length;
        final rejected = state.ledger.record(state._toEvent(existing));
        stats.retryAttempts++;
        if (rejected ||
            state.facts.length != beforeRows ||
            state.ledger
                    .listForPlan(
                      accountKey: AccountKey('synthetic-p4518-random'),
                      planId: 'plan-p4518-random',
                    )
                    .length !=
                beforeLedgerRows ||
            state.planRevision != beforeRevision) {
          throw StateError('production retry appended a row or revision');
        }
        stats.retryRejected++;
        final independent = _newPositiveFact(
          state,
          _Action(
            kind: 'fact.record',
            a: action.a + 1,
            b: action.b + 1,
            c: 0,
          ),
        );
        if (!state.commitInsert(independent)) {
          throw StateError('independent operation after retry did not accumulate');
        }
        if (state.planRevision != beforeRevision + 1 ||
            state.facts.length != beforeRows + 1 ||
            state.ledger
                    .listForPlan(
                      accountKey: AccountKey('synthetic-p4518-random'),
                      planId: 'plan-p4518-random',
                    )
                    .length !=
                beforeRows + 1) {
          throw StateError('independent operation after retry did not advance rows/revision');
        }
        stats.independentAfterRetryInserted++;
        stats.insertedRows++;
        effective = true;
      }
    case 'fact.reverse':
      final facts = state.facts
          .map(
            (fact) => (
              stepId: fact.stepId,
              eventId: fact.eventId,
              runsDelta: fact.delta,
              revertedEventId: fact.revertedEventId,
              actualChoiceId: fact.config == null
                  ? ''
                  : _legacyChoice(fact.config!),
            ),
          )
          .toList(growable: false);
      final targetIndex = PlannerLockAccounting.lastRevertableSourceIndex(
        facts,
      );
      if (targetIndex == null) {
        acceptedPrecondition = false;
      } else {
        final target = state.facts[targetIndex];
        var negativeStep = target.stepId;
        if (action.a > 0 && action.a % 5 == 0) {
          for (final candidateStep in <String>['s0', 's1', 's2']) {
            if (candidateStep == target.stepId) continue;
            final occupied = state.facts.any(
              (fact) =>
                  fact.delta > 0 &&
                  fact.eventId == target.eventId &&
                  fact.stepId == candidateStep,
            );
            if (!occupied) {
              negativeStep = candidateStep;
              break;
            }
          }
        }
        final negative = _Fact(
          stepId: negativeStep,
          eventId: 'undo_${seed}_${state.nextFactSerial++}',
          delta: -target.delta,
          config: action.b % 3 == 0 ? null : target.config,
          recordedAtUtc: state._recordedAt(state.facts.length),
          planRevision: state.planRevision,
          revertedEventId: target.eventId,
        );
        if (!state.commitInsert(negative)) {
          throw StateError('fresh reversal operation was rejected');
        }
        stats.insertedRows++;
        if (negative.config == null) {
          stats.negativeMissingConfig++;
        } else {
          stats.negativeCorrectConfig++;
        }
        final targetKey = target.operationKey;
        if (state.splitChangedKeys.contains(targetKey)) {
          stats.m1Orders++;
        }
        state.reversedKeys.add(targetKey);
        effective = true;
      }
    default:
      throw StateError('unknown action kind ${action.kind}');
  }

  if (effective) {
    stats.effective[action.kind] = (stats.effective[action.kind] ?? 0) + 1;
  }
  if (!acceptedPrecondition) {
    stats.preconditionFailed[action.kind] =
        (stats.preconditionFailed[action.kind] ?? 0) + 1;
  }

  final afterFacts = state.facts.map((fact) => fact.snapshot()).toList();
  expect(
    afterFacts.take(beforeFacts.length).toList(),
    beforeFacts,
    reason: 'I1 seed=$seed step=$step ${action.describe()} rows must be append-only',
  );
  expect(
    state.facts.length,
    beforeFacts.length + (effective && _actionMayAppend(action.kind) ? 1 : 0) -
        (action.kind == 'fact.retry' && !effective ? 0 : 0),
    reason: 'seed=$seed step=$step ${action.describe()} actual row delta',
  );
  for (final entry in beforeEvidencePossible.entries) {
    final current = state.evidence[entry.key];
    expect(current, isNotNull, reason: 'evidence disappeared ${entry.key}');
    expect(
      current!.possibleChoiceIds.toSet().containsAll(entry.value),
      isTrue,
      reason:
          'seed=$seed step=$step ${action.describe()} candidate set shrank ${entry.key}',
    );
  }
}

bool _actionMayAppend(String kind) =>
    kind == 'fact.record' ||
    kind == 'fact.retry' ||
    kind == 'fact.reverse';

void _recordSplitChanges(
  _IntegratedState state,
  Set<String> changedKeys,
  _RunStats stats,
) {
  if (changedKeys.isEmpty) return;
  state.splitChangedKeys.addAll(changedKeys);
  for (final key in changedKeys) {
    if (state.reversedKeys.contains(key)) {
      stats.m2Orders++;
    }
  }
}

_Fact _newPositiveFact(_IntegratedState state, _Action action) {
  final configLetter = _configLetters[action.b % _configLetters.length];
  var stepId = 's${action.a % 3}';
  var eventId = 'ev_${state.seed}_${state.nextFactSerial++}';
  if (action.c.isOdd && state.facts.isNotEmpty) {
    final positiveEvents = state.facts
        .where((fact) => fact.delta > 0)
        .map((fact) => fact.eventId)
        .toSet()
        .toList()
      ..sort();
    for (final candidate in positiveEvents) {
      final usedSteps = state.facts
          .where(
            (fact) =>
                fact.eventId == candidate ||
                fact.revertedEventId == candidate,
          )
          .map((fact) => fact.stepId)
          .toSet();
      final free = <String>[
        for (final step in <String>['s0', 's1', 's2'])
          if (!usedSteps.contains(step)) step,
      ];
      if (free.isNotEmpty) {
        eventId = candidate;
        stepId = free[(action.a + state.nextFactSerial) % free.length];
        break;
      }
    }
  }
  return _Fact(
    stepId: stepId,
    eventId: eventId,
    delta: 1 + (action.a % 2 == 0 ? 0 : 1),
    config: configLetter,
    recordedAtUtc: state._recordedAt(state.facts.length),
    planRevision: state.planRevision,
  );
}

void _validateState(
  _IntegratedState state,
  _RunStats stats, {
  required String context,
}) {
  final events = state.facts.map(state._toEvent).toList(growable: false);
  final lockSpecs = state.runLockSpecs;
  final settlement = PlannerLockAccounting.settle(
    locks: lockSpecs,
    events: events,
    evidenceByEventId: Map<String, PlannerExecutionChoicesEvidence>.of(
      state.evidence,
    ),
  );
  final secondSettlement = PlannerLockAccounting.settle(
    locks: lockSpecs,
    events: events,
    evidenceByEventId: Map<String, PlannerExecutionChoicesEvidence>.of(
      state.evidence,
    ),
  );
  expect(secondSettlement.version, settlement.version, reason: '$context version');
  expect(
    secondSettlement.completedByLockId,
    settlement.completedByLockId,
    reason: '$context idempotent completed',
  );
  expect(
    settlement.reversalConflict,
    isFalse,
    reason:
        '$context conflict facts=${state.facts.map((fact) => '${fact.operationKey}:${fact.delta}:${fact.config}:${fact.revertedEventId}').toList()} locks=${state.locks.map((key, value) => MapEntry(key, '${value.configMask}/${value.timeMask}'))}',
  );

  final ledgerRows = state.ledger.listForPlan(
    accountKey: AccountKey('synthetic-p4518-random'),
    planId: 'plan-p4518-random',
  );
  expect(ledgerRows.length, state.facts.length, reason: '$context ledger rows');
  for (var i = 0; i < state.facts.length; i++) {
    expect(ledgerRows[i].stepId, state.facts[i].stepId);
    expect(ledgerRows[i].eventId, state.facts[i].eventId);
    expect(ledgerRows[i].runsDelta, state.facts[i].delta);
    expect(ledgerRows[i].revertedEventId, state.facts[i].revertedEventId);
  }

  final referenceRows = <RefLedgerRow>[
    for (final fact in state.facts)
      RefLedgerRow(
        stepId: fact.stepId,
        eventId: fact.eventId,
        delta: fact.delta,
        revertedEventId: fact.revertedEventId,
        config: fact.config,
      ),
  ];
  final referenceEvidence = <String, RefEvidenceInput>{};
  for (final fact in state.facts) {
    if (fact.delta <= 0 || fact.config == null) continue;
    final stored = state.evidence[fact.structuredKey]!;
    final possible = <RefInterval>[
      for (final id in stored.possibleChoiceIds)
        _stableMetaById[id]?.interval ??
            (throw StateError('unknown stable possible id $id')),
    ];
    final confirmedId = stored.confirmedChoiceId;
    final confirmed = confirmedId == null
        ? null
        : _stableMetaById[confirmedId]?.interval ??
            (throw StateError('unknown confirmed id $confirmedId'));
    referenceEvidence[fact.operationKey] = RefEvidenceInput(
      possible: possible,
      confirmed: confirmed,
    );
  }
  final referenceLocks = <String, Map<String, List<RefInterval>>>{
    for (final entry in state.locks.entries)
      entry.key: <String, List<RefInterval>>{
        for (var configIndex = 0;
            configIndex < _configLetters.length;
            configIndex++)
          if ((entry.value.configMask & (1 << configIndex)) != 0)
            _configLetters[configIndex]: _runsForMask(entry.value.timeMask),
      },
  };
  final reference = refSettleCombined(
    rows: referenceRows,
    evidenceByOperationKey: referenceEvidence,
    lockIntervalsByConfig: referenceLocks,
  );
  expect(settlement.reversalConflict, reference.conflict, reason: '$context conflict ref');
  expect(settlement.rawNetRuns, reference.net, reason: '$context raw net');
  expect(
    settlement.ambiguousReversalEventIds,
    reference.ambiguousTargets,
    reason: '$context ambiguous targets',
  );
  final productionPending = <String>{
    for (final key in settlement.pendingReviewExecutionKeys)
      if (PlannerExecutionKeys.decode(key) != null)
        '${PlannerExecutionKeys.decode(key)!.stepId}|${PlannerExecutionKeys.decode(key)!.eventId}'
      else
        key,
  };
  expect(
    productionPending,
    reference.pendingRowKeys,
    reason: '$context pending review',
  );
  expect(
    settlement.unresolvedLockIds,
    reference.unresolvedLocks,
    reason: '$context unresolved locks',
  );
  expect(
    settlement.hasBlockingUncertainty,
    !reference.adoptable,
    reason: '$context adoption eligibility',
  );
  for (final entry in reference.displayByLockId.entries) {
    expect(
      settlement.completedByLockId[entry.key],
      entry.value,
      reason: '$context completed ${entry.key}',
    );
    if (reference.doneCertain.containsKey(entry.key)) {
      expect(settlement.isLockSettled(entry.key), isTrue);
      expect(
        settlement.completedByLockId[entry.key],
        reference.doneCertain[entry.key],
      );
    } else {
      expect(settlement.isLockSettled(entry.key), isFalse);
    }
  }
  final nextIndex = PlannerLockAccounting.lastRevertableSourceIndex(
    events
        .map(PlannerLockAccounting.identityFact)
        .toList(growable: false),
  );
  final actualNext = nextIndex == null
      ? null
      : <String>[events[nextIndex].stepId, events[nextIndex].eventId];
  expect(actualNext, reference.nextUndo, reason: '$context next undo');

  // Verify the production choices and the real evidence ranges against the
  // independent selector. A player confirmation never expands the domain.
  for (final fact in state.facts) {
    if (fact.delta <= 0 || fact.config == null) continue;
    final evidenceInput = referenceEvidence[fact.operationKey]!;
    final List<RefInterval> expectedIntervals;
    if (evidenceInput.possible.isEmpty && evidenceInput.confirmed == null) {
      expectedIntervals = const <RefInterval>[];
    } else if (evidenceInput.confirmed != null) {
      final cuts = <int>{
        for (final interval in evidenceInput.possible) ...<int>[
          interval.start,
          interval.end,
        ],
      }.toList();
      expectedIntervals = refSelectable(
        raw: const <RefInterval>[],
        prior: evidenceInput.confirmed,
        cuts: cuts,
      );
    } else {
      final cuts = <int>{
        for (final interval in evidenceInput.possible) ...<int>[
          interval.start,
          interval.end,
        ],
      }.toList();
      expectedIntervals = refSelectable(
        raw: refMergeConnected(evidenceInput.possible),
        cuts: cuts,
      );
    }
    final expectedIds = <String>[
      for (final interval in expectedIntervals)
        _stableChoice(fact.config!, interval),
    ];
    final decision =
        settlement.decisionsByExecutionKey[fact.structuredKey]!;
    expect(
      decision.possibleChoiceIds,
      expectedIds,
      reason: '$context evidence range ${fact.operationKey}',
    );
    final confirmed = evidenceInput.confirmed;
    if (confirmed != null) {
      for (final interval in expectedIntervals) {
        expect(
          refContains(confirmed, interval),
          isTrue,
          reason: '$context confirmation must not expand ${fact.operationKey}',
        );
      }
    }
  }

  // Real replan request uses the same completed counts and user locks.
  final compiled = ExecutionReplanEngine.replan(
    accountKey: AccountKey('synthetic-p4518-random'),
    planId: 'plan-p4518-random',
    newPlanRevision: state.planRevision,
    baseRequest: _baseRequest(),
    userLocks: lockSpecs,
    completedRunsByLockId: settlement.completedByLockId,
  );
  expect(compiled.planRevision, state.planRevision, reason: '$context revision');
  final expectedSolverLocks = <SolverLock>[];
  for (final spec in lockSpecs) {
    final effective = RunLockSpec(
      lockId: spec.lockId,
      choiceIds: spec.choiceIds,
      minTotalRuns: spec.minTotalRuns,
      maxTotalRuns: spec.maxTotalRuns,
      completedRuns: settlement.completedByLockId[spec.lockId] ?? 0,
    );
    expectedSolverLocks.add(effective.toSolverLock());
    expect(
      compiled.remainingRunsByLockId[spec.lockId],
      effective.remainingMinRuns,
      reason: '$context remaining ${spec.lockId}',
    );
  }
  expect(
    compiled.replannedRequest.locks.length,
    expectedSolverLocks.length,
    reason: '$context request locks',
  );
  for (var i = 0; i < expectedSolverLocks.length; i++) {
    final actual = compiled.replannedRequest.locks[i];
    final expected = expectedSolverLocks[i];
    expect(actual.id, expected.id, reason: '$context request lock id');
    expect(actual.min, expected.min, reason: '$context request lock min');
    expect(actual.max, expected.max, reason: '$context request lock max');
    expect(actual.choices, expected.choices, reason: '$context request lock choices');
  }
}
