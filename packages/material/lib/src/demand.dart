// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import 'upgrade_cost.dart';

/// Origin of a unified material demand line.
enum DemandSource {
  developmentPrefill('development_prefill', '养成预填'),
  manual('manual', '手填新增');

  const DemandSource(this.code, this.label);

  final String code;
  final String label;

  static DemandSource fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return DemandSource.manual;
  }
}

/// Explicitly selected confirmed external income (e.g., confirmed shop/mission
/// reward) that may be pre-deducted during development prefill and recorded in
/// [DemandLine.excludedPreDeductedRewardIds] so P4 never double-counts it.
final class PreDeductedIncomeEntry {
  PreDeductedIncomeEntry({
    required this.rewardId,
    required this.itemId,
    required this.amount,
  }) {
    if (rewardId.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '预扣外部确定收入缺少唯一奖励 ID。',
        causeCode: 'material.empty_reward_id',
      );
    }
    if (amount < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '预扣外部确定收入数量不允许为负数。',
        causeCode: 'material.negative_income',
      );
    }
  }

  final String rewardId;
  final DecimalId itemId;
  final int amount;
}

/// Unified round-scoped material demand line consumed by P4 optimization
/// (`03-MODULES.md` § P2.02).
///
/// Deliberately carries NO safety stock and NO per-item deadline.
final class DemandLine {
  DemandLine({
    required this.itemId,
    required this.source,
    required this.requested,
    required this.baseStock,
    this.snapshotId,
    this.priority = 1,
    this.hard = false,
    this.revision = 1,
    Set<String> excludedPreDeductedRewardIds = const {},
    this.enabled = true,
  }) : excludedPreDeductedRewardIds =
            Set<String>.unmodifiable(excludedPreDeductedRewardIds) {
    if (requested < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '素材需求量不允许为负数（$requested）。',
        causeCode: 'material.negative_demand',
      );
    }
    if (priority < 1) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '需求优先级必须为正整数。',
        causeCode: 'material.invalid_priority',
      );
    }
    if (revision < 1) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '需求修订号必须为正整数。',
        causeCode: 'material.invalid_revision',
      );
    }
  }

  final DecimalId itemId;
  final DemandSource source;

  /// Target incremental amount to obtain THIS round. Snapshot refreshes NEVER
  /// mutate [requested].
  final int requested;

  /// Comparable stock baseline at the time this revision was created.
  final DataPresence<int> baseStock;
  final String? snapshotId;
  final int priority;
  final bool hard;
  final int revision;

  /// Confirmed external income IDs already subtracted during prefill; forwarded
  /// to P4 and snapshot reconciliation so those rewards are never double-counted.
  final Set<String> excludedPreDeductedRewardIds;
  final bool enabled;

  /// Only enabled positive-demand lines enter optimization.
  bool get isActiveForOptimizer => enabled && requested > 0;

  DemandLine copyWith({
    DemandSource? source,
    int? requested,
    DataPresence<int>? baseStock,
    String? snapshotId,
    int? priority,
    bool? hard,
    int? revision,
    Set<String>? excludedPreDeductedRewardIds,
    bool? enabled,
  }) {
    return DemandLine(
      itemId: itemId,
      source: source ?? this.source,
      requested: requested ?? this.requested,
      baseStock: baseStock ?? this.baseStock,
      snapshotId: snapshotId ?? this.snapshotId,
      priority: priority ?? this.priority,
      hard: hard ?? this.hard,
      revision: revision ?? this.revision,
      excludedPreDeductedRewardIds:
          excludedPreDeductedRewardIds ?? this.excludedPreDeductedRewardIds,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, Object?> toJson() => {
        'itemId': itemId.value,
        'source': source.code,
        'requested': requested,
        'baseStockKind': switch (baseStock) {
          DataPresent<int>() => 'present',
          DataInherited<int>() => 'inherited',
          DataMissing<int>() => 'missing',
        },
        'baseStockValue': baseStock.valueOrNull,
        'baseStockInheritedFrom': switch (baseStock) {
          DataInherited<int>(:final fromSnapshotId) => fromSnapshotId,
          _ => null,
        },
        'snapshotId': snapshotId,
        'priority': priority,
        'hard': hard,
        'revision': revision,
        'excludedPreDeductedRewardIds': excludedPreDeductedRewardIds.toList(),
        'enabled': enabled,
      };

  factory DemandLine.fromJson(Map<String, Object?> json) {
    final kind = (json['baseStockKind'] as String?) ?? 'missing';
    final rawVal = (json['baseStockValue'] as num?)?.toInt();
    final inheritedFrom = json['baseStockInheritedFrom'] as String?;
    final baseStock = switch (kind) {
      'present' when rawVal != null => DataPresence<int>.present(rawVal),
      'inherited' when rawVal != null && inheritedFrom != null =>
        DataPresence<int>.inherited(
          value: rawVal,
          fromSnapshotId: inheritedFrom,
        ),
      _ => const DataPresence<int>.missing(),
    };
    final rawExcluded =
        (json['excludedPreDeductedRewardIds'] as List<Object?>?) ?? const [];
    return DemandLine(
      itemId: DecimalId(json['itemId']! as String),
      source: DemandSource.fromCode((json['source'] as String?) ?? 'manual'),
      requested: (json['requested'] as num?)?.toInt() ?? 0,
      baseStock: baseStock,
      snapshotId: json['snapshotId'] as String?,
      priority: (json['priority'] as num?)?.toInt() ?? 1,
      hard: (json['hard'] as bool?) ?? false,
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      excludedPreDeductedRewardIds: {
        for (final id in rawExcluded) id.toString(),
      },
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// Preview entry showing the difference between a newly computed development
/// prefill and the user's currently active demand line (never auto-overwritten).
final class DemandPrefillDiff {
  const DemandPrefillDiff({
    required this.itemId,
    required this.grossRequired,
    required this.currentStock,
    required this.preDeductedIncome,
    required this.suggestedRequested,
    required this.existingRequested,
  });

  final DecimalId itemId;
  final int grossRequired;
  final DataPresence<int> currentStock;
  final int preDeductedIncome;
  final int suggestedRequested;
  final int? existingRequested;

  bool get hasChange => existingRequested != suggestedRequested;
}

/// Pure factory and revision engine for unified [DemandLine] management.
abstract final class DemandBuilder {
  /// Creates a manual round-scoped demand line.
  ///
  /// Per `03-MODULES.md` § P2.02 item 2: manual `requested = 100` means THIS
  /// ROUND'S incremental target is `100` regardless of existing stock `80`.
  static DemandLine createManual({
    required DecimalId itemId,
    required int requested,
    required DataPresence<int> currentStock,
    String? snapshotId,
    int priority = 1,
    bool hard = false,
    int revision = 1,
  }) {
    return DemandLine(
      itemId: itemId,
      source: DemandSource.manual,
      requested: requested,
      baseStock: currentStock,
      snapshotId: snapshotId,
      priority: priority,
      hard: hard,
      revision: revision,
    );
  }

  /// Computes development-prefilled demand lines by **summing all enabled
  /// targets first, then subtracting current stock ONCE** (plus explicitly
  /// selected confirmed external incomes recorded in
  /// `excludedPreDeductedRewardIds`).
  static List<DemandLine> buildFromDevelopment({
    required UpgradeCostBreakdown breakdown,
    required Map<DecimalId, DataPresence<int>> currentStockByItemId,
    String? snapshotId,
    List<PreDeductedIncomeEntry> confirmedExternalIncomes = const [],
    int revision = 1,
  }) {
    final incomeByItem = <DecimalId, int>{};
    final rewardIdsByItem = <DecimalId, Set<String>>{};
    for (final inc in confirmedExternalIncomes) {
      if (inc.amount <= 0) {
        continue;
      }
      incomeByItem[inc.itemId] = (incomeByItem[inc.itemId] ?? 0) + inc.amount;
      rewardIdsByItem.putIfAbsent(inc.itemId, () => {}).add(inc.rewardId);
    }

    final result = <DemandLine>[];
    for (final entry in breakdown.generalMaterials.entries) {
      final gross = entry.value;
      if (gross <= 0) {
        continue;
      }
      final stockPresence = currentStockByItemId[entry.key] ??
          const DataPresence<int>.missing();
      final stockToDeduct = stockPresence.valueOrNull ?? 0;
      final externalIncome = incomeByItem[entry.key] ?? 0;
      final netSuggested = math.max(0, gross - stockToDeduct - externalIncome);
      if (netSuggested <= 0) {
        continue;
      }
      result.add(
        DemandLine(
          itemId: entry.key,
          source: DemandSource.developmentPrefill,
          requested: netSuggested,
          baseStock: stockPresence,
          snapshotId: snapshotId,
          revision: revision,
          excludedPreDeductedRewardIds:
              rewardIdsByItem[entry.key] ?? const <String>{},
        ),
      );
    }
    return List<DemandLine>.unmodifiable(result);
  }

  /// Produces an explicit user edit revision (e.g., prefill `40` -> user edits
  /// to `15`), re-anchoring `baseStock` to [currentStock] and incrementing
  /// [DemandLine.revision] while preserving prior revisions in history.
  static DemandLine editRequested({
    required DemandLine previous,
    required int newRequested,
    required DataPresence<int> currentStock,
    String? snapshotId,
    int? priority,
    bool? hard,
  }) {
    return DemandLine(
      itemId: previous.itemId,
      source: previous.source,
      requested: newRequested,
      baseStock: currentStock,
      snapshotId: snapshotId ?? previous.snapshotId,
      priority: priority ?? previous.priority,
      hard: hard ?? previous.hard,
      revision: previous.revision + 1,
      excludedPreDeductedRewardIds: previous.excludedPreDeductedRewardIds,
      enabled: previous.enabled,
    );
  }

  /// Computes a non-destructive diff preview comparing newly computed
  /// development prefill suggestions against [existingLines].
  static List<DemandPrefillDiff> computePrefillDiff({
    required UpgradeCostBreakdown breakdown,
    required Map<DecimalId, DataPresence<int>> currentStockByItemId,
    required List<DemandLine> existingLines,
    List<PreDeductedIncomeEntry> confirmedExternalIncomes = const [],
  }) {
    final incomeByItem = <DecimalId, int>{};
    for (final inc in confirmedExternalIncomes) {
      if (inc.amount > 0) {
        incomeByItem[inc.itemId] = (incomeByItem[inc.itemId] ?? 0) + inc.amount;
      }
    }
    final existingByItem = <DecimalId, DemandLine>{
      for (final line in existingLines)
        if (line.enabled) line.itemId: line,
    };

    final allIds = <DecimalId>{
      ...breakdown.generalMaterials.keys,
      for (final line in existingLines)
        if (line.enabled && line.source == DemandSource.developmentPrefill)
          line.itemId,
    };
    final diffs = <DemandPrefillDiff>[];
    for (final itemId in allIds) {
      final gross = breakdown.generalMaterials[itemId] ?? 0;
      final stock =
          currentStockByItemId[itemId] ?? const DataPresence<int>.missing();
      final external = incomeByItem[itemId] ?? 0;
      final suggested = math.max(0, gross - (stock.valueOrNull ?? 0) - external);
      final existing = existingByItem[itemId]?.requested;
      diffs.add(
        DemandPrefillDiff(
          itemId: itemId,
          grossRequired: gross,
          currentStock: stock,
          preDeductedIncome: external,
          suggestedRequested: suggested,
          existingRequested: existing,
        ),
      );
    }
    return List<DemandPrefillDiff>.unmodifiable(diffs);
  }

  /// Extracts ONLY enabled, positive-demand lines for optimization so deleted
  /// or zeroed targets never resurrect from stale caches.
  static List<DemandLine> activeForOptimizer(List<DemandLine> lines) {
    return List<DemandLine>.unmodifiable([
      for (final line in lines)
        if (line.isActiveForOptimizer) line,
    ]);
  }
}
