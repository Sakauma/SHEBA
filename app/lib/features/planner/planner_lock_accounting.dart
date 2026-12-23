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

final class _RevertGroup {
  _RevertGroup({
    required this.targetEventId,
    required this.negativeIndexes,
    required this.sourceCandidates,
  });

  final String targetEventId;
  final List<int> negativeIndexes;
  final List<PlannerExecutionIdentityFact> sourceCandidates;
  bool conflicted = false;
}

final class _ReversalAnalysis {
  final Map<int, PlannerExecutionIdentityFact> sourceByNegativeIndex =
      <int, PlannerExecutionIdentityFact>{};
  final Set<int> ignoredNegativeIndexes = <int>{};
  final Set<int> conflictNegativeIndexes = <int>{};
  final List<_RevertGroup> ambiguousGroups = <_RevertGroup>[];
  final Set<String> revertedSourceKeys = <String>{};
  final Set<String> ambiguousTargetEventIds = <String>{};

  bool get hasConflict =>
      conflictNegativeIndexes.isNotEmpty ||
      ambiguousGroups.any((group) => group.conflicted);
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

  /// Canonical stable choice id for [choiceId], or null when a legacy id has
  /// no proven alias yet.
  static String? canonicalChoiceId(
    String choiceId,
    Map<String, String> aliases,
  ) {
    final trimmed = choiceId.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final aliased = aliases[trimmed];
    if (aliased != null && aliased.isNotEmpty) {
      return aliased;
    }
    if (isLegacyChoiceId(trimmed)) {
      return null;
    }
    return trimmed;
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

  /// Resolve the positive original execution reversed by one historical row.
  ///
  /// Exact `(stepId, eventId)` wins. Only when that exact positive is absent
  /// may a unique positive row with the same event id serve as the legacy
  /// source; another negative/revert row is never accepted as the original,
  /// and multiple remaining positives are ambiguous (null).
  static PlannerExecutionIdentityFact? resolveRevertSource({
    required String revertStepId,
    required String? revertedEventId,
    required Iterable<PlannerExecutionIdentityFact> facts,
  }) {
    final targetId = revertedEventId?.trim() ?? '';
    if (targetId.isEmpty) {
      return null;
    }
    final positives = <PlannerExecutionIdentityFact>[
      for (final fact in facts)
        if (fact.runsDelta > 0 && fact.eventId == targetId) fact,
    ];
    final exact = <PlannerExecutionIdentityFact>[
      for (final fact in positives)
        if (fact.stepId == revertStepId) fact,
    ];
    if (exact.length == 1) {
      return exact.single;
    }
    if (exact.length > 1) {
      return null;
    }
    return positives.length == 1 ? positives.single : null;
  }

  static String _factKey(PlannerExecutionIdentityFact fact) =>
      PlannerExecutionKeys.encode(fact.stepId, fact.eventId);

  static _ReversalAnalysis _analyzeReversals(
    List<PlannerExecutionIdentityFact> facts,
  ) {
    final analysis = _ReversalAnalysis();
    final positives = <PlannerExecutionIdentityFact>[
      for (final fact in facts)
        if (fact.runsDelta > 0) fact,
    ];
    final positivesByEventId = <String, List<PlannerExecutionIdentityFact>>{};
    for (final positive in positives) {
      positivesByEventId
          .putIfAbsent(positive.eventId, () => <PlannerExecutionIdentityFact>[])
          .add(positive);
    }
    final negatives = <int>[
      for (var i = 0; i < facts.length; i++)
        if (facts[i].runsDelta < 0 &&
            (facts[i].revertedEventId?.trim().isNotEmpty ?? false))
          i,
    ];
    final assigned = <String>{};

    // Reserve every uniquely proven exact-step source before considering
    // legacy fallbacks. This makes L8's "exact match first, then remaining
    // unique source" independent of row order.
    for (final index in negatives) {
      final fact = facts[index];
      final target = fact.revertedEventId!.trim();
      final exact = <PlannerExecutionIdentityFact>[
        for (final positive
            in positivesByEventId[target] ??
                const <PlannerExecutionIdentityFact>[])
          if (positive.stepId == fact.stepId) positive,
      ];
      if (exact.length != 1) {
        continue;
      }
      final source = exact.single;
      final key = _factKey(source);
      if (!assigned.add(key)) {
        analysis.ignoredNegativeIndexes.add(index);
        continue;
      }
      analysis.sourceByNegativeIndex[index] = source;
      analysis.revertedSourceKeys.add(key);
    }

    final pendingAmbiguous = <int>[];
    final candidatePoolByNegative = <int, List<PlannerExecutionIdentityFact>>{};
    for (final index in negatives) {
      if (analysis.sourceByNegativeIndex.containsKey(index) ||
          analysis.ignoredNegativeIndexes.contains(index)) {
        continue;
      }
      final fact = facts[index];
      final target = fact.revertedEventId!.trim();
      final allTargetPositives =
          positivesByEventId[target] ?? const <PlannerExecutionIdentityFact>[];
      if (allTargetPositives.isEmpty) {
        // A missing target or a target that is itself a negative row is an
        // invalid chain, never a silently ignored row.
        analysis.conflictNegativeIndexes.add(index);
        continue;
      }
      final exact = <PlannerExecutionIdentityFact>[
        for (final positive in allTargetPositives)
          if (positive.stepId == fact.stepId) positive,
      ];
      final pool = exact.isNotEmpty ? exact : allTargetPositives;
      final available = <PlannerExecutionIdentityFact>[
        for (final positive in pool)
          if (!assigned.contains(_factKey(positive))) positive,
      ];
      if (available.isEmpty) {
        // The only compatible source was already consumed by another reversal
        // with the same target. Treat it as an idempotent duplicate rather
        // than subtracting a second time.
        analysis.ignoredNegativeIndexes.add(index);
        continue;
      }
      if (available.length == 1) {
        final source = available.single;
        final key = _factKey(source);
        if (assigned.add(key)) {
          analysis.sourceByNegativeIndex[index] = source;
          analysis.revertedSourceKeys.add(key);
        } else {
          analysis.ignoredNegativeIndexes.add(index);
        }
        continue;
      }
      pendingAmbiguous.add(index);
      candidatePoolByNegative[index] = available;
    }

    final byTarget = <String, List<int>>{};
    for (final index in pendingAmbiguous) {
      final target = facts[index].revertedEventId!.trim();
      analysis.ambiguousTargetEventIds.add(target);
      byTarget.putIfAbsent(target, () => <int>[]).add(index);
    }
    for (final entry in byTarget.entries) {
      final indexes = entry.value;
      final candidateByKey = <String, PlannerExecutionIdentityFact>{};
      for (final index in indexes) {
        for (final source
            in candidatePoolByNegative[index] ??
                const <PlannerExecutionIdentityFact>[]) {
          candidateByKey[_factKey(source)] = source;
        }
      }
      // Remove candidates that another negative in this same target group has
      // already uniquely assigned earlier (there should be none because the
      // group is formed after assignment, but keep the check explicit).
      final candidates = <PlannerExecutionIdentityFact>[
        for (final candidate in candidateByKey.values)
          if (!assigned.contains(_factKey(candidate))) candidate,
      ]..sort((a, b) {
          final byStep = a.stepId.compareTo(b.stepId);
          return byStep != 0 ? byStep : a.eventId.compareTo(b.eventId);
        });
      if (candidates.length < indexes.length) {
        // More reversals than available distinct positive rows. Keep the
        // conflict visible instead of silently double-reversing a source.
        analysis.conflictNegativeIndexes.addAll(indexes);
        continue;
      }
      analysis.ambiguousGroups.add(
        _RevertGroup(
          targetEventId: entry.key,
          negativeIndexes: List<int>.unmodifiable(indexes),
          sourceCandidates: List<PlannerExecutionIdentityFact>.unmodifiable(
            candidates,
          ),
        ),
      );
    }
    return analysis;
  }

  static Set<String> revertedSourceKeys(
    Iterable<PlannerExecutionIdentityFact> facts,
  ) => _analyzeReversals(facts.toList(growable: false)).revertedSourceKeys;

  /// Ambiguous historical reversal targets. A positive execution whose event
  /// id is referenced by an unresolved revert cannot safely be selected for a
  /// new undo until that old evidence is reconciled.
  static Set<String> ambiguousRevertEventIds(
    Iterable<PlannerExecutionIdentityFact> facts,
  ) => _analyzeReversals(facts.toList(growable: false)).ambiguousTargetEventIds;

  /// Index of the last positive execution row that is not already reversed
  /// and is not part of an ambiguous reversal target group.
  static int? lastRevertableSourceIndex(
    List<PlannerExecutionIdentityFact> facts, {
    String? stepId,
  }) {
    final analysis = _analyzeReversals(facts);
    for (var i = facts.length - 1; i >= 0; i--) {
      final fact = facts[i];
      if (fact.runsDelta <= 0) {
        continue;
      }
      if (stepId != null && fact.stepId != stepId) {
        continue;
      }
      final key = _factKey(fact);
      if (analysis.revertedSourceKeys.contains(key)) {
        continue;
      }
      if (analysis.ambiguousTargetEventIds.contains(fact.eventId)) {
        continue;
      }
      // A negative row that cannot be resolved (chain/invalid) also freezes
      // its target; otherwise a new reversal could deepen an unresolved
      // ledger.
      final hasConflictTarget = analysis.conflictNegativeIndexes.any((index) {
        final neg = facts[index];
        return neg.revertedEventId?.trim() == fact.eventId;
      });
      if (hasConflictTarget) {
        continue;
      }
      return i;
    }
    return null;
  }

  /// Net complete runs per lock. Shared by every legacy caller.
  static Map<String, int> completedByLock({
    required List<RunLockSpec> locks,
    required List<ExecutionProgressEvent> events,
    required Map<String, String> aliases,
  }) {
    final evidence = <String, PlannerExecutionChoicesEvidence>{};
    for (final event in events) {
      final raw = event.actualChoiceId.trim();
      if (raw.isEmpty) {
        continue;
      }
      final canonical = canonicalChoiceId(raw, aliases);
      evidence[PlannerExecutionKeys.encode(event.stepId, event.eventId)] =
          PlannerExecutionChoicesEvidence(
            sourceChoiceId: raw,
            possibleChoiceIds: <String>[?canonical],
          );
    }
    return settle(
      locks: locks,
      events: events,
      evidenceByEventId: evidence,
    ).completedByLockId;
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

    final totals = <String, int>{for (final lock in locks) lock.lockId: 0};
    final unresolvedLocks = <String>{};
    for (final event in events) {
      if (event.runsDelta <= 0) {
        continue;
      }
      final key = PlannerExecutionKeys.encode(event.stepId, event.eventId);
      final decision = decisionsByExecutionKey[key];
      if (decision == null) {
        continue;
      }
      for (final lock in locks) {
        if (decision.byLockId[lock.lockId] ==
            PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) + event.runsDelta;
        }
      }
    }

    final facts = _facts(events);
    final analysis = _analyzeReversals(facts);
    var reversalConflict = analysis.hasConflict;

    for (final entry in analysis.sourceByNegativeIndex.entries) {
      final negative = events[entry.key];
      final source = entry.value;
      final sourceKey = PlannerExecutionKeys.encode(
        source.stepId,
        source.eventId,
      );
      final decision = decisionsByExecutionKey[sourceKey];
      if (decision == null) {
        reversalConflict = true;
        continue;
      }
      for (final lock in locks) {
        final coverage = decision.byLockId[lock.lockId];
        if (coverage == PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] =
              (totals[lock.lockId] ?? 0) + negative.runsDelta;
        } else if (coverage != PlannerExecutionLockCoverage.notCovered) {
          unresolvedLocks.add(lock.lockId);
        }
      }
    }

    for (final group in analysis.ambiguousGroups) {
      if (group.conflicted) {
        reversalConflict = true;
        continue;
      }
      final negativeDeltas = <int>[
        for (final index in group.negativeIndexes) events[index].runsDelta,
      ];
      final sumDelta = negativeDeltas.fold<int>(0, (a, b) => a + b);
      for (final lock in locks) {
        PlannerExecutionLockCoverage? uniform;
        var mixed = false;
        for (final source in group.sourceCandidates) {
          final sourceKey = PlannerExecutionKeys.encode(
            source.stepId,
            source.eventId,
          );
          final coverage =
              decisionsByExecutionKey[sourceKey]?.byLockId[lock.lockId] ??
              PlannerExecutionLockCoverage.reviewRequired;
          if (uniform == null) {
            uniform = coverage;
          } else if (uniform != coverage) {
            mixed = true;
            break;
          }
        }
        if (mixed || uniform == PlannerExecutionLockCoverage.reviewRequired) {
          unresolvedLocks.add(lock.lockId);
          continue;
        }
        if (uniform == PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] = (totals[lock.lockId] ?? 0) + sumDelta;
        }
      }
    }

    final pendingKeys = <String>[];
    for (final event in events) {
      if (event.runsDelta <= 0) {
        continue;
      }
      final key = PlannerExecutionKeys.encode(event.stepId, event.eventId);
      final decision = decisionsByExecutionKey[key];
      if (decision == null) {
        continue;
      }
      if (decision.evidenceAmbiguous) {
        // Ambiguous old evidence is a review item for every affected lock,
        // independently of reversal matching.
      }
      if (!decision.needsReview) {
        continue;
      }
      if (analysis.revertedSourceKeys.contains(key)) {
        continue;
      }
      pendingKeys.add(key);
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
