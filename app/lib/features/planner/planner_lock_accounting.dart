// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'planner_models.dart';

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
      evidence[event.eventId] = PlannerExecutionChoicesEvidence(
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

    final totals = <String, int>{for (final lock in locks) lock.lockId: 0};
    final sourceByEventKey = <String, ExecutionProgressEvent>{};
    final sourceByEventId = <String, ExecutionProgressEvent>{};
    for (final event in events) {
      sourceByEventKey['${event.stepId}|${event.eventId}'] = event;
      sourceByEventId.putIfAbsent(event.eventId, () => event);
    }
    final revertSources = <String>{
      for (final event in events)
        if (event.runsDelta < 0 && event.revertedEventId != null)
          event.revertedEventId!,
    };
    final decisions = <String, PlannerExecutionCoverageDecision>{};
    final appliedReverts = <String>{};
    final pendingIds = <String>{};
    final pendingOrder = <String>[];

    ExecutionProgressEvent? sourceOf(ExecutionProgressEvent event) {
      if (event.runsDelta >= 0 || event.revertedEventId == null) {
        return null;
      }
      return sourceByEventKey['${event.stepId}|${event.revertedEventId}'] ??
          sourceByEventId[event.revertedEventId];
    }

    PlannerExecutionCoverageDecision decide(ExecutionProgressEvent source) {
      final raw = source.actualChoiceId.trim();
      final stored = evidenceByEventId[source.eventId];
      final matchingStored =
          stored != null && stored.sourceChoiceId.trim() == raw ? stored : null;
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
      return PlannerExecutionCoverageDecision(
        eventId: source.eventId,
        stepId: source.stepId,
        sourceChoiceId: raw,
        possibleChoiceIds: candidates,
        byLockId: byLock,
      );
    }

    for (final event in events) {
      if (event.runsDelta == 0) {
        continue;
      }
      final source = sourceOf(event);
      if (source != null && event.runsDelta < 0) {
        if (!appliedReverts.add(event.revertedEventId!)) {
          continue;
        }
      }
      final effectiveSource = source ?? event;
      final decision = decisions[effectiveSource.eventId] ??= decide(
        effectiveSource,
      );
      for (final lock in locks) {
        if (decision.byLockId[lock.lockId] ==
            PlannerExecutionLockCoverage.covered) {
          totals[lock.lockId] = (totals[lock.lockId] ?? 0) + event.runsDelta;
        }
      }
      if (identical(effectiveSource, event) &&
          event.runsDelta > 0 &&
          !revertSources.contains(event.eventId) &&
          decision.needsReview &&
          pendingIds.add(event.eventId)) {
        pendingOrder.add(event.eventId);
      }
    }
    return PlannerExecutionSettlement(
      completedByLockId: <String, int>{
        for (final entry in totals.entries) entry.key: math.max(0, entry.value),
      },
      decisionsByEventId: decisions,
      pendingReviewEventIds: pendingOrder,
      evidenceByEventId: evidenceByEventId,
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
    if (stored != null) {
      final confirmed = stored.confirmedChoiceId;
      if (confirmed != null &&
          confirmed.isNotEmpty &&
          stored.possibleChoiceIds.contains(confirmed)) {
        return <String>[confirmed];
      }
      return stored.possibleChoiceIds;
    }
    if (isLegacyChoiceId(rawChoiceId)) {
      return const <String>[];
    }
    return <String>[rawChoiceId];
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
