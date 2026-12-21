// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'manifest.dart';

/// Evidence classification for regional event/banner timestamps.
enum TimeEvidenceKind {
  confirmed,
  estimatedFromJp,
  unknown,
}

/// Pure presentation labels keyed by numeric FGO `classId` (never used as join
/// keys).
abstract final class CatalogClassLabels {
  static const Map<int, String> byClassId = <int, String>{
    1: 'Saber',
    2: 'Archer',
    3: 'Lancer',
    4: 'Rider',
    5: 'Caster',
    6: 'Assassin',
    7: 'Berserker',
    8: 'Shielder',
    9: 'Ruler',
    10: 'Alterego',
    11: 'Avenger',
    23: 'MoonCancer',
    25: 'Foreigner',
    28: 'Pretender',
    29: 'Beast',
    30: 'UnBeast',
  };

  static String labelFor(int classId) =>
      byClassId[classId] ?? (classId > 0 ? '职阶 #$classId' : '未知职阶');
}

/// Upgrade cost stage (ascension / skill / append skill / costume).
final class CatalogUpgradeStage {
  CatalogUpgradeStage({
    required Map<DecimalId, int> items,
    this.qp = 0,
  }) : items = Map<DecimalId, int>.unmodifiable(items);

  final Map<DecimalId, int> items;
  final int qp;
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
    this.classId = 0,
    this.maxLevel = 0,
    List<int> traits = const [],
    List<int> bondThresholds = const [],
    Map<int, CatalogUpgradeStage> ascensionMaterials = const {},
    Map<int, CatalogUpgradeStage> skillMaterials = const {},
    Map<int, CatalogUpgradeStage> appendSkillMaterials = const {},
    Map<DecimalId, CatalogUpgradeStage> costumeMaterials = const {},
    this.coinItemId,
    this.iconUrl,
  })  : releasedRegions = Set<Region>.unmodifiable(releasedRegions),
        traits = List<int>.unmodifiable(traits),
        bondThresholds = List<int>.unmodifiable(bondThresholds),
        ascensionMaterials = Map<int, CatalogUpgradeStage>.unmodifiable(
          ascensionMaterials,
        ),
        skillMaterials = Map<int, CatalogUpgradeStage>.unmodifiable(
          skillMaterials,
        ),
        appendSkillMaterials = Map<int, CatalogUpgradeStage>.unmodifiable(
          appendSkillMaterials,
        ),
        costumeMaterials = Map<DecimalId, CatalogUpgradeStage>.unmodifiable(
          costumeMaterials,
        );

  final DecimalId svtId;
  final int collectionNo;
  final String name;
  final int classId;
  final int rarity;
  final int cost;
  final int maxLevel;
  final Set<Region> releasedRegions;
  final List<int> traits;
  final List<int> bondThresholds;
  final Map<int, CatalogUpgradeStage> ascensionMaterials;
  final Map<int, CatalogUpgradeStage> skillMaterials;
  final Map<int, CatalogUpgradeStage> appendSkillMaterials;
  final Map<DecimalId, CatalogUpgradeStage> costumeMaterials;
  final DecimalId? coinItemId;
  final String? iconUrl;

  bool isReleasedIn(Region region) => releasedRegions.contains(region);
}

/// Read-only craft essence metadata indexed by stable [ceId].
final class CatalogCraftEssence {
  CatalogCraftEssence({
    required this.ceId,
    required this.collectionNo,
    required this.name,
    required this.rarity,
    required this.cost,
    required Set<Region> releasedRegions,
    this.maxLevel = 100,
    this.iconUrl,
  }) : releasedRegions = Set<Region>.unmodifiable(releasedRegions);

  final DecimalId ceId;
  final int collectionNo;
  final String name;
  final int rarity;
  final int cost;
  final int maxLevel;
  final Set<Region> releasedRegions;
  final String? iconUrl;

  bool isReleasedIn(Region region) => releasedRegions.contains(region);
}

/// Read-only command code metadata indexed by stable [ccId].
final class CatalogCommandCode {
  CatalogCommandCode({
    required this.ccId,
    required this.collectionNo,
    required this.name,
    required this.rarity,
    required Set<Region> releasedRegions,
    this.iconUrl,
  }) : releasedRegions = Set<Region>.unmodifiable(releasedRegions);

  final DecimalId ccId;
  final int collectionNo;
  final String name;
  final int rarity;
  final Set<Region> releasedRegions;
  final String? iconUrl;

  bool isReleasedIn(Region region) => releasedRegions.contains(region);
}

/// Read-only mystic code metadata indexed by stable [mcId].
final class CatalogMysticCode {
  CatalogMysticCode({
    required this.mcId,
    required this.name,
    required this.maxLevel,
    required Set<Region> releasedRegions,
    this.iconUrl,
  }) : releasedRegions = Set<Region>.unmodifiable(releasedRegions);

  final DecimalId mcId;
  final String name;
  final int maxLevel;
  final Set<Region> releasedRegions;
  final String? iconUrl;

  bool isReleasedIn(Region region) => releasedRegions.contains(region);
}

/// Single unlock/enhance square inside a [CatalogClassBoard].
final class CatalogClassBoardSquare {
  CatalogClassBoardSquare({
    required this.squareId,
    Map<DecimalId, int> lockItems = const {},
    Map<DecimalId, int> enhanceItems = const {},
    this.priority = 0,
  })  : lockItems = Map<DecimalId, int>.unmodifiable(lockItems),
        enhanceItems = Map<DecimalId, int>.unmodifiable(enhanceItems);

  final int squareId;
  final Map<DecimalId, int> lockItems;
  final Map<DecimalId, int> enhanceItems;
  final int priority;
}

/// Read-only class score board indexed by stable [boardId].
final class CatalogClassBoard {
  CatalogClassBoard({
    required this.boardId,
    required this.name,
    List<int> classIds = const [],
    List<CatalogClassBoardSquare> squares = const [],
    this.isGrand = false,
  })  : classIds = List<int>.unmodifiable(classIds),
        squares = List<CatalogClassBoardSquare>.unmodifiable(squares);

  final DecimalId boardId;
  final String name;
  final List<int> classIds;
  final List<CatalogClassBoardSquare> squares;
  final bool isGrand;
}

/// Read-only item / material / currency catalog entry.
final class CatalogItem {
  const CatalogItem({
    required this.itemId,
    required this.name,
    required this.category,
    this.priority = 0,
    this.iconUrl,
  });

  final DecimalId itemId;
  final String name;
  final String category;
  final int priority;
  final String? iconUrl;
}

/// Read-only war / chapter record indexed by stable [warId].
final class CatalogWar {
  CatalogWar({
    required this.warId,
    required this.name,
    this.eventId,
    List<DecimalId> questIds = const [],
  }) : questIds = List<DecimalId>.unmodifiable(questIds);

  final DecimalId warId;
  final String name;
  final DecimalId? eventId;
  final List<DecimalId> questIds;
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

  /// True during the post-event shop exchange period after farming has closed
  /// (`[farmingEndUtc, shopCloseUtc)`), when zero farming runs are allowed.
  bool isExchangeOnlyAt(DateTime instantUtc) {
    final end = farmingEndUtc;
    final shopClose = shopCloseUtc;
    if (end == null || shopClose == null) {
      return false;
    }
    return !instantUtc.isBefore(end) && instantUtc.isBefore(shopClose);
  }
}

/// Single redeemable item entry in an event shop (`CatalogEvent.shopEntries`).
final class CatalogEventShopEntry {
  CatalogEventShopEntry({
    required this.shopId,
    required this.name,
    required this.currencyItemId,
    required this.unitPrice,
    required this.limitNum,
    required Map<DecimalId, int> rewardItems,
  }) : rewardItems = Map<DecimalId, int>.unmodifiable(rewardItems);

  final DecimalId shopId;
  final String name;
  final DecimalId currencyItemId;
  final int unitPrice;
  final int limitNum;
  final Map<DecimalId, int> rewardItems;
}

/// Indivisible cumulative event point milestone (`CatalogEvent.pointMilestones`).
final class CatalogEventPointMilestone {
  CatalogEventPointMilestone({
    required this.pointItemId,
    required this.threshold,
    required Map<DecimalId, int> rewardItems,
    this.label,
  }) : rewardItems = Map<DecimalId, int>.unmodifiable(rewardItems);

  final DecimalId pointItemId;
  final int threshold;
  final Map<DecimalId, int> rewardItems;
  final String? label;
}

/// Event lottery box definition distinguishing finite boxes (`1..finiteBoxCount`)
/// from the optional unlimited repeating box (`> finiteBoxCount`).
final class CatalogEventLottery {
  CatalogEventLottery({
    required this.lotteryId,
    required this.name,
    required this.currencyItemId,
    required this.ticketCostPerDraw,
    required this.drawsPerBox,
    required Map<int, Map<DecimalId, int>> finiteBoxes,
    Map<DecimalId, int> repeatBoxItems = const {},
    this.limited = false,
    this.hasKnownIntraBoxDistribution = false,
  })  : finiteBoxes = Map<int, Map<DecimalId, int>>.unmodifiable({
          for (final entry in finiteBoxes.entries)
            entry.key: Map<DecimalId, int>.unmodifiable(entry.value),
        }),
        repeatBoxItems = Map<DecimalId, int>.unmodifiable(repeatBoxItems);

  final DecimalId lotteryId;
  final String name;
  final DecimalId currencyItemId;
  final int ticketCostPerDraw;
  final int drawsPerBox;

  /// Finite box reward tables keyed by 1-based box index (`1`, `2`, ..., `N`).
  final Map<int, Map<DecimalId, int>> finiteBoxes;

  /// Reward table for every repeating box strictly after [maxFiniteBoxIndex]
  /// when [limited] is `false`.
  final Map<DecimalId, int> repeatBoxItems;

  final bool limited;

  /// When `false`, intra-box item positions are unknown, so conservative
  /// accounting credits rewards/apples ONLY upon full box completion.
  final bool hasKnownIntraBoxDistribution;

  int get boxCost => ticketCostPerDraw * drawsPerBox;

  int get maxFiniteBoxIndex {
    if (finiteBoxes.isEmpty) {
      return 0;
    }
    var maxIdx = 0;
    for (final key in finiteBoxes.keys) {
      if (key > maxIdx) {
        maxIdx = key;
      }
    }
    return maxIdx;
  }

  /// Returns the reward table for 1-based [boxIndex], or `null` if [limited]
  /// and [boxIndex] exceeds [maxFiniteBoxIndex].
  Map<DecimalId, int>? rewardTableForBox(int boxIndex) {
    if (boxIndex < 1) {
      return null;
    }
    final finite = finiteBoxes[boxIndex];
    if (finite != null) {
      return finite;
    }
    if (!limited && boxIndex > maxFiniteBoxIndex && repeatBoxItems.isNotEmpty) {
      return repeatBoxItems;
    }
    return null;
  }
}

/// One-time event mission, first-clear, or tower-floor reward entry.
final class CatalogEventMission {
  CatalogEventMission({
    required this.missionId,
    required this.name,
    required Map<DecimalId, int> rewardItems,
    this.requiredProgress = 1,
    this.isOneTime = true,
    this.isTowerFloor = false,
  }) : rewardItems = Map<DecimalId, int>.unmodifiable(rewardItems);

  final DecimalId missionId;
  final String name;
  final int requiredProgress;
  final Map<DecimalId, int> rewardItems;
  final bool isOneTime;
  final bool isTowerFloor;
}

/// Read-only event record separating CN and JP regional schedules.
final class CatalogEvent {
  CatalogEvent({
    required this.eventId,
    required this.name,
    required List<DecimalId> warIds,
    required Map<Region, CatalogEventWindow> windowsByRegion,
    List<CatalogEventShopEntry> shopEntries = const [],
    List<CatalogEventPointMilestone> pointMilestones = const [],
    List<CatalogEventLottery> lotteries = const [],
    List<CatalogEventMission> missions = const [],
  })  : warIds = List<DecimalId>.unmodifiable(warIds),
        windowsByRegion =
            Map<Region, CatalogEventWindow>.unmodifiable(windowsByRegion),
        shopEntries = List<CatalogEventShopEntry>.unmodifiable(shopEntries),
        pointMilestones = List<CatalogEventPointMilestone>.unmodifiable(
          pointMilestones,
        ),
        lotteries = List<CatalogEventLottery>.unmodifiable(lotteries),
        missions = List<CatalogEventMission>.unmodifiable(missions);

  final DecimalId eventId;
  final String name;
  final List<DecimalId> warIds;
  final Map<Region, CatalogEventWindow> windowsByRegion;
  final List<CatalogEventShopEntry> shopEntries;
  final List<CatalogEventPointMilestone> pointMilestones;
  final List<CatalogEventLottery> lotteries;
  final List<CatalogEventMission> missions;

  bool get hasRewardsCatalog =>
      shopEntries.isNotEmpty ||
      pointMilestones.isNotEmpty ||
      lotteries.isNotEmpty ||
      missions.isNotEmpty;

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
    this.phase = 1,
    this.enemyVersion = 'default',
    this.baseBond = 0,
    this.runLimit,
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
  final int phase;
  final String enemyVersion;
  final int baseBond;
  final int? runLimit;

  bool get isRepeatable => isRepeatableFree || isRepeatRaid;

  /// Stable identity for one catalog quest phase/version variant.
  String get variantKey => '${questId.value}#p$phase#$enemyVersion';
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
    this.phase,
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

  /// Quest phase encoded by Chaldea `freeDrops` (`questId * 100 + phase`), or
  /// `null` for legacy phase-unqualified data.
  final int? phase;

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

/// Versioned, immutable read-only game data catalog (`DataCatalog`) indexed
/// exclusively by stable [DecimalId] / collection numbers (never display names).
final class DataCatalog {
  DataCatalog({
    required this.metadata,
    required Map<DecimalId, CatalogServant> servantsById,
    required Map<DecimalId, CatalogItem> itemsById,
    required Map<DecimalId, CatalogEvent> eventsById,
    required Map<DecimalId, CatalogQuest> questsById,
    required Map<DecimalId, CatalogQuestDropStat> eventFreeDropsByQuestId,
    Map<DecimalId, CatalogCraftEssence> craftEssencesById = const {},
    Map<DecimalId, CatalogCommandCode> commandCodesById = const {},
    Map<DecimalId, CatalogMysticCode> mysticCodesById = const {},
    Map<DecimalId, CatalogClassBoard> classBoardsById = const {},
    Map<DecimalId, CatalogWar> warsById = const {},
    List<CatalogQuest>? questVariants,
    Map<String, CatalogQuestDropStat> eventFreeDropsByQuestVariant = const {},
    Map<String, CatalogQuestDropStat> eventFreeDropsByQuestPhase = const {},
    List<String> questResolutionNotes = const [],
  })  : servantsById = Map<DecimalId, CatalogServant>.unmodifiable(servantsById),
        craftEssencesById = Map<DecimalId, CatalogCraftEssence>.unmodifiable(
          craftEssencesById,
        ),
        commandCodesById = Map<DecimalId, CatalogCommandCode>.unmodifiable(
          commandCodesById,
        ),
        mysticCodesById = Map<DecimalId, CatalogMysticCode>.unmodifiable(
          mysticCodesById,
        ),
        classBoardsById = Map<DecimalId, CatalogClassBoard>.unmodifiable(
          classBoardsById,
        ),
        itemsById = Map<DecimalId, CatalogItem>.unmodifiable(itemsById),
        warsById = Map<DecimalId, CatalogWar>.unmodifiable(warsById),
        eventsById = Map<DecimalId, CatalogEvent>.unmodifiable(eventsById),
        questsById = Map<DecimalId, CatalogQuest>.unmodifiable(questsById),
        questVariants = List<CatalogQuest>.unmodifiable(
          questVariants ?? questsById.values,
        ),
        eventFreeDropsByQuestId =
            Map<DecimalId, CatalogQuestDropStat>.unmodifiable(
          eventFreeDropsByQuestId,
        ),
        eventFreeDropsByQuestVariant = Map<String, CatalogQuestDropStat>
            .unmodifiable(eventFreeDropsByQuestVariant),
        eventFreeDropsByQuestPhase = Map<String, CatalogQuestDropStat>
            .unmodifiable(eventFreeDropsByQuestPhase),
        questResolutionNotes = List<String>.unmodifiable(questResolutionNotes),
        svtIdByCollectionNo = Map<int, DecimalId>.unmodifiable({
          for (final svt in servantsById.values)
            if (svt.collectionNo > 0) svt.collectionNo: svt.svtId,
        }),
        ceIdByCollectionNo = Map<int, DecimalId>.unmodifiable({
          for (final ce in craftEssencesById.values)
            if (ce.collectionNo > 0) ce.collectionNo: ce.ceId,
        }),
        ccIdByCollectionNo = Map<int, DecimalId>.unmodifiable({
          for (final cc in commandCodesById.values)
            if (cc.collectionNo > 0) cc.collectionNo: cc.ccId,
        }),
        questIdsByEventId = _buildQuestIdsByEvent(questsById),
        questIdsByWarId = _buildQuestIdsByWar(questsById);

  final DataCatalogMetadata metadata;
  final Map<DecimalId, CatalogServant> servantsById;
  final Map<DecimalId, CatalogCraftEssence> craftEssencesById;
  final Map<DecimalId, CatalogCommandCode> commandCodesById;
  final Map<DecimalId, CatalogMysticCode> mysticCodesById;
  final Map<DecimalId, CatalogClassBoard> classBoardsById;
  final Map<DecimalId, CatalogItem> itemsById;
  final Map<DecimalId, CatalogWar> warsById;
  final Map<DecimalId, CatalogEvent> eventsById;
  final Map<DecimalId, CatalogQuest> questsById;
  final List<CatalogQuest> questVariants;
  final Map<DecimalId, CatalogQuestDropStat> eventFreeDropsByQuestId;
  final Map<String, CatalogQuestDropStat> eventFreeDropsByQuestVariant;
  final Map<String, CatalogQuestDropStat> eventFreeDropsByQuestPhase;
  final List<String> questResolutionNotes;

  final Map<int, DecimalId> svtIdByCollectionNo;
  final Map<int, DecimalId> ceIdByCollectionNo;
  final Map<int, DecimalId> ccIdByCollectionNo;
  final Map<DecimalId, List<DecimalId>> questIdsByEventId;
  final Map<DecimalId, List<DecimalId>> questIdsByWarId;

  Region get region => metadata.region;
  String get dataVersion => metadata.dataVersion;

  CatalogServant? findServant(DecimalId svtId) => servantsById[svtId];

  CatalogServant? findServantByCollectionNo(int collectionNo) {
    final id = svtIdByCollectionNo[collectionNo];
    return id == null ? null : servantsById[id];
  }

  CatalogCraftEssence? findCraftEssence(DecimalId ceId) =>
      craftEssencesById[ceId];

  CatalogCraftEssence? findCraftEssenceByCollectionNo(int collectionNo) {
    final id = ceIdByCollectionNo[collectionNo];
    return id == null ? null : craftEssencesById[id];
  }

  CatalogCommandCode? findCommandCode(DecimalId ccId) => commandCodesById[ccId];

  CatalogMysticCode? findMysticCode(DecimalId mcId) => mysticCodesById[mcId];

  CatalogClassBoard? findClassBoard(DecimalId boardId) =>
      classBoardsById[boardId];

  CatalogClassBoard? findClassBoardForClassId(
    int classId, {
    bool grand = false,
  }) {
    for (final board in classBoardsById.values) {
      if (board.isGrand == grand && board.classIds.contains(classId)) {
        return board;
      }
    }
    return null;
  }

  CatalogItem? findItem(DecimalId itemId) => itemsById[itemId];
  CatalogWar? findWar(DecimalId warId) => warsById[warId];
  CatalogEvent? findEvent(DecimalId eventId) => eventsById[eventId];
  CatalogQuest? findQuest(DecimalId questId) => questsById[questId];

  CatalogQuest? findQuestVariant({
    required DecimalId questId,
    int? phase,
    String? enemyVersion,
  }) {
    for (final quest in questVariants) {
      if (quest.questId == questId &&
          (phase == null || quest.phase == phase) &&
          (enemyVersion == null || quest.enemyVersion == enemyVersion)) {
        return quest;
      }
    }
    return null;
  }

  CatalogQuestDropStat? dropStatForQuest(CatalogQuest quest) {
    final exact = eventFreeDropsByQuestVariant[quest.variantKey];
    if (exact != null) {
      return exact;
    }
    final byPhase =
        eventFreeDropsByQuestPhase['${quest.questId.value}#p${quest.phase}'];
    if (byPhase != null) {
      return byPhase;
    }
    final legacy = eventFreeDropsByQuestId[quest.questId];
    if (legacy == null) {
      return null;
    }
    if (legacy.phase != null) {
      return legacy.phase == quest.phase ? legacy : null;
    }
    final variantCount = questVariants
        .where((candidate) => candidate.questId == quest.questId)
        .length;
    return variantCount <= 1 ? legacy : null;
  }

  List<CatalogQuest> questsForEvent(DecimalId eventId) {
    final result = <CatalogQuest>[
      for (final quest in questVariants)
        if (quest.eventId == eventId) quest,
    ]..sort(_compareQuestVariants);
    return result;
  }

  List<CatalogQuest> questsForWar(DecimalId warId) {
    final result = <CatalogQuest>[
      for (final quest in questVariants)
        if (quest.warId == warId) quest,
    ]..sort(_compareQuestVariants);
    return result;
  }

  static int _compareQuestVariants(CatalogQuest a, CatalogQuest b) {
    final byId = a.questId.compareTo(b.questId);
    if (byId != 0) return byId;
    final byPhase = a.phase.compareTo(b.phase);
    if (byPhase != 0) return byPhase;
    return a.enemyVersion.compareTo(b.enemyVersion);
  }

  static Map<DecimalId, List<DecimalId>> _buildQuestIdsByEvent(
    Map<DecimalId, CatalogQuest> questsById,
  ) {
    final grouped = <DecimalId, List<DecimalId>>{};
    for (final quest in questsById.values) {
      final eventId = quest.eventId;
      if (eventId != null) {
        grouped.putIfAbsent(eventId, () => []).add(quest.questId);
      }
    }
    return Map<DecimalId, List<DecimalId>>.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<DecimalId>.unmodifiable(entry.value),
    });
  }

  static Map<DecimalId, List<DecimalId>> _buildQuestIdsByWar(
    Map<DecimalId, CatalogQuest> questsById,
  ) {
    final grouped = <DecimalId, List<DecimalId>>{};
    for (final quest in questsById.values) {
      grouped.putIfAbsent(quest.warId, () => []).add(quest.questId);
    }
    return Map<DecimalId, List<DecimalId>>.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<DecimalId>.unmodifiable(entry.value),
    });
  }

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
    for (final quest in questVariants) {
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
    final allDrops = <CatalogQuestDropStat>{
      ...eventFreeDropsByQuestId.values,
      ...eventFreeDropsByQuestVariant.values,
      ...eventFreeDropsByQuestPhase.values,
    };
    for (final drop in allDrops) {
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
