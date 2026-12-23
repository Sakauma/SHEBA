// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import 'conflict_explainer.dart';
import 'constraints.dart';
import 'models.dart';
import 'worker.dart';

/// Pure-Dart idempotent execution progress event keyed by
/// `(accountKey, planId, stepId, eventId)` (`docs/handoff/02-OPTIMIZER.md` § P4.07).
final class ExecutionProgressEvent {
  ExecutionProgressEvent({
    required this.accountKey,
    required this.planId,
    required this.stepId,
    required this.eventId,
    required this.runsDelta,
    required this.recordedAtUtc,
    this.revertedEventId,
    this.planRevision = 1,
    this.actualChoiceId = '',
    List<String> applicableLockIds = const <String>[],
  }) : applicableLockIds = List<String>.unmodifiable(
         <String>{...applicableLockIds}..removeWhere((id) => id.trim().isEmpty),
       ) {
    if (planId.trim().isEmpty ||
        stepId.trim().isEmpty ||
        eventId.trim().isEmpty) {
      throw const FormatException('planId, stepId, and eventId are required');
    }
    if (!recordedAtUtc.isUtc) {
      throw const FormatException('recordedAtUtc must be UTC');
    }
    if (planRevision < 1) {
      throw const FormatException('planRevision must be >= 1');
    }
  }

  final AccountKey accountKey;
  final String planId;
  final String stepId;
  final String eventId;
  final int runsDelta;
  final DateTime recordedAtUtc;
  final String? revertedEventId;
  final int planRevision;
  final String actualChoiceId;
  final List<String> applicableLockIds;

  String get compositeKey => '${accountKey.value}|$planId|$stepId|$eventId';
}

/// Idempotent progress aggregation grouped by plan revision, step, actual
/// chosen variant, and the exact user locks that cover that choice.
final class ExecutionProgressAggregate {
  const ExecutionProgressAggregate({
    required this.planRevision,
    required this.stepId,
    required this.actualChoiceId,
    required this.applicableLockIds,
    required this.netRuns,
  });

  final int planRevision;
  final String stepId;
  final String actualChoiceId;
  final List<String> applicableLockIds;
  final int netRuns;
}

/// In-memory idempotent execution progress ledger guaranteeing:
/// - Replaying the same `(accountKey, planId, stepId, eventId)` is a no-op.
/// - Reverting an event restores the exact deducted runs without mutating
///   Layer-2 snapshots.
final class ExecutionProgressLedger {
  final Map<String, ExecutionProgressEvent> _eventsByKey =
      <String, ExecutionProgressEvent>{};

  /// Records [event] idempotently. Returns `true` if newly inserted, `false`
  /// if an event with the exact same composite key already exists.
  bool record(ExecutionProgressEvent event) {
    final k = event.compositeKey;
    if (_eventsByKey.containsKey(k)) {
      return false;
    }
    _eventsByKey[k] = event;
    return true;
  }

  /// Appends a compensating negative-delta event reverting [originalEventId].
  /// Returns `true` if newly recorded, `false` if [revertEventId] already
  /// exists or [originalEventId] was not found.
  bool revert({
    required AccountKey accountKey,
    required String planId,
    required String stepId,
    required String originalEventId,
    required String revertEventId,
    required DateTime recordedAtUtc,
  }) {
    final origKey = '${accountKey.value}|$planId|$stepId|$originalEventId';
    final orig = _eventsByKey[origKey];
    if (orig == null || orig.runsDelta <= 0) {
      return false;
    }
    // Prevent double-reverting the same original event even when a legacy
    // compensating row was recorded under a different step id. The full
    // ledger settlement also enforces this, but the in-memory ledger must not
    // create a duplicate row in the first place.
    final alreadyReverted = _eventsByKey.values.any(
      (e) =>
          e.accountKey == accountKey &&
          e.planId == planId &&
          e.revertedEventId == originalEventId,
    );
    if (alreadyReverted) {
      return false;
    }
    return record(
      ExecutionProgressEvent(
        accountKey: accountKey,
        planId: planId,
        stepId: stepId,
        eventId: revertEventId,
        runsDelta: -orig.runsDelta,
        recordedAtUtc: recordedAtUtc,
        revertedEventId: originalEventId,
        planRevision: orig.planRevision,
        actualChoiceId: orig.actualChoiceId,
        applicableLockIds: orig.applicableLockIds,
      ),
    );
  }

  /// Computes net completed runs (`>= 0`) for `(accountKey, planId)` and
  /// optional [stepId].
  int netCompletedRuns({
    required AccountKey accountKey,
    required String planId,
    String? stepId,
  }) {
    var total = 0;
    for (final e in _eventsByKey.values) {
      if (e.accountKey == accountKey &&
          e.planId == planId &&
          (stepId == null || e.stepId == stepId)) {
        total += e.runsDelta;
      }
    }
    return math.max<int>(0, total);
  }

  List<ExecutionProgressEvent> listForPlan({
    required AccountKey accountKey,
    required String planId,
  }) {
    final list =
        <ExecutionProgressEvent>[
          for (final e in _eventsByKey.values)
            if (e.accountKey == accountKey && e.planId == planId) e,
        ]..sort((a, b) {
          final t = a.recordedAtUtc.compareTo(b.recordedAtUtc);
          if (t != 0) return t;
          final byEvent = a.eventId.compareTo(b.eventId);
          return byEvent != 0 ? byEvent : a.stepId.compareTo(b.stepId);
        });
    return List<ExecutionProgressEvent>.unmodifiable(list);
  }

  int netCompletedRunsForLock({
    required AccountKey accountKey,
    required String planId,
    required String lockId,
  }) {
    var total = 0;
    for (final event in _eventsByKey.values) {
      if (event.accountKey == accountKey &&
          event.planId == planId &&
          event.applicableLockIds.contains(lockId)) {
        total += event.runsDelta;
      }
    }
    return math.max<int>(0, total);
  }

  Map<String, int> netCompletedRunsByLockId({
    required AccountKey accountKey,
    required String planId,
    required Iterable<String> lockIds,
  }) => <String, int>{
    for (final lockId in lockIds)
      lockId: netCompletedRunsForLock(
        accountKey: accountKey,
        planId: planId,
        lockId: lockId,
      ),
  };

  int netCompletedRunsForChoice({
    required AccountKey accountKey,
    required String planId,
    required String choiceId,
  }) {
    var total = 0;
    for (final event in _eventsByKey.values) {
      if (event.accountKey == accountKey &&
          event.planId == planId &&
          event.actualChoiceId == choiceId) {
        total += event.runsDelta;
      }
    }
    return math.max<int>(0, total);
  }

  Map<int, int> netCompletedRunsByPlanRevision({
    required AccountKey accountKey,
    required String planId,
  }) {
    final totals = <int, int>{};
    for (final event in _eventsByKey.values) {
      if (event.accountKey == accountKey && event.planId == planId) {
        totals[event.planRevision] =
            (totals[event.planRevision] ?? 0) + event.runsDelta;
      }
    }
    return <int, int>{
      for (final entry in totals.entries)
        entry.key: math.max<int>(0, entry.value),
    };
  }

  List<ExecutionProgressAggregate> aggregateByRevisionStepChoiceAndLocks({
    required AccountKey accountKey,
    required String planId,
  }) {
    final sums = <String, int>{};
    final samples = <String, ExecutionProgressEvent>{};
    for (final event in _eventsByKey.values) {
      if (event.accountKey != accountKey || event.planId != planId) {
        continue;
      }
      final lockKey = event.applicableLockIds.join(',');
      final key =
          '${event.planRevision}|${event.stepId}|${event.actualChoiceId}|$lockKey';
      sums[key] = (sums[key] ?? 0) + event.runsDelta;
      samples.putIfAbsent(key, () => event);
    }
    final result =
        <ExecutionProgressAggregate>[
          for (final entry in sums.entries)
            if (entry.value > 0)
              ExecutionProgressAggregate(
                planRevision: samples[entry.key]!.planRevision,
                stepId: samples[entry.key]!.stepId,
                actualChoiceId: samples[entry.key]!.actualChoiceId,
                applicableLockIds: samples[entry.key]!.applicableLockIds,
                netRuns: entry.value,
              ),
        ]..sort((a, b) {
          final rev = a.planRevision.compareTo(b.planRevision);
          if (rev != 0) return rev;
          final step = a.stepId.compareTo(b.stepId);
          if (step != 0) return step;
          final choice = a.actualChoiceId.compareTo(b.actualChoiceId);
          if (choice != 0) return choice;
          return a.applicableLockIds
              .join(',')
              .compareTo(b.applicableLockIds.join(','));
        });
    return List<ExecutionProgressAggregate>.unmodifiable(result);
  }
}

/// Baseline material demand line used for S02 snapshot reconciliation:
/// `remaining(Q, B, S) = max(0, Q - max(0, S - B))` (`02-OPTIMIZER.md`).
final class ReplanMaterialBaseline {
  const ReplanMaterialBaseline({
    required this.targetId,
    required this.requestedQuantity,
    required this.baselineStock,
    this.scale = 1,
    this.priority = 0,
    this.hard = false,
  });

  final String targetId;

  /// Original user-requested farming quantity `Q` (NEVER mutated by snapshots!).
  final int requestedQuantity;

  /// Snapshot stock `B` recorded when the plan baseline was created.
  final int baselineStock;
  final int scale;
  final int priority;
  final bool hard;

  /// Computes S02 reconciled remaining demand against current snapshot stock
  /// [currentStock] `S`. Negative net stock changes (e.g. spending materials on
  /// upgrades) NEVER inflate demand above `Q`, and repeated snapshots with the
  /// same `S` NEVER double-deduct!
  int remainingAgainst(int currentStock) {
    final gainedSinceBaseline = math.max<int>(0, currentStock - baselineStock);
    return math.max<int>(0, requestedQuantity - gainedSinceBaseline);
  }
}

/// Read-only script export attachment metadata linked to a plan revision
/// (strictly passive attachment — NEVER launches or operates external tools).
final class PlanScriptAttachment {
  const PlanScriptAttachment({
    required this.attachmentId,
    required this.fileName,
    required this.boundTemplateRevision,
    required this.attachedAtUtc,
    this.formatLabel = 'BBChannel JSON (只读导出附件)',
  });

  final String attachmentId;
  final String fileName;
  final int boundTemplateRevision;
  final DateTime attachedAtUtc;
  final String formatLabel;
}

/// Result of checking whether a plan/template edit invalidates dependent battle
/// or script timelines (`02-OPTIMIZER.md` § P4.07).
final class TemplateInvalidationNotice {
  TemplateInvalidationNotice({
    required this.requiresBattleReverification,
    required this.reason,
    required List<String> changedTeamIds,
    required List<String> invalidatedTimelineIds,
    required List<String> unaffectedTimelineIds,
  }) : changedTeamIds = List<String>.unmodifiable(changedTeamIds),
       invalidatedTimelineIds = List<String>.unmodifiable(
         invalidatedTimelineIds,
       ),
       unaffectedTimelineIds = List<String>.unmodifiable(unaffectedTimelineIds);

  final bool requiresBattleReverification;
  final String reason;
  final List<String> changedTeamIds;
  final List<String> invalidatedTimelineIds;
  final List<String> unaffectedTimelineIds;
}

/// Output of [ExecutionReplanEngine.replan].
final class ReplanCompilationResult {
  ReplanCompilationResult({
    required this.accountKey,
    required this.planId,
    required this.planRevision,
    required this.snapshotId,
    required this.replannedRequest,
    required Map<String, int> requestedByTargetId,
    required Map<String, int> remainingByTargetId,
    required List<String> satisfiedTargetIds,
    required List<String> deduplicatedRewardIds,
    required Map<String, int> remainingRunsByLockId,
    required List<RunLockSpec> preservedUserLocks,
  }) : requestedByTargetId = Map<String, int>.unmodifiable(requestedByTargetId),
       remainingByTargetId = Map<String, int>.unmodifiable(remainingByTargetId),
       satisfiedTargetIds = List<String>.unmodifiable(satisfiedTargetIds),
       deduplicatedRewardIds = List<String>.unmodifiable(deduplicatedRewardIds),
       remainingRunsByLockId = Map<String, int>.unmodifiable(
         remainingRunsByLockId,
       ),
       preservedUserLocks = List<RunLockSpec>.unmodifiable(preservedUserLocks);

  final AccountKey accountKey;
  final String planId;
  final int planRevision;
  final String? snapshotId;
  final SolverRequest replannedRequest;

  /// Original user-requested `Q` values (strictly preserved across replans!).
  final Map<String, int> requestedByTargetId;

  /// S02 reconciled remaining demand `remaining(Q, B, S)` per target.
  final Map<String, int> remainingByTargetId;
  final List<String> satisfiedTargetIds;

  /// Canonical shop/box/point/bond reward IDs omitted because already claimed.
  final List<String> deduplicatedRewardIds;
  final Map<String, int> remainingRunsByLockId;
  final List<RunLockSpec> preservedUserLocks;
}

/// Combined replan + solve + conflict diagnostic outcome.
final class ReplanSolveOutcome {
  const ReplanSolveOutcome({
    required this.compilation,
    required this.response,
    this.conflictAnalysis,
  });

  final ReplanCompilationResult compilation;
  final SolverSolveResponse response;
  final ConflictAnalysis? conflictAnalysis;
}

/// Pure-Dart execution progress & snapshot replanning engine
/// (`docs/handoff/02-OPTIMIZER.md` § P4.07).
abstract final class ExecutionReplanEngine {
  /// Recompiles [baseRequest] against a newer Layer-2 snapshot and idempotent
  /// execution progress without mutating Layer-2 snapshots, user `requested`
  /// targets, or user hard locks.
  static ReplanCompilationResult replan({
    required AccountKey accountKey,
    required String planId,
    required int newPlanRevision,
    required SolverRequest baseRequest,
    String? latestSnapshotId,
    List<ReplanMaterialBaseline> materialBaselines =
        const <ReplanMaterialBaseline>[],
    Map<String, int> latestSnapshotStockByTargetId = const <String, int>{},
    Map<String, int> latestSnapshotApplesById = const <String, int>{},
    Set<String> claimedCanonicalRewardIds = const <String>{},
    List<RunLockSpec> userLocks = const <RunLockSpec>[],
    Map<String, int> completedRunsByLockId = const <String, int>{},
    List<SegmentedAppleConstraint> segmentedAppleConstraints =
        const <SegmentedAppleConstraint>[],
  }) {
    // 1. S02 reconciliation: remaining(Q, B, S) = max(0, Q - max(0, S - B)).
    final requestedById = <String, int>{};
    final remainingById = <String, int>{};
    final satisfiedIds = <String>[];
    final nextTargets = <SolverTarget>[];

    if (materialBaselines.isNotEmpty) {
      for (final b in materialBaselines) {
        requestedById[b.targetId] = b.requestedQuantity;
        final currentStock =
            latestSnapshotStockByTargetId[b.targetId] ?? b.baselineStock;
        final rem = b.remainingAgainst(currentStock);
        remainingById[b.targetId] = rem;
        if (rem <= 0) {
          satisfiedIds.add(b.targetId);
        } else {
          nextTargets.add(
            SolverTarget(
              id: b.targetId,
              need: rem * math.max<int>(1, b.scale),
              priority: b.priority,
              hard: b.hard,
            ),
          );
        }
      }
    } else {
      nextTargets.addAll(baseRequest.targets);
      for (final t in baseRequest.targets) {
        requestedById[t.id] = t.need;
        remainingById[t.id] = t.need;
      }
    }

    // Remove satisfied (0-remaining) item keys from choices & rewards so
    // overproduction never pollutes solver utility.
    final activeTargetIds = <String>{for (final t in nextTargets) t.id};
    final nextChoices = <SolverChoice>[
      for (final c in baseRequest.choices)
        SolverChoice(
          id: c.id,
          event: c.event,
          window: c.window,
          quest: c.quest,
          team: c.team,
          setup: c.setup,
          source: c.source,
          samples: c.samples,
          approved: c.approved,
          ap: c.ap,
          items: <String, int>{
            for (final e in c.items.entries)
              if (activeTargetIds.contains(e.key)) e.key: e.value,
          },
          tracks: c.tracks,
          bond: c.bond,
          tea: c.tea,
          requireRoom: c.requireRoom,
          minBond: c.minBond,
          beforeBond: c.beforeBond,
        ),
    ];

    // 2. Canonical rewardId deduplication (shop/box/point/mission + bond stones).
    final dedupedRewards = <String>[];
    final nextRewards = <SolverReward>[];
    for (final r in baseRequest.rewards) {
      if (claimedCanonicalRewardIds.contains(r.id)) {
        dedupedRewards.add(r.id);
        continue;
      }
      nextRewards.add(
        SolverReward(
          id: r.id,
          track: r.track,
          first: r.first,
          every: r.every,
          limit: r.limit,
          items: <String, int>{
            for (final e in r.items.entries)
              if (activeTargetIds.contains(e.key)) e.key: e.value,
          },
          apples: r.apples,
        ),
      );
    }

    final nextPeople = <SolverPerson>[];
    for (final p in baseRequest.people) {
      final keptStones = <SolverStoneMilestone>[];
      final claimedRanksForGroup = <int>{
        for (final id in claimedCanonicalRewardIds)
          if (RegExp('^bond/${RegExp.escape(p.id)}/(\\d+)\$').firstMatch(id)
              case final match?)
            int.parse(match.group(1)!),
      };
      var legacyOrdinal = 0;
      for (final ms in p.stones) {
        String? canonicalKey = ms.rewardId;
        if (canonicalKey == null) {
          final legacyKey = 'bond/${p.id}/${ms.at}';
          if (claimedCanonicalRewardIds.contains(legacyKey)) {
            canonicalKey = legacyKey;
          } else if (claimedRanksForGroup.contains(6 + legacyOrdinal)) {
            canonicalKey = 'bond/${p.id}/${6 + legacyOrdinal}';
          }
          legacyOrdinal++;
        }
        if (canonicalKey != null &&
            claimedCanonicalRewardIds.contains(canonicalKey)) {
          dedupedRewards.add(canonicalKey);
          continue;
        }
        keptStones.add(ms);
      }
      nextPeople.add(
        SolverPerson(
          id: p.id,
          remaining: p.remaining,
          weight: p.weight,
          stones: keptStones,
        ),
      );
    }

    // 3. Refresh spendable apple stock from latest snapshot if provided.
    final nextApples = <SolverApple>[
      for (final a in baseRequest.apples)
        SolverApple(
          id: a.id,
          ap: a.ap,
          stock: latestSnapshotApplesById[a.id] ?? a.stock,
          reserve: a.reserve,
          limit: a.limit,
        ),
    ];

    final updatedBase = SolverRequest(
      version: baseRequest.version,
      selectedEvents: baseRequest.selectedEvents,
      targets: nextTargets,
      people: nextPeople,
      apples: nextApples,
      windows: baseRequest.windows,
      choices: nextChoices,
      locks: userLocks.isEmpty ? baseRequest.locks : const <SolverLock>[],
      tracks: baseRequest.tracks,
      rewards: nextRewards,
    );

    // 4. Apply user hard locks with completed-vs-remaining deduction
    //    WITHOUT ever dropping or mutating the user's original lock specs!
    final remainingRunsByLock = <String, int>{};
    final adjustedLocks = <RunLockSpec>[];
    for (final lock in userLocks) {
      final completed =
          completedRunsByLockId[lock.lockId] ?? lock.completedRuns;
      final effective = RunLockSpec(
        lockId: lock.lockId,
        choiceIds: lock.choiceIds,
        minTotalRuns: lock.minTotalRuns,
        maxTotalRuns: lock.maxTotalRuns,
        completedRuns: completed,
      );
      adjustedLocks.add(effective);
      remainingRunsByLock[lock.lockId] = effective.remainingMinRuns;
    }

    final compiledRequest =
        adjustedLocks.isEmpty && segmentedAppleConstraints.isEmpty
        ? updatedBase
        : PlanConstraintCompiler.applyToRequest(
            baseRequest: updatedBase,
            runLocks: adjustedLocks,
            segmentedApples: segmentedAppleConstraints,
          );

    return ReplanCompilationResult(
      accountKey: accountKey,
      planId: planId,
      planRevision: newPlanRevision,
      snapshotId: latestSnapshotId,
      replannedRequest: compiledRequest,
      requestedByTargetId: requestedById,
      remainingByTargetId: remainingById,
      satisfiedTargetIds: satisfiedIds,
      deduplicatedRewardIds: dedupedRewards,
      remainingRunsByLockId: remainingRunsByLock,
      preservedUserLocks: userLocks,
    );
  }

  /// Replans, solves via [probeSolve], and runs [ConflictExplainer] if the
  /// replanned request is `infeasible` or `unknown` — keeping user locks intact.
  static Future<ReplanSolveOutcome> replanAndSolve({
    required AccountKey accountKey,
    required String planId,
    required int newPlanRevision,
    required SolverRequest baseRequest,
    required SolverOptions options,
    required CounterfactualProbeFn probeSolve,
    String? latestSnapshotId,
    List<ReplanMaterialBaseline> materialBaselines =
        const <ReplanMaterialBaseline>[],
    Map<String, int> latestSnapshotStockByTargetId = const <String, int>{},
    Map<String, int> latestSnapshotApplesById = const <String, int>{},
    Set<String> claimedCanonicalRewardIds = const <String>{},
    List<RunLockSpec> userLocks = const <RunLockSpec>[],
    Map<String, int> completedRunsByLockId = const <String, int>{},
    List<SegmentedAppleConstraint> segmentedAppleConstraints =
        const <SegmentedAppleConstraint>[],
  }) async {
    final compiled = replan(
      accountKey: accountKey,
      planId: planId,
      newPlanRevision: newPlanRevision,
      baseRequest: baseRequest,
      latestSnapshotId: latestSnapshotId,
      materialBaselines: materialBaselines,
      latestSnapshotStockByTargetId: latestSnapshotStockByTargetId,
      latestSnapshotApplesById: latestSnapshotApplesById,
      claimedCanonicalRewardIds: claimedCanonicalRewardIds,
      userLocks: userLocks,
      completedRunsByLockId: completedRunsByLockId,
      segmentedAppleConstraints: segmentedAppleConstraints,
    );

    final resp = await probeSolve(compiled.replannedRequest, options);
    ConflictAnalysis? conflict;
    if (resp.plan == null &&
        (resp.status == 'infeasible' || resp.status == 'unknown')) {
      conflict = await ConflictExplainer.analyze(
        originalRequest: compiled.replannedRequest,
        response: resp,
        options: options,
        probeSolve: probeSolve,
      );
    }

    return ReplanSolveOutcome(
      compilation: compiled,
      response: resp,
      conflictAnalysis: conflict,
    );
  }

  /// Determines which battle/script timelines are invalidated by a revision
  /// change:
  /// - Budget-only or mode-only edits invalidate ZERO battle timelines.
  /// - Frontline template revision edits invalidate ONLY timelines referencing
  ///   the edited team IDs.
  static TemplateInvalidationNotice detectTemplateInvalidation({
    required Map<String, int> previousFrontlineRevisionsByTeamId,
    required Map<String, int> nextFrontlineRevisionsByTeamId,
    required Map<String, String> timelineTeamIdByTimelineId,
  }) {
    final allTeams = <String>{
      ...previousFrontlineRevisionsByTeamId.keys,
      ...nextFrontlineRevisionsByTeamId.keys,
    };
    final changedTeams = <String>[];
    for (final teamId in allTeams) {
      if (previousFrontlineRevisionsByTeamId[teamId] !=
          nextFrontlineRevisionsByTeamId[teamId]) {
        changedTeams.add(teamId);
      }
    }
    changedTeams.sort();

    if (changedTeams.isEmpty) {
      final unaffected = timelineTeamIdByTimelineId.keys.toList()..sort();
      return TemplateInvalidationNotice(
        requiresBattleReverification: false,
        reason: 'budget_only_no_invalidation',
        changedTeamIds: const <String>[],
        invalidatedTimelineIds: const <String>[],
        unaffectedTimelineIds: unaffected,
      );
    }

    final changedSet = changedTeams.toSet();
    final invalidated = <String>[];
    final unaffected = <String>[];
    for (final entry in timelineTeamIdByTimelineId.entries) {
      if (changedSet.contains(entry.value)) {
        invalidated.add(entry.key);
      } else {
        unaffected.add(entry.key);
      }
    }
    invalidated.sort();
    unaffected.sort();

    return TemplateInvalidationNotice(
      requiresBattleReverification: invalidated.isNotEmpty,
      reason: 'frontline_template_changed',
      changedTeamIds: changedTeams,
      invalidatedTimelineIds: invalidated,
      unaffectedTimelineIds: unaffected,
    );
  }
}
