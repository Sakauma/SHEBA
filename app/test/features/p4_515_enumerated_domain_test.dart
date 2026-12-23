// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'support/independent_execution_reference.dart';

String _configToken(String config) =>
    'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:$config';

String _stableChoice(String config, int startDay, int endDay) {
  final window = PlannerWindowIdentity.stableId(
    region: Region.cn,
    startUtc: DateTime.utc(2026, 12, startDay),
    endUtc: DateTime.utc(2026, 12, endDay),
  );
  return PlannerChoiceIdentity.withWindowId(_configToken(config), window);
}

String _legacyChoice(String config) => PlannerChoiceIdentity.withWindowId(
  _configToken(config),
  'w_cn_1',
);

List<(int start, int end)> _runs(int mask, int count) {
  final runs = <(int, int)>[];
  for (var i = 0; i < count; i++) {
    if ((mask & (1 << i)) == 0) continue;
    final start = i;
    while (i + 1 < count && (mask & (1 << (i + 1))) != 0) {
      i++;
    }
    runs.add((start, i));
  }
  return runs;
}

List<RefInterval> _cellRunsAsIntervals(int mask) => <RefInterval>[
  for (final run in _runs(mask, 4)) RefInterval(run.$1 + 1, run.$2 + 2),
];

/// Current evidence possible pieces: raw cells split by active internal
/// boundaries. The three bits correspond to day cuts at 2, 3, and 4.
List<RefInterval> _possiblePieces(int rawMask, int boundaryMask) {
  final pieces = <RefInterval>[];
  for (final run in _runs(rawMask, 4)) {
    var start = run.$1;
    for (var boundary = run.$1; boundary < run.$2; boundary++) {
      if ((boundaryMask & (1 << boundary)) != 0) {
        pieces.add(RefInterval(start + 1, boundary + 2));
        start = boundary + 1;
      }
    }
    pieces.add(RefInterval(start + 1, run.$2 + 2));
  }
  return pieces;
}

List<int> _activeCuts(int boundaryMask) => <int>[
  for (var boundary = 0; boundary < 3; boundary++)
    if ((boundaryMask & (1 << boundary)) != 0) boundary + 2,
];

SolverRequest _baseRequestFor(Set<String> choiceIds) => SolverRequest(
  selectedEvents: const <String>['E'],
  targets: const <SolverTarget>[SolverTarget(id: 'X', need: 1, hard: true)],
  people: const <SolverPerson>[],
  apples: const <SolverApple>[SolverApple(id: 'gold', ap: 40, stock: 1)],
  windows: <SolverWindow>[SolverWindow(id: 'W', ap: 40, maxRuns: 10)],
  choices: <SolverChoice>[
    for (final id in choiceIds)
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
  ],
  locks: const <SolverLock>[],
  tracks: const <SolverTrack>[],
  rewards: const <SolverReward>[],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.515 enumerated domain: 15 raw sets x 16 lock sets x 8 boundaries (1,920 legal inputs)', () {
    final account = AccountKey('synthetic-p4515-enum');
    final planId = 'plan-p4515-enum';
    final recordedAt = DateTime.utc(2026, 12, 1);
    // A 4-cell day timeline: [1,2), [2,3), [3,4), [4,5).
    // Raw masks 1..15 (nonempty); lock masks 0..15, with mask 0 mapped to a
    // legal unrelated lock configuration because product locks cannot be empty;
    // boundary masks 0..7 toggle the three internal day cuts.
    var generated = 0;
    var legal = 0;
    var excluded = 0;
    var confirmations = 0;
    var saveReadbacks = 0;
    var replanIdempotenceChecks = 0;
    var idempotenceChecks = 0;
    final excludedReasons = <String, int>{};

    for (var rawMask = 1; rawMask <= 15; rawMask++) {
      final rawComponents = _cellRunsAsIntervals(rawMask);
      final rawIntervals = <RefInterval>[
        for (final component in rawComponents)
          RefInterval(component.start, component.end),
      ];
      final sourceChoice = rawComponents.length == 1
          ? _stableChoice('cfg', rawComponents.single.start, rawComponents.single.end)
          : _legacyChoice('cfg');
      for (var lockMask = 0; lockMask <= 15; lockMask++) {
        final lockCoverage = _cellRunsAsIntervals(lockMask);
        for (var boundaryMask = 0; boundaryMask < 8; boundaryMask++) {
          generated++;
          final possibleIntervals = _possiblePieces(rawMask, boundaryMask);
          if (possibleIntervals.isEmpty) {
            excluded++;
            excludedReasons['empty-possible-set'] =
                (excludedReasons['empty-possible-set'] ?? 0) + 1;
            continue;
          }
          final possibleChoiceIds = <String>[
            for (final piece in possibleIntervals)
              _stableChoice('cfg', piece.start, piece.end),
          ];
          final evidence = PlannerExecutionChoicesEvidence(
            sourceChoiceId: sourceChoice,
            possibleChoiceIds: possibleChoiceIds,
          );
          final productionSelectable =
              PlannerLockAccounting.selectableChoicesFor(
                sourceChoiceId: sourceChoice,
                evidence: evidence,
              );
          final referenceSelectable = refSelectable(
            raw: rawIntervals,
            cuts: _activeCuts(boundaryMask),
          );
          final referenceChoiceIds = <String>[
            for (final piece in referenceSelectable)
              _stableChoice('cfg', piece.start, piece.end),
          ];
          expect(
            productionSelectable,
            referenceChoiceIds,
            reason: 'raw=$rawMask lock=$lockMask boundaries=$boundaryMask selectable',
          );

          // Pick a legal atomic confirmation. Every nonempty raw domain yields
          // at least one piece, and the pick must be one offered by production.
          final pickedInterval = refSelectable(
            raw: rawIntervals,
            cuts: _activeCuts(boundaryMask),
          ).first;
          final pickedChoice = _stableChoice(
            'cfg',
            pickedInterval.start,
            pickedInterval.end,
          );
          expect(productionSelectable, contains(pickedChoice));
          final confirmed = PlannerLockAccounting.mergeEvidence(
            sourceChoiceId: sourceChoice,
            existing: evidence,
            confirmedChoiceId: pickedChoice,
          );
          expect(confirmed.confirmedChoiceId, pickedChoice);
          confirmations++;

          final lockChoices = lockMask == 0
              ? <String>[_stableChoice('unrelated', 1, 5)]
              : <String>[
                  for (final run in _runs(lockMask, 4))
                    _stableChoice('cfg', run.$1 + 1, run.$2 + 2),
                ];
          final lockSpec = RunLockSpec(
            lockId: 'L',
            choiceIds: lockChoices,
            minTotalRuns: 1,
            maxTotalRuns: 2,
          );

          // Save/readback through the real draft serialization path.
          final draft = PlanDraftConfig(
            userLocks: <RunLockSpec>[lockSpec],
            executionChoiceEvidenceByEventId: <String, PlannerExecutionChoicesEvidence>{
              'exec_enum': confirmed,
            },
          );
          final encoded = jsonEncode(draft.toJson());
          final loaded = PlanDraftConfig.fromJson(
            (jsonDecode(encoded) as Map).cast<String, Object?>(),
          );
          final reloaded = loaded.executionChoiceEvidenceByEventId['exec_enum']!;
          expect(reloaded, confirmed);
          expect(
            PlannerLockAccounting.selectableChoicesFor(
              sourceChoiceId: reloaded.sourceChoiceId,
              evidence: reloaded,
            ),
            <String>[pickedChoice],
            reason: 'confirmed evidence must never expand on readback',
          );
          saveReadbacks++;

          final events = <ExecutionProgressEvent>[
            ExecutionProgressEvent(
              accountKey: account,
              planId: planId,
              stepId: 's0',
              eventId: 'exec_enum',
              runsDelta: 1,
              recordedAtUtc: recordedAt,
              actualChoiceId: sourceChoice,
            ),
          ];
          final evidenceByKeyNow = <String, PlannerExecutionChoicesEvidence>{
            'exec_enum': reloaded,
          };
          final first = PlannerLockAccounting.settle(
            locks: <RunLockSpec>[loaded.userLocks.single],
            events: events,
            evidenceByEventId: evidenceByKeyNow,
          );
          final second = PlannerLockAccounting.settle(
            locks: <RunLockSpec>[loaded.userLocks.single],
            events: events,
            evidenceByEventId: Map<String, PlannerExecutionChoicesEvidence>.of(
              evidenceByKeyNow,
            ),
          );
          final reference = refSettleTime(
            raw: rawIntervals,
            prior: null,
            cuts: _activeCuts(boundaryMask),
            lockCoverage: lockCoverage,
            pick: pickedInterval,
            lockMin: 1,
            lockMax: 2,
          );
          expect(first.rawNetRuns, 1);
          expect(first.completedByLockId['L'], reference.done,
              reason: 'raw=$rawMask lock=$lockMask boundaries=$boundaryMask done');
          expect(
            first.pendingReviewExecutionKeys.length,
            reference.pending,
            reason: 'raw=$rawMask lock=$lockMask boundaries=$boundaryMask '
                'pick=$pickedInterval coverage=$lockCoverage '
                'done=${first.completedByLockId} '
                'pending=${first.pendingReviewExecutionKeys}',
          );
          expect(first.unresolvedLockIds, isEmpty);
          expect(first.reversalConflict, isFalse);
          expect(first.hasBlockingUncertainty, !reference.adoptable);
          final remainingLock = RunLockSpec(
            lockId: 'L',
            choiceIds: loaded.userLocks.single.choiceIds,
            minTotalRuns: 1,
            maxTotalRuns: 2,
            completedRuns: first.completedByLockId['L'] ?? 0,
          );
          expect(remainingLock.remainingMinRuns, reference.remainingMin);
          expect(remainingLock.remainingMaxRuns, reference.remainingMax);

          // Settlement idempotence: same immutable facts, same version/output.
          expect(second.version, first.version);
          expect(second.completedByLockId, first.completedByLockId);
          expect(second.rawNetRuns, first.rawNetRuns);
          expect(second.pendingReviewExecutionKeys, first.pendingReviewExecutionKeys);
          expect(second.unresolvedLockIds, first.unresolvedLockIds);
          idempotenceChecks++;

          // Replan idempotence: running the same amended request twice never
          // deducts the same completed run twice and keeps the original lock.
          final base = _baseRequestFor(lockChoices.toSet());
          final replan1 = ExecutionReplanEngine.replan(
            accountKey: account,
            planId: planId,
            newPlanRevision: 1,
            baseRequest: base,
            userLocks: <RunLockSpec>[lockSpec],
            completedRunsByLockId: <String, int>{
              'L': first.completedByLockId['L'] ?? 0,
            },
          );
          final replan2 = ExecutionReplanEngine.replan(
            accountKey: account,
            planId: planId,
            newPlanRevision: 1,
            baseRequest: base,
            userLocks: <RunLockSpec>[lockSpec],
            completedRunsByLockId: <String, int>{
              'L': first.completedByLockId['L'] ?? 0,
            },
          );
          expect(replan1.remainingRunsByLockId['L'], reference.remainingMin);
          expect(replan2.remainingRunsByLockId, replan1.remainingRunsByLockId);
          expect(replan2.preservedUserLocks.single.minTotalRuns, 1);
          expect(replan2.preservedUserLocks.single.maxTotalRuns, 2);
          expect(
            replan2.replannedRequest.locks.length,
            replan1.replannedRequest.locks.length,
          );
          replanIdempotenceChecks++;
          legal++;
        }
      }
    }

    expect(generated, 1920);
    expect(legal, 1920);
    expect(excluded, 0);
    expect(excludedReasons, isEmpty);
    expect(confirmations, 1920);
    expect(saveReadbacks, 1920);
    expect(idempotenceChecks, 1920);
    expect(replanIdempotenceChecks, 1920);
    debugPrint(
      'P4.515 enumeration: generated=$generated legal=$legal excluded=$excluded '
      'confirmations=$confirmations saveReadbacks=$saveReadbacks '
      'idempotence=$idempotenceChecks replanIdempotence=$replanIdempotenceChecks '
      'excludedReasons=$excludedReasons',
    );
  });
}
