// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'manifest.dart';

/// Evidence classification for regional event/banner timestamps.
enum TimeEvidenceKind {
  confirmed,
  estimatedFromJp,
  unknown,
}

/// Read-only servant metadata indexed by stable [svtId] (never display name).
final class CatalogServant {
  CatalogServant({
    required this.svtId,
    required this.collectionNo,
    required this.name,
    required this.rarity,
    required this.cost,
    required Set<Region> releasedRegions,
    List<int> bondThresholds = const [],
  })  : releasedRegions = Set<Region>.unmodifiable(releasedRegions),
        bondThresholds = List<int>.unmodifiable(bondThresholds);

  final DecimalId svtId;
  final int collectionNo;
  final String name;
  final int rarity;
  final int cost;
  final Set<Region> releasedRegions;
  final List<int> bondThresholds;

  bool isReleasedIn(Region region) => releasedRegions.contains(region);
}

/// Read-only item / material / currency catalog entry.
final class CatalogItem {
  const CatalogItem({
    required this.itemId,
    required this.name,
    required this.category,
  });

  final DecimalId itemId;
  final String name;
  final String category;
}

/// Regional farming window vs post-event shop exchange window.
final class CatalogEventWindow {
  const CatalogEventWindow({
    required this.region,
    required this.evidenceKind,
    this.farmingStartUtc,
    this.farmingEndUtc,
    this.shopCloseUtc,
  });

  final Region region;
  final TimeEvidenceKind evidenceKind;
  final DateTime? farmingStartUtc;
  final DateTime? farmingEndUtc;
  final DateTime? shopCloseUtc;

  /// True only while the quest farming period itself is active (never during
  /// post-event exchange-only periods).
  bool isFarmableAt(DateTime instantUtc) {
    final start = farmingStartUtc;
    final end = farmingEndUtc;
    if (start == null || end == null) {
      return false;
    }
    return !instantUtc.isBefore(start) && instantUtc.isBefore(end);
  }
}

/// Read-only event record separating CN and JP regional schedules.
final class CatalogEvent {
  CatalogEvent({
    required this.eventId,
    required this.name,
    required List<DecimalId> warIds,
    required Map<Region, CatalogEventWindow> windowsByRegion,
  })  : warIds = List<DecimalId>.unmodifiable(warIds),
        windowsByRegion =
            Map<Region, CatalogEventWindow>.unmodifiable(windowsByRegion);

  final DecimalId eventId;
  final String name;
  final List<DecimalId> warIds;
  final Map<Region, CatalogEventWindow> windowsByRegion;

  CatalogEventWindow? windowFor(Region region) => windowsByRegion[region];
}

/// Read-only quest metadata linked to a war and optional event.
final class CatalogQuest {
  const CatalogQuest({
    required this.questId,
    required this.warId,
    required this.name,
    required this.apCost,
    required this.isRepeatableFree,
    this.isRepeatRaid = false,
    this.eventId,
    this.hasNonApEntryCost = false,
    this.hasSharedRunCap = false,
    this.openedAtUtc,
    this.closedAtUtc,
  });

  final DecimalId questId;
  final DecimalId warId;
  final DecimalId? eventId;
  final String name;
  final int apCost;
  final bool isRepeatableFree;
  final bool isRepeatRaid;
  final bool hasNonApEntryCost;
  final bool hasSharedRunCap;
  final DateTime? openedAtUtc;
  final DateTime? closedAtUtc;

  bool get isRepeatable => isRepeatableFree || isRepeatRaid;
}

/// Chaldea-derived quest drop statistics preserving exact numerator/denominator
/// ratios and distinguishing explicit stack counts from missing stack counts.
final class CatalogQuestDropStat {
  CatalogQuestDropStat({
    required this.questId,
    required this.runs,
    required Map<DecimalId, int> items,
    required Map<DecimalId, DataPresence<int>> groups,
    required this.source,
    required this.dataVersion,
    required this.ruleVersion,
    this.sampleRegion,
  })  : items = Map<DecimalId, int>.unmodifiable(items),
        groups = Map<DecimalId, DataPresence<int>>.unmodifiable(groups);

  final DecimalId questId;
  final int runs;

  /// Total dropped item count across [runs] (`num * dropCount`).
  final Map<DecimalId, int> items;

  /// Total drop stack count across [runs]. Missing entries stay [DataMissing]
  /// and are NEVER silently coerced to [runs] (1.0 stack/run).
  final Map<DecimalId, DataPresence<int>> groups;

  final String source;
  final Region? sampleRegion;
  final String dataVersion;
  final String ruleVersion;

  bool get hasValidPositiveSamples => runs > 0 && source == 'chaldea';

  RationalQuantity basePerRun(DecimalId itemId) {
    if (runs <= 0) {
      return RationalQuantity(0, 1);
    }
    return RationalQuantity(items[itemId] ?? 0, runs);
  }

  DataPresence<RationalQuantity> groupsPerRun(DecimalId itemId) {
    final presence = groups[itemId];
    if (presence == null || presence.isMissing || runs <= 0) {
      return const DataPresence<RationalQuantity>.missing(
        reason: 'missing_group_stack_count',
      );
    }
    final count = presence.valueOrNull!;
    return DataPresence<RationalQuantity>.present(
      RationalQuantity(count, runs),
    );
  }
}

/// Versioned, immutable read-only game data catalog (`DataCatalog`).
final class DataCatalog {
  DataCatalog({
    required this.metadata,
    required Map<DecimalId, CatalogServant> servantsById,
    required Map<DecimalId, CatalogItem> itemsById,
    required Map<DecimalId, CatalogEvent> eventsById,
    required Map<DecimalId, CatalogQuest> questsById,
    required Map<DecimalId, CatalogQuestDropStat> eventFreeDropsByQuestId,
  })  : servantsById = Map<DecimalId, CatalogServant>.unmodifiable(servantsById),
        itemsById = Map<DecimalId, CatalogItem>.unmodifiable(itemsById),
        eventsById = Map<DecimalId, CatalogEvent>.unmodifiable(eventsById),
        questsById = Map<DecimalId, CatalogQuest>.unmodifiable(questsById),
        eventFreeDropsByQuestId =
            Map<DecimalId, CatalogQuestDropStat>.unmodifiable(
          eventFreeDropsByQuestId,
        );

  final DataCatalogMetadata metadata;
  final Map<DecimalId, CatalogServant> servantsById;
  final Map<DecimalId, CatalogItem> itemsById;
  final Map<DecimalId, CatalogEvent> eventsById;
  final Map<DecimalId, CatalogQuest> questsById;
  final Map<DecimalId, CatalogQuestDropStat> eventFreeDropsByQuestId;

  Region get region => metadata.region;
  String get dataVersion => metadata.dataVersion;

  CatalogServant? findServant(DecimalId svtId) => servantsById[svtId];
  CatalogItem? findItem(DecimalId itemId) => itemsById[itemId];
  CatalogEvent? findEvent(DecimalId eventId) => eventsById[eventId];
  CatalogQuest? findQuest(DecimalId questId) => questsById[questId];

  /// Validates required tables, referential integrity, non-negative drop stats,
  /// and executes a minimal-sample smoke lookup before any pointer swap.
  void validateIntegrity() {
    if (servantsById.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '游戏资料缺少从者目录，已拒绝切换',
        nextAction: '保留当前版本并重新检查更新',
        causeCode: 'catalog_empty_servants',
      );
    }
    if (itemsById.length < 2) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '游戏资料缺少基础道具目录，已拒绝切换',
        nextAction: '保留当前版本并重新检查更新',
        causeCode: 'catalog_insufficient_items',
      );
    }
    for (final quest in questsById.values) {
      if (quest.eventId != null && !eventsById.containsKey(quest.eventId)) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '关卡引用了不存在的活动记录，已拒绝切换',
          nextAction: '保留当前版本并等待上游资料修复',
          diagnosticDetail:
              'broken_event_ref: quest=${quest.questId} event=${quest.eventId}',
          causeCode: 'catalog_broken_event_ref',
        );
      }
      if (quest.apCost < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '关卡体力消耗无效，已拒绝切换',
          nextAction: '保留当前版本',
          diagnosticDetail: 'negative_ap: quest=${quest.questId}',
          causeCode: 'catalog_negative_ap',
        );
      }
    }
    for (final drop in eventFreeDropsByQuestId.values) {
      if (drop.runs < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '掉落统计样本数无效，已拒绝切换',
          nextAction: '保留当前版本',
          diagnosticDetail: 'negative_runs: quest=${drop.questId}',
          causeCode: 'catalog_negative_runs',
        );
      }
      for (final entry in drop.items.entries) {
        if (entry.value < 0) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '掉落统计数量为负，已拒绝切换',
            nextAction: '保留当前版本',
            diagnosticDetail:
                'negative_drop_count: quest=${drop.questId} item=${entry.key}',
            causeCode: 'catalog_negative_drop',
          );
        }
        if (!itemsById.containsKey(entry.key)) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '掉落统计引用了未知道具，已拒绝切换',
            nextAction: '保留当前版本并等待完整资料包',
            diagnosticDetail:
                'unknown_drop_item: quest=${drop.questId} item=${entry.key}',
            causeCode: 'catalog_unknown_drop_item',
          );
        }
      }
      for (final entry in drop.groups.entries) {
        final count = entry.value.valueOrNull;
        if (count != null && count < 0) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '掉落堆数统计为负，已拒绝切换',
            nextAction: '保留当前版本',
            diagnosticDetail:
                'negative_group_count: quest=${drop.questId} item=${entry.key}',
            causeCode: 'catalog_negative_group',
          );
        }
      }
    }

    // Minimal-sample smoke query.
    final firstServant = servantsById.values.first;
    if (findServant(firstServant.svtId) == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '资料索引样本核验未通过',
        nextAction: '保留当前版本',
        causeCode: 'catalog_sample_lookup_failed',
      );
    }
  }
}
