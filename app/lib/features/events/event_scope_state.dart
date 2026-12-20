// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

/// Computed P2.04 event reward, mutually exclusive shop branch, lottery box,
/// and strict AP/apple cashflow preview for one event under the active account.
final class EventRewardPreview {
  EventRewardPreview({
    required this.event,
    required this.region,
    required this.config,
    required this.baselineState,
    required this.cashflowResult,
    required Map<DecimalId, List<ShopExchangeBranch>> shopBranchesByCurrency,
    required Map<DecimalId, int> activeShopBranchIndexByCurrency,
    required this.hasSnapshotCurrencyBaseline,
    this.selectedQuestProfile,
  })  : shopBranchesByCurrency =
            Map<DecimalId, List<ShopExchangeBranch>>.unmodifiable({
          for (final e in shopBranchesByCurrency.entries)
            e.key: List<ShopExchangeBranch>.unmodifiable(e.value),
        }),
        activeShopBranchIndexByCurrency =
            Map<DecimalId, int>.unmodifiable(activeShopBranchIndexByCurrency);

  final CatalogEvent event;
  final Region region;
  final EventRewardScopeConfig config;
  final RewardState baselineState;
  final EventCashflowResult cashflowResult;
  final Map<DecimalId, List<ShopExchangeBranch>> shopBranchesByCurrency;
  final Map<DecimalId, int> activeShopBranchIndexByCurrency;
  final bool hasSnapshotCurrencyBaseline;
  final QuestProfile? selectedQuestProfile;
}

/// Per-event Layer-3 reward baseline confirmations, mutually exclusive shop
/// branch choices, lottery starting box state, and cashflow preview inputs
/// (`03-MODULES.md` § P2.04).
final class EventRewardScopeConfig {
  EventRewardScopeConfig({
    Map<DecimalId, int> startingCurrencyBalances = const {},
    Map<DecimalId, int> startingShopPurchasedCounts = const {},
    Map<DecimalId, int> startingPointTotals = const {},
    Map<DecimalId, int> startingLotteryBoxIndexById = const {},
    Map<DecimalId, int> startingLotteryRemainingDrawsById = const {},
    Set<DecimalId> completedMissionIds = const {},
    Set<DecimalId> disabledShopIds = const {},
    Map<DecimalId, int> selectedShopBranchIndexByCurrency = const {},
    this.previewRuns = 1,
    this.previewStartingNaturalAp = 40,
    Map<AppleKind, int> previewSpendableApples = const {},
    this.previewQuestId,
  })  : startingCurrencyBalances =
            Map<DecimalId, int>.unmodifiable(startingCurrencyBalances),
        startingShopPurchasedCounts =
            Map<DecimalId, int>.unmodifiable(startingShopPurchasedCounts),
        startingPointTotals =
            Map<DecimalId, int>.unmodifiable(startingPointTotals),
        startingLotteryBoxIndexById =
            Map<DecimalId, int>.unmodifiable(startingLotteryBoxIndexById),
        startingLotteryRemainingDrawsById =
            Map<DecimalId, int>.unmodifiable(startingLotteryRemainingDrawsById),
        completedMissionIds = Set<DecimalId>.unmodifiable(completedMissionIds),
        disabledShopIds = Set<DecimalId>.unmodifiable(disabledShopIds),
        selectedShopBranchIndexByCurrency =
            Map<DecimalId, int>.unmodifiable(selectedShopBranchIndexByCurrency),
        previewSpendableApples =
            Map<AppleKind, int>.unmodifiable(previewSpendableApples);

  final Map<DecimalId, int> startingCurrencyBalances;
  final Map<DecimalId, int> startingShopPurchasedCounts;
  final Map<DecimalId, int> startingPointTotals;
  final Map<DecimalId, int> startingLotteryBoxIndexById;
  final Map<DecimalId, int> startingLotteryRemainingDrawsById;
  final Set<DecimalId> completedMissionIds;
  final Set<DecimalId> disabledShopIds;
  final Map<DecimalId, int> selectedShopBranchIndexByCurrency;
  final int previewRuns;
  final int previewStartingNaturalAp;
  final Map<AppleKind, int> previewSpendableApples;
  final DecimalId? previewQuestId;

  EventRewardScopeConfig copyWith({
    Map<DecimalId, int>? startingCurrencyBalances,
    Map<DecimalId, int>? startingShopPurchasedCounts,
    Map<DecimalId, int>? startingPointTotals,
    Map<DecimalId, int>? startingLotteryBoxIndexById,
    Map<DecimalId, int>? startingLotteryRemainingDrawsById,
    Set<DecimalId>? completedMissionIds,
    Set<DecimalId>? disabledShopIds,
    Map<DecimalId, int>? selectedShopBranchIndexByCurrency,
    int? previewRuns,
    int? previewStartingNaturalAp,
    Map<AppleKind, int>? previewSpendableApples,
    DecimalId? previewQuestId,
  }) {
    return EventRewardScopeConfig(
      startingCurrencyBalances:
          startingCurrencyBalances ?? this.startingCurrencyBalances,
      startingShopPurchasedCounts:
          startingShopPurchasedCounts ?? this.startingShopPurchasedCounts,
      startingPointTotals: startingPointTotals ?? this.startingPointTotals,
      startingLotteryBoxIndexById:
          startingLotteryBoxIndexById ?? this.startingLotteryBoxIndexById,
      startingLotteryRemainingDrawsById: startingLotteryRemainingDrawsById ??
          this.startingLotteryRemainingDrawsById,
      completedMissionIds: completedMissionIds ?? this.completedMissionIds,
      disabledShopIds: disabledShopIds ?? this.disabledShopIds,
      selectedShopBranchIndexByCurrency: selectedShopBranchIndexByCurrency ??
          this.selectedShopBranchIndexByCurrency,
      previewRuns: previewRuns ?? this.previewRuns,
      previewStartingNaturalAp:
          previewStartingNaturalAp ?? this.previewStartingNaturalAp,
      previewSpendableApples:
          previewSpendableApples ?? this.previewSpendableApples,
      previewQuestId: previewQuestId ?? this.previewQuestId,
    );
  }

  Map<String, Object?> toJson() => {
        'startingCurrencyBalances': {
          for (final e in startingCurrencyBalances.entries) e.key.value: e.value,
        },
        'startingShopPurchasedCounts': {
          for (final e in startingShopPurchasedCounts.entries)
            e.key.value: e.value,
        },
        'startingPointTotals': {
          for (final e in startingPointTotals.entries) e.key.value: e.value,
        },
        'startingLotteryBoxIndexById': {
          for (final e in startingLotteryBoxIndexById.entries)
            e.key.value: e.value,
        },
        'startingLotteryRemainingDrawsById': {
          for (final e in startingLotteryRemainingDrawsById.entries)
            e.key.value: e.value,
        },
        'completedMissionIds': [
          for (final id in completedMissionIds) id.value,
        ],
        'disabledShopIds': [for (final id in disabledShopIds) id.value],
        'selectedShopBranchIndexByCurrency': {
          for (final e in selectedShopBranchIndexByCurrency.entries)
            e.key.value: e.value,
        },
        'previewRuns': previewRuns,
        'previewStartingNaturalAp': previewStartingNaturalAp,
        'previewSpendableApples': {
          for (final e in previewSpendableApples.entries) e.key.code: e.value,
        },
        'previewQuestId': previewQuestId?.value,
      };

  factory EventRewardScopeConfig.fromJson(Map<String, Object?> json) {
    Map<DecimalId, int> readDecimalIntMap(Object? raw) {
      if (raw is! Map<Object?, Object?>) {
        return const {};
      }
      return {
        for (final e in raw.entries)
          if (e.value is num)
            DecimalId(e.key.toString()): (e.value! as num).toInt(),
      };
    }

    Set<DecimalId> readDecimalSet(Object? raw) {
      if (raw is! List<Object?>) {
        return const {};
      }
      return {for (final item in raw) DecimalId(item.toString())};
    }

    final apples = <AppleKind, int>{};
    final rawApples = json['previewSpendableApples'];
    if (rawApples is Map<Object?, Object?>) {
      for (final e in rawApples.entries) {
        final kind = AppleKind.fromCode(e.key.toString());
        if (kind != null && e.value is num) {
          apples[kind] = (e.value! as num).toInt();
        }
      }
    }

    final rawQuestId = json['previewQuestId'] as String?;
    return EventRewardScopeConfig(
      startingCurrencyBalances:
          readDecimalIntMap(json['startingCurrencyBalances']),
      startingShopPurchasedCounts:
          readDecimalIntMap(json['startingShopPurchasedCounts']),
      startingPointTotals: readDecimalIntMap(json['startingPointTotals']),
      startingLotteryBoxIndexById:
          readDecimalIntMap(json['startingLotteryBoxIndexById']),
      startingLotteryRemainingDrawsById:
          readDecimalIntMap(json['startingLotteryRemainingDrawsById']),
      completedMissionIds: readDecimalSet(json['completedMissionIds']),
      disabledShopIds: readDecimalSet(json['disabledShopIds']),
      selectedShopBranchIndexByCurrency:
          readDecimalIntMap(json['selectedShopBranchIndexByCurrency']),
      previewRuns: (json['previewRuns'] as num?)?.toInt() ?? 1,
      previewStartingNaturalAp:
          (json['previewStartingNaturalAp'] as num?)?.toInt() ?? 40,
      previewSpendableApples: apples,
      previewQuestId: rawQuestId == null || rawQuestId.isEmpty
          ? null
          : DecimalId(rawQuestId),
    );
  }
}

/// Per-account Layer-3 persisted event selection, CE drop bonuses, reversible
/// drop overrides, and P2.04 event reward / cashflow configuration
/// (`account_plan_revisions`, `plan_id = 'event_drop_scope'`).
///
/// Catalog updates NEVER auto-select newly added events, and Layer-2 snapshot
/// syncs NEVER overwrite user event selections or reversible drop corrections.
final class EventScopeState {
  EventScopeState({
    Set<DecimalId> selectedEventIds = const {},
    Map<DecimalId, List<ItemDropBonus>> bonusesByEventId = const {},
    Map<DecimalId, List<ItemDropBonus>> bonusesByQuestId = const {},
    Map<DecimalId, List<DropStatOverride>> overridesByQuestId = const {},
    Map<DecimalId, List<String>> approvedTemplatesByQuestId = const {},
    Map<DecimalId, EventRewardScopeConfig> rewardConfigsByEventId = const {},
    this.revision = 0,
  })  : selectedEventIds = Set<DecimalId>.unmodifiable(selectedEventIds),
        bonusesByEventId = Map<DecimalId, List<ItemDropBonus>>.unmodifiable({
          for (final e in bonusesByEventId.entries)
            e.key: List<ItemDropBonus>.unmodifiable(e.value),
        }),
        bonusesByQuestId = Map<DecimalId, List<ItemDropBonus>>.unmodifiable({
          for (final e in bonusesByQuestId.entries)
            e.key: List<ItemDropBonus>.unmodifiable(e.value),
        }),
        overridesByQuestId =
            Map<DecimalId, List<DropStatOverride>>.unmodifiable({
          for (final e in overridesByQuestId.entries)
            e.key: List<DropStatOverride>.unmodifiable(e.value),
        }),
        approvedTemplatesByQuestId =
            Map<DecimalId, List<String>>.unmodifiable({
          for (final e in approvedTemplatesByQuestId.entries)
            e.key: List<String>.unmodifiable(e.value),
        }),
        rewardConfigsByEventId =
            Map<DecimalId, EventRewardScopeConfig>.unmodifiable(
          rewardConfigsByEventId,
        );

  static const String planId = 'event_drop_scope';
  static const String ruleVersion = 'p2.04-v1';

  final Set<DecimalId> selectedEventIds;
  final Map<DecimalId, List<ItemDropBonus>> bonusesByEventId;
  final Map<DecimalId, List<ItemDropBonus>> bonusesByQuestId;
  final Map<DecimalId, List<DropStatOverride>> overridesByQuestId;
  final Map<DecimalId, List<String>> approvedTemplatesByQuestId;
  final Map<DecimalId, EventRewardScopeConfig> rewardConfigsByEventId;
  final int revision;

  int get totalOverrideCount => overridesByQuestId.values
      .fold<int>(0, (sum, list) => sum + list.length);

  EventRewardScopeConfig rewardConfigFor(DecimalId eventId) =>
      rewardConfigsByEventId[eventId] ?? EventRewardScopeConfig();

  EventScopeState copyWith({
    Set<DecimalId>? selectedEventIds,
    Map<DecimalId, List<ItemDropBonus>>? bonusesByEventId,
    Map<DecimalId, List<ItemDropBonus>>? bonusesByQuestId,
    Map<DecimalId, List<DropStatOverride>>? overridesByQuestId,
    Map<DecimalId, List<String>>? approvedTemplatesByQuestId,
    Map<DecimalId, EventRewardScopeConfig>? rewardConfigsByEventId,
    int? revision,
  }) {
    return EventScopeState(
      selectedEventIds: selectedEventIds ?? this.selectedEventIds,
      bonusesByEventId: bonusesByEventId ?? this.bonusesByEventId,
      bonusesByQuestId: bonusesByQuestId ?? this.bonusesByQuestId,
      overridesByQuestId: overridesByQuestId ?? this.overridesByQuestId,
      approvedTemplatesByQuestId:
          approvedTemplatesByQuestId ?? this.approvedTemplatesByQuestId,
      rewardConfigsByEventId:
          rewardConfigsByEventId ?? this.rewardConfigsByEventId,
      revision: revision ?? this.revision,
    );
  }

  String toInputsJson() => jsonEncode({
        'selectedEventIds': [for (final id in selectedEventIds) id.value],
        'bonusesByEventId': {
          for (final e in bonusesByEventId.entries)
            e.key.value: [for (final b in e.value) b.toJson()],
        },
        'bonusesByQuestId': {
          for (final e in bonusesByQuestId.entries)
            e.key.value: [for (final b in e.value) b.toJson()],
        },
        'overridesByQuestId': {
          for (final e in overridesByQuestId.entries)
            e.key.value: [for (final o in e.value) o.toJson()],
        },
        'approvedTemplatesByQuestId': {
          for (final e in approvedTemplatesByQuestId.entries)
            e.key.value: e.value,
        },
        'rewardConfigsByEventId': {
          for (final e in rewardConfigsByEventId.entries)
            e.key.value: e.value.toJson(),
        },
      });

  factory EventScopeState.fromInputsJson(
    String rawJson, {
    required int revision,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      return EventScopeState(revision: revision);
    }
    final map = Map<String, Object?>.from(decoded);
    final rawSelected =
        (map['selectedEventIds'] as List<Object?>?) ?? const [];

    Map<DecimalId, List<ItemDropBonus>> readBonusMap(Object? raw) {
      if (raw is! Map<Object?, Object?>) {
        return const {};
      }
      final out = <DecimalId, List<ItemDropBonus>>{};
      for (final entry in raw.entries) {
        if (entry.value is List<Object?>) {
          out[DecimalId(entry.key.toString())] = [
            for (final b in entry.value! as List<Object?>)
              ItemDropBonus.fromJson(
                Map<String, Object?>.from(b! as Map<Object?, Object?>),
              ),
          ];
        }
      }
      return out;
    }

    final overrides = <DecimalId, List<DropStatOverride>>{};
    final rawOverrides = map['overridesByQuestId'];
    if (rawOverrides is Map<Object?, Object?>) {
      for (final entry in rawOverrides.entries) {
        if (entry.value is List<Object?>) {
          overrides[DecimalId(entry.key.toString())] = [
            for (final o in entry.value! as List<Object?>)
              DropStatOverride.fromJson(
                Map<String, Object?>.from(o! as Map<Object?, Object?>),
              ),
          ];
        }
      }
    }

    final templates = <DecimalId, List<String>>{};
    final rawTemplates = map['approvedTemplatesByQuestId'];
    if (rawTemplates is Map<Object?, Object?>) {
      for (final entry in rawTemplates.entries) {
        if (entry.value is List<Object?>) {
          templates[DecimalId(entry.key.toString())] = [
            for (final id in entry.value! as List<Object?>) id.toString(),
          ];
        }
      }
    }

    final rewardConfigs = <DecimalId, EventRewardScopeConfig>{};
    final rawRewardConfigs = map['rewardConfigsByEventId'];
    if (rawRewardConfigs is Map<Object?, Object?>) {
      for (final entry in rawRewardConfigs.entries) {
        if (entry.value is Map<Object?, Object?>) {
          rewardConfigs[DecimalId(entry.key.toString())] =
              EventRewardScopeConfig.fromJson(
            Map<String, Object?>.from(entry.value! as Map<Object?, Object?>),
          );
        }
      }
    }

    return EventScopeState(
      selectedEventIds: {for (final id in rawSelected) DecimalId(id.toString())},
      bonusesByEventId: readBonusMap(map['bonusesByEventId']),
      bonusesByQuestId: readBonusMap(map['bonusesByQuestId']),
      overridesByQuestId: overrides,
      approvedTemplatesByQuestId: templates,
      rewardConfigsByEventId: rewardConfigs,
      revision: revision,
    );
  }
}
