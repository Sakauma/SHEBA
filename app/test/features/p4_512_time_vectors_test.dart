// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';

const String _config =
    'e:8001|q:910101|p:1|v:default|t:tpl@r1|b:cfg';
const String _legacyChoice = 'w:w_cn_1|$_config';

DateTime _day(int number) => DateTime.utc(2026, 12, number);

String _stable(int start, int end) {
  final window = PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: _day(start),
    endUtc: _day(end),
  );
  return PlannerChoiceIdentity.withWindowId(_config, window);
}

int _dayNumber(DateTime instant) =>
    instant.toUtc().difference(DateTime.utc(2026, 12, 1)).inDays + 1;

RefInterval _asRefInterval(String choiceId) {
  final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId)!;
  final parsed = PlannerWindowIdentity.parse(windowId)!;
  expect(parsed.region, Region.cn);
  return RefInterval(
    _dayNumber(parsed.startUtc),
    _dayNumber(parsed.endUtc),
  );
}

List<RefInterval> _asRefChoices(Iterable<String> ids) =>
    ids.map(_asRefInterval).toSet().toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });

final class _TimeVector {
  const _TimeVector({
    required this.id,
    required this.raw,
    required this.prior,
    required this.cuts,
    required this.currentWindows,
    required this.lock,
    this.pick,
    this.reject,
  });

  final String id;
  final List<int> raw;
  final List<int>? prior;
  final List<int> cuts;
  final List<List<int>> currentWindows;
  final List<List<int>> lock;
  final List<int>? pick;
  final List<int>? reject;
}

final List<_TimeVector> _cases = <_TimeVector>[
  const _TimeVector(
    id: 'T1-K1',
    raw: <int>[1, 15],
    prior: <int>[1, 8],
    cuts: <int>[7],
    currentWindows: <List<int>>[
      <int>[1, 7],
      <int>[7, 15],
    ],
    lock: <List<int>>[
      <int>[1, 7],
    ],
    pick: <int>[7, 8],
  ),
  const _TimeVector(
    id: 'T2-K2',
    raw: <int>[1, 15],
    prior: <int>[1, 8],
    cuts: <int>[7],
    currentWindows: <List<int>>[
      <int>[1, 7],
      <int>[7, 15],
    ],
    lock: <List<int>>[
      <int>[1, 7],
    ],
    pick: <int>[1, 7],
  ),
  const _TimeVector(
    id: 'T3-K3',
    raw: <int>[1, 8],
    prior: <int>[1, 8],
    cuts: <int>[7, 8],
    currentWindows: <List<int>>[
      <int>[1, 7],
      <int>[7, 8],
      <int>[8, 15],
    ],
    lock: <List<int>>[
      <int>[1, 7],
    ],
    pick: <int>[7, 8],
  ),
  const _TimeVector(
    id: 'T4-gap',
    raw: <int>[1, 4],
    prior: null,
    cuts: <int>[2, 5, 8],
    currentWindows: <List<int>>[
      <int>[1, 2],
      <int>[2, 4],
      <int>[7, 8],
      <int>[8, 10],
    ],
    lock: <List<int>>[
      <int>[1, 4],
    ],
    reject: <int>[4, 7],
  ),
  const _TimeVector(
    id: 'T5-span',
    raw: <int>[1, 15],
    prior: null,
    cuts: <int>[7, 8],
    currentWindows: <List<int>>[
      <int>[1, 7],
      <int>[7, 8],
      <int>[8, 15],
    ],
    lock: <List<int>>[
      <int>[1, 7],
      <int>[7, 8],
      <int>[8, 15],
    ],
  ),
  const _TimeVector(
    id: 'T6-touch',
    raw: <int>[1, 15],
    prior: <int>[7, 8],
    cuts: <int>[7, 8],
    currentWindows: <List<int>>[
      <int>[7, 8],
      <int>[8, 15],
    ],
    lock: <List<int>>[
      <int>[8, 15],
    ],
  ),
  const _TimeVector(
    id: 'T7-repeat',
    raw: <int>[1, 15],
    prior: <int>[7, 8],
    cuts: <int>[1, 7, 8, 12],
    currentWindows: <List<int>>[
      <int>[7, 8],
    ],
    lock: <List<int>>[
      <int>[7, 8],
    ],
    reject: <int>[1, 8],
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.512 production settlement matches independent T1–T7 time vectors', () {
    for (final vector in _cases) {
      final isLegacy = vector.id == 'T3-K3' || vector.id == 'T4-gap';
      final rawChoice = isLegacy
          ? _legacyChoice
          : _stable(vector.raw[0], vector.raw[1]);
      final currentPossible = <String>[
        for (final window in vector.currentWindows)
          _stable(window[0], window[1]),
      ];
      final priorChoice = vector.prior == null
          ? null
          : _stable(vector.prior![0], vector.prior![1]);
      final pickChoice = vector.pick == null
          ? null
          : _stable(vector.pick![0], vector.pick![1]);
      final baseEvidence = PlannerExecutionChoicesEvidence(
        sourceChoiceId: rawChoice,
        possibleChoiceIds: <String>{
          ...currentPossible,
          ?priorChoice,
        },
        confirmedChoiceId: priorChoice,
      );
      final rawReference = <RefInterval>[
        if (vector.id == 'T3-K3')
          const RefInterval(1, 8)
        else if (vector.id == 'T4-gap')
          const RefInterval(1, 4)
        else
          RefInterval(vector.raw[0], vector.raw[1]),
        if (vector.id == 'T3-K3') const RefInterval(8, 15),
        if (vector.id == 'T4-gap') const RefInterval(7, 10),
      ];

      final productionSelectable = PlannerLockAccounting.selectableChoicesFor(
        sourceChoiceId: rawChoice,
        evidence: baseEvidence,
      );
      final referenceChoices = refSelectable(
        raw: rawReference,
        prior: vector.prior == null
            ? null
            : RefInterval(vector.prior![0], vector.prior![1]),
        cuts: vector.cuts,
      );
      expect(
        _asRefChoices(productionSelectable),
        referenceChoices,
        reason: '${vector.id} selectable intervals',
      );
      if (pickChoice != null) {
        expect(
          productionSelectable,
          contains(pickChoice),
          reason: '${vector.id} pick must be producible',
        );
      }
      if (vector.reject != null) {
        final rejected = _stable(vector.reject![0], vector.reject![1]);
        expect(
          productionSelectable,
          isNot(contains(rejected)),
          reason: '${vector.id} must not restore a rejected/gap interval',
        );
      }

      final lockChoices = <String>[
        for (final interval in vector.lock) _stable(interval[0], interval[1]),
      ];
      final lock = RunLockSpec(
        lockId: 'lock',
        choiceIds: lockChoices,
        minTotalRuns: 1,
        maxTotalRuns: 1,
      );
      final event = ExecutionProgressEvent(
        accountKey: AccountKey('synthetic-p4512'),
        planId: 'plan-p4512',
        stepId: 'step_0',
        eventId: 'exec',
        runsDelta: 1,
        recordedAtUtc: _day(1),
        actualChoiceId: rawChoice,
        applicableLockIds: const <String>['lock'],
      );
      final evidence = baseEvidence.copyWith(
        confirmedChoiceId: pickChoice ?? priorChoice,
        clearConfirmedChoiceId: (pickChoice ?? priorChoice) == null,
      );
      final settlement = PlannerLockAccounting.settle(
        locks: <RunLockSpec>[lock],
        events: <ExecutionProgressEvent>[event],
        evidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
          'exec': evidence,
        },
      );
      final reference = refSettleTime(
        raw: rawReference,
        prior: vector.prior == null
            ? null
            : RefInterval(vector.prior![0], vector.prior![1]),
        cuts: vector.cuts,
        lockCoverage: <RefInterval>[
          for (final interval in vector.lock)
            RefInterval(interval[0], interval[1]),
        ],
        pick: vector.pick == null
            ? null
            : RefInterval(vector.pick![0], vector.pick![1]),
      );
      final done = settlement.completedByLockId['lock'] ?? 0;
      expect(done, reference.done, reason: '${vector.id} done');
      expect(
        settlement.pendingReviewExecutionKeys.isNotEmpty,
        reference.pending > 0,
        reason: '${vector.id} pending',
      );
      expect(
        settlement.hasBlockingUncertainty,
        !reference.adoptable,
        reason: '${vector.id} blocking uncertainty',
      );
      final remainingLock = RunLockSpec(
        lockId: 'lock',
        choiceIds: lockChoices,
        minTotalRuns: 1,
        maxTotalRuns: 1,
        completedRuns: done,
      );
      expect(
        <int?>[remainingLock.remainingMinRuns, remainingLock.remainingMaxRuns],
        <int?>[reference.remainingMin, reference.remainingMax],
        reason: '${vector.id} remaining',
      );
      if (pickChoice != null) {
        expect(
          evidence.copyWith(confirmedChoiceId: pickChoice).confirmedChoiceId,
          pickChoice,
          reason: '${vector.id} confirmation retained',
        );
      }
    }
  });
}
