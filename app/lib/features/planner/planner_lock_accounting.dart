// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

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

/// Single business-identity accounting entry shared by visible lock progress,
/// execution validation, replanning, adoption checks and cold restarts.
///
/// A legacy choice id is only ever compared after it has been resolved to a
/// canonical stable choice id. An unresolved legacy id is deliberately not
/// counted: reusable lock ids or raw legacy window numbers never prove
/// attribution on their own.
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

  /// Selectable factual pieces for one execution row.
  ///
  /// Historical evidence may keep parent and child intervals together for
  /// durability, but only the finest evidenced UTC partition inside the
  /// confirmed range (or the original interval before confirmation) is a
  /// valid answer. A confirmed parent is an upper bound, not a permanent
  /// opaque answer when later activity changes introduce finer boundaries.
  static List<String> selectableChoicesFor({
    required String sourceChoiceId,
    PlannerExecutionChoicesEvidence? evidence,
  }) {
    final raw = sourceChoiceId.trim();
    if (raw.isEmpty) {
      return const <String>[];
    }
    if (isLegacyChoiceId(raw)) {
      if (evidence == null) {
        return const <String>[];
      }
      final confirmed = evidence.confirmedChoiceId;
      if (confirmed != null &&
          confirmed.isNotEmpty &&
          evidence.possibleChoiceIds.contains(confirmed)) {
        return <String>[confirmed];
      }
      return List<String>.unmodifiable(evidence.possibleChoiceIds);
    }
    final rawWindowId = PlannerChoiceIdentity.windowIdFromChoiceId(raw);
    final rawParsed = rawWindowId == null
        ? null
        : PlannerWindowIdentity.parse(rawWindowId);
    if (rawParsed == null) {
      final confirmed = evidence?.confirmedChoiceId;
      if (confirmed != null && confirmed.isNotEmpty) {
        return <String>[confirmed];
      }
      return <String>[raw];
    }
    final configKey = _configKey(raw);
    if (configKey == null) {
      return <String>[raw];
    }

    var upperStart = rawParsed.startUtc;
    var upperEnd = rawParsed.endUtc;
    final confirmed = evidence?.confirmedChoiceId?.trim();
    if (confirmed != null && confirmed.isNotEmpty) {
      final confirmedWindowId =
          PlannerChoiceIdentity.windowIdFromChoiceId(confirmed);
      final confirmedParsed = confirmedWindowId == null
          ? null
          : PlannerWindowIdentity.parse(confirmedWindowId);
      if (confirmedParsed != null &&
          _configKey(confirmed) == configKey &&
          !confirmedParsed.startUtc.isBefore(rawParsed.startUtc) &&
          !confirmedParsed.endUtc.isAfter(rawParsed.endUtc) &&
          confirmedParsed.endUtc.isAfter(confirmedParsed.startUtc)) {
        upperStart = confirmedParsed.startUtc;
        upperEnd = confirmedParsed.endUtc;
      }
    }

    final endpoints = <DateTime>{upperStart, upperEnd};
    void include(String choiceId) {
      if (_configKey(choiceId) != configKey) {
        return;
      }
      final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
      final parsed = windowId == null
          ? null
          : PlannerWindowIdentity.parse(windowId);
      if (parsed == null) {
        return;
      }
      final start = parsed.startUtc.isBefore(upperStart)
          ? upperStart
          : parsed.startUtc;
      final end = parsed.endUtc.isAfter(upperEnd) ? upperEnd : parsed.endUtc;
      if (!end.isAfter(start)) {
        return;
      }
      endpoints
        ..add(start)
        ..add(end);
    }

    include(raw);
    if (confirmed != null && confirmed.isNotEmpty) {
      include(confirmed);
    }
    for (final choiceId in evidence?.possibleChoiceIds ?? const <String>[]) {
      include(choiceId);
    }

    final ordered = endpoints.toList()..sort();
    final result = <String>[];
    for (var i = 0; i + 1 < ordered.length; i++) {
      final start = ordered[i];
      final end = ordered[i + 1];
      if (!end.isAfter(start)) {
        continue;
      }
      final pieceWindowId = PlannerWindowIdentity.stableId(
        region: rawParsed.region,
        startUtc: start,
        endUtc: end,
      );
      result.add(PlannerChoiceIdentity.withWindowId(raw, pieceWindowId));
    }
    if (result.isEmpty) {
      return <String>[raw];
    }
    return List<String>.unmodifiable(result);
  }

  static PlannerExecutionIdentityFact identityFact(
    ExecutionProgressEvent event,
  ) => (
    stepId: event.stepId,
    eventId: event.eventId,
    runsDelta: event.runsDelta,
    revertedEventId: event.revertedEventId,
  );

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
    final exact = <PlannerExecutionIdentityFact>[];
    final byEventId = <PlannerExecutionIdentityFact>[];
    for (final fact in facts) {
      if (fact.runsDelta <= 0 || fact.eventId != targetId) {
        continue;
      }
      byEventId.add(fact);
      if (fact.stepId == revertStepId) {
        exact.add(fact);
      }
    }
    if (exact.length == 1) {
      return exact.single;
    }
    if (exact.length > 1) {
      return null;
    }
    return byEventId.length == 1 ? byEventId.single : null;
  }

  static Set<String> revertedSourceKeys(
    Iterable<PlannerExecutionIdentityFact> facts,
  ) {
    final all = facts.toList(growable: false);
    final keys = <String>{};
    for (final fact in all) {
      if (fact.runsDelta >= 0 || fact.revertedEventId == null) {
        continue;
      }
      final source = resolveRevertSource(
        revertStepId: fact.stepId,
        revertedEventId: fact.revertedEventId,
        facts: all,
      );
      if (source != null) {
        keys.add(PlannerExecutionKeys.encode(source.stepId, source.eventId));
      }
    }
    return keys;
  }

  /// Ambiguous historical reversal targets. A positive execution whose event
  /// id is referenced by an unresolved revert cannot safely be selected for a
  /// new undo until that old evidence is reconciled.
  static Set<String> ambiguousRevertEventIds(
    Iterable<PlannerExecutionIdentityFact> facts,
  ) {
    final all = facts.toList(growable: false);
    final positiveCounts = <String, int>{};
    for (final fact in all) {
      if (fact.runsDelta > 0) {
        positiveCounts[fact.eventId] =
            (positiveCounts[fact.eventId] ?? 0) + 1;
      }
    }
    final result = <String>{};
    for (final fact in all) {
      final revertedId = fact.revertedEventId?.trim() ?? '';
      if (fact.runsDelta >= 0 || revertedId.isEmpty) {
        continue;
      }
      final source = resolveRevertSource(
        revertStepId: fact.stepId,
        revertedEventId: revertedId,
        facts: all,
      );
      if (source == null && (positiveCounts[revertedId] ?? 0) > 1) {
        result.add(revertedId);
      }
    }
    return result;
  }

  /// Index of the last positive execution row that is not already reversed.
  /// Shared by both persisted and in-memory reversal target selection.
  static int? lastRevertableSourceIndex(
    List<PlannerExecutionIdentityFact> facts, {
    String? stepId,
  }) {
    final reverted = revertedSourceKeys(facts);
    final ambiguousIds = ambiguousRevertEventIds(facts);
    for (var i = facts.length - 1; i >= 0; i--) {
      final fact = facts[i];
      if (fact.runsDelta <= 0) {
        continue;
      }
      if (stepId != null && fact.stepId != stepId) {
        continue;
      }
      final key = PlannerExecutionKeys.encode(fact.stepId, fact.eventId);
      if (reverted.contains(key) || ambiguousIds.contains(fact.eventId)) {
        continue;
      }
      return i;
    }
    return null;
  }

  /// Net complete runs per lock. Each execution event contributes its full
  /// delta once to every covering lock; overlapping locks each receive one
  /// count, retries/reverts keep their recorded signed delta, and events with
  /// an unprovable legacy actual choice are left untouched for review.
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

  /// Authoritative settlement for every historical execution event against
  /// every run lock.
  ///
  /// Exact stable windows are compared by their business configuration and
  /// original `[start,end)` interval. A lock interval that fully covers every
  /// evidenced candidate contributes the event's signed delta exactly once;
  /// a disjoint interval contributes zero; any partial overlap or missing
  /// window evidence requires an explicit player reconciliation and therefore
  /// does not add to the lock until confirmed.
  ///
  /// Events are keyed by their full execution identity `(stepId, eventId)`,
  /// never by bare event id alone. [evidenceByEventId] accepts persisted
  /// evidence keyed either by a structured step+event key or, for backward
  /// compatibility, by a bare event id. A bare event id is only honoured when
  /// exactly one execution row in [events] carries it; otherwise the old entry
  /// is treated as ambiguous and affects only the locks it could cover.
  static PlannerExecutionSettlement settle({
    required List<RunLockSpec> locks,
    required List<ExecutionProgressEvent> events,
    required Map<String, PlannerExecutionChoicesEvidence> evidenceByEventId,
  }) {
    final intervalsByLock =
        <String, Map<String, List<({DateTime start, DateTime end})>>>{};
    final exactIdsByLock = <String, Set<String>>{};
    for (final lock in locks) {
      final perConfig = <String, List<({DateTime start, DateTime end})>>{};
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
        perConfig.putIfAbsent(configKey, () => []).add((
          start: parsed.startUtc,
          end: parsed.endUtc,
        ));
      }
      intervalsByLock[lock.lockId] =
          <String, List<({DateTime start, DateTime end})>>{
            for (final entry in perConfig.entries)
              entry.key: _mergeIntervals(entry.value),
          };
      exactIdsByLock[lock.lockId] = exactIds;
    }

    final totalRows = <String, ExecutionProgressEvent>{};
    final identitiesByEventId = <String, Set<String>>{};
    final facts = <PlannerExecutionIdentityFact>[];
    for (final event in events) {
      final key = PlannerExecutionKeys.encode(event.stepId, event.eventId);
      totalRows.putIfAbsent(key, () => event);
      identitiesByEventId.putIfAbsent(event.eventId, () => <String>{}).add(key);
      facts.add(identityFact(event));
    }
    final sourceByEventKey = totalRows;

    ExecutionProgressEvent? sourceOf(ExecutionProgressEvent event) {
      if (event.runsDelta >= 0 || event.revertedEventId == null) {
        return null;
      }
      final source = resolveRevertSource(
        revertStepId: event.stepId,
        revertedEventId: event.revertedEventId,
        facts: facts,
      );
      if (source == null) {
        return null;
      }
      return sourceByEventKey[PlannerExecutionKeys.encode(
        source.stepId,
        source.eventId,
      )];
    }

    final alreadyRevertedSourceKeys = revertedSourceKeys(facts);

    // Normalize stored evidence to collision-free execution keys. A bare
    // event-id key is only expanded when it identifies one row; ambiguous old
    // keys are never copied to one or both rows.
    final normalizedEvidence = <String, PlannerExecutionChoicesEvidence>{};
    final ambiguousPlainKeys = <String>{};
    for (final entry in evidenceByEventId.entries) {
      final decoded = PlannerExecutionKeys.decode(entry.key);
      if (decoded != null) {
        normalizedEvidence[entry.key] = entry.value;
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
    final evidenceByStorageKey =
        <String, PlannerExecutionChoicesEvidence>{};
    for (final entry in normalizedEvidence.entries) {
      final identity = PlannerExecutionKeys.decode(entry.key);
      final eventId = identity?.eventId ?? entry.key;
      final identities = identitiesByEventId[eventId];
      final storageKey = identities != null && identities.length == 1
          ? eventId
          : entry.key;
      evidenceByStorageKey[storageKey] = entry.value;
    }

    final totals = <String, int>{for (final lock in locks) lock.lockId: 0};
    final decisions = <String, PlannerExecutionCoverageDecision>{};
    final appliedReverts = <String>{};
    final pendingKeys = <String>[];
    final pendingSeen = <String>{};

    PlannerExecutionCoverageDecision decide(ExecutionProgressEvent source) {
      final raw = source.actualChoiceId.trim();
      final exactKey = PlannerExecutionKeys.encode(
        source.stepId,
        source.eventId,
      );
      final exactStored = evidenceByEventId[exactKey];
      final plainStored = evidenceByEventId[source.eventId];
      final plainIsAmbiguous = plainStored != null &&
          (identitiesByEventId[source.eventId]?.length ?? 0) > 1 &&
          exactKey != source.eventId;
      PlannerExecutionChoicesEvidence? matchingStored;
      var ambiguousLegacyEvidence = false;
      if (exactStored != null) {
        if (exactStored.sourceChoiceId.trim() == raw) {
          matchingStored = exactStored;
          if (plainIsAmbiguous &&
              (exactStored.confirmedChoiceId == null ||
                  exactStored.confirmedChoiceId!.isEmpty)) {
            ambiguousLegacyEvidence = true;
          }
        } else if (plainIsAmbiguous) {
          ambiguousLegacyEvidence = true;
        }
      } else if (plainStored != null) {
        if ((identitiesByEventId[source.eventId]?.length ?? 0) <= 1) {
          if (plainStored.sourceChoiceId.trim() == raw) {
            matchingStored = plainStored;
          }
        } else {
          ambiguousLegacyEvidence = true;
        }
      }
      if (ambiguousPlainKeys.contains(source.eventId) &&
          (matchingStored == null ||
              matchingStored.confirmedChoiceId == null ||
              matchingStored.confirmedChoiceId!.isEmpty)) {
        ambiguousLegacyEvidence = true;
      }
      final candidates = _candidateChoicesFor(raw, matchingStored);
      final byLock = <String, PlannerExecutionLockCoverage>{};
      for (final lock in locks) {
        byLock[lock.lockId] = _coverageForLock(
          source: source,
          candidates: candidates,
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
      return PlannerExecutionCoverageDecision(
        eventId: source.eventId,
        stepId: source.stepId,
        sourceChoiceId: raw,
        possibleChoiceIds: candidates,
        byLockId: byLock,
        evidenceAmbiguous: ambiguousLegacyEvidence,
      );
    }

    for (final event in events) {
      if (event.runsDelta == 0) {
        continue;
      }
      final isRevert = event.runsDelta < 0 && event.revertedEventId != null;
      final source = isRevert ? sourceOf(event) : null;
      if (isRevert) {
        // An old reversal that cannot be resolved to one positive original
        // is never guessed against another negative row or an arbitrary
        // positive. Leave every original row and its ledger intact.
        if (source == null) {
          continue;
        }
        final revertKey =
            PlannerExecutionKeys.encode(source.stepId, source.eventId);
        if (!appliedReverts.add(revertKey)) {
          continue;
        }
      }
      final effectiveSource = source ?? event;
      final effectiveKey = PlannerExecutionKeys.encode(
        effectiveSource.stepId,
        effectiveSource.eventId,
      );
      final decision = decisions[effectiveKey] ??= decide(effectiveSource);
      for (final lock in locks) {
        if (decision.byLockId[lock.lockId] ==
            PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] = (totals[lock.lockId] ?? 0) + event.runsDelta;
        }
      }
      if (identical(effectiveSource, event) &&
          event.runsDelta > 0 &&
          !alreadyRevertedSourceKeys.contains(effectiveKey) &&
          decision.needsReview &&
          pendingSeen.add(effectiveKey)) {
        pendingKeys.add(effectiveKey);
      }
    }
    return PlannerExecutionSettlement(
      completedByLockId: <String, int>{
        for (final entry in totals.entries) entry.key: math.max(0, entry.value),
      },
      decisionsByExecutionKey: decisions,
      pendingReviewExecutionKeys: pendingKeys,
      evidenceByExecutionKey: normalizedEvidence,
      evidenceByStorageKey: evidenceByStorageKey,
    );
  }

  static String? _configKey(String choiceId) {
    if (choiceId.trim().isEmpty) {
      return null;
    }
    final key = PlannerChoiceIdentity.withoutWindowToken(choiceId);
    return key.isEmpty ? null : key;
  }

  static List<({DateTime start, DateTime end})> _mergeIntervals(
    List<({DateTime start, DateTime end})> input,
  ) {
    if (input.isEmpty) {
      return const <({DateTime start, DateTime end})>[];
    }
    final sorted = input.toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final merged = <({DateTime start, DateTime end})>[];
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
    return List<({DateTime start, DateTime end})>.unmodifiable(merged);
  }

  static List<String> _candidateChoicesFor(
    String rawChoiceId,
    PlannerExecutionChoicesEvidence? stored,
  ) {
    if (rawChoiceId.isEmpty) {
      return const <String>[];
    }
    if (stored == null && isLegacyChoiceId(rawChoiceId)) {
      return const <String>[];
    }
    return selectableChoicesFor(
      sourceChoiceId: rawChoiceId,
      evidence: stored,
    );
  }

  static PlannerExecutionLockCoverage _coverageForLock({
    required ExecutionProgressEvent source,
    required List<String> candidates,
    required RunLockSpec lock,
    required Map<String, List<({DateTime start, DateTime end})>> intervals,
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
      // Compatibility for old rows without any actual configuration: only
      // explicitly recorded applicable locks are affected, and they are never
      // guessed as covered.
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
    required Map<String, List<({DateTime start, DateTime end})>> intervals,
    required Set<String> exactIds,
  }) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(candidate);
    final parsed = windowId == null
        ? null
        : PlannerWindowIdentity.parse(windowId);
    final configKey = _configKey(candidate);
    if (parsed == null || configKey == null) {
      return exactIds.contains(candidate)
          ? PlannerExecutionLockCoverage.covered
          : PlannerExecutionLockCoverage.notCovered;
    }
    final lockIntervals = intervals[configKey] ?? const [];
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
