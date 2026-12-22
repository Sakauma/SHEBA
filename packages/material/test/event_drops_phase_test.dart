// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:test/test.dart';

DataCatalog _catalog({
  required Region region,
  required bool includePhase2Stats,
}) {
  final phase1Runs = region == Region.jp ? 111 : 100;
  final stat1 = CatalogQuestDropStat(
    questId: DecimalId('910101'),
    runs: phase1Runs,
    items: {DecimalId('6501'): phase1Runs * 2},
    groups: {DecimalId('6501'): DataPresence<int>.present(phase1Runs)},
    source: 'chaldea',
    sampleRegion: region,
    dataVersion: 'synthetic.${region.code}',
    ruleVersion: 'chaldea-drop-v1',
    phase: 1,
  );
  final stat2 = CatalogQuestDropStat(
    questId: DecimalId('910101'),
    runs: 222,
    items: {DecimalId('6501'): 666, DecimalId('6502'): 444},
    groups: {DecimalId('6501'): const DataPresence<int>.present(222)},
    source: 'chaldea',
    sampleRegion: region,
    dataVersion: 'synthetic.${region.code}',
    ruleVersion: 'chaldea-drop-v1',
    phase: 2,
  );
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
    name: '未选活动90+',
    apCost: 40,
    isRepeatableFree: true,
    baseBond: 100,
  );
  final statUnselected = CatalogQuestDropStat(
    questId: DecimalId('910301'),
    runs: 80,
    items: {DecimalId('6501'): 160},
    groups: {DecimalId('6501'): const DataPresence<int>.present(80)},
    source: 'chaldea',
    sampleRegion: region,
    dataVersion: 'synthetic.${region.code}',
    ruleVersion: 'chaldea-drop-v1',
    phase: 1,
  );
  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: '${region.code}_synthetic.p2101',
      region: region,
      dataVersion: 'synthetic.${region.code}',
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
        name: '活动甲（阶段样本）',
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
        name: '活动乙（未来视无统计）',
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
        name: '活动丙（未勾选）',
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
      DecimalId('910101'): phase1,
      DecimalId('910201'): futureSight,
      DecimalId('910301'): unselected,
    },
    questVariants: [phase1, phase2, futureSight, unselected],
    eventFreeDropsByQuestId: {DecimalId('910301'): statUnselected},
    eventFreeDropsByQuestVariant: {
      phase1.variantKey: stat1,
      if (includePhase2Stats) phase2.variantKey: stat2,
    },
    eventFreeDropsByQuestPhase: {
      '910101#p1': stat1,
      if (includePhase2Stats) '910101#p2': stat2,
    },
  );
}

void main() {
  group('P2.101 EventDropEngine phase-aware admission', () {
    test('JP admits both phase variants with distinct AP/bond/drops/sample counts and no stage cross-use', () {
      final catalog = _catalog(region: Region.jp, includePhase2Stats: true);
      final resolution = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001'), DecimalId('8002')},
        checkFarmingWindowAtUtc: DateTime.utc(2025, 12, 10),
      );
      expect(resolution.eligibleQuestProfiles, hasLength(2));
      final p1 = resolution.eligibleQuestProfiles.singleWhere(
        (p) => p.phase == 1,
      );
      final p2 = resolution.eligibleQuestProfiles.singleWhere(
        (p) => p.phase == 2,
      );
      expect(p1.questId, DecimalId('910101'));
      expect(p2.questId, DecimalId('910101'));
      expect(p1.enemyVersion, 'v1');
      expect(p2.enemyVersion, 'v2');
      expect(p1.apCost, 40);
      expect(p2.apCost, 40);
      expect(p1.baseBond, 1318);
      expect(p2.baseBond, 915);
      expect(p1.dropStatProvenance.runs, 111);
      expect(p1.dropStatProvenance.sampleRegion, Region.jp);
      expect(
        p1.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
        RationalQuantity(2, 1),
      );
      expect(p1.effectiveRatesByItem.containsKey(DecimalId('6502')), isFalse);
      expect(p2.dropStatProvenance.runs, 222);
      expect(p2.dropStatProvenance.sampleRegion, Region.jp);
      expect(
        p2.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
        RationalQuantity(3, 1),
      );
      expect(
        p2.effectiveRatesByItem[DecimalId('6502')]!.effectivePerRun,
        RationalQuantity(2, 1),
      );
      expect(
        resolution.excludedEvents[DecimalId('8003')],
        EventExclusionReason.notSelected,
      );

      final jpExchangeOnly = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2025, 12, 18),
      );
      expect(jpExchangeOnly.eligibleQuestProfiles, isEmpty);
      final viewJp = jpExchangeOnly.eventViews.singleWhere(
        (v) => v.event.eventId == DecimalId('8001'),
      );
      expect(viewJp.isExchangeOnlyAtCheckTime, isTrue);
      expect(viewJp.isFarmableAtCheckTime, isFalse);
      expect(
        jpExchangeOnly.excludedEvents[DecimalId('8001')],
        EventExclusionReason.outsideFarmingWindow,
      );

      final jpBeforeWindow = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2024, 12, 10),
      );
      // A known future farming window is plannable before it opens.
      expect(jpBeforeWindow.eligibleQuestProfiles, isNotEmpty);
      expect(
        jpBeforeWindow.excludedEvents[DecimalId('8001')],
        isNot(EventExclusionReason.outsideFarmingWindow),
      );

      final phase1Override = EventDropEngine.createOverride(
        catalog: catalog,
        questId: DecimalId('910101'),
        itemId: DecimalId('6501'),
        phase: 1,
        enemyVersion: 'v1',
        editedTotalItems: 20,
        editedRuns: 5,
      );
      final phase2Override = EventDropEngine.createOverride(
        catalog: catalog,
        questId: DecimalId('910101'),
        itemId: DecimalId('6502'),
        phase: 2,
        enemyVersion: 'v2',
        editedTotalItems: 15,
        editedRuns: 5,
      );
      final overridden = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2025, 12, 10),
        overridesByQuestId: {
          DecimalId('910101'): [phase1Override, phase2Override],
        },
      );
      final overriddenP1 = overridden.eligibleQuestProfiles.singleWhere(
        (p) => p.phase == 1,
      );
      final overriddenP2 = overridden.eligibleQuestProfiles.singleWhere(
        (p) => p.phase == 2,
      );
      expect(
        overriddenP1.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
        RationalQuantity(4, 1),
      );
      expect(
        overriddenP1.effectiveRatesByItem.containsKey(DecimalId('6502')),
        isFalse,
      );
      expect(
        overriddenP2.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
        RationalQuantity(3, 1),
      );
      expect(
        overriddenP2.effectiveRatesByItem[DecimalId('6502')]!.effectivePerRun,
        RationalQuantity(3, 1),
      );
    });

    test('CN phase 2 without its own Chaldea stats is excluded instead of borrowing phase 1 or another region', () {
      final catalog = _catalog(region: Region.cn, includePhase2Stats: false);
      final resolution = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001'), DecimalId('8002')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 10),
      );
      expect(resolution.eligibleQuestProfiles, hasLength(1));
      final p1 = resolution.eligibleQuestProfiles.single;
      expect(p1.phase, 1);
      expect(p1.questId, DecimalId('910101'));
      expect(p1.questName, 'P1 90++');
      expect(p1.apCost, 40);
      expect(p1.baseBond, 1318);
      expect(p1.dropStatProvenance.runs, 100);
      expect(p1.dropStatProvenance.sampleRegion, Region.cn);
      expect(
        p1.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
        RationalQuantity(2, 1),
      );
      expect(p1.effectiveRatesByItem.containsKey(DecimalId('6502')), isFalse);

      final viewA = resolution.eventViews.singleWhere(
        (v) => v.event.eventId == DecimalId('8001'),
      );
      expect(viewA.quests, hasLength(2));
      final phase2Inspection = viewA.quests.singleWhere(
        (q) => q.quest.phase == 2,
      );
      expect(phase2Inspection.isEligible, isFalse);
      expect(
        phase2Inspection.exclusionReason,
        EventExclusionReason.noValidChaldeaStats,
      );
      expect(
        resolution.excludedEvents[DecimalId('8002')],
        EventExclusionReason.futureSightWithoutStats,
      );
      final viewB = resolution.eventViews.singleWhere(
        (v) => v.event.eventId == DecimalId('8002'),
      );
      expect(viewB.isFutureSightWithoutStats, isTrue);
      expect(
        viewB.quests.single.exclusionReason,
        EventExclusionReason.futureSightWithoutStats,
      );
      expect(
        resolution.excludedEvents[DecimalId('8003')],
        EventExclusionReason.notSelected,
      );
      final viewC = resolution.eventViews.singleWhere(
        (v) => v.event.eventId == DecimalId('8003'),
      );
      expect(
        viewC.quests.single.exclusionReason,
        EventExclusionReason.notSelected,
      );

      final cnAtJpDate = EventDropEngine.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001')},
        checkFarmingWindowAtUtc: DateTime.utc(2025, 12, 10),
      );
      // CN's own confirmed window is still in the future at that instant.
      expect(cnAtJpDate.eligibleQuestProfiles, isNotEmpty);
      expect(
        cnAtJpDate.excludedEvents[DecimalId('8001')],
        isNot(EventExclusionReason.outsideFarmingWindow),
      );

      expect(
        () => EventDropEngine.createOverride(
          catalog: catalog,
          questId: DecimalId('910101'),
          itemId: DecimalId('6501'),
          editedTotalItems: 10,
          editedRuns: 5,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'event_drops.ambiguous_quest_phase',
          ),
        ),
      );
      final override = EventDropEngine.createOverride(
        catalog: catalog,
        questId: DecimalId('910101'),
        itemId: DecimalId('6501'),
        phase: 1,
        enemyVersion: 'v1',
        editedTotalItems: 10,
        editedRuns: 5,
      );
      expect(override.originalRuns, 100);
      expect(override.originalTotalItems, 200);
    });
  });
}
