// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint, debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';

const List<String> _kindNames = <String>[
  'fact.add',
  'fact.retry',
  'fact.reverse',
  'lock.edit',
  'lock.remove_or_add',
  'event.toggle_cell',
  'event.toggle_boundary',
  'time.confirm',
  'time.cancel',
  'time.save_restore',
  'snapshot.scope_update',
  'lock.add',
];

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
    this.revertedEventId,
  });

  final String stepId;
  final String eventId;
  final int delta;
  final String? config;
  final String? revertedEventId;

  Map<String, Object?> snapshot() => <String, Object?>{
    'step': stepId,
    'event': eventId,
    'delta': delta,
    'config': config,
    'reverted': revertedEventId,
  };
}

String _configChoice(String config) => PlannerChoiceIdentity.withWindowId(
  'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:$config',
  PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, 1),
    endUtc: DateTime.utc(2026, 12, 5),
  ),
);

String _legacyConfigChoice(String config) =>
    PlannerChoiceIdentity.withWindowId(
      'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:$config',
      'w_cn_1',
    );

String _stablePiece(int start, int end) => PlannerChoiceIdentity.withWindowId(
  'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:cfg',
  PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, start),
    endUtc: DateTime.utc(2026, 12, end),
  ),
);

int _dayOf(DateTime utc) =>
    utc.toUtc().difference(DateTime.utc(2026, 11, 30)).inDays;

RefInterval _intervalOfChoice(String choiceId) {
  final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
  if (windowId == null) {
    throw StateError('choice has no window: $choiceId');
  }
  final parsed = PlannerWindowIdentity.parse(windowId);
  if (parsed == null) {
    throw StateError('choice window is not stable: $choiceId');
  }
  return RefInterval(
    _dayOf(parsed.startUtc),
    _dayOf(parsed.endUtc),
  );
}

String _letterForBit(int bit) => const <String>['A', 'B', 'C'][bit];

List<String> _lettersForMask(int mask) => <String>[
  for (var bit = 0; bit < 3; bit++)
    if ((mask & (1 << bit)) != 0) _letterForBit(bit),
];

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

List<_Action> _generateActions(int seed) {
  final rng = math.Random(seed * 7919 + 4515);
  final kinds = <String>[
    for (final kind in _kindNames)
      for (var repeat = 0; repeat < 3; repeat++) kind,
  ];
  kinds.addAll(_kindNames.take(4));
  kinds.shuffle(rng);

  final usedStepsByEvent = <String, Set<int>>{
    'seedA': <int>{0},
    'seedB': <int>{1},
  };
  var addIndex = 0;

  List<_Action> actions = <_Action>[];
  for (var index = 0; index < kinds.length; index++) {
    final kind = kinds[index];
    switch (kind) {
      case 'fact.add':
        String eventId;
        var step = rng.nextInt(3);
        if (usedStepsByEvent.isNotEmpty && rng.nextDouble() < 0.35) {
          final existing = usedStepsByEvent.keys.toList();
          final chosen =
              existing[rng.nextInt(existing.length)];
          final used = usedStepsByEvent[chosen]!;
          final available = <int>[
            for (var candidate = 0; candidate < 3; candidate++)
              if (!used.contains(candidate)) candidate,
          ];
          if (available.isNotEmpty) {
            eventId = chosen;
            step = available[rng.nextInt(available.length)];
          } else {
            eventId = 'ev_${seed}_$addIndex';
            addIndex++;
          }
        } else {
          eventId = 'ev_${seed}_$addIndex';
          addIndex++;
        }
        usedStepsByEvent.putIfAbsent(eventId, () => <int>{}).add(step);
        actions.add(
          _Action(
            kind: kind,
            a: step,
            b: rng.nextInt(3),
            id: eventId,
          ),
        );
      case 'fact.retry':
        actions.add(_Action(kind: kind, a: rng.nextInt(64)));
      case 'fact.reverse':
        actions.add(
          _Action(
            kind: kind,
            a: rng.nextInt(4) == 0 ? 1 : 0,
            b: rng.nextInt(3),
            c: rng.nextInt(3),
            id: 'u_${seed}_$index',
          ),
        );
      case 'lock.edit':
      case 'lock.add':
        actions.add(
          _Action(kind: kind, a: rng.nextInt(7) + 1),
        );
      case 'lock.remove_or_add':
        actions.add(_Action(kind: kind, a: rng.nextInt(8)));
      case 'event.toggle_cell':
        actions.add(_Action(kind: kind, a: rng.nextInt(4)));
      case 'event.toggle_boundary':
        actions.add(_Action(kind: kind, a: rng.nextInt(3)));
      case 'time.confirm':
        actions.add(_Action(kind: kind, a: rng.nextInt(16)));
      case 'time.cancel':
      case 'time.save_restore':
        actions.add(_Action(kind: kind));
      case 'snapshot.scope_update':
        actions.add(_Action(kind: kind, a: rng.nextInt(3)));
      default:
        throw StateError('unknown action kind $kind');
    }
  }
  return actions;
}

final class _LedgerState {
  _LedgerState()
    : rows = <_Fact>[
        const _Fact(
          stepId: 's0',
          eventId: 'seedA',
          delta: 1,
          config: 'A',
        ),
        const _Fact(
          stepId: 's1',
          eventId: 'seedB',
          delta: 1,
          config: 'B',
        ),
      ],
      locks = <String, int>{'L0': 1, 'L1': 2};

  final List<_Fact> rows;
  final Map<String, int> locks;
  int nextLockIndex = 2;
}

final class _TimeState {
  _TimeState({required this.rawMask, required this.boundaryMask})
    : possible = <RefInterval>{
        ..._possibleTimePieces(rawMask, boundaryMask),
      };

  int rawMask;
  int boundaryMask;
  final Set<RefInterval> possible;
  RefInterval? confirmed;

  void addCurrentPossible() {
    possible.addAll(_possibleTimePieces(rawMask, boundaryMask));
  }
}

List<ExecutionProgressEvent> _eventsFor(_LedgerState state) => <
  ExecutionProgressEvent
>[
  for (var i = 0; i < state.rows.length; i++)
    ExecutionProgressEvent(
      accountKey: AccountKey('synthetic-p4515-random'),
      planId: 'plan-p4515-random',
      stepId: state.rows[i].stepId,
      eventId: state.rows[i].eventId,
      runsDelta: state.rows[i].delta,
      recordedAtUtc: DateTime.utc(2026, 12, 20).add(Duration(seconds: i)),
      revertedEventId: state.rows[i].revertedEventId,
      actualChoiceId: state.rows[i].config == null
          ? ''
          : _configChoice(state.rows[i].config!),
    ),
];

List<RunLockSpec> _locksFor(_LedgerState state) {
  final ids = state.locks.keys.toList()..sort();
  return <RunLockSpec>[
    for (final id in ids)
      RunLockSpec(
        lockId: id,
        choiceIds: <String>[
          for (final config in _lettersForMask(state.locks[id]!))
            _configChoice(config),
        ],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
  ];
}

Map<String, List<String>> _refLocksFor(_LedgerState state) => <
  String,
  List<String>
>{
  for (final id in state.locks.keys.toList()..sort())
    id: _lettersForMask(state.locks[id]!),
};

List<RefLedgerRow> _refRowsFor(_LedgerState state) => <RefLedgerRow>[
  for (final fact in state.rows)
    RefLedgerRow(
      stepId: fact.stepId,
      eventId: fact.eventId,
      delta: fact.delta,
      revertedEventId: fact.revertedEventId,
      config: fact.config,
    ),
];

List<String>? _productionNextUndo(_LedgerState state) {
  final events = _eventsFor(state);
  final facts = events
      .map(PlannerLockAccounting.identityFact)
      .toList(growable: false);
  final index = PlannerLockAccounting.lastRevertableSourceIndex(facts);
  if (index == null) return null;
  return <String>[events[index].stepId, events[index].eventId];
}

PlannerExecutionSettlement _validateLedger(
  _LedgerState state, {
  required String context,
}) {
  final events = _eventsFor(state);
  final settlement = PlannerLockAccounting.settle(
    locks: _locksFor(state),
    events: events,
    evidenceByEventId: const <String, PlannerExecutionChoicesEvidence>{},
  );
  final reference = refSettleLedger(
    rows: _refRowsFor(state),
    locks: _refLocksFor(state),
  );
  expect(
    settlement.rawNetRuns,
    reference.net,
    reason: '$context raw net',
  );
  expect(
    settlement.reversalConflict,
    reference.conflict,
    reason: '$context conflict',
  );
  expect(
    settlement.pendingReviewExecutionKeys,
    isEmpty,
    reason: '$context pending review',
  );
  if (!reference.conflict) {
    expect(
      settlement.unresolvedLockIds,
      reference.unresolvedLocks,
      reason: '$context unresolved locks',
    );
    for (final entry in reference.doneCertain.entries) {
      expect(
        settlement.completedByLockId[entry.key],
        entry.value,
        reason: '$context certain done ${entry.key}',
      );
    }
    expect(
      _productionNextUndo(state),
      reference.nextUndo,
      reason: '$context next undo',
    );
    expect(
      settlement.ambiguousReversalEventIds.isNotEmpty,
      reference.ambiguousSource,
      reason: '$context ambiguous source',
    );
  }
  return settlement;
}

String _timeEvidenceSource() => _legacyConfigChoice('cfg');

PlannerExecutionChoicesEvidence _timeEvidence(_TimeState state) {
  final sortedPossible = state.possible.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });
  return PlannerExecutionChoicesEvidence(
    sourceChoiceId: _timeEvidenceSource(),
    possibleChoiceIds: <String>[
      for (final interval in sortedPossible)
        _stablePiece(interval.start, interval.end),
    ],
    confirmedChoiceId: state.confirmed == null
        ? null
        : _stablePiece(state.confirmed!.start, state.confirmed!.end),
  );
}

List<String> _validateTime(_TimeState state, {required String context}) {
  final evidence = _timeEvidence(state);
  final production = PlannerLockAccounting.selectableChoicesFor(
    sourceChoiceId: evidence.sourceChoiceId,
    evidence: evidence,
  );
  final possible = state.possible.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });
  final base = state.confirmed != null
      ? <RefInterval>[state.confirmed!]
      : refMergeConnected(possible);
  final cuts = <int>{
    for (final interval in possible) ...<int>[
      interval.start,
      interval.end,
    ],
  }.toList();
  final reference = refSelectable(
    raw: base,
    prior: state.confirmed,
    cuts: cuts,
  );
  final expected = <String>[
    for (final interval in reference)
      _stablePiece(interval.start, interval.end),
  ];
  expect(
    production,
    expected,
    reason:
        '$context selectable confirmed=${state.confirmed} possible=$possible',
  );
  if (state.confirmed != null) {
    for (final interval in reference) {
      expect(
        refContains(state.confirmed!, interval),
        isTrue,
        reason: '$context confirmation must not expand into $interval',
      );
    }
  }
  return production;
}

void _applyLedgerAction(_LedgerState state, _Action action, int seed, int step) {
  final beforeRows = state.rows.map((row) => row.snapshot()).toList();
  var appended = 0;
  switch (action.kind) {
    case 'fact.add':
      state.rows.add(
        _Fact(
          stepId: 's${action.a}',
          eventId: action.id,
          delta: 1,
          config: _letterForBit(action.b),
        ),
      );
      appended = 1;
    case 'fact.retry':
      final positives = <_Fact>[
        for (final row in state.rows)
          if (row.delta > 0) row,
      ];
      final chosen = positives[action.a % positives.length];
      final duplicate = _Fact(
        stepId: chosen.stepId,
        eventId: chosen.eventId,
        delta: chosen.delta,
        config: chosen.config,
      );
      expect(
        state.rows.any(
          (row) =>
              row.stepId == duplicate.stepId &&
              row.eventId == duplicate.eventId,
        ),
        isTrue,
      );
      // Retry resolves to the existing immutable operation key: no append.
      appended = 0;
    case 'fact.reverse':
      final events = _eventsFor(state);
      final facts = events
          .map(PlannerLockAccounting.identityFact)
          .toList(growable: false);
      var targetIndex = PlannerLockAccounting.lastRevertableSourceIndex(facts);
      if (targetIndex == null) {
        state.rows.add(
          _Fact(
            stepId: 's${action.b}',
            eventId: '${action.id}_seed',
            delta: 1,
            config: _letterForBit(action.c),
          ),
        );
        appended++;
        targetIndex = state.rows.length - 1;
      }
      final target = state.rows[targetIndex];
      var negativeStep = target.stepId;
      if (action.a == 1) {
        final candidateSteps = <String>[
          for (final stepName in const <String>['s0', 's1', 's2'])
            if (!state.rows.any(
              (row) =>
                  row.delta > 0 &&
                  row.eventId == target.eventId &&
                  row.stepId == stepName,
            ))
              stepName,
        ];
        negativeStep = candidateSteps.isNotEmpty
            ? candidateSteps.first
            : 's${(int.parse(target.stepId.substring(1)) + 1) % 3}';
      }
      state.rows.add(
        _Fact(
          stepId: negativeStep,
          eventId: action.id,
          delta: -1,
          config: null,
          revertedEventId: target.eventId,
        ),
      );
      appended++;
    case 'lock.edit':
      final keys = state.locks.keys.toList()..sort();
      final key = keys[action.a % keys.length];
      final old = state.locks[key]!;
      var next = old ^ (1 << (action.a % 3));
      if (next == 0) {
        next = 1 << ((action.a + 1) % 3);
      }
      state.locks[key] = next;
    case 'lock.add':
      // Draft lock additions/edit are independent of immutable fact rows.
      if (state.locks.length < 3) {
        state.locks['L${state.nextLockIndex++}'] = action.a % 7 + 1;
      } else {
        final keys = state.locks.keys.toList()..sort();
        final key = keys[action.a % keys.length];
        final old = state.locks[key]!;
        var next = old ^ (1 << (action.a % 3));
        if (next == 0 || next == old) {
          next = old == 1 ? 2 : 1;
        }
        state.locks[key] = next;
      }
    case 'lock.remove_or_add':
      final keys = state.locks.keys.toList()..sort();
      if (keys.length > 1) {
        state.locks.remove(keys[action.a % keys.length]);
      } else {
        state.locks['L${state.nextLockIndex++}'] =
            action.a.isEven ? 2 : 4;
      }
    default:
      // Time-only actions must not mutate the immutable ledger.
      break;
  }
  final afterRows = state.rows.map((row) => row.snapshot()).toList();
  expect(
    afterRows.take(beforeRows.length).toList(),
    beforeRows,
    reason: 'I1 seed=$seed step=$step action=${action.describe()}',
  );
  expect(
    afterRows.length,
    beforeRows.length + appended,
    reason: 'seed=$seed step=$step action=${action.describe()} rows',
  );
  expect(state.locks, isNotEmpty, reason: 'ledger state remains usable');
}

void _applyTimeAction(_TimeState state, _Action action) {
  switch (action.kind) {
    case 'event.toggle_cell':
      state.rawMask ^= 1 << action.a;
      if (state.rawMask == 0) {
        state.rawMask = 1 << ((action.a + 1) % 4);
      }
      state.addCurrentPossible();
    case 'event.toggle_boundary':
      state.boundaryMask ^= 1 << action.a;
      state.addCurrentPossible();
    case 'snapshot.scope_update':
      state.rawMask =
          ((state.rawMask << 1) & 0x0f) | ((state.rawMask >> 3) & 0x01);
      if (state.rawMask == 0) state.rawMask = 1;
      state.boundaryMask ^= 1 << action.a;
      state.addCurrentPossible();
    case 'time.confirm':
      final choices = _validateTime(
        state,
        context: 'before confirm choose',
      );
      var chosen = _intervalOfChoice(
        choices[action.a % choices.length],
      );
      if (chosen == state.confirmed && choices.length > 1) {
        chosen = _intervalOfChoice(
          choices[(action.a + 1) % choices.length],
        );
      }
      state.confirmed = chosen;
    case 'time.cancel':
      if (state.confirmed == null) {
        final choices = _validateTime(state, context: 'before cancel seed');
        state.confirmed = _intervalOfChoice(choices.first);
      }
      state.confirmed = null;
    case 'time.save_restore':
      final evidence = _timeEvidence(state);
      final draft = PlanDraftConfig(
        executionChoiceEvidenceByEventId:
            <String, PlannerExecutionChoicesEvidence>{'hist': evidence},
      );
      final loaded = PlanDraftConfig.fromJson(
        (jsonDecode(jsonEncode(draft.toJson())) as Map)
            .cast<String, Object?>(),
      );
      final restored = loaded.executionChoiceEvidenceByEventId['hist'];
      expect(restored, evidence);
      final before = _validateTime(state, context: 'before save restore');
      final after = PlannerLockAccounting.selectableChoicesFor(
        sourceChoiceId: restored!.sourceChoiceId,
        evidence: restored,
      );
      expect(after, before);
    default:
      // Ledger-only actions leave event/time evidence untouched.
      break;
  }
}

void _runSequence(int seed, List<_Action> actions, {bool persistFailure = true}) {
  final ledger = _LedgerState();
  final rng = math.Random(seed);
  var rawMask = (seed % 15) + 1;
  var boundaryMask = rng.nextInt(8);
  if (rawMask == 0) rawMask = 1;
  final time = _TimeState(rawMask: rawMask, boundaryMask: boundaryMask);
  final history = <_Action>[];

  try {
    _validateLedger(ledger, context: 'seed=$seed initial');
    _validateTime(time, context: 'seed=$seed initial');
    for (var index = 0; index < actions.length; index++) {
      final action = actions[index];
      _applyLedgerAction(ledger, action, seed, index);
      _applyTimeAction(time, action);
      _validateLedger(
        ledger,
        context: 'seed=$seed step=$index ${action.describe()}',
      );
      _validateTime(
        time,
        context: 'seed=$seed step=$index ${action.describe()}',
      );
      history.add(action);
    }
  } catch (error, stackTrace) {
    if (persistFailure) {
      final directory = Directory('../artifacts/P4.515/random_failures')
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
          'history': history.map((a) => a.toJson()).toList(),
          'minimized': minimized.map((a) => a.toJson()).toList(),
          'minimizedLength': minimized.length,
        }),
      );
      debugPrint('P4.515 random failure saved to ${file.path}');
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.515 failure recorder minimizes a reproducible sequence', () {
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

  test('P4.515 64 fixed seeds x 40 mixed steps compare unified production with independent oracle', () {
    const seedCount = 64;
    const stepsPerSeed = 40;
    final originalDirectories = Directory('../artifacts/P4.515/random_failures');
    if (originalDirectories.existsSync()) {
      for (final file in originalDirectories.listSync().whereType<File>()) {
        if (file.path.endsWith('.json')) file.deleteSync();
      }
    }
    final counts = <String, int>{for (final kind in _kindNames) kind: 0};
    var totalSteps = 0;
    final seedDigests = <String>[];
    for (var seed = 1; seed <= seedCount; seed++) {
      final actions = _generateActions(seed);
      expect(actions, hasLength(stepsPerSeed));
      _runSequence(seed, actions);
      for (final action in actions) {
        counts[action.kind] = (counts[action.kind] ?? 0) + 1;
      }
      totalSteps += actions.length;
      seedDigests.add(
        '$seed:${actions.map((a) => a.kind).join(',')}',
      );
    }
    expect(totalSteps, 2560);
    for (final kind in _kindNames) {
      expect(
        counts[kind],
        greaterThan(0),
        reason: 'action coverage missing $kind',
      );
    }
    expect(
      Directory('../artifacts/P4.515/random_failures').existsSync(),
      isFalse,
      reason: 'passing run must not leave failure artifacts',
    );
    debugPrintSynchronously(
      'P4.515 random: seeds=$seedCount stepsPerSeed=$stepsPerSeed total=$totalSteps '
      'coverage=$counts uniqueRuns=${seedDigests.toSet().length} '
      'failedSeeds=0 shortestRepro=none',
    );
  });
}
