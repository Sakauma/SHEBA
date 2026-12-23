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
    final totals = <String, int>{
      for (final lock in locks) lock.lockId: 0,
    };
    if (locks.isEmpty) {
      return totals;
    }
    final canonicalLockChoices = <String, Set<String>>{};
    for (final lock in locks) {
      final canonical = <String>{};
      for (final choiceId in lock.choiceIds) {
        final id = canonicalChoiceId(choiceId, aliases);
        if (id != null) {
          canonical.add(id);
        }
      }
      canonicalLockChoices[lock.lockId] = canonical;
    }
    for (final event in events) {
      final actual = canonicalChoiceId(event.actualChoiceId, aliases);
      if (actual == null) {
        continue;
      }
      for (final lock in locks) {
        if (canonicalLockChoices[lock.lockId]!.contains(actual)) {
          totals[lock.lockId] = (totals[lock.lockId] ?? 0) + event.runsDelta;
        }
      }
    }
    return <String, int>{
      for (final entry in totals.entries)
        entry.key: math.max(0, entry.value),
    };
  }
}
