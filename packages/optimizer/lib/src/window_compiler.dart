// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

import 'input_builder.dart';

/// Active farming span for one event (strictly farming period, never shop-only).
final class WindowEventSpan {
  WindowEventSpan({
    required this.eventId,
    required this.farmingStartUtc,
    required this.farmingEndUtc,
    required this.minQuestAp,
    this.runLimit,
  }) {
    if (!farmingStartUtc.isUtc || !farmingEndUtc.isUtc) {
      throw const FormatException('Event window timestamps must be UTC');
    }
    if (!farmingEndUtc.isAfter(farmingStartUtc)) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '活动 ${eventId.value} 的可刷本结束时间必须晚于开始时间。',
        causeCode: 'optimizer.invalid_event_span',
      );
    }
    if (minQuestAp <= 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '活动 ${eventId.value} 最低关卡 AP 必须大于 0（$minQuestAp）。',
        causeCode: 'optimizer.invalid_min_quest_ap',
      );
    }
    if (runLimit != null && runLimit! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '活动 ${eventId.value} 次数上限不能为负（$runLimit）。',
        causeCode: 'optimizer.negative_run_limit',
      );
    }
  }

  final DecimalId eventId;
  final DateTime farmingStartUtc;
  final DateTime farmingEndUtc;
  final int minQuestAp;
  final int? runLimit;

  bool covers(DateTime startUtc, DateTime endUtc) =>
      !farmingStartUtc.isAfter(startUtc) && !farmingEndUtc.isBefore(endUtc);
}

/// Proven finite upper bound on returned apple AP (e.g. from finite point
/// milestones or finite lottery boxes).
final class FiniteReturnApBound {
  FiniteReturnApBound({
    required this.sourceId,
    required this.apUpperBound,
  }) {
    if (apUpperBound < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '有限返还 AP 上界不能为负（$sourceId: $apUpperBound）。',
        causeCode: 'optimizer.negative_return_bound',
      );
    }
  }

  final String sourceId;
  final int apUpperBound;
}

/// Repeating lottery box cycle cost vs return AP bound (`minApCostPerCycle >
/// maxReturnApPerCycle`, i.e., `c - r > 0`, required for finite provable horizon).
final class RepeatingBoxApBound {
  RepeatingBoxApBound({
    required this.sourceId,
    required this.minApCostPerCycle,
    required this.maxReturnApPerCycle,
    this.maxCycles,
  }) {
    if (minApCostPerCycle <= 0 || maxReturnApPerCycle < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '重复箱周期成本/返还 AP 无效（$sourceId）。',
        causeCode: 'optimizer.invalid_repeating_box_bound',
      );
    }
    if (maxCycles != null && maxCycles! < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '重复箱最大箱数不能为负（$sourceId: $maxCycles）。',
        causeCode: 'optimizer.negative_max_cycles',
      );
    }
  }

  final String sourceId;
  final int minApCostPerCycle;
  final int maxReturnApPerCycle;
  final int? maxCycles;
}

/// Input specification for [WindowCompiler.compile].
final class WindowCompileInput {
  WindowCompileInput({
    required this.horizonStartUtc,
    required this.horizonEndUtc,
    this.initialAvailableAp = 0,
    this.naturalApMinutesPerPoint = 5,
    this.defaultCarryCap,
    required List<WindowEventSpan> eventSpans,
    List<TeaBatch> teaBatches = const <TeaBatch>[],
    List<DateTime> bannerDeadlinesUtc = const <DateTime>[],
    List<DateTime> confirmedRewardDatesUtc = const <DateTime>[],
    required Map<AppleKind, AppleBudgetSpec> appleBudgets,
    AppleApValues? appleApValues,
    List<FiniteReturnApBound> finiteReturnBounds =
        const <FiniteReturnApBound>[],
    List<RepeatingBoxApBound> repeatingBoxBounds =
        const <RepeatingBoxApBound>[],
  })  : eventSpans = List<WindowEventSpan>.unmodifiable(eventSpans),
        teaBatches = List<TeaBatch>.unmodifiable(teaBatches),
        bannerDeadlinesUtc = List<DateTime>.unmodifiable(bannerDeadlinesUtc),
        confirmedRewardDatesUtc =
            List<DateTime>.unmodifiable(confirmedRewardDatesUtc),
        appleBudgets = Map<AppleKind, AppleBudgetSpec>.unmodifiable(appleBudgets),
        appleApValues = appleApValues ?? AppleApValues(),
        finiteReturnBounds =
            List<FiniteReturnApBound>.unmodifiable(finiteReturnBounds),
        repeatingBoxBounds =
            List<RepeatingBoxApBound>.unmodifiable(repeatingBoxBounds) {
    if (!horizonStartUtc.isUtc || !horizonEndUtc.isUtc) {
      throw const FormatException('Horizon timestamps must be UTC');
    }
    if (!horizonEndUtc.isAfter(horizonStartUtc)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '规划结束时间必须晚于开始时间。',
        causeCode: 'optimizer.invalid_horizon',
      );
    }
    if (initialAvailableAp < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '初始可用 AP 不能为负（$initialAvailableAp）。',
        causeCode: 'optimizer.negative_initial_ap',
      );
    }
    if (naturalApMinutesPerPoint <= 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '自然回体间隔分钟数必须大于 0。',
        causeCode: 'optimizer.invalid_ap_interval',
      );
    }
  }

  final DateTime horizonStartUtc;
  final DateTime horizonEndUtc;
  final int initialAvailableAp;
  final int naturalApMinutesPerPoint;
  final int? defaultCarryCap;
  final List<WindowEventSpan> eventSpans;
  final List<TeaBatch> teaBatches;
  final List<DateTime> bannerDeadlinesUtc;
  final List<DateTime> confirmedRewardDatesUtc;
  final Map<AppleKind, AppleBudgetSpec> appleBudgets;
  final AppleApValues appleApValues;
  final List<FiniteReturnApBound> finiteReturnBounds;
  final List<RepeatingBoxApBound> repeatingBoxBounds;
}

/// Auditable proof record explaining how one window's `maxRuns` upper bound was
/// derived without relying on arbitrary hardcoded caps.
final class WindowMaxRunsProof {
  const WindowMaxRunsProof({
    required this.windowId,
    required this.startUtc,
    required this.endUtc,
    required this.isTeaIssuanceWindow,
    required this.activeEventIds,
    required this.carryApUpper,
    required this.naturalAp,
    required this.spendableAppleAp,
    required this.provenReturnApUpper,
    required this.minQuestAp,
    required this.runLimitCap,
    required this.computedMaxRuns,
  });

  final String windowId;
  final DateTime startUtc;
  final DateTime endUtc;
  final bool isTeaIssuanceWindow;
  final List<DecimalId> activeEventIds;
  final int carryApUpper;
  final int naturalAp;
  final int spendableAppleAp;
  final int provenReturnApUpper;
  final int? minQuestAp;
  final int? runLimitCap;
  final int computedMaxRuns;
}

/// Output of [WindowCompiler.compile].
final class CompiledWindowPlan {
  CompiledWindowPlan({
    required List<CompilerWindowSpec> windows,
    required List<WindowMaxRunsProof> proofs,
    required List<String> excludedExpiredTeaBatchIds,
    required this.totalSharedNaturalAp,
    required this.totalSpendableAppleAp,
    required this.totalProvenReturnApUpper,
  })  : windows = List<CompilerWindowSpec>.unmodifiable(windows),
        proofs = List<WindowMaxRunsProof>.unmodifiable(proofs),
        excludedExpiredTeaBatchIds = List<String>.unmodifiable(
          excludedExpiredTeaBatchIds,
        );

  final List<CompilerWindowSpec> windows;
  final List<WindowMaxRunsProof> proofs;
  final List<String> excludedExpiredTeaBatchIds;
  final int totalSharedNaturalAp;
  final int totalSpendableAppleAp;
  final int totalProvenReturnApUpper;

  WindowMaxRunsProof? proofFor(String windowId) {
    for (final WindowMaxRunsProof p in proofs) {
      if (p.windowId == windowId) {
        return p;
      }
    }
    return null;
  }
}

/// Chronological window splitter & provable `maxRuns` upper-bound compiler
/// (`docs/handoff/02-OPTIMIZER.md` § P4.03).
///
/// Key guarantees:
/// - Overlapping events share ONE natural AP pool (never doubled per event).
/// - Splits chronologically at event open/close, tea expiry, target banner
///   deadlines, and confirmed reward dates.
/// - Excludes expired tea batches; orders staggered tea batches earliest-expiry
///   first using 0-run issuance windows when multiple distinct expiries exist.
/// - Derives provably safe `maxRuns` upper bounds using `c - r > 0` for
///   repeating lottery boxes (rejecting unbounded `r >= c` instead of faking
///   a hardcoded cap like `500`).
abstract final class WindowCompiler {
  static CompiledWindowPlan compile(WindowCompileInput input) {
    // 1. Collect usable vs expired tea batches.
    final List<TeaBatch> usableTeas = <TeaBatch>[];
    final List<String> expiredTeaIds = <String>[];
    for (final TeaBatch batch in input.teaBatches) {
      if (batch.quantity <= 0 ||
          !batch.expiresAtUtc.isAfter(input.horizonStartUtc)) {
        expiredTeaIds.add(batch.batchId);
      } else {
        usableTeas.add(batch);
      }
    }
    usableTeas.sort((a, b) => a.expiresAtUtc.compareTo(b.expiresAtUtc));

    // 2. Collect unique chronological cut-points inside [horizonStart, horizonEnd].
    final Set<int> cutEpochs = <int>{
      input.horizonStartUtc.millisecondsSinceEpoch,
      input.horizonEndUtc.millisecondsSinceEpoch,
    };
    void addClampedCut(DateTime dt) {
      final DateTime utc = dt.toUtc();
      if (utc.isAfter(input.horizonStartUtc) &&
          utc.isBefore(input.horizonEndUtc)) {
        cutEpochs.add(utc.millisecondsSinceEpoch);
      }
    }

    for (final WindowEventSpan span in input.eventSpans) {
      addClampedCut(span.farmingStartUtc);
      addClampedCut(span.farmingEndUtc);
    }
    for (final TeaBatch tea in usableTeas) {
      addClampedCut(tea.expiresAtUtc);
    }
    for (final DateTime deadline in input.bannerDeadlinesUtc) {
      addClampedCut(deadline);
    }
    for (final DateTime rewardDt in input.confirmedRewardDatesUtc) {
      addClampedCut(rewardDt);
    }

    final List<DateTime> cutTimes = <DateTime>[
      for (final int ms in cutEpochs.toList()..sort())
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
    ];

    // 3. Build base chronological intervals.
    final List<_RawInterval> intervals = <_RawInterval>[];
    int totalSharedNaturalAp = input.initialAvailableAp;
    for (int i = 0; i < cutTimes.length - 1; i++) {
      final DateTime start = cutTimes[i];
      final DateTime end = cutTimes[i + 1];
      final int regenAp =
          end.difference(start).inMinutes ~/ input.naturalApMinutesPerPoint;
      totalSharedNaturalAp += regenAp;
      final int naturalAp = i == 0 ? input.initialAvailableAp + regenAp : regenAp;

      final List<WindowEventSpan> active = <WindowEventSpan>[
        for (final WindowEventSpan span in input.eventSpans)
          if (span.covers(start, end)) span,
      ];
      intervals.add(
        _RawInterval(
          id: 'W${i + 1}',
          startUtc: start,
          endUtc: end,
          naturalAp: naturalAp,
          activeSpans: active,
        ),
      );
    }

    // 4. Compute total spendable apple AP & provable return AP upper bound.
    int totalSpendableAppleAp = 0;
    for (final AppleKind kind in AppleKind.values) {
      final AppleBudgetSpec? spec = input.appleBudgets[kind];
      if (spec == null) {
        continue;
      }
      final int available = math.max<int>(0, spec.stock - spec.reserve);
      final int usable =
          spec.limit == null ? available : math.min<int>(available, spec.limit!);
      totalSpendableAppleAp += usable * input.appleApValues.apFor(kind);
    }

    int finiteReturnAp = 0;
    for (final FiniteReturnApBound b in input.finiteReturnBounds) {
      finiteReturnAp += b.apUpperBound;
    }

    final int baseHorizonApUpper =
        totalSharedNaturalAp + totalSpendableAppleAp + finiteReturnAp;
    int repeatReturnApUpper = 0;
    for (final RepeatingBoxApBound rb in input.repeatingBoxBounds) {
      if (rb.maxReturnApPerCycle == 0) {
        continue;
      }
      if (rb.maxCycles != null) {
        repeatReturnApUpper += rb.maxCycles! * rb.maxReturnApPerCycle;
        continue;
      }
      final int netCostPerCycle = rb.minApCostPerCycle - rb.maxReturnApPerCycle;
      if (netCostPerCycle <= 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary:
              '重复箱 ${rb.sourceId} 单轮返还 AP（${rb.maxReturnApPerCycle}）不小于成本（${rb.minApCostPerCycle}），无法证明有限场次上界，请设置显式箱数上限。',
          causeCode: 'optimizer.unbounded_repeating_return',
        );
      }
      final int provableMaxCycles =
          (baseHorizonApUpper + repeatReturnApUpper) ~/ netCostPerCycle;
      repeatReturnApUpper += provableMaxCycles * rb.maxReturnApPerCycle;
    }
    final int totalProvenReturnApUpper = finiteReturnAp + repeatReturnApUpper;

    // 5. Group usable tea batches by their last usable interval ID (`teaUntil`).
    final Map<String, int> teaQtyByUntilWindowId = <String, int>{};
    final List<String> orderedUntilWindowIds = <String>[];
    for (final TeaBatch tea in usableTeas) {
      String? lastWindowId;
      for (final _RawInterval interval in intervals) {
        if (!interval.endUtc.isAfter(tea.expiresAtUtc)) {
          lastWindowId = interval.id;
        }
      }
      if (lastWindowId == null) {
        expiredTeaIds.add(tea.batchId);
        continue;
      }
      if (!teaQtyByUntilWindowId.containsKey(lastWindowId)) {
        orderedUntilWindowIds.add(lastWindowId);
      }
      teaQtyByUntilWindowId[lastWindowId] =
          (teaQtyByUntilWindowId[lastWindowId] ?? 0) + tea.quantity;
    }

    // 6. Emit optional 0-run tea issuance windows for staggered tea batches so
    // `sheba.js` loads each batch into its exact `tea[expiry]` bucket and
    // consumes earliest-expiring tea first without losing any batch.
    final List<CompilerWindowSpec> compiledWindows = <CompilerWindowSpec>[];
    final List<WindowMaxRunsProof> proofs = <WindowMaxRunsProof>[];

    String? firstWindowTeaUntil;
    int firstWindowTeaQty = 0;
    if (orderedUntilWindowIds.isNotEmpty) {
      // Attach the earliest-expiring batch directly to W1; prepend 0-run
      // issuance windows for any additional later-expiring batches.
      firstWindowTeaUntil = orderedUntilWindowIds.first;
      firstWindowTeaQty = teaQtyByUntilWindowId[firstWindowTeaUntil]!;
      for (int k = 1; k < orderedUntilWindowIds.length; k++) {
        final String untilId = orderedUntilWindowIds[k];
        final int qty = teaQtyByUntilWindowId[untilId]!;
        final String issueId = 'TEA_ISSUE_$k';
        compiledWindows.add(
          CompilerWindowSpec(
            windowId: issueId,
            naturalAp: 0,
            maxRuns: 0,
            teaCount: qty,
            teaUntilWindowId: untilId,
          ),
        );
        proofs.add(
          WindowMaxRunsProof(
            windowId: issueId,
            startUtc: input.horizonStartUtc,
            endUtc: input.horizonStartUtc,
            isTeaIssuanceWindow: true,
            activeEventIds: const <DecimalId>[],
            carryApUpper: 0,
            naturalAp: 0,
            spendableAppleAp: 0,
            provenReturnApUpper: 0,
            minQuestAp: null,
            runLimitCap: 0,
            computedMaxRuns: 0,
          ),
        );
      }
    }

    // 7. Compute provable `maxRuns` per chronological interval.
    int prevCarryOutApUpper = 0;
    for (int i = 0; i < intervals.length; i++) {
      final _RawInterval interval = intervals[i];
      final int carryInApUpper = i == 0
          ? 0
          : (input.defaultCarryCap == null
              ? prevCarryOutApUpper
              : math.min<int>(prevCarryOutApUpper, input.defaultCarryCap!));

      final int? minQuestAp = interval.activeSpans.isEmpty
          ? null
          : interval.activeSpans
              .map((WindowEventSpan s) => s.minQuestAp)
              .reduce(math.min);

      int? runLimitCap;
      if (interval.activeSpans.isNotEmpty &&
          interval.activeSpans.every((WindowEventSpan s) => s.runLimit != null)) {
        runLimitCap = interval.activeSpans.fold<int>(
          0,
          (int sum, WindowEventSpan s) => sum + s.runLimit!,
        );
      }

      final int windowApUpper = carryInApUpper +
          interval.naturalAp +
          totalSpendableAppleAp +
          totalProvenReturnApUpper;

      int maxRuns = minQuestAp == null ? 0 : windowApUpper ~/ minQuestAp;
      if (runLimitCap != null) {
        maxRuns = math.min<int>(maxRuns, runLimitCap);
      }

      prevCarryOutApUpper = carryInApUpper + interval.naturalAp;

      compiledWindows.add(
        CompilerWindowSpec(
          windowId: interval.id,
          naturalAp: interval.naturalAp,
          maxRuns: maxRuns,
          carryCap: i == 0 ? null : input.defaultCarryCap,
          teaCount: i == 0 ? firstWindowTeaQty : 0,
          teaUntilWindowId: i == 0 ? firstWindowTeaUntil : null,
        ),
      );
      proofs.add(
        WindowMaxRunsProof(
          windowId: interval.id,
          startUtc: interval.startUtc,
          endUtc: interval.endUtc,
          isTeaIssuanceWindow: false,
          activeEventIds: List<DecimalId>.unmodifiable(<DecimalId>[
            for (final WindowEventSpan s in interval.activeSpans) s.eventId,
          ]),
          carryApUpper: carryInApUpper,
          naturalAp: interval.naturalAp,
          spendableAppleAp: totalSpendableAppleAp,
          provenReturnApUpper: totalProvenReturnApUpper,
          minQuestAp: minQuestAp,
          runLimitCap: runLimitCap,
          computedMaxRuns: maxRuns,
        ),
      );
    }

    return CompiledWindowPlan(
      windows: compiledWindows,
      proofs: proofs,
      excludedExpiredTeaBatchIds: expiredTeaIds,
      totalSharedNaturalAp: totalSharedNaturalAp,
      totalSpendableAppleAp: totalSpendableAppleAp,
      totalProvenReturnApUpper: totalProvenReturnApUpper,
    );
  }
}

final class _RawInterval {
  const _RawInterval({
    required this.id,
    required this.startUtc,
    required this.endUtc,
    required this.naturalAp,
    required this.activeSpans,
  });

  final String id;
  final DateTime startUtc;
  final DateTime endUtc;
  final int naturalAp;
  final List<WindowEventSpan> activeSpans;
}
