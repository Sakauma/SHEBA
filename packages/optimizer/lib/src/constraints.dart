// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

import 'models.dart';
import 'validator.dart';

/// User-level run-count lock specification supporting fixed runs (`min == max`),
/// ranges (`min..max`), team/variant exclusions (`max == 0`), and
/// completed-vs-remaining adjustment (`locked 500`, `completed 200` -> `300`;
/// `locked 1000`, `completed 200` -> `800`).
///
/// Immutable — NEVER silently dropped or mutated when infeasible.
final class RunLockSpec {
  RunLockSpec({
    required this.lockId,
    required List<String> choiceIds,
    this.minTotalRuns,
    this.maxTotalRuns,
    this.completedRuns = 0,
    this.label,
  }) : choiceIds = List<String>.unmodifiable(choiceIds) {
    if (lockId.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 ID 不能为空。',
        causeCode: 'optimizer.empty_lock_id',
      );
    }
    if (this.choiceIds.isEmpty) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 $lockId 必须至少关联 1 个合法变体。',
        causeCode: 'optimizer.empty_lock_choices',
      );
    }
    if (completedRuns < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 $lockId 的已完成场次不能为负（$completedRuns）。',
        causeCode: 'optimizer.negative_completed_runs',
      );
    }
    if (minTotalRuns != null && minTotalRuns! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 $lockId 的最小场次不能为负（$minTotalRuns）。',
        causeCode: 'optimizer.negative_lock_bound',
      );
    }
    if (maxTotalRuns != null && maxTotalRuns! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 $lockId 的最大场次不能为负（$maxTotalRuns）。',
        causeCode: 'optimizer.negative_lock_bound',
      );
    }
    if (minTotalRuns != null &&
        maxTotalRuns != null &&
        minTotalRuns! > maxTotalRuns!) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '锁 $lockId 的最小场次（$minTotalRuns）大于最大场次（$maxTotalRuns）。',
        causeCode: 'optimizer.empty_lock_range',
      );
    }
    if (maxTotalRuns != null && completedRuns > maxTotalRuns!) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary:
            '锁 $lockId 已完成场次（$completedRuns）已超过上限（$maxTotalRuns），请先核对锁定配置。',
        causeCode: 'optimizer.completed_exceeds_lock_max',
      );
    }
  }

  /// Fixes total runs across [choiceIds] to exactly [totalRuns] (remaining =
  /// `totalRuns - completedRuns`).
  factory RunLockSpec.fixed({
    required String lockId,
    required List<String> choiceIds,
    required int totalRuns,
    int completedRuns = 0,
    String? label,
  }) {
    return RunLockSpec(
      lockId: lockId,
      choiceIds: choiceIds,
      minTotalRuns: totalRuns,
      maxTotalRuns: totalRuns,
      completedRuns: completedRuns,
      label: label,
    );
  }

  /// Excludes all [choiceIds] completely (`min = 0, max = 0`).
  factory RunLockSpec.exclude({
    required String lockId,
    required List<String> choiceIds,
    String? label,
  }) {
    return RunLockSpec(
      lockId: lockId,
      choiceIds: choiceIds,
      minTotalRuns: 0,
      maxTotalRuns: 0,
      completedRuns: 0,
      label: label,
    );
  }

  final String lockId;
  final List<String> choiceIds;
  final int? minTotalRuns;
  final int? maxTotalRuns;
  final int completedRuns;
  final String? label;

  int get remainingMinRuns =>
      minTotalRuns == null ? 0 : math.max<int>(0, minTotalRuns! - completedRuns);

  int? get remainingMaxRuns => maxTotalRuns == null
      ? null
      : math.max<int>(0, maxTotalRuns! - completedRuns);

  bool get isExclusion => maxTotalRuns == 0;
  bool get isFixed => minTotalRuns != null && minTotalRuns == maxTotalRuns;

  /// Compiles into an immutable schema-v1 [SolverLock] reflecting ONLY
  /// remaining runs (already-completed runs are deducted once, never doubled).
  SolverLock toSolverLock() => SolverLock(
        id: lockId,
        choices: choiceIds,
        min: remainingMinRuns,
        max: remainingMaxRuns,
      );
}

/// Per-window, per-apple-kind segmented min/max consumption constraint
/// (`02-OPTIMIZER.md` § P4.04).
final class SegmentedAppleConstraint {
  SegmentedAppleConstraint({
    required this.windowId,
    required this.appleKind,
    this.minCount,
    this.maxCount,
  }) {
    if (windowId.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分段苹果约束的时间窗 ID 不能为空。',
        causeCode: 'optimizer.empty_window_id',
      );
    }
    if (minCount != null && minCount! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分段苹果下限不能为负（$minCount）。',
        causeCode: 'optimizer.negative_window_apple_bound',
      );
    }
    if (maxCount != null && maxCount! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分段苹果上限不能为负（$maxCount）。',
        causeCode: 'optimizer.negative_window_apple_bound',
      );
    }
    if (minCount != null && maxCount != null && minCount! > maxCount!) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary:
            '时间窗 $windowId 的 ${appleKind.label} 下限（$minCount）大于上限（$maxCount）。',
        causeCode: 'optimizer.empty_window_apple_range',
      );
    }
  }

  final String windowId;
  final AppleKind appleKind;
  final int? minCount;
  final int? maxCount;
}

/// Pure constraint compiler applying [RunLockSpec]s and
/// [SegmentedAppleConstraint]s onto a cloned [SolverRequest] without mutating
/// the caller's original request (`02-OPTIMIZER.md` § P4.04).
abstract final class PlanConstraintCompiler {
  static SolverRequest applyToRequest({
    required SolverRequest baseRequest,
    List<RunLockSpec> runLocks = const <RunLockSpec>[],
    List<SegmentedAppleConstraint> segmentedApples =
        const <SegmentedAppleConstraint>[],
    bool replaceExistingLocks = false,
  }) {
    final List<SolverLock> nextLocks = <SolverLock>[
      if (!replaceExistingLocks) ...baseRequest.locks,
      for (final RunLockSpec spec in runLocks) spec.toSolverLock(),
    ];

    final Map<String, Map<String, int>> minByWindow =
        <String, Map<String, int>>{
      for (final SolverWindow w in baseRequest.windows)
        w.id: Map<String, int>.of(w.appleMin),
    };
    final Map<String, Map<String, int>> maxByWindow =
        <String, Map<String, int>>{
      for (final SolverWindow w in baseRequest.windows)
        w.id: Map<String, int>.of(w.appleMax),
    };

    for (final SegmentedAppleConstraint c in segmentedApples) {
      if (!minByWindow.containsKey(c.windowId)) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '分段苹果约束引用了不存在的时间窗：${c.windowId}。',
          causeCode: 'optimizer.unknown_window_ref',
        );
      }
      final String code = c.appleKind.code;
      if (c.minCount != null) {
        final int prevMin = minByWindow[c.windowId]![code] ?? 0;
        minByWindow[c.windowId]![code] = math.max<int>(prevMin, c.minCount!);
      }
      if (c.maxCount != null) {
        final int? prevMax = maxByWindow[c.windowId]![code];
        maxByWindow[c.windowId]![code] = prevMax == null
            ? c.maxCount!
            : math.min<int>(prevMax, c.maxCount!);
      }
    }

    final List<SolverWindow> nextWindows = <SolverWindow>[
      for (final SolverWindow w in baseRequest.windows)
        SolverWindow(
          id: w.id,
          ap: w.ap,
          maxRuns: w.maxRuns,
          carryCap: w.carryCap,
          tea: w.tea,
          teaUntil: w.teaUntil,
          appleMin: minByWindow[w.id]!,
          appleMax: maxByWindow[w.id]!,
        ),
    ];

    final SolverRequest next = SolverRequest(
      version: baseRequest.version,
      selectedEvents: baseRequest.selectedEvents,
      targets: baseRequest.targets,
      people: baseRequest.people,
      apples: baseRequest.apples,
      windows: nextWindows,
      choices: baseRequest.choices,
      locks: nextLocks,
      tracks: baseRequest.tracks,
      rewards: baseRequest.rewards,
    );

    SolverSchemaValidator.validateRequest(next);
    return next;
  }
}
