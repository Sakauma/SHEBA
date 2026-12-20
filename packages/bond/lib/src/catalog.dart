// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Canonical FGO servant IDs with special bond cap or rarity rules.
abstract final class BondConstants {
  static final DecimalId mashSvtId = DecimalId('800100');
  static final DecimalId angraSvtId = DecimalId('1100100');

  /// Standard unlocked bond cap before feeding Chaldea Visionary Flames.
  static const int standardBaseCap = 10;

  /// Mash Kyrielight's unlocked bond cap starts at 5 before story/exceed unlocks.
  static const int mashBaseCap = 5;

  /// Maximum possible FGO bond rank.
  static const int maxBondRank = 15;

  /// Default upstream bond bonus rate cap (`engine.js` `catalog.rateCap`).
  static const int defaultRateCap = 5000;
}

/// Per-ascension / costume deployment profile for a catalog servant.
final class BondServantVariant {
  BondServantVariant({
    required this.form,
    required this.cost,
    List<int> traits = const <int>[],
    this.costumeId,
    this.cnOpensAtSec,
    this.name,
  }) : traits = List<int>.unmodifiable(traits);

  final int form;
  final int cost;
  final List<int> traits;
  final int? costumeId;
  final int? cnOpensAtSec;
  final String? name;

  Map<String, Object?> toEngineJson() => <String, Object?>{
        'cost': cost,
        'traits': traits,
        if (costumeId != null) 'costumeId': costumeId,
        if (cnOpensAtSec != null) 'cnOpensAt': cnOpensAtSec,
        if (name != null) 'name': name,
      };
}

/// Read-only catalog metadata required for bond cap, threshold, and engine
/// calculations, keyed strictly by stable [DecimalId] (never display names).
final class BondServantCatalog {
  BondServantCatalog({
    required this.svtId,
    DecimalId? bondGroupId,
    required this.collectionNo,
    required this.name,
    required this.rarity,
    required this.cost,
    this.classId = 0,
    required List<int> growthThresholds,
    Map<int, BondServantVariant> variants = const <int, BondServantVariant>{},
    Map<int, int> coinTableByRank = const <int, int>{},
  })  : bondGroupId = bondGroupId ?? svtId,
        growthThresholds = List<int>.unmodifiable(growthThresholds),
        variants = Map<int, BondServantVariant>.unmodifiable(variants),
        coinTableByRank = Map<int, int>.unmodifiable(coinTableByRank) {
    if (rarity < 0 || rarity > 5) {
      throw RangeError.range(rarity, 0, 5, 'rarity');
    }
    if (cost < 0) {
      throw RangeError.value(cost, 'cost', 'cost must be >= 0');
    }
  }

  final DecimalId svtId;
  final DecimalId bondGroupId;
  final int collectionNo;
  final String name;
  final int rarity;
  final int cost;
  final int classId;

  /// Cumulative bond point thresholds indexed by `rank - 1` (length 15 or 16,
  /// matching `engine.js`: `threshold(person, level) = level == 0 ? 0 : growth[level - 1]`).
  final List<int> growthThresholds;
  final Map<int, BondServantVariant> variants;

  /// Optional explicit servant coin payout by rank (`1..15`) for region/era precision.
  final Map<int, int> coinTableByRank;

  /// Effective rarity used for bond SQ rules (Angra Mainyu `1100100` is 0★;
  /// Mash `800100` is 4★).
  int get effectiveBondRarity {
    if (svtId == BondConstants.angraSvtId) {
      return 0;
    }
    if (svtId == BondConstants.mashSvtId) {
      return 4;
    }
    return rarity;
  }

  /// Base unlocked bond cap prior to `exceedCount` unlocks.
  int get baseUnlockedCap => svtId == BondConstants.mashSvtId
      ? BondConstants.mashBaseCap
      : BondConstants.standardBaseCap;

  /// Returns exact cumulative bond points required for [rank], or `null` when
  /// the catalog lacks threshold data for [rank]. Never guesses missing curves.
  int? thresholdForRank(int rank) {
    if (rank == 0) {
      return 0;
    }
    if (rank < 0 || rank > growthThresholds.length) {
      return null;
    }
    final int value = growthThresholds[rank - 1];
    return value >= 0 ? value : null;
  }

  /// Projects this catalog entry into the minimal JSON shape consumed by
  /// `Gulzar2000/fgo-bond-planner` (`engine.js`).
  Map<String, Object?> toEngineJson() {
    final int numericId = int.parse(svtId.value);
    final Map<String, Object?> variantMap = <String, Object?>{};
    if (variants.isNotEmpty) {
      for (final MapEntry<int, BondServantVariant> e in variants.entries) {
        variantMap['${e.key}'] = e.value.toEngineJson();
      }
    } else {
      variantMap['4'] = <String, Object?>{
        'cost': cost,
        'traits': const <int>[],
      };
    }
    return <String, Object?>{
      'id': numericId,
      'no': collectionNo,
      'name': name,
      'rarity': effectiveBondRarity,
      if (classId > 0) 'classId': classId,
      'growth': growthThresholds,
      'variants': variantMap,
    };
  }
}

/// Minimal read-only craft essence entry for `engine.js` projection.
final class BondCraftEssenceCatalog {
  BondCraftEssenceCatalog({
    required this.ceId,
    required this.name,
    required this.cost,
    this.identityId,
    this.cnReleased = true,
    Map<String, Object?> rawVariants = const <String, Object?>{},
  }) : rawVariants = Map<String, Object?>.unmodifiable(rawVariants);

  final DecimalId ceId;
  final String name;
  final int cost;
  final DecimalId? identityId;
  final bool cnReleased;
  final Map<String, Object?> rawVariants;

  Map<String, Object?> toEngineJson() => <String, Object?>{
        'id': int.parse(ceId.value),
        if (identityId != null) 'identity': int.parse(identityId!.value),
        'name': name,
        'cost': cost,
        'cn': cnReleased,
        'variants': rawVariants,
      };
}

/// Read-only bond catalog snapshot indexed by stable [DecimalId].
final class BondCatalog {
  BondCatalog({
    required this.dataVersion,
    required List<BondServantCatalog> servants,
    List<BondCraftEssenceCatalog> craftEssences =
        const <BondCraftEssenceCatalog>[],
    this.rateCap = BondConstants.defaultRateCap,
  })  : servantsById = Map<DecimalId, BondServantCatalog>.unmodifiable(
          <DecimalId, BondServantCatalog>{
            for (final BondServantCatalog s in servants) s.svtId: s,
          },
        ),
        craftEssencesById =
            Map<DecimalId, BondCraftEssenceCatalog>.unmodifiable(
          <DecimalId, BondCraftEssenceCatalog>{
            for (final BondCraftEssenceCatalog c in craftEssences) c.ceId: c,
          },
        );

  final String dataVersion;
  final Map<DecimalId, BondServantCatalog> servantsById;
  final Map<DecimalId, BondCraftEssenceCatalog> craftEssencesById;
  final int rateCap;

  Map<String, Object?> toEngineJson({Set<DecimalId>? onlyServantIds}) {
    final List<BondServantCatalog> selectedServants = <BondServantCatalog>[
      for (final BondServantCatalog s in servantsById.values)
        if (onlyServantIds == null || onlyServantIds.contains(s.svtId)) s,
    ]..sort((a, b) => a.svtId.compareTo(b.svtId));

    final List<BondCraftEssenceCatalog> ces = craftEssencesById.values.toList()
      ..sort((a, b) => a.ceId.compareTo(b.ceId));

    return <String, Object?>{
      'rateCap': rateCap,
      'servants': <Object?>[for (final s in selectedServants) s.toEngineJson()],
      'ces': <Object?>[for (final c in ces) c.toEngineJson()],
    };
  }
}

/// Decoupled input describing one servant's shared bond state projected from a
/// Layer-2 account snapshot (`packages/account` -> app mapper -> `packages/bond`).
final class BondAccountServantInput {
  BondAccountServantInput({
    required this.bondGroupId,
    required this.svtId,
    required this.points,
    required this.rank,
    required this.exceedCount,
    this.unlockedMaxRank = const DataPresence<int>.missing(),
    this.unlockedRankSource,
    this.inStorage = false,
    this.isGrand = false,
    this.ascension = 4,
    this.personalTargetRank,
    this.instanceCount = 1,
    List<int> costumeIds = const <int>[],
  }) : costumeIds = List<int>.unmodifiable(costumeIds) {
    if (personalTargetRank != null &&
        (personalTargetRank! < 1 ||
            personalTargetRank! > BondConstants.maxBondRank)) {
      throw RangeError.range(
        personalTargetRank!,
        1,
        BondConstants.maxBondRank,
        'personalTargetRank',
      );
    }
    if (instanceCount < 0) {
      throw RangeError.value(instanceCount, 'instanceCount', 'must be >= 0');
    }
  }

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final DataPresence<int> points;
  final DataPresence<int> rank;
  final DataPresence<int> exceedCount;
  final DataPresence<int> unlockedMaxRank;
  final String? unlockedRankSource;

  /// True when every owned copy of this servant sits in Second Archive.
  final bool inStorage;
  final bool isGrand;
  final int ascension;
  final int? personalTargetRank;
  final int instanceCount;
  final List<int> costumeIds;
}

/// Decoupled instance-aware CE stock entry projected from a Layer-2 snapshot.
final class BondCraftEssenceStockInput {
  const BondCraftEssenceStockInput({
    required this.ceId,
    required this.mlbCount,
    required this.nonMlbCount,
  });

  final DecimalId ceId;
  final int mlbCount;
  final int nonMlbCount;

  List<int> get engineLevels => <int>[
        if (nonMlbCount > 0) 0,
        if (mlbCount > 0) 1,
      ];
}

/// Decoupled account input for P3.01 bond resolution and planning.
final class BondAccountInput {
  BondAccountInput({
    required this.accountKey,
    required this.region,
    required this.snapshotId,
    required List<BondAccountServantInput> servants,
    List<BondCraftEssenceStockInput> craftEssences =
        const <BondCraftEssenceStockInput>[],
    this.dreamfireStock = const DataPresence<int>.missing(),
  })  : servants = List<BondAccountServantInput>.unmodifiable(servants),
        craftEssences =
            List<BondCraftEssenceStockInput>.unmodifiable(craftEssences);

  final AccountKey accountKey;
  final Region region;
  final String snapshotId;
  final List<BondAccountServantInput> servants;
  final List<BondCraftEssenceStockInput> craftEssences;

  /// Real Chaldea Visionary Flame (梦火) inventory count from snapshot.
  ///
  /// Strictly informational for formal mode (NEVER unlocks caps automatically);
  /// bounds advisory dreamfire recommendations when requested explicitly.
  final DataPresence<int> dreamfireStock;
}

/// Single-quest context supplied to formal bond planning or advisory simulation.
final class BondQuestContext {
  BondQuestContext({
    required this.questId,
    required this.apCost,
    required this.baseBond,
    required this.maxCost,
    this.grandMax = 0,
    this.singleRun = false,
    List<int> allowedClassIds = const <int>[],
    List<int> fieldTraits = const <int>[],
  })  : allowedClassIds = List<int>.unmodifiable(allowedClassIds),
        fieldTraits = List<int>.unmodifiable(fieldTraits) {
    if (apCost < 0) {
      throw RangeError.value(apCost, 'apCost', 'must be >= 0');
    }
    if (baseBond < 0) {
      throw RangeError.value(baseBond, 'baseBond', 'must be >= 0');
    }
    if (maxCost <= 0) {
      throw RangeError.value(maxCost, 'maxCost', 'must be > 0');
    }
  }

  final String questId;
  final int apCost;
  final int baseBond;
  final int maxCost;
  final int grandMax;
  final bool singleRun;
  final List<int> allowedClassIds;
  final List<int> fieldTraits;

  Map<String, Object?> toEngineJson() => <String, Object?>{
        'ap': apCost,
        'bond': baseBond,
        if (singleRun) 'singleRun': true,
        if (allowedClassIds.isNotEmpty) 'allowedClassIds': allowedClassIds,
        if (fieldTraits.isNotEmpty) 'field': fieldTraits,
        if (grandMax > 0) 'grand': true,
        if (grandMax > 0) 'grandMax': grandMax,
      };
}

/// Slot specification inside a candidate formation passed to `engine.js`.
final class BondFormationSlotSpec {
  const BondFormationSlotSpec({
    this.lockedServantId,
    this.isSupport = false,
    this.isGrand = false,
    this.ceKey,
    this.rewardCeKey,
    this.form,
  });

  final DecimalId? lockedServantId;
  final bool isSupport;
  final bool isGrand;
  final String? ceKey;
  final String? rewardCeKey;
  final int? form;

  /// Projects to a formal-mode slot with `allowFixed15: false` enforced.
  Map<String, Object?> toFormalEngineJson() => <String, Object?>{
        if (lockedServantId != null && !isSupport)
          'servant': int.parse(lockedServantId!.value),
        if (isSupport) 'support': true,
        if (isGrand) 'grand': true,
        if (ceKey != null) 'ce': ceKey,
        if (rewardCeKey != null) 'rewardCe': rewardCeKey,
        if (form != null) 'form': form,
        'allowFixed15': false,
      };
}
