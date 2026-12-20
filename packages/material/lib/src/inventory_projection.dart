// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import 'demand.dart';

/// Reconciliation status of a round-scoped [DemandLine] against current stock.
enum ReconciliationStatus {
  reconciled('reconciled', '已对账'),
  missingBaseline('missing_baseline', '缺基准库存'),
  missingCurrentStock('missing_current_stock', '缺当前库存');

  const ReconciliationStatus(this.code, this.label);

  final String code;
  final String label;
}

/// Live progress projection of one [DemandLine] against a Layer-2 snapshot.
///
/// Strictly enforces `03-MODULES.md` § P2.02 item 3:
/// - `requested` (`Q`) NEVER changes on snapshot refresh.
/// - `netGainProgress = clamp(comparableStock - B, 0, Q)` computed directly
///   from original baseline `B`, never applying the same delta twice.
/// - `remaining = Q - netGainProgress`.
final class DemandProgressProjection {
  const DemandProgressProjection({
    required this.line,
    required this.currentStock,
    required this.currentSnapshotId,
    required this.status,
    required this.rawNetDelta,
    required this.netGainProgress,
    required this.remaining,
    required this.excludedIncomeAdjustment,
  });

  final DemandLine line;
  final DataPresence<int> currentStock;
  final String? currentSnapshotId;
  final ReconciliationStatus status;

  /// Signed comparable delta `S_comparable - B` (may be negative if consumed
  /// mid-round; never labeled as consumption or gain beyond reality).
  final DataPresence<int> rawNetDelta;

  /// Clamped progress in `[0, line.requested]`, or [DataMissing] if baseline or
  /// current stock is missing.
  final DataPresence<int> netGainProgress;

  /// Remaining incremental amount to farm this round (`line.requested - progress`).
  final int remaining;

  /// Quantity of pre-deducted external income already confirmed inside
  /// [currentStock] and excluded from farming net-gain progress.
  final int excludedIncomeAdjustment;
}

/// Expected-gain evaluation separating total receipt, overflow, and capped
/// material utility (`03-MODULES.md` § P2.02 item 4).
final class ExpectedMaterialReceipt {
  const ExpectedMaterialReceipt({
    required this.itemId,
    required this.requested,
    required this.expectedGain,
    required this.overflow,
    required this.scoredUtility,
  });

  final DecimalId itemId;
  final int requested;
  final int expectedGain;
  final int overflow;
  final int scoredUtility;
}

/// Pure reconciliation & expected-gain utility evaluator for P2.02 / P4.
abstract final class InventoryReconciler {
  /// Reconciles one [DemandLine] against [currentStock] from [currentSnapshotId]
  /// without ever mutating [DemandLine.requested].
  ///
  /// Pass [confirmedPreDeductedIncomeInSnapshot] when confirmed external
  /// incomes listed in [DemandLine.excludedPreDeductedRewardIds] have landed
  /// in the latest snapshot so they do not double-count as farmed progress.
  static DemandProgressProjection reconcileLine({
    required DemandLine line,
    required DataPresence<int> currentStock,
    String? currentSnapshotId,
    int confirmedPreDeductedIncomeInSnapshot = 0,
  }) {
    if (confirmedPreDeductedIncomeInSnapshot < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '已入账预扣收入调整值不允许为负数。',
        causeCode: 'material.negative_reconciliation_adjustment',
      );
    }

    final baseVal = line.baseStock.valueOrNull;
    if (baseVal == null) {
      return DemandProgressProjection(
        line: line,
        currentStock: currentStock,
        currentSnapshotId: currentSnapshotId,
        status: ReconciliationStatus.missingBaseline,
        rawNetDelta: const DataPresence<int>.missing(reason: 'missing_baseline'),
        netGainProgress:
            const DataPresence<int>.missing(reason: 'missing_baseline'),
        remaining: line.requested,
        excludedIncomeAdjustment: 0,
      );
    }

    final currentVal = currentStock.valueOrNull;
    if (currentVal == null) {
      return DemandProgressProjection(
        line: line,
        currentStock: currentStock,
        currentSnapshotId: currentSnapshotId,
        status: ReconciliationStatus.missingCurrentStock,
        rawNetDelta:
            const DataPresence<int>.missing(reason: 'missing_current_stock'),
        netGainProgress:
            const DataPresence<int>.missing(reason: 'missing_current_stock'),
        remaining: line.requested,
        excludedIncomeAdjustment: 0,
      );
    }

    final effectiveAdjustment = line.excludedPreDeductedRewardIds.isEmpty
        ? 0
        : confirmedPreDeductedIncomeInSnapshot;
    final comparableCurrent = currentVal - effectiveAdjustment;
    final rawDelta = comparableCurrent - baseVal;
    final clampedProgress = rawDelta.clamp(0, line.requested);
    final remaining = line.requested - clampedProgress;

    return DemandProgressProjection(
      line: line,
      currentStock: currentStock,
      currentSnapshotId: currentSnapshotId,
      status: ReconciliationStatus.reconciled,
      rawNetDelta: DataPresence<int>.present(rawDelta),
      netGainProgress: DataPresence<int>.present(clampedProgress),
      remaining: remaining,
      excludedIncomeAdjustment: effectiveAdjustment,
    );
  }

  /// Reconciles all active [lines] against [currentStockByItemId].
  static List<DemandProgressProjection> reconcileAll({
    required List<DemandLine> lines,
    required Map<DecimalId, DataPresence<int>> currentStockByItemId,
    String? currentSnapshotId,
    Map<DecimalId, int> confirmedPreDeductedIncomeByItemId = const {},
  }) {
    return List<DemandProgressProjection>.unmodifiable([
      for (final line in lines)
        if (line.enabled)
          reconcileLine(
            line: line,
            currentStock: currentStockByItemId[line.itemId] ??
                const DataPresence<int>.missing(),
            currentSnapshotId: currentSnapshotId,
            confirmedPreDeductedIncomeInSnapshot:
                confirmedPreDeductedIncomeByItemId[line.itemId] ?? 0,
          ),
    ]);
  }

  /// Evaluates expected gain against round target `Q`:
  /// - Target `100`, expected `145` -> expected `145`, overflow `45`, scored `100`.
  /// - Untargeted item (`requested = 0`), expected `20` -> expected `20`,
  ///   overflow `20`, scored `0` (kept in expected list with zero utility).
  static ExpectedMaterialReceipt evaluateExpectedGain({
    required DecimalId itemId,
    required int requested,
    required int expectedGain,
  }) {
    if (requested < 0 || expectedGain < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '目标数量与预计获得数量不允许为负数。',
        causeCode: 'material.negative_expected_gain',
      );
    }
    final scored = math.min(expectedGain, requested);
    final overflow = math.max(0, expectedGain - requested);
    return ExpectedMaterialReceipt(
      itemId: itemId,
      requested: requested,
      expectedGain: expectedGain,
      overflow: overflow,
      scoredUtility: scored,
    );
  }
}
