// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

DataCatalog _phaseCatalog() {
  final phase1 = CatalogQuest(
    questId: DecimalId('910101'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: 'P1 90++',
    apCost: 40,
    isRepeatableFree: true,
    phase: 1,
    enemyVersion: 'v1',
    baseBond: 1318,
  );
  final phase2 = CatalogQuest(
    questId: DecimalId('910101'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: 'P2 90++',
    apCost: 40,
    isRepeatableFree: true,
    phase: 2,
    enemyVersion: 'v2',
    baseBond: 915,
  );
  final noStats = CatalogQuest(
    questId: DecimalId('910102'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: '无统计',
    apCost: 40,
    isRepeatableFree: true,
  );
  final nonRepeatable = CatalogQuest(
    questId: DecimalId('910103'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: '一次性关卡',
    apCost: 40,
    isRepeatableFree: false,
  );
  final invalidAp = CatalogQuest(
    questId: DecimalId('910104'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: '零体力',
    apCost: 0,
    isRepeatableFree: true,
  );
  final closed = CatalogQuest(
    questId: DecimalId('910105'),
    warId: DecimalId('9101'),
    eventId: DecimalId('8001'),
    name: '已关闭关卡',
    apCost: 40,
    isRepeatableFree: true,
    closedAtUtc: DateTime.utc(2025, 1, 1),
  );
  final futureSight = CatalogQuest(
    questId: DecimalId('910201'),
    warId: DecimalId('9102'),
    eventId: DecimalId('8002'),
    name: '未来视无统计',
    apCost: 40,
    isRepeatableFree: true,
  );
  final unselected = CatalogQuest(
    questId: DecimalId('910301'),
    warId: DecimalId('9103'),
    eventId: DecimalId('8003'),
    name: '未选活动',
    apCost: 40,
    isRepeatableFree: true,
    baseBond: 100,
  );
  final stat1 = CatalogQuestDropStat(
    questId: DecimalId('910101'),
    runs: 120,
    items: {DecimalId('6501'): 240},
    groups: {DecimalId('6501'): const DataPresence<int>.present(120)},
    source: 'chaldea',
    sampleRegion: Region.cn,
    dataVersion: 'synthetic.p2101',
    ruleVersion: 'chaldea-drop-v1',
    phase: 1,
  );
  final statUnselected = CatalogQuestDropStat(
    questId: DecimalId('910301'),
    runs: 80,
    items: {DecimalId('6501'): 80},
    groups: {DecimalId('6501'): const DataPresence<int>.present(80)},
    source: 'chaldea',
    sampleRegion: Region.cn,
    dataVersion: 'synthetic.p2101',
    ruleVersion: 'chaldea-drop-v1',
    phase: 1,
  );
  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: 'CN_synthetic.p2101',
      region: Region.cn,
      dataVersion: 'synthetic.p2101',
      schemaVersion: 1,
      source: 'chaldea',
      fetchedAtUtc: DateTime.utc(2026, 12, 1),
      digest: 'synthetic',
      status: CatalogVersionStatus.active,
      byteSize: 1,
      fileDigests: const {},
    ),
    servantsById: {
      DecimalId('100100'): CatalogServant(
        svtId: DecimalId('100100'),
        collectionNo: 2,
        name: '合成从者',
        rarity: 5,
        cost: 16,
        releasedRegions: {Region.cn, Region.jp},
      ),
    },
    itemsById: {
      DecimalId('6501'): CatalogItem(
        itemId: DecimalId('6501'),
        name: '素材甲',
        category: 'material',
      ),
      DecimalId('6502'): CatalogItem(
        itemId: DecimalId('6502'),
        name: '素材乙',
        category: 'material',
      ),
    },
    eventsById: {
      DecimalId('8001'): CatalogEvent(
        eventId: DecimalId('8001'),
        name: '阶段活动',
        warIds: [DecimalId('9101')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
            shopCloseUtc: DateTime.utc(2026, 12, 22),
          ),
          Region.jp: CatalogEventWindow(
            region: Region.jp,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2025, 12, 1),
            farmingEndUtc: DateTime.utc(2025, 12, 15),
            shopCloseUtc: DateTime.utc(2025, 12, 22),
          ),
        },
      ),
      DecimalId('8002'): CatalogEvent(
        eventId: DecimalId('8002'),
        name: '未来视无统计',
        warIds: [DecimalId('9102')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.estimatedFromJp,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
            shopCloseUtc: DateTime.utc(2026, 12, 22),
          ),
        },
      ),
      DecimalId('8003'): CatalogEvent(
        eventId: DecimalId('8003'),
        name: '未勾选活动',
        warIds: [DecimalId('9103')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
            shopCloseUtc: DateTime.utc(2026, 12, 22),
          ),
        },
      ),
    },
    questsById: {
      for (final quest in [
        phase1,
        phase2,
        noStats,
        nonRepeatable,
        invalidAp,
        closed,
        futureSight,
        unselected,
      ])
        quest.questId: quest,
    },
    questVariants: [
      phase1,
      phase2,
      noStats,
      nonRepeatable,
      invalidAp,
      closed,
      futureSight,
      unselected,
    ],
    eventFreeDropsByQuestId: {DecimalId('910301'): statUnselected},
    eventFreeDropsByQuestVariant: {phase1.variantKey: stat1},
    eventFreeDropsByQuestPhase: {'910101#p1': stat1},
  );
}

void main() {
  group('P2.101 EventScopeFilter phase and region isolation', () {
    test('CN gates phase 2 without stats, does not reuse phase 1 drops, and reports every exclusion reason', () {
      final catalog = _phaseCatalog();
      final report = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001'), DecimalId('8002')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 10),
      );
      expect(report.eligibleQuests, hasLength(1));
      final eligible = report.eligibleQuests.single;
      expect(eligible.quest.phase, 1);
      expect(eligible.quest.baseBond, 1318);
      expect(eligible.quest.apCost, 40);
      expect(eligible.dropStat.runs, 120);
      expect(eligible.dropStat.phase, 1);
      expect(eligible.region, Region.cn);

      final phase2 = catalog.findQuestVariant(
        questId: DecimalId('910101'),
        phase: 2,
        enemyVersion: 'v2',
      )!;
      expect(
        report.excludedQuestVariants[phase2.variantKey],
        EventExclusionReason.noValidChaldeaStats,
      );
      expect(report.excludedQuests.containsKey(DecimalId('910101')), isFalse);
      expect(
        report.excludedQuests[DecimalId('910102')],
        EventExclusionReason.noValidChaldeaStats,
      );
      expect(
        report.excludedQuests[DecimalId('910103')],
        EventExclusionReason.notRepeatableQuest,
      );
      expect(
        report.excludedQuests[DecimalId('910104')],
        EventExclusionReason.invalidApCost,
      );
      expect(
        report.excludedQuests[DecimalId('910105')],
        EventExclusionReason.outsideFarmingWindow,
      );
      expect(
        report.excludedQuests[DecimalId('910201')],
        EventExclusionReason.futureSightWithoutStats,
      );
      expect(
        report.excludedEvents[DecimalId('8002')],
        EventExclusionReason.futureSightWithoutStats,
      );
      expect(
        report.excludedEvents[DecimalId('8003')],
        EventExclusionReason.notSelected,
      );
    });

    test('CN exchange-only and expired windows never admit candidates; JP uses JP window only', () {
      final catalog = _phaseCatalog();
      final exchangeOnly = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 18),
      );
      expect(exchangeOnly.eligibleQuests, isEmpty);
      expect(
        exchangeOnly.excludedEvents[DecimalId('8001')],
        EventExclusionReason.outsideFarmingWindow,
      );

      final expired = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 25),
      );
      expect(expired.eligibleQuests, isEmpty);
      expect(
        expired.excludedEvents[DecimalId('8001')],
        EventExclusionReason.outsideFarmingWindow,
      );

      final jpInside = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2025, 12, 10),
      );
      expect(jpInside.eligibleQuests, hasLength(1));
      expect(jpInside.eligibleQuests.single.region, Region.jp);
      expect(jpInside.eligibleQuests.single.window.region, Region.jp);
      expect(jpInside.eligibleQuests.single.quest.phase, 1);
      expect(
        jpInside.excludedQuestVariants[catalog
            .findQuestVariant(questId: DecimalId('910101'), phase: 2)!
            .variantKey],
        EventExclusionReason.noValidChaldeaStats,
      );

      final jpAtCnDate = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 10),
      );
      expect(jpAtCnDate.eligibleQuests, isEmpty);
      expect(
        jpAtCnDate.excludedEvents[DecimalId('8001')],
        EventExclusionReason.outsideFarmingWindow,
      );
    });
  });
}
