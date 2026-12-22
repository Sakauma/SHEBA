// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

DataCatalog _catalog() {
  final items = {
    for (final id in ['6501', '6502'])
      DecimalId(id): CatalogItem(
        itemId: DecimalId(id),
        name: '素材$id',
        category: 'material',
      ),
  };
  CatalogQuest quest(String qid, String eventId, String warId, {DateTime? opened, DateTime? closed}) =>
      CatalogQuest(
        questId: DecimalId(qid),
        warId: DecimalId(warId),
        eventId: DecimalId(eventId),
        name: '关卡$qid',
        apCost: 40,
        isRepeatableFree: true,
        openedAtUtc: opened,
        closedAtUtc: closed,
      );
  CatalogQuestDropStat stat(String qid) => CatalogQuestDropStat(
        questId: DecimalId(qid),
        runs: 100,
        items: {DecimalId('6501'): 100},
        groups: {DecimalId('6501'): const DataPresence<int>.present(100)},
        source: 'chaldea',
        sampleRegion: Region.cn,
        dataVersion: 'synthetic.p403',
        ruleVersion: 'v1',
      );
  final quests = {
    DecimalId('101'): quest('101', '1', '11'),
    DecimalId('102'): quest('102', '2', '12'),
    DecimalId('103'): quest('103', '3', '13'),
    DecimalId('104'): quest('104', '4', '14'),
    DecimalId('105'): quest('105', '5', '15'),
  };
  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: 'CN_p403',
      region: Region.cn,
      dataVersion: 'synthetic.p403',
      schemaVersion: 1,
      source: 'chaldea',
      fetchedAtUtc: DateTime.utc(2026, 12, 1),
      digest: 'synthetic',
      status: CatalogVersionStatus.active,
      byteSize: 1,
      fileDigests: const {},
    ),
    servantsById: const {},
    itemsById: items,
    eventsById: {
      DecimalId('1'): CatalogEvent(
        eventId: DecimalId('1'),
        name: '未来已确认有统计',
        warIds: [DecimalId('11')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2027, 1, 1),
            farmingEndUtc: DateTime.utc(2027, 1, 15),
          ),
        },
      ),
      DecimalId('2'): CatalogEvent(
        eventId: DecimalId('2'),
        name: '未来估算无统计',
        warIds: [DecimalId('12')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.estimatedFromJp,
            farmingStartUtc: DateTime.utc(2027, 2, 1),
            farmingEndUtc: DateTime.utc(2027, 2, 15),
          ),
        },
      ),
      DecimalId('3'): CatalogEvent(
        eventId: DecimalId('3'),
        name: '窗内估算无统计',
        warIds: [DecimalId('13')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.estimatedFromJp,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
          ),
        },
      ),
      DecimalId('4'): CatalogEvent(
        eventId: DecimalId('4'),
        name: '已结束活动',
        warIds: [DecimalId('14')],
        windowsByRegion: {
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 11, 1),
            farmingEndUtc: DateTime.utc(2026, 11, 15),
          ),
        },
      ),
      DecimalId('5'): CatalogEvent(
        eventId: DecimalId('5'),
        name: 'JP边界活动',
        warIds: [DecimalId('15')],
        windowsByRegion: {
          Region.jp: CatalogEventWindow(
            region: Region.jp,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
          ),
          Region.cn: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2027, 12, 1),
            farmingEndUtc: DateTime.utc(2027, 12, 15),
          ),
        },
      ),
    },
    questsById: quests,
    eventFreeDropsByQuestId: {
      DecimalId('101'): stat('101'),
      DecimalId('104'): stat('104'),
      DecimalId('105'): stat('105'),
    },
  );
}

void main() {
  group('P4.403 reason priority and second-level region boundaries', () {
    test('future confirmed with stats stays eligible; future/no-stats, active estimated/no-stats and ended reasons are distinct', () {
      final report = EventScopeFilter.resolve(
        catalog: _catalog(),
        region: Region.cn,
        selectedEventIds: {
          DecimalId('1'),
          DecimalId('2'),
          DecimalId('3'),
          DecimalId('4'),
        },
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 10),
      );
      expect(
        report.eligibleQuests.map((e) => e.quest.questId).toList(),
        <DecimalId>[DecimalId('101')],
      );
      expect(
        report.excludedEvents[DecimalId('2')],
        EventExclusionReason.outsideFarmingWindow,
      );
      expect(
        report.excludedEvents[DecimalId('3')],
        EventExclusionReason.futureSightWithoutStats,
      );
      expect(
        report.excludedEvents[DecimalId('4')],
        EventExclusionReason.outsideFarmingWindow,
      );
      expect(report.excludedQuests[DecimalId('102')], EventExclusionReason.futureSightWithoutStats);
      expect(report.excludedQuests[DecimalId('103')], EventExclusionReason.futureSightWithoutStats);
    });

    test('boundary second: exactly at farmingEnd is excluded, one second before is eligible in CN and JP', () {
      final catalog = _catalog();
      final cnBefore = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('5')},
        checkFarmingWindowAtUtc: DateTime.utc(2027, 12, 14, 23, 59, 59),
      );
      expect(cnBefore.eligibleQuests, hasLength(1));
      final cnAt = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('5')},
        checkFarmingWindowAtUtc: DateTime.utc(2027, 12, 15),
      );
      expect(cnAt.eligibleQuests, isEmpty);
      expect(cnAt.excludedEvents[DecimalId('5')], EventExclusionReason.outsideFarmingWindow);

      final jpBefore = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('5')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 14, 23, 59, 59),
      );
      expect(jpBefore.eligibleQuests, hasLength(1));
      expect(jpBefore.eligibleQuests.single.region, Region.jp);
      final jpAt = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.jp,
        selectedEventIds: {DecimalId('5')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 15),
      );
      expect(jpAt.eligibleQuests, isEmpty);
      expect(jpAt.excludedEvents[DecimalId('5')], EventExclusionReason.outsideFarmingWindow);

      final cnAtJpDate = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('5')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 10),
      );
      expect(cnAtJpDate.eligibleQuests, hasLength(1)); // CN's own 2027 window is future but has stats.
    });
  });
}
