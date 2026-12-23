// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'planner_models.dart';

/// Minimal execution-row facts used by the shared reversal rules. Both the
/// SQLite records and the in-memory ledger map to this shape so source
/// resolution and "last reversible" selection cannot drift between paths.
typedef PlannerExecutionIdentityFact = ({
  String stepId,
  String eventId,
  int runsDelta,
  String? revertedEventId,
});

typedef _Interval = ({DateTime start, DateTime end});

final class _FactEntry {
  const _FactEntry({
    required this.originalIndex,
    required this.fact,
    required this.key,
  });

  final int originalIndex;
  final PlannerExecutionIdentityFact fact;
  final String key;
}

final class _RevertGroup {
  _RevertGroup({
    required this.targetEventId,
    required this.negativeIndexes,
    required this.sourceCandidates,
    required this.deltaMagnitude,
  });

  final String targetEventId;
  final List<int> negativeIndexes;
  final List<_FactEntry> sourceCandidates;
  final int deltaMagnitude;

  bool get exhausted => negativeIndexes.length == sourceCandidates.length;
}

final class _ReversalAnalysis {
  final Map<int, PlannerExecutionIdentityFact> sourceByNegativeIndex =
      <int, PlannerExecutionIdentityFact>{};
  final Set<int> conflictNegativeIndexes = <int>{};
  final List<_RevertGroup> ambiguousGroups = <_RevertGroup>[];
  final Set<String> revertedSourceKeys = <String>{};
  final Set<String> neutralizedSourceKeys = <String>{};
  final Set<String> ambiguousTargetEventIds = <String>{};
  final Set<String> conflictTargetEventIds = <String>{};

  bool get hasConflict => conflictNegativeIndexes.isNotEmpty;
}

/// Single business-identity accounting entry shared by visible lock progress,
/// execution validation, replanning, adoption checks and cold restarts.
///
/// Legacy ids are normalized here, at the read/evidence boundary. Everything
/// after that consumes canonical stable business identities and UTC intervals.
abstract final class PlannerLockAccounting {
  static bool isLegacyChoiceId(String choiceId) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
    return windowId != null && PlannerWindowIdentity.isLegacy(windowId);
  }

  static String? _configKey(String choiceId) {
    final trimmed = choiceId.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final key = PlannerChoiceIdentity.withoutWindowToken(trimmed);
    return key.isEmpty ? null : key;
  }

  static _Interval? _stableIntervalFor(String choiceId, String configKey) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
    if (windowId == null) {
      return null;
    }
    final parsed = PlannerWindowIdentity.parse(windowId);
    if (parsed == null || _configKey(choiceId) != configKey) {
      return null;
    }
    if (!parsed.endUtc.isAfter(parsed.startUtc)) {
      return null;
    }
    return (start: parsed.startUtc, end: parsed.endUtc);
  }

  static bool _contains(_Interval outer, _Interval inner) =>
      !inner.start.isBefore(outer.start) && !inner.end.isAfter(outer.end);

  static bool _overlaps(_Interval a, _Interval b) =>
      a.start.isBefore(b.end) && b.start.isBefore(a.end);

  /// Single persistence normalization for execution-choice evidence.
  ///
  /// Candidate lists only grow; a prior confirmation is retained only when it
  /// is a stable choice of the same business configuration inside the raw
  /// stable interval (a legacy raw id has no interval of its own, so a valid
  /// stable confirmation itself is the proven upper bound). This helper is
  /// shared by assembly, settlement expansion and draft persistence so none of
  /// them can drop or silently expand a confirmation differently.
  static PlannerExecutionChoicesEvidence mergeEvidence({
    required String sourceChoiceId,
    PlannerExecutionChoicesEvidence? existing,
    PlannerExecutionChoicesEvidence? incoming,
    Iterable<String> additionalPossibleChoiceIds = const <String>[],
    String? confirmedChoiceId,
  }) {
    final raw = sourceChoiceId.trim().isNotEmpty
        ? sourceChoiceId.trim()
        : ((existing?.sourceChoiceId.trim().isNotEmpty ?? false)
              ? existing!.sourceChoiceId.trim()
              : (incoming?.sourceChoiceId.trim() ?? ''));
    final possible = <String>{
      ...?existing?.possibleChoiceIds,
      ...?incoming?.possibleChoiceIds,
      ...additionalPossibleChoiceIds,
    }..removeWhere((id) => id.trim().isEmpty);
    final sortedPossible = possible.toList()..sort();
    final configKey = _configKey(raw);
    final confirmedRaw =
        (confirmedChoiceId ??
                existing?.confirmedChoiceId ??
                incoming?.confirmedChoiceId)
            ?.trim();
    final rawInterval = configKey == null
        ? null
        : _stableIntervalFor(raw, configKey);
    final confirmedInterval = confirmedRaw == null ||
            confirmedRaw.isEmpty ||
            configKey == null
        ? null
        : _stableIntervalFor(confirmedRaw, configKey);
    final confirmedValid =
        confirmedInterval != null &&
        (rawInterval == null || _contains(rawInterval, confirmedInterval));
    return PlannerExecutionChoicesEvidence(
      sourceChoiceId: raw,
      possibleChoiceIds: sortedPossible,
      confirmedChoiceId: confirmedValid ? confirmedRaw : null,
    );
  }

  static List<_Interval> _mergeConnected(List<_Interval> input) {
    if (input.isEmpty) {
      return const <_Interval>[];
    }
    final sorted = input.toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final merged = <_Interval>[];
    for (final interval in sorted) {
      if (merged.isEmpty || interval.start.isAfter(merged.last.end)) {
        merged.add(interval);
        continue;
      }
      final previous = merged.removeLast();
      merged.add((
        start: previous.start,
        end: interval.end.isAfter(previous.end) ? interval.end : previous.end,
      ));
    }
    return List<_Interval>.unmodifiable(merged);
  }

  /// Selectable factual pieces for one execution row.
  ///
  /// The base domain is the original interval, narrowed to a prior confirmed
  /// interval when reliable. A confirmed parent is an upper bound, never a
  /// permanent opaque answer: every evidenced/current internal boundary splits
  /// it into atomic pieces. Disjoint historical windows never fill the gap
  /// between them.
  static List<String> selectableChoicesFor({
    required String sourceChoiceId,
    PlannerExecutionChoicesEvidence? evidence,
  }) {
    final raw = sourceChoiceId.trim();
    if (raw.isEmpty) {
      return const <String>[];
    }
    final configKey = _configKey(raw);
    if (configKey == null) {
      return const <String>[];
    }
    final rawInterval = _stableIntervalFor(raw, configKey);
    final confirmedRaw = evidence?.confirmedChoiceId?.trim();
    final confirmed = confirmedRaw == null || confirmedRaw.isEmpty
        ? null
        : _stableIntervalFor(confirmedRaw, configKey);
    final possibleIntervals = <_Interval>[];
    for (final candidate
        in evidence?.possibleChoiceIds ?? const <String>[]) {
      final interval = _stableIntervalFor(candidate.trim(), configKey);
      if (interval != null) {
        possibleIntervals.add(interval);
      }
    }

    final base = <_Interval>[];
    if (rawInterval != null) {
      if (confirmed != null && _contains(rawInterval, confirmed)) {
        base.add(confirmed);
      } else {
        base.add(rawInterval);
      }
    } else if (confirmed != null) {
      // A legacy source id can be upgraded by an explicitly saved confirmed
      // stable interval. That interval is both the base and the new upper
      // bound, so later activity boundaries may only refine inside it.
      base.add(confirmed);
    } else {
      base.addAll(_mergeConnected(possibleIntervals));
    }
    if (base.isEmpty) {
      // Opaque non-window choice ids (manual/legacy test-compatible problem
      // contexts) carry no interval to split. Legacy w_cn_N ids are handled
      // above and must never fall back to guessing a window.
      if (!isLegacyChoiceId(raw)) {
        if (confirmed != null) {
          return <String>[confirmedRaw!];
        }
        return <String>[raw];
      }
      return const <String>[];
    }

    final cutTimes = <DateTime>[];
    void collectCuts(_Interval? interval) {
      if (interval == null) {
        return;
      }
      for (final root in base) {
        if (interval.start.isAfter(root.start) &&
            interval.start.isBefore(root.end)) {
          cutTimes.add(interval.start);
        }
        if (interval.end.isAfter(root.start) &&
            interval.end.isBefore(root.end)) {
          cutTimes.add(interval.end);
        }
        if (_overlaps(interval, root)) {
          // An intersecting witness may also contribute the clipped overlap
          // boundary when it ends inside the base interval.
          if (interval.end.isAfter(root.start) &&
              interval.end.isBefore(root.end)) {
            cutTimes.add(interval.end);
          }
        }
      }
    }

    collectCuts(rawInterval);
    collectCuts(confirmed);
    for (final interval in possibleIntervals) {
      collectCuts(interval);
    }
    final sortedCuts = cutTimes.toSet().toList()..sort();

    final result = <({String id, DateTime start, DateTime end})>[];
    for (final root in base) {
      final points = <DateTime>[
        root.start,
        root.end,
        for (final cut in sortedCuts)
          if (cut.isAfter(root.start) && cut.isBefore(root.end)) cut,
      ]..sort();
      for (var i = 0; i + 1 < points.length; i++) {
        final start = points[i];
        final end = points[i + 1];
        if (!end.isAfter(start)) {
          continue;
        }
        final windowId = PlannerWindowIdentity.stableId(
          region: _regionFromChoice(raw),
          startUtc: start,
          endUtc: end,
        );
        result.add((
          id: PlannerChoiceIdentity.withWindowId(raw, windowId),
          start: start,
          end: end,
        ));
      }
    }
    result.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      final byEnd = a.end.compareTo(b.end);
      if (byEnd != 0) return byEnd;
      return a.id.compareTo(b.id);
    });
    final seen = <String>{};
    return List<String>.unmodifiable(<String>[
      for (final item in result)
        if (seen.add(item.id)) item.id,
    ]);
  }

  static Region _regionFromChoice(String choiceId) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
    if (windowId != null) {
      final stable = PlannerWindowIdentity.parse(windowId);
      if (stable != null) return stable.region;
      final legacy = PlannerWindowIdentity.parseLegacy(windowId);
      if (legacy != null) return legacy.region;
    }
    // Choice ids produced by production always carry a CN/JP window token.
    // This fallback is only for malformed legacy values and never invents a
    // match for another region's real window.
    return choiceId.contains('w_jp_') ? Region.jp : Region.cn;
  }

  static PlannerExecutionIdentityFact identityFact(
    ExecutionProgressEvent event,
  ) => (
    stepId: event.stepId,
    eventId: event.eventId,
    runsDelta: event.runsDelta,
    revertedEventId: event.revertedEventId,
  );

  static List<PlannerExecutionIdentityFact> _facts(
    Iterable<ExecutionProgressEvent> events,
  ) => <PlannerExecutionIdentityFact>[
    for (final event in events) identityFact(event),
  ];

  static String _factKey(PlannerExecutionIdentityFact fact) =>
      PlannerExecutionKeys.encode(fact.stepId, fact.eventId);

  static _ReversalAnalysis _analyzeReversals(
    List<PlannerExecutionIdentityFact> facts,
  ) {
    final analysis = _ReversalAnalysis();
    // A retried operation has the identical business key and is settled once.
    // Independent negative rows keep their own eventId and therefore cannot
    // be collapsed into an idempotent retry.
    final uniqueEntries = <_FactEntry>[];
    final seenKeys = <String>{};
    for (var i = 0; i < facts.length; i++) {
      final fact = facts[i];
      final key = _factKey(fact);
      if (seenKeys.add(key)) {
        uniqueEntries.add(
          _FactEntry(originalIndex: i, fact: fact, key: key),
        );
      }
    }
    final positives = <_FactEntry>[
      for (final entry in uniqueEntries)
        if (entry.fact.runsDelta > 0) entry,
    ];
    final positivesByEventId = <String, List<_FactEntry>>{};
    for (final positive in positives) {
      positivesByEventId
          .putIfAbsent(positive.fact.eventId, () => <_FactEntry>[])
          .add(positive);
    }
    final negatives = <_FactEntry>[
      for (final entry in uniqueEntries)
        if (entry.fact.runsDelta < 0 &&
            (entry.fact.revertedEventId?.trim().isNotEmpty ?? false))
          entry,
    ];
    final negativeEventIds = <String>{
      for (final negative in negatives) negative.fact.eventId,
    };
    final assigned = <String>{};

    void recordConflict(_FactEntry negative, String target) {
      analysis.conflictNegativeIndexes.add(negative.originalIndex);
      analysis.conflictTargetEventIds.add(target);
    }

    void recordPair(_FactEntry negative, _FactEntry source) {
      analysis.sourceByNegativeIndex[negative.originalIndex] = source.fact;
      analysis.revertedSourceKeys.add(source.key);
      analysis.neutralizedSourceKeys.add(source.key);
      assigned.add(source.key);
    }

    // Exact-step evidence is reserved before any cross-step fallback. The
    // magnitude must negate the complete original row; partial reversals are
    // not inferred and an over-reversal is a conflict, never a clue to borrow
    // an unrelated positive row.
    final exactAssignments = <({_FactEntry negative, _FactEntry source})>[];
    final fallbackNegatives = <_FactEntry>[];
    for (final negative in negatives) {
      final target = negative.fact.revertedEventId!.trim();
      if (negativeEventIds.contains(target)) {
        // A reversal may only target an original positive execution row.
        recordConflict(negative, target);
        continue;
      }
      final targetPositives =
          positivesByEventId[target] ?? const <_FactEntry>[];
      if (targetPositives.isEmpty) {
        recordConflict(negative, target);
        continue;
      }
      final exact = <_FactEntry>[
        for (final positive in targetPositives)
          if (positive.fact.stepId == negative.fact.stepId) positive,
      ];
      if (exact.isEmpty) {
        fallbackNegatives.add(negative);
        continue;
      }
      final source = exact.first;
      if (source.fact.runsDelta != -negative.fact.runsDelta) {
        recordConflict(negative, target);
        continue;
      }
      if (assigned.contains(source.key)) {
        recordConflict(negative, target);
        continue;
      }
      exactAssignments.add((negative: negative, source: source));
      assigned.add(source.key);
    }
    for (final assignment in exactAssignments) {
      // The source was reserved above in a deterministic pass. Recording the
      // pair here keeps all exact-step facts ahead of cross-step groups.
      final source = assignment.source;
      final negative = assignment.negative;
      analysis.sourceByNegativeIndex[negative.originalIndex] = source.fact;
      analysis.revertedSourceKeys.add(source.key);
      analysis.neutralizedSourceKeys.add(source.key);
    }

    // Remaining rows have no same-step evidence. Candidates are partitioned
    // by target event and absolute run count. Within a partition every
    // remaining positive is interchangeable, which lets the net-impact
    // projection be decided from counts instead of enumerating assignments.
    final groups = <String, ({String target, int magnitude})>{};
    final negativesByGroup = <String, List<_FactEntry>>{};
    for (final negative in fallbackNegatives) {
      final target = negative.fact.revertedEventId!.trim();
      final magnitude = -negative.fact.runsDelta;
      final targetPositives =
          positivesByEventId[target] ?? const <_FactEntry>[];
      final compatible = <_FactEntry>[
        for (final positive in targetPositives)
          if (!assigned.contains(positive.key) &&
              positive.fact.runsDelta == magnitude)
            positive,
      ];
      if (compatible.isEmpty) {
        recordConflict(negative, target);
        continue;
      }
      final groupKey = '$target|$magnitude';
      groups.putIfAbsent(
        groupKey,
        () => (target: target, magnitude: magnitude),
      );
      negativesByGroup.putIfAbsent(groupKey, () => <_FactEntry>[]).add(
        negative,
      );
    }

    final orderedGroupKeys = groups.keys.toList()..sort();
    for (final groupKey in orderedGroupKeys) {
      final descriptor = groups[groupKey]!;
      final target = descriptor.target;
      final magnitude = descriptor.magnitude;
      final targetPositives =
          positivesByEventId[target] ?? const <_FactEntry>[];
      final compatible = <_FactEntry>[
        for (final positive in targetPositives)
          if (!assigned.contains(positive.key) &&
              positive.fact.runsDelta == magnitude)
            positive,
      ]..sort((a, b) {
          final byStep = a.fact.stepId.compareTo(b.fact.stepId);
          if (byStep != 0) return byStep;
          return a.key.compareTo(b.key);
        });
      final groupNegatives = negativesByGroup[groupKey]!;
      if (groupNegatives.length > compatible.length) {
        for (final negative in groupNegatives) {
          recordConflict(negative, target);
        }
        continue;
      }
      if (compatible.length == 1) {
        final source = compatible.single;
        final negative = groupNegatives.single;
        recordPair(negative, source);
        continue;
      }
      final group = _RevertGroup(
        targetEventId: target,
        negativeIndexes: List<int>.unmodifiable(<int>[
          for (final negative in groupNegatives) negative.originalIndex,
        ]),
        sourceCandidates: List<_FactEntry>.unmodifiable(compatible),
        deltaMagnitude: magnitude,
      );
      analysis.ambiguousGroups.add(group);
      analysis.ambiguousTargetEventIds.add(target);
      if (group.exhausted) {
        // Every source is consumed in every complete matching. The concrete
        // pairing remains unknown, but no source can remain as an effect.
        for (final source in compatible) {
          analysis.neutralizedSourceKeys.add(source.key);
        }
      }
    }
    return analysis;
  }

  /// Index of the last positive execution row that is not already reversed
  /// and is not part of an ambiguous reversal target group.
  static int? lastRevertableSourceIndex(
    List<PlannerExecutionIdentityFact> facts, {
    String? stepId,
  }) {
    final analysis = _analyzeReversals(facts);
    final uniqueEntries = <_FactEntry>[];
    final seenKeys = <String>{};
    for (var i = 0; i < facts.length; i++) {
      final fact = facts[i];
      final key = _factKey(fact);
      if (seenKeys.add(key)) {
        uniqueEntries.add(
          _FactEntry(originalIndex: i, fact: fact, key: key),
        );
      }
    }
    for (var position = uniqueEntries.length - 1; position >= 0; position--) {
      final entry = uniqueEntries[position];
      final fact = entry.fact;
      if (fact.runsDelta <= 0) {
        continue;
      }
      if (stepId != null && fact.stepId != stepId) {
        continue;
      }
      if (analysis.revertedSourceKeys.contains(entry.key)) {
        continue;
      }
      if (analysis.ambiguousTargetEventIds.contains(fact.eventId)) {
        continue;
      }
      // A negative row that cannot be resolved (chain/invalid) also freezes
      // its target; otherwise a new reversal could deepen an unresolved
      // ledger.
      if (analysis.conflictTargetEventIds.contains(fact.eventId)) {
        continue;
      }
      return entry.originalIndex;
    }
    return null;
  }

  /// Authoritative immutable settlement for historical execution rows.
  ///
  /// Time attribution and reversal attribution are calculated in two explicit
  /// stages: first each positive execution gets its evidenced atomic interval
  /// candidates, then each reversal's source identity and lock-net impact are
  /// determined independently. Ambiguity that changes a lock's net count
  /// blocks only that lock (plus any adoption dependent on it); ambiguity that
  /// cannot change a lock's net count still keeps the original identity frozen
  /// but allows an exact solver result to be adopted.
  static PlannerExecutionSettlement settle({
    required List<RunLockSpec> locks,
    required List<ExecutionProgressEvent> events,
    required Map<String, PlannerExecutionChoicesEvidence> evidenceByEventId,
  }) {
    final intervalsByLock =
        <String, Map<String, List<_Interval>>>{};
    final exactIdsByLock = <String, Set<String>>{};
    for (final lock in locks) {
      final perConfig = <String, List<_Interval>>{};
      final exactIds = <String>{};
      for (final choiceId in lock.choiceIds) {
        exactIds.add(choiceId);
        final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
        final parsed = windowId == null
            ? null
            : PlannerWindowIdentity.parse(windowId);
        final configKey = _configKey(choiceId);
        if (parsed == null || configKey == null) {
          continue;
        }
        perConfig.putIfAbsent(configKey, () => <_Interval>[]).add((
          start: parsed.startUtc,
          end: parsed.endUtc,
        ));
      }
      intervalsByLock[lock.lockId] = <String, List<_Interval>>{
        for (final entry in perConfig.entries)
          entry.key: _mergeIntervals(entry.value),
      };
      exactIdsByLock[lock.lockId] = exactIds;
    }

    final identitiesByEventId = <String, Set<String>>{};
    final eventByIdentity = <String, ExecutionProgressEvent>{};
    for (final event in events) {
      final key = PlannerExecutionKeys.encode(event.stepId, event.eventId);
      eventByIdentity.putIfAbsent(key, () => event);
      identitiesByEventId
          .putIfAbsent(event.eventId, () => <String>{})
          .add(key);
    }

    // Normalize old bare keys to structured execution keys where unambiguous.
    final normalizedEvidence = <String, PlannerExecutionChoicesEvidence>{};
    final ambiguousPlainKeys = <String>{};
    final hadStructuredInput = <String>{};
    for (final entry in evidenceByEventId.entries) {
      final decoded = PlannerExecutionKeys.decode(entry.key);
      if (decoded != null) {
        normalizedEvidence[entry.key] = entry.value;
        hadStructuredInput.add(entry.key);
      } else {
        final identities = identitiesByEventId[entry.key];
        if (identities != null && identities.length == 1) {
          normalizedEvidence.putIfAbsent(
            identities.single,
            () => entry.value,
          );
        } else if (identities != null && identities.length > 1) {
          ambiguousPlainKeys.add(entry.key);
        }
      }
    }

    final decisionsByExecutionKey =
        <String, PlannerExecutionCoverageDecision>{};
    final matchedEvidenceByExecutionKey =
        <String, PlannerExecutionChoicesEvidence>{};
    final ambiguousEvidenceKeys = <String>{};
    final candidateChoicesByExecutionKey = <String, List<String>>{};

    bool evidenceMatchesRaw(
      PlannerExecutionChoicesEvidence evidence,
      String raw,
    ) => evidence.sourceChoiceId.trim() == raw;

    for (final event in events) {
      if (event.runsDelta <= 0) {
        continue;
      }
      final key = PlannerExecutionKeys.encode(event.stepId, event.eventId);
      final raw = event.actualChoiceId.trim();
      if (raw.isEmpty) {
        final candidates = const <String>[];
        candidateChoicesByExecutionKey[key] = candidates;
        final byLock = <String, PlannerExecutionLockCoverage>{};
        for (final lock in locks) {
          byLock[lock.lockId] = _coverageForLock(
            source: event,
            candidates: candidates,
            lock: lock,
            intervals: intervalsByLock[lock.lockId] ?? const {},
            exactIds: exactIdsByLock[lock.lockId] ?? const <String>{},
          );
        }
        decisionsByExecutionKey[key] = PlannerExecutionCoverageDecision(
          eventId: event.eventId,
          stepId: event.stepId,
          sourceChoiceId: raw,
          possibleChoiceIds: candidates,
          byLockId: byLock,
        );
        continue;
      }

      var stored = normalizedEvidence[key];
      if (stored != null && !evidenceMatchesRaw(stored, raw)) {
        stored = null;
      }
      if (stored == null) {
        final plain = normalizedEvidence[event.eventId];
        final identities = identitiesByEventId[event.eventId] ?? const <String>{};
        if (plain != null &&
            identities.length == 1 &&
            evidenceMatchesRaw(plain, raw)) {
          stored = plain;
        }
      }
      var ambiguousLegacyEvidence = false;
      if (ambiguousPlainKeys.contains(event.eventId) &&
          (stored == null ||
              stored.confirmedChoiceId == null ||
              stored.confirmedChoiceId!.trim().isEmpty)) {
        ambiguousLegacyEvidence = true;
      }

      final selectable = selectableChoicesFor(
        sourceChoiceId: raw,
        evidence: stored,
      );
      final expanded = mergeEvidence(
        sourceChoiceId: raw,
        existing: stored,
        additionalPossibleChoiceIds: selectable,
      );
      if (stored != null || ambiguousLegacyEvidence || selectable.length > 1) {
        matchedEvidenceByExecutionKey[key] = expanded;
      }
      if (ambiguousLegacyEvidence) {
        ambiguousEvidenceKeys.add(key);
      }
      candidateChoicesByExecutionKey[key] = selectable;

      final byLock = <String, PlannerExecutionLockCoverage>{};
      for (final lock in locks) {
        byLock[lock.lockId] = _coverageForLock(
          source: event,
          candidates: selectable,
          lock: lock,
          intervals: intervalsByLock[lock.lockId] ?? const {},
          exactIds: exactIdsByLock[lock.lockId] ?? const <String>{},
        );
      }
      if (ambiguousLegacyEvidence) {
        for (final lock in locks) {
          final coverage = byLock[lock.lockId];
          if (coverage != null &&
              coverage != PlannerExecutionLockCoverage.notCovered) {
            byLock[lock.lockId] = PlannerExecutionLockCoverage.reviewRequired;
          }
        }
      }
      decisionsByExecutionKey[key] = PlannerExecutionCoverageDecision(
        eventId: event.eventId,
        stepId: event.stepId,
        sourceChoiceId: raw,
        possibleChoiceIds: selectable,
        byLockId: byLock,
        evidenceAmbiguous: ambiguousLegacyEvidence,
      );
    }

    final facts = _facts(events);
    final analysis = _analyzeReversals(facts);
    final reversalConflict = analysis.hasConflict;
    final uniquePositiveEntries = <_FactEntry>[];
    final seenPositiveKeys = <String>{};
    for (var i = 0; i < facts.length; i++) {
      final fact = facts[i];
      if (fact.runsDelta <= 0) {
        continue;
      }
      final key = _factKey(fact);
      if (seenPositiveKeys.add(key)) {
        uniquePositiveEntries.add(
          _FactEntry(originalIndex: i, fact: fact, key: key),
        );
      }
    }

    final totals = <String, int>{for (final lock in locks) lock.lockId: 0};
    final unresolvedLocks = <String>{};
    // Sources participating in a proven or ambiguous reversal are projected
    // from the effective net of that source group. Their raw positive row is
    // never also added independently.
    final groupedSourceKeys = <String>{
      for (final source in analysis.sourceByNegativeIndex.values)
        PlannerExecutionKeys.encode(source.stepId, source.eventId),
      for (final group in analysis.ambiguousGroups)
        for (final source in group.sourceCandidates) source.key,
    };

    for (final event in uniquePositiveEntries) {
      if (groupedSourceKeys.contains(event.key)) {
        continue;
      }
      final decision = decisionsByExecutionKey[event.key];
      if (decision == null) {
        continue;
      }
      for (final lock in locks) {
        if (decision.byLockId[lock.lockId] ==
            PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) + event.fact.runsDelta;
        }
      }
    }

    // An exact or uniquely resolved pair contributes zero to every lock,
    // whether or not its historical time window was confirmed. It is a
    // complete cancellation, not an unresolved attribution question.
    for (final group in analysis.ambiguousGroups) {
      final negativeCount = group.negativeIndexes.length;
      final sourceCount = group.sourceCandidates.length;
      final unmatchedCount = sourceCount - negativeCount;
      for (final lock in locks) {
        final coverages = <PlannerExecutionLockCoverage>[
          for (final source in group.sourceCandidates)
            decisionsByExecutionKey[source.key]?.byLockId[lock.lockId] ??
                PlannerExecutionLockCoverage.reviewRequired,
        ];
        if (unmatchedCount == 0) {
          // Every source is consumed in every complete matching. The exact
          // pairing (and even which negative matched which source) can remain
          // unknown while the net contribution is certainly zero.
          continue;
        }
        if (coverages.contains(PlannerExecutionLockCoverage.reviewRequired)) {
          unresolvedLocks.add(lock.lockId);
          final coveredCount = coverages
              .where((coverage) => coverage == PlannerExecutionLockCoverage.covered)
              .length;
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) +
              group.deltaMagnitude * coveredCount;
          continue;
        }
        final coveredCount = coverages
            .where((coverage) => coverage == PlannerExecutionLockCoverage.covered)
            .length;
        final notCoveredCount = sourceCount - coveredCount;
        final minCoveredUnmatched = math.max(
          0,
          unmatchedCount - notCoveredCount,
        );
        final maxCoveredUnmatched = math.min(coveredCount, unmatchedCount);
        if (minCoveredUnmatched == maxCoveredUnmatched) {
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) +
              group.deltaMagnitude * minCoveredUnmatched;
        } else {
          unresolvedLocks.add(lock.lockId);
          // For a lock whose exact net is unresolved keep the conservative
          // upper bound available for diagnostics; adoption is blocked by
          // unresolvedLockIds independently of this display count.
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) +
              group.deltaMagnitude * maxCoveredUnmatched;
        }
      }
    }

    if (reversalConflict) {
      for (final lock in locks) {
        unresolvedLocks.add(lock.lockId);
      }
    }

    final pendingKeys = <String>[];
    for (final event in uniquePositiveEntries) {
      final decision = decisionsByExecutionKey[event.key];
      if (decision == null || !decision.needsReview) {
        continue;
      }
      if (analysis.neutralizedSourceKeys.contains(event.key)) {
        continue;
      }
      if (decision.evidenceAmbiguous) {
        // Ambiguous old evidence is a review item for every affected lock,
        // independently of reversal matching.
      }
      pendingKeys.add(event.key);
    }

    final evidenceByStorageKey =
        <String, PlannerExecutionChoicesEvidence>{};
    for (final entry in matchedEvidenceByExecutionKey.entries) {
      final decoded = PlannerExecutionKeys.decode(entry.key);
      if (decoded == null) {
        continue;
      }
      final identities = identitiesByEventId[decoded.eventId] ?? const <String>{};
      final identityKey = entry.key;
      final useStructured = hadStructuredInput.contains(identityKey) ||
          identities.length > 1;
      final storageKey = useStructured ? identityKey : decoded.eventId;
      evidenceByStorageKey[storageKey] = entry.value;
    }
    // Preserve an explicit structured confirmation even for a non-positive
    // row's event id; otherwise only expanded positive evidence is emitted.
    for (final entry in normalizedEvidence.entries) {
      if (!hadStructuredInput.contains(entry.key)) {
        continue;
      }
      final decoded = PlannerExecutionKeys.decode(entry.key);
      if (decoded == null) continue;
      if (evidenceByStorageKey.containsKey(entry.key)) continue;
      final raw = entry.value.sourceChoiceId.trim();
      final selectable = selectableChoicesFor(
        sourceChoiceId: raw,
        evidence: entry.value,
      );
      evidenceByStorageKey[entry.key] = mergeEvidence(
        sourceChoiceId: entry.value.sourceChoiceId,
        existing: entry.value,
        additionalPossibleChoiceIds: selectable,
      );
    }

    final normalizedForReturn =
        <String, PlannerExecutionChoicesEvidence>{
          ...normalizedEvidence,
          ...matchedEvidenceByExecutionKey,
        };
    final rawSum = events.fold<int>(0, (sum, event) => sum + event.runsDelta);
    final completed = <String, int>{
      for (final entry in totals.entries) entry.key: math.max(0, entry.value),
    };
    final version = _settlementVersion(
      completedByLockId: completed,
      pendingReviewExecutionKeys: pendingKeys,
      unresolvedLockIds: unresolvedLocks,
      ambiguousReversalEventIds: analysis.ambiguousTargetEventIds,
      reversalConflict: reversalConflict,
      evidence: evidenceByStorageKey,
    );
    return PlannerExecutionSettlement(
      completedByLockId: completed,
      decisionsByExecutionKey: decisionsByExecutionKey,
      pendingReviewExecutionKeys: pendingKeys,
      evidenceByExecutionKey: normalizedForReturn,
      evidenceByStorageKey: evidenceByStorageKey,
      unresolvedLockIds: unresolvedLocks,
      ambiguousReversalEventIds: analysis.ambiguousTargetEventIds,
      reversalConflict: reversalConflict,
      rawNetRuns: math.max(0, rawSum),
      version: version,
    );
  }

  static String _settlementVersion({
    required Map<String, int> completedByLockId,
    required List<String> pendingReviewExecutionKeys,
    required Set<String> unresolvedLockIds,
    required Set<String> ambiguousReversalEventIds,
    required bool reversalConflict,
    required Map<String, PlannerExecutionChoicesEvidence> evidence,
  }) {
    final buffer = StringBuffer('sheba.execution.settlement.v1\n');
    final completedKeys = completedByLockId.keys.toList()..sort();
    for (final key in completedKeys) {
      buffer.writeln('c:$key=${completedByLockId[key]}');
    }
    for (final key in pendingReviewExecutionKeys.toList()..sort()) {
      buffer.writeln('p:$key');
    }
    for (final key in unresolvedLockIds.toList()..sort()) {
      buffer.writeln('u:$key');
    }
    for (final id in ambiguousReversalEventIds.toList()..sort()) {
      buffer.writeln('a:$id');
    }
    buffer.writeln('x:$reversalConflict');
    final evidenceKeys = evidence.keys.toList()..sort();
    for (final key in evidenceKeys) {
      final value = evidence[key]!;
      buffer.writeln(
        'e:$key|${value.sourceChoiceId}|${value.possibleChoiceIds.join(',')}|${value.confirmedChoiceId ?? ''}',
      );
    }
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final byte in buffer.toString().codeUnits) {
      h1 = ((h1 ^ byte) * 0x01000193) & 0xffffffff;
      h2 = ((h2 + byte) * 0x85ebca6b) & 0xffffffff;
      h2 = (h2 ^ (h2 >>> 13)) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static List<_Interval> _mergeIntervals(List<_Interval> input) {
    if (input.isEmpty) {
      return const <_Interval>[];
    }
    final sorted = input.toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final merged = <_Interval>[];
    for (final interval in sorted) {
      if (merged.isEmpty || interval.start.isAfter(merged.last.end)) {
        merged.add(interval);
        continue;
      }
      final previous = merged.removeLast();
      merged.add((
        start: previous.start,
        end: interval.end.isAfter(previous.end) ? interval.end : previous.end,
      ));
    }
    return List<_Interval>.unmodifiable(merged);
  }

  static PlannerExecutionLockCoverage _coverageForLock({
    required ExecutionProgressEvent source,
    required List<String> candidates,
    required RunLockSpec lock,
    required Map<String, List<_Interval>> intervals,
    required Set<String> exactIds,
  }) {
    if (candidates.isEmpty) {
      final raw = source.actualChoiceId.trim();
      final configKey = _configKey(raw);
      if (configKey != null &&
          (intervals.containsKey(configKey) || exactIds.contains(raw))) {
        return PlannerExecutionLockCoverage.reviewRequired;
      }
      if (raw.isNotEmpty && configKey != null) {
        return PlannerExecutionLockCoverage.notCovered;
      }
      return source.applicableLockIds.contains(lock.lockId)
          ? PlannerExecutionLockCoverage.reviewRequired
          : PlannerExecutionLockCoverage.notCovered;
    }
    var covered = 0;
    var notCovered = 0;
    for (final candidate in candidates) {
      final result = _candidateCoverage(
        candidate: candidate,
        intervals: intervals,
        exactIds: exactIds,
      );
      switch (result) {
        case PlannerExecutionLockCoverage.covered:
          covered++;
        case PlannerExecutionLockCoverage.notCovered:
          notCovered++;
        case PlannerExecutionLockCoverage.reviewRequired:
          break;
      }
    }
    if (covered == candidates.length) {
      return PlannerExecutionLockCoverage.covered;
    }
    if (notCovered == candidates.length) {
      return PlannerExecutionLockCoverage.notCovered;
    }
    return PlannerExecutionLockCoverage.reviewRequired;
  }

  static PlannerExecutionLockCoverage _candidateCoverage({
    required String candidate,
    required Map<String, List<_Interval>> intervals,
    required Set<String> exactIds,
  }) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(candidate);
    final parsed =
        windowId == null ? null : PlannerWindowIdentity.parse(windowId);
    final configKey = _configKey(candidate);
    if (parsed == null || configKey == null) {
      return exactIds.contains(candidate)
          ? PlannerExecutionLockCoverage.covered
          : PlannerExecutionLockCoverage.notCovered;
    }
    final lockIntervals = intervals[configKey] ?? const <_Interval>[];
    if (lockIntervals.isEmpty) {
      return PlannerExecutionLockCoverage.notCovered;
    }
    var overlaps = false;
    for (final interval in lockIntervals) {
      final containsCandidate =
          !interval.start.isAfter(parsed.startUtc) &&
          !interval.end.isBefore(parsed.endUtc);
      if (containsCandidate) {
        return PlannerExecutionLockCoverage.covered;
      }
      final intersects =
          interval.start.isBefore(parsed.endUtc) &&
          interval.end.isAfter(parsed.startUtc);
      if (intersects) {
        overlaps = true;
      }
    }
    return overlaps
        ? PlannerExecutionLockCoverage.reviewRequired
        : PlannerExecutionLockCoverage.notCovered;
  }
}
