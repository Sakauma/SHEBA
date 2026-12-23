// SPDX-License-Identifier: AGPL-3.0-only

/// Independent small-model oracle for P4.511–P4.515.
///
/// Deliberately does not import any production planner/accounting code. Time
/// is represented as discrete half-open day sets; ledger matching enumerates
/// legal small pairings. Only synthetic test fixtures are passed here.
library;

bool _refConfigCompatible(String? left, String? right) =>
    left == null || right == null || left == right;

final class RefInterval {
  const RefInterval(this.start, this.end);

  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is RefInterval && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => '[$start,$end)';
}

RefInterval refInterval(List<int> pair) => RefInterval(pair[0], pair[1]);

List<RefInterval> refIntervals(List<Object?> raw) => <RefInterval>[
  for (final item in raw) refInterval((item! as List).cast<int>()),
];

bool refContains(RefInterval outer, RefInterval inner) =>
    outer.start <= inner.start && inner.end <= outer.end;

bool refCoversAny(List<RefInterval> locks, RefInterval piece) =>
    locks.any((lock) => refContains(lock, piece));

bool refOverlapsAny(List<RefInterval> locks, RefInterval piece) =>
    locks.any(
      (lock) => lock.start < piece.end && piece.start < lock.end,
    );

List<RefInterval> refMergeConnected(List<RefInterval> input) {
  if (input.isEmpty) return const <RefInterval>[];
  final sorted = input.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });
  final merged = <RefInterval>[];
  for (final interval in sorted) {
    if (merged.isEmpty || interval.start > merged.last.end) {
      merged.add(interval);
      continue;
    }
    final previous = merged.removeLast();
    merged.add(
      RefInterval(
        previous.start,
        interval.end > previous.end ? interval.end : previous.end,
      ),
    );
  }
  return merged;
}

List<RefInterval> refSelectable({
  required List<RefInterval> raw,
  RefInterval? prior,
  required List<int> cuts,
}) {
  final base = prior != null
      ? <RefInterval>[prior]
      : <RefInterval>[...raw]..sort((a, b) {
          final byStart = a.start.compareTo(b.start);
          return byStart != 0 ? byStart : a.end.compareTo(b.end);
        });
  final result = <RefInterval>[];
  for (final root in base) {
    final points = <int>{
      root.start,
      root.end,
      for (final cut in cuts)
        if (cut > root.start && cut < root.end) cut,
    }.toList()..sort();
    for (var i = 0; i + 1 < points.length; i++) {
      if (points[i] < points[i + 1]) {
        result.add(RefInterval(points[i], points[i + 1]));
      }
    }
  }
  result.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.end.compareTo(b.end);
  });
  return result;
}

final class RefTimeOutcome {
  const RefTimeOutcome({
    required this.choices,
    required this.confirmation,
    required this.done,
    required this.pending,
    required this.remainingMin,
    required this.remainingMax,
    required this.adoptable,
  });

  final List<RefInterval> choices;
  final RefInterval? confirmation;
  final int done;
  final int pending;
  final int remainingMin;
  final int remainingMax;
  final bool adoptable;
}

RefTimeOutcome refSettleTime({
  required List<RefInterval> raw,
  required RefInterval? prior,
  required List<int> cuts,
  required List<RefInterval> lockCoverage,
  RefInterval? pick,
  int lockMin = 1,
  int lockMax = 1,
}) {
  final choices = refSelectable(raw: raw, prior: prior, cuts: cuts);
  if (pick != null) {
    if (!choices.contains(pick)) {
      throw StateError('pick $pick is not selectable in $choices');
    }
    final covered = refCoversAny(lockCoverage, pick);
    final partial =
        !covered && refOverlapsAny(lockCoverage, pick);
    if (partial) {
      return RefTimeOutcome(
        choices: choices,
        confirmation: pick,
        done: 0,
        pending: 1,
        remainingMin: lockMin,
        remainingMax: lockMax,
        adoptable: false,
      );
    }
    final done = covered ? 1 : 0;
    return RefTimeOutcome(
      choices: choices,
      confirmation: pick,
      done: done,
      pending: 0,
      remainingMin: done > lockMin ? 0 : lockMin - done,
      remainingMax: done > lockMax ? 0 : lockMax - done,
      adoptable: true,
    );
  }
  var coveredCount = 0;
  var partialOrMixed = false;
  for (final piece in choices) {
    final covered = refCoversAny(lockCoverage, piece);
    final overlaps = refOverlapsAny(lockCoverage, piece);
    if (covered) {
      coveredCount++;
    } else if (overlaps) {
      partialOrMixed = true;
    }
  }
  if (choices.isNotEmpty && coveredCount == choices.length) {
    return RefTimeOutcome(
      choices: choices,
      confirmation: prior,
      done: 1,
      pending: 0,
      remainingMin: lockMin > 1 ? lockMin - 1 : 0,
      remainingMax: lockMax > 1 ? lockMax - 1 : 0,
      adoptable: true,
    );
  }
  if (coveredCount == 0 && !partialOrMixed) {
    return RefTimeOutcome(
      choices: choices,
      confirmation: prior,
      done: 0,
      pending: 0,
      remainingMin: lockMin,
      remainingMax: lockMax,
      adoptable: true,
    );
  }
  return RefTimeOutcome(
    choices: choices,
    confirmation: prior,
    done: 0,
    pending: 1,
    remainingMin: lockMin,
    remainingMax: lockMax,
    adoptable: false,
  );
}

final class RefLedgerRow {
  const RefLedgerRow({
    required this.stepId,
    required this.eventId,
    required this.delta,
    required this.revertedEventId,
    required this.config,
  });

  final String stepId;
  final String eventId;
  final int delta;
  final String? revertedEventId;
  final String? config;

  String get operationKey => '$stepId|$eventId';
}

RefLedgerRow refRow(List<Object?> raw) => RefLedgerRow(
  stepId: raw[0]! as String,
  eventId: raw[1]! as String,
  delta: raw[2]! as int,
  revertedEventId: raw[3] as String?,
  config: raw[4] as String?,
);

final class RefLedgerOutcome {
  const RefLedgerOutcome({
    required this.net,
    required this.doneCertain,
    required this.unresolvedLocks,
    required this.ambiguousSource,
    required this.reversedSource,
    required this.nextUndo,
    required this.conflict,
    required this.adoptionAllowed,
    required this.rowCount,
    required this.matchingCount,
  });

  final int net;
  final Map<String, int> doneCertain;
  final Set<String> unresolvedLocks;
  final bool ambiguousSource;
  final List<String>? reversedSource;
  final List<String>? nextUndo;
  final bool conflict;
  final bool adoptionAllowed;
  final int rowCount;
  final int matchingCount;
}

final class RefEvidenceInput {
  const RefEvidenceInput({
    required this.possible,
    this.confirmed,
  });

  final List<RefInterval> possible;
  final RefInterval? confirmed;
}

final class RefCombinedOutcome {
  const RefCombinedOutcome({
    required this.net,
    required this.conflict,
    required this.unresolvedLocks,
    required this.doneCertain,
    required this.displayByLockId,
    required this.pendingRowKeys,
    required this.ambiguousTargets,
    required this.nextUndo,
    required this.matchingCount,
  });

  final int net;
  final bool conflict;
  final Set<String> unresolvedLocks;
  final Map<String, int> doneCertain;
  final Map<String, int> displayByLockId;
  final Set<String> pendingRowKeys;
  final Set<String> ambiguousTargets;
  final List<String>? nextUndo;
  final int matchingCount;

  bool get adoptable =>
      !conflict && unresolvedLocks.isEmpty && pendingRowKeys.isEmpty;
}

/// Independent small-model oracle that combines the same immutable rows,
/// real evidence intervals and lock coverage. It enumerates complete legal
/// source/negative pairings and projects each positive row's evidenced
/// choices onto every lock. It never calls production matching, settlement,
/// time projection or compiler helpers.
RefCombinedOutcome refSettleCombined({
  required List<RefLedgerRow> rows,
  required Map<String, RefEvidenceInput> evidenceByOperationKey,
  required Map<String, Map<String, List<RefInterval>>>
      lockIntervalsByConfig,
}) {
  final rawNetRaw = rows.fold<int>(0, (sum, row) => sum + row.delta);
  final net = rawNetRaw < 0 ? 0 : rawNetRaw;
  final uniqueOperations = <String, RefLedgerRow>{};
  for (final row in rows) {
    uniqueOperations.putIfAbsent(row.operationKey, () => row);
  }
  final effectiveRows = uniqueOperations.values.toList(growable: false);
  final positives = <int>[
    for (var i = 0; i < effectiveRows.length; i++)
      if (effectiveRows[i].delta > 0) i,
  ];
  final negatives = <int>[
    for (var i = 0; i < effectiveRows.length; i++)
      if (effectiveRows[i].delta < 0) i,
  ];
  final negativeEventIds = <String>{
    for (final i in negatives) effectiveRows[i].eventId,
  };
  var conflict = false;
  final candidateByNegative = <int, List<int>>{};
  for (final negativeIndex in negatives) {
    final negative = effectiveRows[negativeIndex];
    final target = negative.revertedEventId?.trim() ?? '';
    if (target.isEmpty) {
      conflict = true;
      continue;
    }
    if (negativeEventIds.contains(target)) conflict = true;
    final targetPositives = <int>[
      for (final positiveIndex in positives)
        if (effectiveRows[positiveIndex].eventId == target) positiveIndex,
    ];
    if (targetPositives.isEmpty) {
      conflict = true;
      continue;
    }
    final exact = <int>[
      for (final positiveIndex in targetPositives)
        if (effectiveRows[positiveIndex].stepId == negative.stepId)
          positiveIndex,
    ];
    final pool = exact.isNotEmpty ? exact : targetPositives;
    final compatible = <int>[
      for (final positiveIndex in pool)
        if (effectiveRows[positiveIndex].delta == -negative.delta &&
            _refConfigCompatible(
              negative.config,
              effectiveRows[positiveIndex].config,
            ))
          positiveIndex,
    ];
    if (compatible.isEmpty) {
      conflict = true;
      continue;
    }
    candidateByNegative[negativeIndex] = compatible;
  }
  if (conflict) {
    return RefCombinedOutcome(
      net: net,
      conflict: true,
      unresolvedLocks: lockIntervalsByConfig.keys.toSet(),
      doneCertain: const {},
      displayByLockId: <String, int>{
        for (final lockId in lockIntervalsByConfig.keys) lockId: 0,
      },
      pendingRowKeys: const {},
      ambiguousTargets: const {},
      nextUndo: null,
      matchingCount: 0,
    );
  }
  final matchings = <Map<int, int>>[];
  final current = <int, int>{};
  void visit(int depth, Set<int> used) {
    if (depth == negatives.length) {
      matchings.add(Map<int, int>.of(current));
      return;
    }
    final negativeIndex = negatives[depth];
    for (final positiveIndex
        in candidateByNegative[negativeIndex] ?? const <int>[]) {
      if (used.contains(positiveIndex)) continue;
      current[negativeIndex] = positiveIndex;
      used.add(positiveIndex);
      visit(depth + 1, used);
      used.remove(positiveIndex);
      current.remove(negativeIndex);
    }
  }

  visit(0, <int>{});
  if (matchings.isEmpty) {
    return RefCombinedOutcome(
      net: net,
      conflict: true,
      unresolvedLocks: lockIntervalsByConfig.keys.toSet(),
      doneCertain: const {},
      displayByLockId: <String, int>{
        for (final lockId in lockIntervalsByConfig.keys) lockId: 0,
      },
      pendingRowKeys: const {},
      ambiguousTargets: const {},
      nextUndo: null,
      matchingCount: 0,
    );
  }

  final possibleSourcesByNegative = <int, Set<int>>{
    for (final negativeIndex in negatives) negativeIndex: <int>{},
  };
  for (final matching in matchings) {
    for (final entry in matching.entries) {
      possibleSourcesByNegative[entry.key]!.add(entry.value);
    }
  }
  final ambiguousTargets = <String>{
    for (final negativeIndex in negatives)
      if ((possibleSourcesByNegative[negativeIndex]?.length ?? 0) > 1)
        effectiveRows[negativeIndex].revertedEventId!.trim(),
  };
  // Production groups every remaining positive row sharing a fallback
  // negative's target event and whole-run magnitude, including rows whose
  // known configuration makes them ineligible as sources. Such a row can
  // never be consumed but still contributes its own coverage verdict.
  final fallbackPoolKeys = <String>{};
  for (final negativeIndex in negatives) {
    final negative = effectiveRows[negativeIndex];
    final target = negative.revertedEventId?.trim() ?? '';
    if (target.isEmpty) continue;
    final targetPositives = <int>[
      for (final positiveIndex in positives)
        if (effectiveRows[positiveIndex].eventId == target) positiveIndex,
    ];
    if (targetPositives.isEmpty) continue;
    final exact = <int>[
      for (final positiveIndex in targetPositives)
        if (effectiveRows[positiveIndex].stepId == negative.stepId)
          positiveIndex,
    ];
    if (exact.isNotEmpty) continue;
    fallbackPoolKeys.add('$target|${-negative.delta}');
  }
  final fallbackPoolPositives = <int>[
    for (final positiveIndex in positives)
      if (fallbackPoolKeys.contains(
        '${effectiveRows[positiveIndex].eventId}|'
        '${effectiveRows[positiveIndex].delta}',
      ))
        positiveIndex,
  ];
  final matchedInEveryMatching = <int>{
    for (final positiveIndex in positives)
      if (matchings.every(
        (matching) => matching.values.contains(positiveIndex),
      ))
        positiveIndex,
  };
  final matchedInSomeMatching = <int>{
    for (final matching in matchings) ...matching.values,
  };

  PlannerExecutionLockCoverageLike coverageFor(
    int positiveIndex,
    String lockId,
  ) {
    final row = effectiveRows[positiveIndex];
    final evidence = evidenceByOperationKey[row.operationKey];
    final possible = evidence?.possible ?? const <RefInterval>[];
    final confirmed = evidence?.confirmed;
    final List<RefInterval> choices;
    if (possible.isEmpty && confirmed == null) {
      choices = const <RefInterval>[];
    } else if (confirmed != null) {
      final cuts = <int>{
        for (final interval in possible) ...<int>[
          interval.start,
          interval.end,
        ],
      }.toList();
      choices = refSelectable(
        raw: const <RefInterval>[],
        prior: confirmed,
        cuts: cuts,
      );
    } else {
      final merged = refMergeConnected(possible);
      final cuts = <int>{
        for (final interval in possible) ...<int>[
          interval.start,
          interval.end,
        ],
      }.toList();
      choices = refSelectable(raw: merged, cuts: cuts);
    }
    final lockIntervals =
        lockIntervalsByConfig[lockId]?[row.config] ??
        const <RefInterval>[];
    if (choices.isEmpty) {
      return lockIntervals.isEmpty
          ? PlannerExecutionLockCoverageLike.notCovered
          : PlannerExecutionLockCoverageLike.reviewRequired;
    }
    var covered = 0;
    var notCovered = 0;
    for (final piece in choices) {
      if (lockIntervals.any((lock) => refContains(lock, piece))) {
        covered++;
      } else if (lockIntervals.any((lock) => refOverlapsAny(<RefInterval>[lock], piece))) {
        return PlannerExecutionLockCoverageLike.reviewRequired;
      } else {
        notCovered++;
      }
    }
    if (covered == choices.length) {
      return PlannerExecutionLockCoverageLike.covered;
    }
    if (notCovered == choices.length) {
      return PlannerExecutionLockCoverageLike.notCovered;
    }
    return PlannerExecutionLockCoverageLike.reviewRequired;
  }

  final pendingRowKeys = <String>{};
  for (final positiveIndex in positives) {
    if (matchedInEveryMatching.contains(positiveIndex)) continue;
    final row = effectiveRows[positiveIndex];
    if (lockIntervalsByConfig.keys.any(
      (lockId) =>
          coverageFor(positiveIndex, lockId) ==
          PlannerExecutionLockCoverageLike.reviewRequired,
    )) {
      pendingRowKeys.add(row.operationKey);
    }
  }

  final unresolved = <String>{};
  final doneCertain = <String, int>{};
  final display = <String, int>{};
  for (final lockId in lockIntervalsByConfig.keys) {
    final outcomes = <int>{};
    for (final matching in matchings) {
      final matchedSources = matching.values.toSet();
      var total = 0;
      for (final positiveIndex in positives) {
        if (matchedSources.contains(positiveIndex)) continue;
        if (coverageFor(positiveIndex, lockId) ==
            PlannerExecutionLockCoverageLike.covered) {
          total += effectiveRows[positiveIndex].delta;
        }
      }
      outcomes.add(total);
    }
    var isUnresolved = outcomes.length > 1;
    if (!isUnresolved) {
      for (final positiveIndex in fallbackPoolPositives) {
        if (matchedInEveryMatching.contains(positiveIndex)) continue;
        if (coverageFor(positiveIndex, lockId) ==
            PlannerExecutionLockCoverageLike.reviewRequired) {
          isUnresolved = true;
          break;
        }
      }
    }
    final sorted = outcomes.toList()..sort();
    display[lockId] = sorted.isEmpty ? 0 : sorted.last;
    if (isUnresolved) {
      unresolved.add(lockId);
    } else {
      doneCertain[lockId] = sorted.isEmpty ? 0 : sorted.single;
    }
  }

  List<String>? nextUndo;
  for (var i = effectiveRows.length - 1; i >= 0; i--) {
    final row = effectiveRows[i];
    if (row.delta <= 0) continue;
    if (matchedInSomeMatching.contains(i)) continue;
    nextUndo = <String>[row.stepId, row.eventId];
    break;
  }

  return RefCombinedOutcome(
    net: net,
    conflict: false,
    unresolvedLocks: unresolved,
    doneCertain: doneCertain,
    displayByLockId: display,
    pendingRowKeys: pendingRowKeys,
    ambiguousTargets: ambiguousTargets,
    nextUndo: nextUndo,
    matchingCount: matchings.length,
  );
}

enum PlannerExecutionLockCoverageLike { covered, notCovered, reviewRequired }

RefLedgerOutcome refSettleLedger({
  required List<RefLedgerRow> rows,
  required Map<String, List<String>> locks,
}) {
  final rawNetRaw = rows.fold<int>(0, (sum, row) => sum + row.delta);
  final net = rawNetRaw < 0 ? 0 : rawNetRaw;
  final uniqueOperations = <String, RefLedgerRow>{};
  for (final row in rows) {
    uniqueOperations.putIfAbsent(row.operationKey, () => row);
  }
  final effectiveRows = uniqueOperations.values.toList(growable: false);

  final positives = <int>[
    for (var i = 0; i < effectiveRows.length; i++)
      if (effectiveRows[i].delta > 0) i,
  ];
  final negatives = <int>[
    for (var i = 0; i < effectiveRows.length; i++)
      if (effectiveRows[i].delta < 0) i,
  ];
  final negativeEventIds = <String>{
    for (final i in negatives) effectiveRows[i].eventId,
  };

  var conflict = false;
  final candidateByNegative = <int, List<int>>{};
  for (final negativeIndex in negatives) {
    final negative = effectiveRows[negativeIndex];
    final target = negative.revertedEventId?.trim() ?? '';
    if (target.isEmpty) {
      conflict = true;
      continue;
    }
    if (negativeEventIds.contains(target)) {
      conflict = true;
    }
    final targetPositives = <int>[
      for (final positiveIndex in positives)
        if (effectiveRows[positiveIndex].eventId == target) positiveIndex,
    ];
    if (targetPositives.isEmpty) {
      conflict = true;
      continue;
    }
    final exact = <int>[
      for (final positiveIndex in targetPositives)
        if (effectiveRows[positiveIndex].stepId == negative.stepId)
          positiveIndex,
    ];
    final pool = exact.isNotEmpty ? exact : targetPositives;
    final wholeReversal = <int>[
      for (final positiveIndex in pool)
        if (effectiveRows[positiveIndex].delta == -negative.delta &&
            _refConfigCompatible(
              negative.config,
              effectiveRows[positiveIndex].config,
            ))
          positiveIndex,
    ];
    if (wholeReversal.isEmpty) {
      conflict = true;
      continue;
    }
    candidateByNegative[negativeIndex] = wholeReversal;
  }
  if (conflict) {
    return RefLedgerOutcome(
      net: net,
      doneCertain: const {},
      unresolvedLocks: locks.keys.toSet(),
      ambiguousSource: false,
      reversedSource: null,
      nextUndo: null,
      conflict: true,
      adoptionAllowed: false,
      rowCount: effectiveRows.length,
      matchingCount: 0,
    );
  }

  // Every distinct negative operation must have a compatible original row.
  // Operation-key retries were already deduplicated above; a second distinct
  // negative cannot silently share or discard a source.
  final matchings = <Map<int, int>>[];
  final current = <int, int>{};
  void visit(int depth, Set<int> used) {
    if (depth == negatives.length) {
      matchings.add(Map<int, int>.of(current));
      return;
    }
    final negativeIndex = negatives[depth];
    final candidates = candidateByNegative[negativeIndex] ?? const <int>[];
    for (final positiveIndex in candidates) {
      if (used.contains(positiveIndex)) continue;
      current[negativeIndex] = positiveIndex;
      used.add(positiveIndex);
      visit(depth + 1, used);
      used.remove(positiveIndex);
      current.remove(negativeIndex);
    }
  }

  visit(0, <int>{});
  if (matchings.isEmpty) {
    return RefLedgerOutcome(
      net: net,
      doneCertain: const {},
      unresolvedLocks: locks.keys.toSet(),
      ambiguousSource: false,
      reversedSource: null,
      nextUndo: null,
      conflict: true,
      adoptionAllowed: false,
      rowCount: effectiveRows.length,
      matchingCount: 0,
    );
  }

  final assignmentOutcomes = <String, Set<int>>{
    for (final lockId in locks.keys) lockId: <int>{},
  };
  final assignedSourcesByNegative = <int, Set<int>>{
    for (final negativeIndex in negatives) negativeIndex: <int>{},
  };
  for (final matching in matchings) {
    for (final entry in matching.entries) {
      assignedSourcesByNegative[entry.key]!.add(entry.value);
    }
    for (final lockEntry in locks.entries) {
      final lockConfigs = lockEntry.value.toSet();
      var total = 0;
      for (final positiveIndex in positives) {
        final row = effectiveRows[positiveIndex];
        if (row.config != null && lockConfigs.contains(row.config)) {
          total += row.delta;
        }
      }
      for (final entry in matching.entries) {
        final negative = effectiveRows[entry.key];
        final source = effectiveRows[entry.value];
        if (source.config != null && lockConfigs.contains(source.config)) {
          total += negative.delta;
        }
      }
      if (total < 0) total = 0;
      assignmentOutcomes[lockEntry.key]!.add(total);
    }
  }

  final doneCertain = <String, int>{};
  final unresolvedLocks = <String>{};
  for (final entry in assignmentOutcomes.entries) {
    if (entry.value.length == 1) {
      doneCertain[entry.key] = entry.value.single;
    } else {
      unresolvedLocks.add(entry.key);
    }
  }

  var ambiguousSource = false;
  List<String>? reversedSource;
  for (final negativeIndex in negatives) {
    final possible = assignedSourcesByNegative[negativeIndex]!;
    if (possible.length > 1) {
      ambiguousSource = true;
    } else if (possible.length == 1) {
      final source = effectiveRows[possible.single];
      reversedSource ??= <String>[source.stepId, source.eventId];
    }
  }

  final possibleMatchedSources = <int>{
    for (final matching in matchings) ...matching.values,
  };
  List<String>? nextUndo;
  for (var i = effectiveRows.length - 1; i >= 0; i--) {
    final row = effectiveRows[i];
    if (row.delta <= 0 || possibleMatchedSources.contains(i)) continue;
    nextUndo = <String>[row.stepId, row.eventId];
    break;
  }

  return RefLedgerOutcome(
    net: net,
    doneCertain: doneCertain,
    unresolvedLocks: unresolvedLocks,
    ambiguousSource: ambiguousSource,
    reversedSource: reversedSource,
    nextUndo: nextUndo,
    conflict: false,
    adoptionAllowed: unresolvedLocks.isEmpty,
    rowCount: effectiveRows.length,
    matchingCount: matchings.length,
  );
}
