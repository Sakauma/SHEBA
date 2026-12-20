// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';

/// Card kind projection passed into [RosterViewBuilder] without coupling
/// `packages/game_data` to `packages/account`.
enum RosterCardKind {
  servant,
  craftEssence,
  unknown,
}

/// Inventory kind projection passed into [RosterViewBuilder].
enum RosterInventoryKind {
  item,
  svtCoin,
  mysticCode,
  unknown,
}

/// High-level category tabs shown in the desktop roster dex.
enum RosterCategory {
  servants('从者'),
  craftEssences('礼装'),
  commandCodes('纹章'),
  mysticCodes('御主礼装'),
  items('素材与道具');

  const RosterCategory(this.label);

  final String label;
}

/// Ownership / visibility filter applied across roster entries.
enum RosterOwnershipFilter {
  all('全部'),
  owned('已持有'),
  deployable('可编队'),
  inStorage('保管室'),
  unowned('未持有'),
  unknown('待图鉴映射');

  const RosterOwnershipFilter(this.label);

  final String label;
}

/// Decoupled single owned card instance projection (`userSvt` / `userSvtStorage`).
final class RosterOwnedCardInput {
  RosterOwnedCardInput({
    required this.instanceId,
    required this.cardId,
    required this.cardKind,
    this.inStorage = false,
    this.isLocked = false,
    this.isGrand = false,
    this.level = 1,
    this.ascension = 0,
    List<int> skillLevels = const [1, 0, 0],
    this.npLevel = 1,
    this.grailExceedCount = 0,
    this.hpFou = 0,
    this.atkFou = 0,
    List<int> appendLevels = const [],
    List<DecimalId?> commandCodeIds = const [],
    int? limitBreak,
  })  : skillLevels = List<int>.unmodifiable(skillLevels),
        appendLevels = List<int>.unmodifiable(appendLevels),
        commandCodeIds = List<DecimalId?>.unmodifiable(commandCodeIds),
        limitBreak = limitBreak ?? ascension;

  final DecimalId instanceId;
  final DecimalId cardId;
  final RosterCardKind cardKind;
  final bool inStorage;
  final bool isLocked;
  final bool isGrand;
  final int level;
  final int ascension;
  final List<int> skillLevels;
  final int npLevel;
  final int grailExceedCount;
  final int hpFou;
  final int atkFou;
  final List<int> appendLevels;
  final List<DecimalId?> commandCodeIds;
  final int limitBreak;

  bool get isMaxLimitBreak => limitBreak >= 4;
}

/// Decoupled shared bond fact projection per `svtId` / `bondGroupId`.
final class RosterBondInput {
  RosterBondInput({
    required this.bondGroupId,
    required this.svtId,
    required this.points,
    required this.rank,
    required this.exceedCount,
    required this.unlockedMaxRank,
    this.unlockedRankSource,
    List<int> costumeIds = const [],
  }) : costumeIds = List<int>.unmodifiable(costumeIds);

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final DataPresence<int> points;
  final DataPresence<int> rank;
  final DataPresence<int> exceedCount;
  final DataPresence<int> unlockedMaxRank;
  final String? unlockedRankSource;
  final List<int> costumeIds;
}

/// Decoupled inventory entry projection (`userItem` / coins / mystic codes).
final class RosterInventoryInput {
  const RosterInventoryInput({
    required this.itemId,
    required this.quantity,
    this.itemKind = RosterInventoryKind.item,
    this.relatedSvtId,
  });

  final DecimalId itemId;
  final DataPresence<int> quantity;
  final RosterInventoryKind itemKind;
  final DecimalId? relatedSvtId;
}

/// Decoupled immutable snapshot projection supplied to [RosterViewBuilder].
final class RosterAccountInput {
  RosterAccountInput({
    required this.accountKey,
    required this.region,
    this.snapshotId,
    this.snapshotDataVersion,
    List<RosterOwnedCardInput> ownedCards = const [],
    List<RosterBondInput> bonds = const [],
    List<RosterInventoryInput> inventory = const [],
    Map<DecimalId, DataPresence<int>> commandCodeCounts = const {},
  })  : ownedCards = List<RosterOwnedCardInput>.unmodifiable(ownedCards),
        bonds = List<RosterBondInput>.unmodifiable(bonds),
        inventory = List<RosterInventoryInput>.unmodifiable(inventory),
        commandCodeCounts = Map<DecimalId, DataPresence<int>>.unmodifiable(
          commandCodeCounts,
        );

  final AccountKey accountKey;
  final Region region;
  final String? snapshotId;
  final String? snapshotDataVersion;
  final List<RosterOwnedCardInput> ownedCards;
  final List<RosterBondInput> bonds;
  final List<RosterInventoryInput> inventory;
  final Map<DecimalId, DataPresence<int>> commandCodeCounts;
}

/// Single shared bond state attached once per `svtId` / `bondGroupId`, never
/// duplicated across multiple instances of the same servant.
final class RosterSharedBond {
  RosterSharedBond({
    required this.bondGroupId,
    required this.svtId,
    required this.points,
    required this.rank,
    required this.exceedCount,
    required this.unlockedMaxRank,
    this.unlockedRankSource,
    List<int> bondThresholds = const [],
    List<int> costumeIds = const [],
  })  : bondThresholds = List<int>.unmodifiable(bondThresholds),
        costumeIds = List<int>.unmodifiable(costumeIds);

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final DataPresence<int> points;
  final DataPresence<int> rank;
  final DataPresence<int> exceedCount;
  final DataPresence<int> unlockedMaxRank;
  final String? unlockedRankSource;
  final List<int> bondThresholds;
  final List<int> costumeIds;

  /// Remaining bond points to the next rank, or [DataMissing] if either exact
  /// points/rank or catalog curve thresholds are unavailable.
  DataPresence<int> get pointsToNextRank {
    final pts = points.valueOrNull;
    final rk = rank.valueOrNull;
    if (pts == null || rk == null) {
      return const DataPresence<int>.missing(reason: 'missing_bond_fact');
    }
    final nextIdx = rk + 1;
    if (nextIdx < 0 || nextIdx >= bondThresholds.length) {
      return const DataPresence<int>.missing(reason: 'missing_bond_curve');
    }
    return DataPresence<int>.present(math.max(0, bondThresholds[nextIdx] - pts));
  }
}

/// Joined servant roster entry preserving ALL instances separately while
/// holding a single shared [sharedBond] and separating deployable vs storage.
final class RosterServantEntry {
  RosterServantEntry({
    required this.svtId,
    required this.isReleasedInRegion,
    this.catalog,
    List<RosterOwnedCardInput> allInstances = const [],
    this.sharedBond,
    this.coinQuantity = const DataPresence<int>.missing(),
  })  : allInstances = List<RosterOwnedCardInput>.unmodifiable(allInstances),
        deployableInstances = List<RosterOwnedCardInput>.unmodifiable([
          for (final card in allInstances)
            if (!card.inStorage) card,
        ]),
        storageInstances = List<RosterOwnedCardInput>.unmodifiable([
          for (final card in allInstances)
            if (card.inStorage) card,
        ]);

  static const String unknownCatalogTag = '待图鉴映射';

  final DecimalId svtId;
  final CatalogServant? catalog;
  final bool isReleasedInRegion;
  final List<RosterOwnedCardInput> allInstances;

  /// Instances eligible for deployable formations (excludes `inStorage == true`).
  final List<RosterOwnedCardInput> deployableInstances;

  /// Instances residing in second archive (`inStorage == true`).
  final List<RosterOwnedCardInput> storageInstances;

  /// Shared bond bound strictly ONCE per servant species / bond group.
  final RosterSharedBond? sharedBond;
  final DataPresence<int> coinQuantity;

  bool get isUnknownCatalog => catalog == null;
  bool get isOwned => allInstances.isNotEmpty;
  bool get hasDeployable => deployableInstances.isNotEmpty;
  bool get hasStorage => storageInstances.isNotEmpty;

  int get collectionNo => catalog?.collectionNo ?? 0;
  int get rarity => catalog?.rarity ?? 0;
  int get classId => catalog?.classId ?? 0;
  int get cost => catalog?.cost ?? 0;
  String? get iconUrl => catalog?.iconUrl;

  String get displayName => catalog?.name ?? '$unknownCatalogTag (#${svtId.value})';

  int get maxLevel => allInstances.fold<int>(
        0,
        (best, item) => item.level > best ? item.level : best,
      );

  int get maxNpLevel => allInstances.fold<int>(
        0,
        (best, item) => item.npLevel > best ? item.npLevel : best,
      );

  int? get bondRankOrNull => sharedBond?.rank.valueOrNull;
}

/// Joined craft essence roster entry separating deployable vs storage copies.
final class RosterCraftEssenceEntry {
  RosterCraftEssenceEntry({
    required this.ceId,
    required this.isReleasedInRegion,
    this.catalog,
    List<RosterOwnedCardInput> allInstances = const [],
  })  : allInstances = List<RosterOwnedCardInput>.unmodifiable(allInstances),
        deployableInstances = List<RosterOwnedCardInput>.unmodifiable([
          for (final card in allInstances)
            if (!card.inStorage) card,
        ]),
        storageInstances = List<RosterOwnedCardInput>.unmodifiable([
          for (final card in allInstances)
            if (card.inStorage) card,
        ]);

  final DecimalId ceId;
  final CatalogCraftEssence? catalog;
  final bool isReleasedInRegion;
  final List<RosterOwnedCardInput> allInstances;
  final List<RosterOwnedCardInput> deployableInstances;
  final List<RosterOwnedCardInput> storageInstances;

  bool get isUnknownCatalog => catalog == null;
  bool get isOwned => allInstances.isNotEmpty;
  bool get hasDeployable => deployableInstances.isNotEmpty;
  bool get hasStorage => storageInstances.isNotEmpty;
  bool get hasMaxLimitBreak => allInstances.any((c) => c.isMaxLimitBreak);
  int get collectionNo => catalog?.collectionNo ?? 0;
  int get rarity => catalog?.rarity ?? 0;
  int get cost => catalog?.cost ?? 0;
  String? get iconUrl => catalog?.iconUrl;
  String get displayName =>
      catalog?.name ?? '${RosterServantEntry.unknownCatalogTag} (#${ceId.value})';
}

/// Joined command code entry showing equipped servant instances.
final class RosterCommandCodeEntry {
  RosterCommandCodeEntry({
    required this.ccId,
    required this.isReleasedInRegion,
    this.catalog,
    this.ownedCount = const DataPresence<int>.missing(),
    List<DecimalId> equippedOnInstanceIds = const [],
  }) : equippedOnInstanceIds =
            List<DecimalId>.unmodifiable(equippedOnInstanceIds);

  final DecimalId ccId;
  final CatalogCommandCode? catalog;
  final bool isReleasedInRegion;
  final DataPresence<int> ownedCount;
  final List<DecimalId> equippedOnInstanceIds;

  bool get isUnknownCatalog => catalog == null;
  bool get isOwned =>
      (ownedCount.valueOrNull ?? 0) > 0 || equippedOnInstanceIds.isNotEmpty;
  int get collectionNo => catalog?.collectionNo ?? 0;
  int get rarity => catalog?.rarity ?? 0;
  String? get iconUrl => catalog?.iconUrl;
  String get displayName =>
      catalog?.name ?? '${RosterServantEntry.unknownCatalogTag} (#${ccId.value})';
}

/// Joined mystic code entry.
final class RosterMysticCodeEntry {
  const RosterMysticCodeEntry({
    required this.mcId,
    required this.isReleasedInRegion,
    this.catalog,
    this.level = const DataPresence<int>.missing(),
  });

  final DecimalId mcId;
  final CatalogMysticCode? catalog;
  final bool isReleasedInRegion;
  final DataPresence<int> level;

  bool get isUnknownCatalog => catalog == null;
  bool get isOwned => (level.valueOrNull ?? 0) > 0;
  int get maxLevel => catalog?.maxLevel ?? 10;
  String? get iconUrl => catalog?.iconUrl;
  String get displayName =>
      catalog?.name ?? '${RosterServantEntry.unknownCatalogTag} (#${mcId.value})';
}

/// Joined item / material / coin entry preserving explicit `0` vs missing.
final class RosterItemEntry {
  const RosterItemEntry({
    required this.itemId,
    required this.quantity,
    required this.itemKind,
    this.catalog,
  });

  final DecimalId itemId;
  final CatalogItem? catalog;
  final DataPresence<int> quantity;
  final RosterInventoryKind itemKind;

  bool get isUnknownCatalog => catalog == null;
  bool get isOwned => (quantity.valueOrNull ?? 0) > 0;
  String get category => catalog?.category ?? itemKind.name;
  int get priority => catalog?.priority ?? 0;
  String? get iconUrl => catalog?.iconUrl;
  String get displayName =>
      catalog?.name ?? '${RosterServantEntry.unknownCatalogTag} (#${itemId.value})';
}

/// Immutable filter specification for fast client-side roster queries.
final class RosterFilter {
  const RosterFilter({
    this.query = '',
    this.ownership = RosterOwnershipFilter.all,
    this.rarity,
    this.classId,
    this.minNpLevel,
    this.minBondRank,
    this.minLevel,
    this.onlyReleasedInRegion = false,
    this.itemCategory,
  });

  final String query;
  final RosterOwnershipFilter ownership;
  final int? rarity;
  final int? classId;
  final int? minNpLevel;
  final int? minBondRank;
  final int? minLevel;
  final bool onlyReleasedInRegion;
  final String? itemCategory;

  RosterFilter copyWith({
    String? query,
    RosterOwnershipFilter? ownership,
    int? rarity,
    bool clearRarity = false,
    int? classId,
    bool clearClassId = false,
    int? minNpLevel,
    bool clearMinNpLevel = false,
    int? minBondRank,
    bool clearMinBondRank = false,
    int? minLevel,
    bool clearMinLevel = false,
    bool? onlyReleasedInRegion,
    String? itemCategory,
    bool clearItemCategory = false,
  }) {
    return RosterFilter(
      query: query ?? this.query,
      ownership: ownership ?? this.ownership,
      rarity: clearRarity ? null : (rarity ?? this.rarity),
      classId: clearClassId ? null : (classId ?? this.classId),
      minNpLevel: clearMinNpLevel ? null : (minNpLevel ?? this.minNpLevel),
      minBondRank: clearMinBondRank ? null : (minBondRank ?? this.minBondRank),
      minLevel: clearMinLevel ? null : (minLevel ?? this.minLevel),
      onlyReleasedInRegion: onlyReleasedInRegion ?? this.onlyReleasedInRegion,
      itemCategory:
          clearItemCategory ? null : (itemCategory ?? this.itemCategory),
    );
  }
}

/// Complete read-only joined roster view for a single `(region, catalogVersion,
/// snapshotId)` context.
final class RosterDataset {
  RosterDataset({
    required this.region,
    this.catalogVersion,
    this.snapshotId,
    List<RosterServantEntry> servants = const [],
    List<RosterCraftEssenceEntry> craftEssences = const [],
    List<RosterCommandCodeEntry> commandCodes = const [],
    List<RosterMysticCodeEntry> mysticCodes = const [],
    List<RosterItemEntry> items = const [],
  })  : servants = List<RosterServantEntry>.unmodifiable(servants),
        craftEssences = List<RosterCraftEssenceEntry>.unmodifiable(
          craftEssences,
        ),
        commandCodes = List<RosterCommandCodeEntry>.unmodifiable(commandCodes),
        mysticCodes = List<RosterMysticCodeEntry>.unmodifiable(mysticCodes),
        items = List<RosterItemEntry>.unmodifiable(items),
        servantsById = Map<DecimalId, RosterServantEntry>.unmodifiable({
          for (final entry in servants) entry.svtId: entry,
        }),
        craftEssencesById =
            Map<DecimalId, RosterCraftEssenceEntry>.unmodifiable({
          for (final entry in craftEssences) entry.ceId: entry,
        }),
        commandCodesById = Map<DecimalId, RosterCommandCodeEntry>.unmodifiable({
          for (final entry in commandCodes) entry.ccId: entry,
        }),
        mysticCodesById = Map<DecimalId, RosterMysticCodeEntry>.unmodifiable({
          for (final entry in mysticCodes) entry.mcId: entry,
        }),
        itemsById = Map<DecimalId, RosterItemEntry>.unmodifiable({
          for (final entry in items) entry.itemId: entry,
        });

  final Region region;
  final String? catalogVersion;
  final String? snapshotId;
  final List<RosterServantEntry> servants;
  final List<RosterCraftEssenceEntry> craftEssences;
  final List<RosterCommandCodeEntry> commandCodes;
  final List<RosterMysticCodeEntry> mysticCodes;
  final List<RosterItemEntry> items;

  final Map<DecimalId, RosterServantEntry> servantsById;
  final Map<DecimalId, RosterCraftEssenceEntry> craftEssencesById;
  final Map<DecimalId, RosterCommandCodeEntry> commandCodesById;
  final Map<DecimalId, RosterMysticCodeEntry> mysticCodesById;
  final Map<DecimalId, RosterItemEntry> itemsById;

  int get ownedServantSpeciesCount =>
      servants.where((entry) => entry.isOwned).length;
  int get totalServantInstanceCount =>
      servants.fold<int>(0, (sum, entry) => sum + entry.allInstances.length);
  int get deployableServantInstanceCount => servants.fold<int>(
        0,
        (sum, entry) => sum + entry.deployableInstances.length,
      );
  int get storageServantInstanceCount => servants.fold<int>(
        0,
        (sum, entry) => sum + entry.storageInstances.length,
      );

  int get unknownServantCount =>
      servants.where((entry) => entry.isUnknownCatalog).length;
  int get unknownCraftEssenceCount =>
      craftEssences.where((entry) => entry.isUnknownCatalog).length;
  int get unknownCommandCodeCount =>
      commandCodes.where((entry) => entry.isUnknownCatalog).length;
  int get unknownMysticCodeCount =>
      mysticCodes.where((entry) => entry.isUnknownCatalog).length;
  int get unknownItemCount =>
      items.where((entry) => entry.isUnknownCatalog).length;

  int get totalUnknownCount =>
      unknownServantCount +
      unknownCraftEssenceCount +
      unknownCommandCodeCount +
      unknownMysticCodeCount +
      unknownItemCount;

  /// Returns all deployable servant instances (strictly excluding `inStorage`)
  /// across the account.
  List<RosterOwnedCardInput> get deployableServantPool => [
        for (final entry in servants) ...entry.deployableInstances,
      ];

  /// Returns all deployable craft essence instances (strictly excluding
  /// `inStorage`) across the account.
  List<RosterOwnedCardInput> get deployableCraftEssencePool => [
        for (final entry in craftEssences) ...entry.deployableInstances,
      ];

  List<RosterServantEntry> filterServants(RosterFilter filter) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    return [
      for (final entry in servants)
        if (_matchesServant(entry, filter, normalizedQuery)) entry,
    ];
  }

  List<RosterCraftEssenceEntry> filterCraftEssences(RosterFilter filter) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    return [
      for (final entry in craftEssences)
        if (_matchesCraftEssence(entry, filter, normalizedQuery)) entry,
    ];
  }

  List<RosterCommandCodeEntry> filterCommandCodes(RosterFilter filter) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    return [
      for (final entry in commandCodes)
        if (_matchesCommandCode(entry, filter, normalizedQuery)) entry,
    ];
  }

  List<RosterMysticCodeEntry> filterMysticCodes(RosterFilter filter) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    return [
      for (final entry in mysticCodes)
        if (_matchesMysticCode(entry, filter, normalizedQuery)) entry,
    ];
  }

  List<RosterItemEntry> filterItems(RosterFilter filter) {
    final normalizedQuery = filter.query.trim().toLowerCase();
    return [
      for (final entry in items)
        if (_matchesItem(entry, filter, normalizedQuery)) entry,
    ];
  }

  static bool _matchesServant(
    RosterServantEntry entry,
    RosterFilter filter,
    String query,
  ) {
    if (filter.onlyReleasedInRegion &&
        !entry.isUnknownCatalog &&
        !entry.isReleasedInRegion) {
      return false;
    }
    switch (filter.ownership) {
      case RosterOwnershipFilter.all:
        break;
      case RosterOwnershipFilter.owned:
        if (!entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.deployable:
        if (!entry.hasDeployable) {
          return false;
        }
      case RosterOwnershipFilter.inStorage:
        if (!entry.hasStorage) {
          return false;
        }
      case RosterOwnershipFilter.unowned:
        if (entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.unknown:
        if (!entry.isUnknownCatalog) {
          return false;
        }
    }
    if (filter.rarity != null && entry.rarity != filter.rarity) {
      return false;
    }
    if (filter.classId != null && entry.classId != filter.classId) {
      return false;
    }
    if (filter.minNpLevel != null && entry.maxNpLevel < filter.minNpLevel!) {
      return false;
    }
    if (filter.minLevel != null && entry.maxLevel < filter.minLevel!) {
      return false;
    }
    if (filter.minBondRank != null) {
      final rank = entry.bondRankOrNull;
      if (rank == null || rank < filter.minBondRank!) {
        return false;
      }
    }
    if (query.isNotEmpty) {
      final matchesName = entry.displayName.toLowerCase().contains(query);
      final matchesId = entry.svtId.value.contains(query);
      final matchesNo =
          entry.collectionNo > 0 && entry.collectionNo.toString() == query;
      final matchesClass =
          CatalogClassLabels.labelFor(entry.classId).toLowerCase().contains(query);
      if (!matchesName && !matchesId && !matchesNo && !matchesClass) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesCraftEssence(
    RosterCraftEssenceEntry entry,
    RosterFilter filter,
    String query,
  ) {
    if (filter.onlyReleasedInRegion &&
        !entry.isUnknownCatalog &&
        !entry.isReleasedInRegion) {
      return false;
    }
    switch (filter.ownership) {
      case RosterOwnershipFilter.all:
        break;
      case RosterOwnershipFilter.owned:
        if (!entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.deployable:
        if (!entry.hasDeployable) {
          return false;
        }
      case RosterOwnershipFilter.inStorage:
        if (!entry.hasStorage) {
          return false;
        }
      case RosterOwnershipFilter.unowned:
        if (entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.unknown:
        if (!entry.isUnknownCatalog) {
          return false;
        }
    }
    if (filter.rarity != null && entry.rarity != filter.rarity) {
      return false;
    }
    if (query.isNotEmpty) {
      final matchesName = entry.displayName.toLowerCase().contains(query);
      final matchesId = entry.ceId.value.contains(query);
      final matchesNo =
          entry.collectionNo > 0 && entry.collectionNo.toString() == query;
      if (!matchesName && !matchesId && !matchesNo) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesCommandCode(
    RosterCommandCodeEntry entry,
    RosterFilter filter,
    String query,
  ) {
    if (filter.onlyReleasedInRegion &&
        !entry.isUnknownCatalog &&
        !entry.isReleasedInRegion) {
      return false;
    }
    switch (filter.ownership) {
      case RosterOwnershipFilter.all:
        break;
      case RosterOwnershipFilter.owned:
      case RosterOwnershipFilter.deployable:
        if (!entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.inStorage:
        return false;
      case RosterOwnershipFilter.unowned:
        if (entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.unknown:
        if (!entry.isUnknownCatalog) {
          return false;
        }
    }
    if (filter.rarity != null && entry.rarity != filter.rarity) {
      return false;
    }
    if (query.isNotEmpty) {
      final matchesName = entry.displayName.toLowerCase().contains(query);
      final matchesId = entry.ccId.value.contains(query);
      final matchesNo =
          entry.collectionNo > 0 && entry.collectionNo.toString() == query;
      if (!matchesName && !matchesId && !matchesNo) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesMysticCode(
    RosterMysticCodeEntry entry,
    RosterFilter filter,
    String query,
  ) {
    if (filter.onlyReleasedInRegion &&
        !entry.isUnknownCatalog &&
        !entry.isReleasedInRegion) {
      return false;
    }
    switch (filter.ownership) {
      case RosterOwnershipFilter.all:
        break;
      case RosterOwnershipFilter.owned:
      case RosterOwnershipFilter.deployable:
        if (!entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.inStorage:
        return false;
      case RosterOwnershipFilter.unowned:
        if (entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.unknown:
        if (!entry.isUnknownCatalog) {
          return false;
        }
    }
    if (query.isNotEmpty) {
      final matchesName = entry.displayName.toLowerCase().contains(query);
      final matchesId = entry.mcId.value.contains(query);
      if (!matchesName && !matchesId) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesItem(
    RosterItemEntry entry,
    RosterFilter filter,
    String query,
  ) {
    switch (filter.ownership) {
      case RosterOwnershipFilter.all:
        break;
      case RosterOwnershipFilter.owned:
      case RosterOwnershipFilter.deployable:
        if (!entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.inStorage:
        return false;
      case RosterOwnershipFilter.unowned:
        if (entry.isOwned) {
          return false;
        }
      case RosterOwnershipFilter.unknown:
        if (!entry.isUnknownCatalog) {
          return false;
        }
    }
    if (filter.itemCategory != null &&
        filter.itemCategory!.isNotEmpty &&
        entry.category != filter.itemCategory) {
      return false;
    }
    if (query.isNotEmpty) {
      final matchesName = entry.displayName.toLowerCase().contains(query);
      final matchesId = entry.itemId.value.contains(query);
      if (!matchesName && !matchesId) {
        return false;
      }
    }
    return true;
  }
}

/// Pure offline joiner combining read-only [DataCatalog] and read-only
/// [RosterAccountInput] strictly by stable [DecimalId] (never display names).
abstract final class RosterViewBuilder {
  static RosterDataset build({
    required Region region,
    DataCatalog? catalog,
    RosterAccountInput? account,
  }) {
    final servantInstancesById = <DecimalId, List<RosterOwnedCardInput>>{};
    final ceInstancesById = <DecimalId, List<RosterOwnedCardInput>>{};
    final ccEquippedInstances = <DecimalId, List<DecimalId>>{};

    if (account != null) {
      for (final card in account.ownedCards) {
        // Resolve by catalog ID first so upgraded catalogs immediately map
        // previously unknown card kinds cleanly.
        final isCatalogServant =
            catalog?.servantsById.containsKey(card.cardId) ?? false;
        final isCatalogCe =
            catalog?.craftEssencesById.containsKey(card.cardId) ?? false;

        if (isCatalogServant) {
          servantInstancesById.putIfAbsent(card.cardId, () => []).add(card);
        } else if (isCatalogCe) {
          ceInstancesById.putIfAbsent(card.cardId, () => []).add(card);
        } else if (card.cardKind == RosterCardKind.craftEssence) {
          ceInstancesById.putIfAbsent(card.cardId, () => []).add(card);
        } else {
          // Servants and unmapped unknown cards stay visible as `待图鉴映射`.
          servantInstancesById.putIfAbsent(card.cardId, () => []).add(card);
        }

        for (final ccId in card.commandCodeIds) {
          if (ccId != null) {
            ccEquippedInstances
                .putIfAbsent(ccId, () => [])
                .add(card.instanceId);
          }
        }
      }
    }

    // Index shared bonds strictly ONCE per svtId.
    final bondBySvtId = <DecimalId, RosterBondInput>{};
    if (account != null) {
      for (final bond in account.bonds) {
        bondBySvtId[bond.svtId] = bond;
      }
    }

    // Index inventory by itemId, separating mystic codes and servant coins
    // keyed by relatedSvtId while avoiding phantom synthetic unknown rows.
    final inventoryByItemId = <DecimalId, RosterInventoryInput>{};
    final mysticCodeLevels = <DecimalId, DataPresence<int>>{};
    final coinQtyBySvtId = <DecimalId, DataPresence<int>>{};
    if (account != null) {
      for (final inv in account.inventory) {
        final isCatalogMc =
            catalog?.mysticCodesById.containsKey(inv.itemId) ?? false;
        if (inv.itemKind == RosterInventoryKind.mysticCode || isCatalogMc) {
          mysticCodeLevels[inv.itemId] = inv.quantity;
        } else if (inv.itemKind == RosterInventoryKind.svtCoin &&
            inv.relatedSvtId != null) {
          final targetSvtId = inv.relatedSvtId!;
          coinQtyBySvtId[targetSvtId] = inv.quantity;
          final catSvt = catalog?.servantsById[targetSvtId];
          final canonicalCoinItemId = catSvt?.coinItemId;
          if (canonicalCoinItemId != null &&
              (catalog?.itemsById.containsKey(canonicalCoinItemId) ?? false)) {
            inventoryByItemId[canonicalCoinItemId] = RosterInventoryInput(
              itemId: canonicalCoinItemId,
              quantity: inv.quantity,
              itemKind: RosterInventoryKind.svtCoin,
              relatedSvtId: targetSvtId,
            );
          }
        } else {
          inventoryByItemId[inv.itemId] = inv;
        }
      }
    }

    // 1. Servants (catalog union snapshot servants union snapshot bonds/coins).
    final allSvtIds = <DecimalId>{
      ...?catalog?.servantsById.keys,
      ...servantInstancesById.keys,
      ...bondBySvtId.keys,
      ...coinQtyBySvtId.keys,
    };
    final servants = <RosterServantEntry>[];
    for (final svtId in allSvtIds) {
      final cat = catalog?.servantsById[svtId];
      final instances = List<RosterOwnedCardInput>.of(
        servantInstancesById[svtId] ?? const [],
      )..sort(_compareOwnedCards);
      final rawBond = bondBySvtId[svtId];
      final sharedBond = rawBond == null
          ? null
          : RosterSharedBond(
              bondGroupId: rawBond.bondGroupId,
              svtId: rawBond.svtId,
              points: rawBond.points,
              rank: rawBond.rank,
              exceedCount: rawBond.exceedCount,
              unlockedMaxRank: rawBond.unlockedMaxRank,
              unlockedRankSource: rawBond.unlockedRankSource,
              bondThresholds: cat?.bondThresholds ?? const [],
              costumeIds: rawBond.costumeIds,
            );
      final coinItemId = cat?.coinItemId;
      final coinQuantity = coinQtyBySvtId[svtId] ??
          (coinItemId != null && inventoryByItemId.containsKey(coinItemId)
              ? inventoryByItemId[coinItemId]!.quantity
              : const DataPresence<int>.missing());

      servants.add(
        RosterServantEntry(
          svtId: svtId,
          catalog: cat,
          isReleasedInRegion: cat?.isReleasedIn(region) ?? false,
          allInstances: instances,
          sharedBond: sharedBond,
          coinQuantity: coinQuantity,
        ),
      );
    }
    servants.sort(_compareServantEntries);

    // 2. Craft Essences.
    final allCeIds = <DecimalId>{
      ...?catalog?.craftEssencesById.keys,
      ...ceInstancesById.keys,
    };
    final craftEssences = <RosterCraftEssenceEntry>[];
    for (final ceId in allCeIds) {
      final cat = catalog?.craftEssencesById[ceId];
      final instances = List<RosterOwnedCardInput>.of(
        ceInstancesById[ceId] ?? const [],
      )..sort(_compareOwnedCards);
      craftEssences.add(
        RosterCraftEssenceEntry(
          ceId: ceId,
          catalog: cat,
          isReleasedInRegion: cat?.isReleasedIn(region) ?? false,
          allInstances: instances,
        ),
      );
    }
    craftEssences.sort(_compareCeEntries);

    // 3. Command Codes.
    final allCcIds = <DecimalId>{
      ...?catalog?.commandCodesById.keys,
      ...?account?.commandCodeCounts.keys,
      ...ccEquippedInstances.keys,
    };
    final commandCodes = <RosterCommandCodeEntry>[];
    for (final ccId in allCcIds) {
      final cat = catalog?.commandCodesById[ccId];
      final count = account?.commandCodeCounts[ccId] ??
          const DataPresence<int>.missing();
      commandCodes.add(
        RosterCommandCodeEntry(
          ccId: ccId,
          catalog: cat,
          isReleasedInRegion: cat?.isReleasedIn(region) ?? false,
          ownedCount: count,
          equippedOnInstanceIds: ccEquippedInstances[ccId] ?? const [],
        ),
      );
    }
    commandCodes.sort(_compareCcEntries);

    // 4. Mystic Codes.
    final allMcIds = <DecimalId>{
      ...?catalog?.mysticCodesById.keys,
      ...mysticCodeLevels.keys,
    };
    final mysticCodes = <RosterMysticCodeEntry>[];
    for (final mcId in allMcIds) {
      final cat = catalog?.mysticCodesById[mcId];
      mysticCodes.add(
        RosterMysticCodeEntry(
          mcId: mcId,
          catalog: cat,
          isReleasedInRegion: cat?.isReleasedIn(region) ?? false,
          level: mysticCodeLevels[mcId] ?? const DataPresence<int>.missing(),
        ),
      );
    }
    mysticCodes.sort((a, b) => _compareDecimalIdNumeric(a.mcId, b.mcId));

    // 5. Items / Materials / Coins.
    final allItemIds = <DecimalId>{
      ...?catalog?.itemsById.keys,
      ...inventoryByItemId.keys,
    };
    final items = <RosterItemEntry>[];
    for (final itemId in allItemIds) {
      final cat = catalog?.itemsById[itemId];
      final inv = inventoryByItemId[itemId];
      items.add(
        RosterItemEntry(
          itemId: itemId,
          catalog: cat,
          quantity: inv?.quantity ?? const DataPresence<int>.missing(),
          itemKind: inv?.itemKind ?? RosterInventoryKind.item,
        ),
      );
    }
    items.sort(_compareItemEntries);

    return RosterDataset(
      region: region,
      catalogVersion: catalog?.dataVersion,
      snapshotId: account?.snapshotId,
      servants: servants,
      craftEssences: craftEssences,
      commandCodes: commandCodes,
      mysticCodes: mysticCodes,
      items: items,
    );
  }

  static int _compareOwnedCards(
    RosterOwnedCardInput a,
    RosterOwnedCardInput b,
  ) {
    // Deployable first, then higher level, then stable instanceId.
    if (a.inStorage != b.inStorage) {
      return a.inStorage ? 1 : -1;
    }
    final byLv = b.level.compareTo(a.level);
    if (byLv != 0) {
      return byLv;
    }
    return _compareDecimalIdNumeric(a.instanceId, b.instanceId);
  }

  static int _compareServantEntries(
    RosterServantEntry a,
    RosterServantEntry b,
  ) {
    if (a.isUnknownCatalog != b.isUnknownCatalog) {
      return a.isUnknownCatalog ? 1 : -1;
    }
    final aHasNo = a.collectionNo > 0;
    final bHasNo = b.collectionNo > 0;
    if (aHasNo != bHasNo) {
      return aHasNo ? -1 : 1;
    }
    if (aHasNo && bHasNo) {
      final byNo = a.collectionNo.compareTo(b.collectionNo);
      if (byNo != 0) {
        return byNo;
      }
    }
    return _compareDecimalIdNumeric(a.svtId, b.svtId);
  }

  static int _compareCeEntries(
    RosterCraftEssenceEntry a,
    RosterCraftEssenceEntry b,
  ) {
    if (a.isUnknownCatalog != b.isUnknownCatalog) {
      return a.isUnknownCatalog ? 1 : -1;
    }
    final aHasNo = a.collectionNo > 0;
    final bHasNo = b.collectionNo > 0;
    if (aHasNo != bHasNo) {
      return aHasNo ? -1 : 1;
    }
    if (aHasNo && bHasNo) {
      final byNo = a.collectionNo.compareTo(b.collectionNo);
      if (byNo != 0) {
        return byNo;
      }
    }
    return _compareDecimalIdNumeric(a.ceId, b.ceId);
  }

  static int _compareCcEntries(
    RosterCommandCodeEntry a,
    RosterCommandCodeEntry b,
  ) {
    if (a.isUnknownCatalog != b.isUnknownCatalog) {
      return a.isUnknownCatalog ? 1 : -1;
    }
    final aHasNo = a.collectionNo > 0;
    final bHasNo = b.collectionNo > 0;
    if (aHasNo != bHasNo) {
      return aHasNo ? -1 : 1;
    }
    if (aHasNo && bHasNo) {
      final byNo = a.collectionNo.compareTo(b.collectionNo);
      if (byNo != 0) {
        return byNo;
      }
    }
    return _compareDecimalIdNumeric(a.ccId, b.ccId);
  }

  static int _compareItemEntries(RosterItemEntry a, RosterItemEntry b) {
    if (a.isUnknownCatalog != b.isUnknownCatalog) {
      return a.isUnknownCatalog ? 1 : -1;
    }
    final byPriority = b.priority.compareTo(a.priority);
    if (byPriority != 0) {
      return byPriority;
    }
    return _compareDecimalIdNumeric(a.itemId, b.itemId);
  }

  static int _compareDecimalIdNumeric(DecimalId a, DecimalId b) {
    if (a.value.length != b.value.length) {
      return a.value.length.compareTo(b.value.length);
    }
    return a.value.compareTo(b.value);
  }
}
