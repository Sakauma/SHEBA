// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_js_host/sheba_adapter_js_host.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Canonical FGO item ID for Chaldea Visionary Flame (梦火, `Items.lanternId`).
final DecimalId kDreamfireItemId = DecimalId('1000');

/// Projects read-only [DataCatalog] (`packages/game_data`) into decoupled
/// [BondCatalog] (`packages/bond`) without coupling the two packages.
BondCatalog mapCatalogToBondCatalog(DataCatalog catalog) {
  final List<BondServantCatalog> servants = <BondServantCatalog>[
    for (final CatalogServant s in catalog.servantsById.values)
      BondServantCatalog(
        svtId: s.svtId,
        collectionNo: s.collectionNo,
        name: s.name,
        rarity: s.rarity.clamp(0, 5),
        cost: s.cost < 0 ? 0 : s.cost,
        classId: s.classId,
        growthThresholds: s.bondThresholds,
        variants: <int, BondServantVariant>{
          4: BondServantVariant(
            form: 4,
            cost: s.cost < 0 ? 0 : s.cost,
            traits: s.traits,
          ),
        },
      ),
  ];

  final List<BondCraftEssenceCatalog> ces = <BondCraftEssenceCatalog>[
    for (final CatalogCraftEssence ce in catalog.craftEssencesById.values)
      BondCraftEssenceCatalog(
        ceId: ce.ceId,
        name: ce.name,
        cost: ce.cost < 0 ? 0 : ce.cost,
      ),
  ];

  return BondCatalog(
    dataVersion: catalog.metadata.dataVersion,
    servants: servants,
    craftEssences: ces,
  );
}

/// Builds P3.02 [CeRuleSpec] map from read-only [DataCatalog] CEs plus user
/// Layer-3 event-drop CE tags, recognizing canonical bond bonus CEs while
/// preserving non-bond event-drop CEs (`03-MODULES.md` § P3.02 item 3).
Map<DecimalId, CeRuleSpec> buildBondCeRuleMap(
  DataCatalog catalog, {
  Set<DecimalId> eventDropCeIds = const <DecimalId>{},
}) {
  final Map<DecimalId, CeRuleSpec> rules = <DecimalId, CeRuleSpec>{};
  for (final CatalogCraftEssence ce in catalog.craftEssencesById.values) {
    final String id = ce.ceId.value;
    final bool markedDrop = eventDropCeIds.contains(ce.ceId) ||
        ce.name.contains('掉落') ||
        ce.name.contains('活动加成');
    final int cost = ce.cost < 0 ? 0 : ce.cost;

    if (id == '9401760') {
      rules[ce.ceId] = CeRuleSpec(
        ceId: ce.ceId,
        name: ce.name,
        cost: cost,
        bondRatePercentNonMlb: 2,
        bondRatePercentMlb: 10,
        mutualExclusionGroup: 'chaldea_lunchtime',
      );
    } else if (id == '9403560') {
      rules[ce.ceId] = CeRuleSpec(
        ceId: ce.ceId,
        name: ce.name,
        cost: cost,
        bondRatePercentNonMlb: 1,
        bondRatePercentMlb: 5,
        mutualExclusionGroup: 'chaldea_teatime',
      );
    } else if (id == '9401200') {
      rules[ce.ceId] = CeRuleSpec(
        ceId: ce.ceId,
        name: ce.name,
        cost: cost,
        bondRatePercentNonMlb: 1,
        bondRatePercentMlb: 5,
        mutualExclusionGroup: 'chaldea_foumes',
      );
    } else if (id == '9400050') {
      rules[ce.ceId] = CeRuleSpec(
        ceId: ce.ceId,
        name: ce.name,
        cost: cost,
        bondFlatNonMlb: 50,
        bondFlatMlb: 50,
      );
    } else {
      rules[ce.ceId] = CeRuleSpec(
        ceId: ce.ceId,
        name: ce.name,
        cost: cost,
        isEventDropCe: markedDrop,
        dropBonusPerStackNonMlb: markedDrop ? 1 : 0,
        dropBonusPerStackMlb: markedDrop ? 2 : 0,
      );
    }
  }
  return Map<DecimalId, CeRuleSpec>.unmodifiable(rules);
}

/// Indexes owned craft essence multiset stock from [BondAccountInput].
Map<DecimalId, BondCraftEssenceStockInput> buildBondCeStockMap(
  BondAccountInput input,
) =>
    Map<DecimalId, BondCraftEssenceStockInput>.unmodifiable(
      <DecimalId, BondCraftEssenceStockInput>{
        for (final BondCraftEssenceStockInput stock in input.craftEssences)
          stock.ceId: stock,
      },
    );

/// Projects a Layer-2 [AccountSnapshotRecord] (`packages/account`) into
/// decoupled [BondAccountInput] (`packages/bond`) preserving shared bond,
/// real `exceedCount`, `DataPresence` missing states, Second Archive flags,
/// and real dreamfire inventory stock (`itemId = 1000`).
BondAccountInput mapSnapshotToBondInput({
  required AccountSnapshotRecord snapshot,
  required Region region,
}) {
  // Summarize owned card instances per svtId so multiple copies merge cleanly
  // into one shared bond group and storage status reflects whether ANY copy is
  // deployable outside Second Archive.
  final Map<DecimalId, ({int count, bool anyActive, bool anyGrand, int maxAsc})>
      svtInstances =
      <DecimalId, ({int count, bool anyActive, bool anyGrand, int maxAsc})>{};
  final Map<DecimalId, ({int mlb, int nonMlb})> ceCounts =
      <DecimalId, ({int mlb, int nonMlb})>{};

  for (final SnapshotOwnedCardEntry card in snapshot.ownedCards) {
    if (card.cardKind == OwnedCardKind.craftEssence) {
      if (card.inStorage) continue;
      final prev = ceCounts[card.svtId] ?? (mlb: 0, nonMlb: 0);
      final bool isMlb = card.limitCount >= 4;
      ceCounts[card.svtId] = (
        mlb: prev.mlb + (isMlb ? 1 : 0),
        nonMlb: prev.nonMlb + (isMlb ? 0 : 1),
      );
      continue;
    }

    final prev = svtInstances[card.svtId];
    final bool isActive = !card.inStorage;
    final int asc = card.limitCount >= 3
        ? 4
        : card.limitCount >= 1
            ? 2
            : 0;
    if (prev == null) {
      svtInstances[card.svtId] = (
        count: 1,
        anyActive: isActive,
        anyGrand: card.isGrand,
        maxAsc: asc,
      );
    } else {
      svtInstances[card.svtId] = (
        count: prev.count + 1,
        anyActive: prev.anyActive || isActive,
        anyGrand: prev.anyGrand || card.isGrand,
        maxAsc: asc > prev.maxAsc ? asc : prev.maxAsc,
      );
    }
  }

  DataPresence<int> dreamfireStock = const DataPresence<int>.missing();
  for (final SnapshotInventoryEntry item in snapshot.inventory) {
    if (item.itemId == kDreamfireItemId) {
      dreamfireStock = item.quantity;
      break;
    }
  }

  final List<BondAccountServantInput> servants = <BondAccountServantInput>[];
  for (final SnapshotBondEntry bond in snapshot.bonds) {
    if (bond.status != 2) {
      continue;
    }
    final inst = svtInstances[bond.svtId];
    final bool allInStorage = inst != null && !inst.anyActive;
    servants.add(
      BondAccountServantInput(
        bondGroupId: bond.bondGroupId,
        svtId: bond.svtId,
        points: bond.points,
        rank: bond.rank,
        exceedCount: bond.exceedCount,
        unlockedMaxRank: bond.unlockedMaxRank,
        unlockedRankSource: bond.unlockedRankSource,
        inStorage: allInStorage,
        isGrand: inst?.anyGrand ?? false,
        ascension: inst?.maxAsc ?? 4,
        instanceCount: inst?.count ?? 1,
        costumeIds: bond.costumeIds,
      ),
    );
  }

  final List<BondCraftEssenceStockInput> ceStocks = <BondCraftEssenceStockInput>[
    for (final MapEntry<DecimalId, ({int mlb, int nonMlb})> e
        in ceCounts.entries)
      BondCraftEssenceStockInput(
        ceId: e.key,
        mlbCount: e.value.mlb,
        nonMlbCount: e.value.nonMlb,
      ),
  ];

  return BondAccountInput(
    accountKey: snapshot.accountKey,
    region: region,
    snapshotId: snapshot.snapshotId,
    servants: servants,
    craftEssences: ceStocks,
    dreamfireStock: dreamfireStock,
  );
}

/// Bridges `JsBondClient` (`adapters/js_host` QuickJS worker) to pure-Dart
/// [BondEngineTransportPort] (`packages/bond`).
final class JsHostBondTransport implements BondEngineTransportPort {
  JsHostBondTransport(this._client);

  final JsBondClient _client;

  @override
  Future<Map<String, Object?>> executePlan({
    required Map<String, Object?> catalogJson,
    required Map<String, Object?> accountJson,
    required Map<String, Object?> configJson,
    required bool formalNoDreamfire,
    Duration? timeout,
  }) =>
      _client.planRaw(
        catalog: catalogJson,
        account: accountJson,
        config: configJson,
        enforceFormalNoDreamfire: formalNoDreamfire,
        timeout: timeout,
      );
}
