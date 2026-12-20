// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:test/test.dart';

DataCatalog _buildEventCatalog({
  String version = '2026.12.v1',
  bool includeNewEventD = false,
}) {
  final events = <DecimalId, CatalogEvent>{
    // Event A: confirmed CN farming window Dec 1..15, exchange-only Dec 15..22.
    DecimalId('8001'): CatalogEvent(
      eventId: DecimalId('8001'),
      name: '活动甲（有统计）',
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
    // Event B: CN Future Sight without Chaldea stats.
    DecimalId('8002'): CatalogEvent(
      eventId: DecimalId('8002'),
      name: '活动乙（无统计未来视）',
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
    // Event C: valid stats, NOT selected by user.
    DecimalId('8003'): CatalogEvent(
      eventId: DecimalId('8003'),
      name: '活动丙（未勾选有统计）',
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
    if (includeNewEventD)
      DecimalId('8004'): CatalogEvent(
        eventId: DecimalId('8004'),
        name: '活动丁（更新后新增）',
        warIds: [DecimalId('9104')],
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
  };

  final quests = <DecimalId, CatalogQuest>{
    DecimalId('910101'): CatalogQuest(
      questId: DecimalId('910101'),
      warId: DecimalId('9101'),
      eventId: DecimalId('8001'),
      name: '活动甲 90++',
      apCost: 40,
      isRepeatableFree: true,
      phase: 1,
      enemyVersion: 'v1',
      baseBond: 1318,
    ),
    // Stat-less sub-quest inside Event A -> must be excluded individually.
    DecimalId('910102'): CatalogQuest(
      questId: DecimalId('910102'),
      warId: DecimalId('9101'),
      eventId: DecimalId('8001'),
      name: '活动甲 无统计子关',
      apCost: 40,
      isRepeatableFree: true,
    ),
    DecimalId('910201'): CatalogQuest(
      questId: DecimalId('910201'),
      warId: DecimalId('9102'),
      eventId: DecimalId('8002'),
      name: '活动乙 90++',
      apCost: 40,
      isRepeatableFree: true,
    ),
    DecimalId('910301'): CatalogQuest(
      questId: DecimalId('910301'),
      warId: DecimalId('9103'),
      eventId: DecimalId('8003'),
      name: '活动丙 90++',
      apCost: 40,
      isRepeatableFree: true,
    ),
    if (includeNewEventD)
      DecimalId('910401'): CatalogQuest(
        questId: DecimalId('910401'),
        warId: DecimalId('9104'),
        eventId: DecimalId('8004'),
        name: '活动丁 90++',
        apCost: 40,
        isRepeatableFree: true,
      ),
  };

  final drops = <DecimalId, CatalogQuestDropStat>{
    DecimalId('910101'): CatalogQuestDropStat(
      questId: DecimalId('910101'),
      runs: 100,
      items: {
        DecimalId('6501'): 120, // direct ascension material: 1.2/run
        DecimalId('94001'): 5400, // event currency: 54/run
        DecimalId('94002'): 10000, // event point: 100/run
      },
      groups: {
        DecimalId('6501'): const DataPresence<int>.present(120),
        DecimalId('94001'): const DataPresence<int>.present(1800), // 18 stacks/run
        // 94002 intentionally omits stack counts -> must remain DataMissing.
        DecimalId('94002'): const DataPresence<int>.missing(
          reason: 'missing_group_stack_count',
        ),
      },
      source: 'chaldea',
      sampleRegion: Region.jp,
      dataVersion: version,
      ruleVersion: 'chaldea-drop-v1',
    ),
    DecimalId('910301'): CatalogQuestDropStat(
      questId: DecimalId('910301'),
      runs: 50,
      items: {DecimalId('6501'): 50},
      groups: {DecimalId('6501'): const DataPresence<int>.present(50)},
      source: 'chaldea',
      sampleRegion: Region.jp,
      dataVersion: version,
      ruleVersion: 'chaldea-drop-v1',
    ),
    if (includeNewEventD)
      DecimalId('910401'): CatalogQuestDropStat(
        questId: DecimalId('910401'),
        runs: 25,
        items: {DecimalId('6501'): 25},
        groups: {DecimalId('6501'): const DataPresence<int>.present(25)},
        source: 'chaldea',
        sampleRegion: Region.jp,
        dataVersion: version,
        ruleVersion: 'chaldea-drop-v1',
      ),
  };

  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: 'CN_$version',
      region: Region.cn,
      dataVersion: version,
      schemaVersion: 1,
      source: 'chaldea',
      fetchedAtUtc: DateTime.utc(2026, 12, 1),
      digest: 'digest_$version',
      status: CatalogVersionStatus.active,
      byteSize: 2048,
      fileDigests: const <String, String>{},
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
        name: '合成素材甲',
        category: 'material',
      ),
      DecimalId('94001'): CatalogItem(
        itemId: DecimalId('94001'),
        name: '活动货币甲',
        category: 'event',
      ),
      DecimalId('94002'): CatalogItem(
        itemId: DecimalId('94002'),
        name: '活动积分',
        category: 'eventPoint',
      ),
    },
    eventsById: events,
    questsById: quests,
    eventFreeDropsByQuestId: drops,
  );
}

void main() {
  group('P2.03 EventDropEngine', () {
    test(
      'enforces strict A/B/C eligibility gate, excludes stat-less sub-quests, and computes exact rational +k / +p% CE bonuses',
      () {
        final catalog = _buildEventCatalog();

        // Select A (has stats + 1 stat-less sub-quest) and B (no stats); leave C unselected.
        final resolution = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001'), DecimalId('8002')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
          bonusesByEventId: {
            DecimalId('8001'): [
              ItemDropBonus(
                itemId: DecimalId('94001'),
                mode: DropBonusMode.flatPerStack,
                amount: 1,
                sourceLabel: '活动礼装 +1',
              ),
              ItemDropBonus(
                itemId: DecimalId('94002'),
                mode: DropBonusMode.percentTotal,
                amount: 50,
                sourceLabel: '积分礼装 +50%',
              ),
            ],
          },
          approvedTemplatesByQuestId: {
            DecimalId('910101'): ['tpl-1'],
          },
        );

        // ONLY Event A's 910101 enters eligible candidates.
        expect(resolution.eligibleQuestProfiles, hasLength(1));
        final profile = resolution.eligibleQuestProfiles.single;
        expect(profile.questId, equals(DecimalId('910101')));
        expect(profile.eventId, equals(DecimalId('8001')));
        expect(profile.apCost, equals(40));
        expect(profile.baseBond, equals(1318));
        expect(profile.dropStatProvenance.runs, equals(100));
        expect(profile.dropStatProvenance.sampleRegion, equals(Region.jp));
        expect(profile.isReadyForJointSolver, isTrue);

        // Stat-less sub-quest of A excluded; Event B excluded; Event C excluded.
        expect(
          resolution.excludedQuests[DecimalId('910102')],
          equals(EventExclusionReason.noValidChaldeaStats),
        );
        expect(
          resolution.excludedEvents[DecimalId('8002')],
          equals(EventExclusionReason.futureSightWithoutStats),
        );
        expect(
          resolution.excludedEvents[DecimalId('8003')],
          equals(EventExclusionReason.notSelected),
        );

        // All 3 drop categories retained!
        expect(profile.effectiveRatesByItem.keys, hasLength(3));
        // 120 / 100 = 6/5 (material retained alongside event items).
        expect(
          profile.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
          equals(RationalQuantity(6, 5)),
        );
        // 5400 items / 100 runs + (1800 groups / 100 runs) * 1 = 54 + 18 = 72 exact!
        final currencyRate = profile.effectiveRatesByItem[DecimalId('94001')]!;
        expect(currencyRate.basePerRun, equals(RationalQuantity(54, 1)));
        expect(
          currencyRate.groupsPerRun.valueOrNull,
          equals(RationalQuantity(18, 1)),
        );
        expect(currencyRate.effectivePerRun, equals(RationalQuantity(72, 1)));
        expect(currencyRate.flatBonusDisabledMissingGroups, isFalse);

        // 10000 / 100 = 100 pts/run; +50% = 150 exact!
        final pointRate = profile.effectiveRatesByItem[DecimalId('94002')]!;
        expect(pointRate.basePerRun, equals(RationalQuantity(100, 1)));
        expect(pointRate.groupsPerRun.isMissing, isTrue);
        expect(pointRate.effectivePerRun, equals(RationalQuantity(150, 1)));

        // Changing CE bonus from +1 to +3 updates quest currency yield to 54 + 54 = 108.
        final boosted = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
          bonusesByEventId: {
            DecimalId('8001'): [
              ItemDropBonus(
                itemId: DecimalId('94001'),
                mode: DropBonusMode.flatPerStack,
                amount: 3,
              ),
            ],
          },
        );
        expect(
          boosted.eligibleQuestProfiles.single
              .effectiveRatesByItem[DecimalId('94001')]!
              .effectivePerRun,
          equals(RationalQuantity(108, 1)),
        );
      },
    );

    test(
      'disables flat +k bonus with explicit diagnostic when stack counts are missing (never treats item count as stack count)',
      () {
        final catalog = _buildEventCatalog();
        final resolution = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
          bonusesByEventId: {
            DecimalId('8001'): [
              ItemDropBonus(
                itemId: DecimalId('94002'),
                mode: DropBonusMode.flatPerStack,
                amount: 2,
              ),
            ],
          },
        );

        final pointRate = resolution.eligibleQuestProfiles.single
            .effectiveRatesByItem[DecimalId('94002')]!;
        expect(pointRate.flatBonusDisabledMissingGroups, isTrue);
        expect(
          pointRate.missingGroupsReason,
          equals('missing_group_stack_count'),
        );
        // Must stay at base 100/1 (never 100 + 2*100 or 100 + 2*1).
        expect(pointRate.effectivePerRun, equals(RationalQuantity(100, 1)));
      },
    );

    test(
      'supports reversible drop overrides on Chaldea-recorded quests, reverts cleanly, and rejects overrides on unrecorded quests',
      () {
        final catalog = _buildEventCatalog();

        // Reject creating an override on stat-less sub-quest 910102.
        expect(
          () => EventDropEngine.createOverride(
            catalog: catalog,
            questId: DecimalId('910102'),
            itemId: DecimalId('6501'),
            editedTotalItems: 50,
            editedRuns: 50,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'event_drops.cannot_override_unrecorded_quest',
            ),
          ),
        );

        // Reject creating an override for an item not in Chaldea's drop table.
        expect(
          () => EventDropEngine.createOverride(
            catalog: catalog,
            questId: DecimalId('910101'),
            itemId: DecimalId('99999'),
            editedTotalItems: 10,
            editedRuns: 100,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'event_drops.item_not_in_chaldea_stat',
            ),
          ),
        );

        final override = EventDropEngine.createOverride(
          catalog: catalog,
          questId: DecimalId('910101'),
          itemId: DecimalId('6501'),
          editedTotalItems: 150,
          editedRuns: 100,
          editedAtUtc: DateTime.utc(2026, 12, 6),
        );

        final overridden = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
          overridesByQuestId: {
            DecimalId('910101'): [override],
          },
        );
        final profile = overridden.eligibleQuestProfiles.single;
        final matRate = profile.effectiveRatesByItem[DecimalId('6501')]!;
        expect(profile.dropStatProvenance.hasUserOverrides, isTrue);
        expect(matRate.isUserOverridden, isTrue);
        expect(matRate.originalBasePerRun, equals(RationalQuantity(6, 5)));
        expect(matRate.effectivePerRun, equals(RationalQuantity(3, 2)));

        // 1-click revert removes override and restores exact Chaldea 6/5.
        final reverted = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
        );
        final revertedProfile = reverted.eligibleQuestProfiles.single;
        expect(revertedProfile.dropStatProvenance.hasUserOverrides, isFalse);
        expect(
          revertedProfile.effectiveRatesByItem[DecimalId('6501')]!
              .effectivePerRun,
          equals(RationalQuantity(6, 5)),
        );
      },
    );

    test(
      'excludes post-event exchange-only shop windows from farmable runs and never auto-selects new events on catalog upgrade',
      () {
        final v1 = _buildEventCatalog(version: '2026.12.v1');
        // Dec 18 is after farmingEndUtc (Dec 15) and before shopCloseUtc (Dec 22).
        final exchangeOnly = EventDropEngine.resolve(
          catalog: v1,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 18),
        );
        expect(exchangeOnly.eligibleQuestProfiles, isEmpty);
        expect(
          exchangeOnly.excludedEvents[DecimalId('8001')],
          equals(EventExclusionReason.outsideFarmingWindow),
        );
        final viewA = exchangeOnly.eventViews
            .singleWhere((v) => v.event.eventId == DecimalId('8001'));
        expect(viewA.isExchangeOnlyAtCheckTime, isTrue);
        expect(viewA.isFarmableAtCheckTime, isFalse);

        // Catalog upgrades to v2 adding Event D (8004) with valid stats ->
        // persisted user selection {8001} MUST NOT auto-select 8004!
        final v2 = _buildEventCatalog(
          version: '2026.12.v2',
          includeNewEventD: true,
        );
        final upgraded = EventDropEngine.resolve(
          catalog: v2,
          region: Region.cn,
          selectedEventIds: {DecimalId('8001')},
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
        );
        expect(
          upgraded.eligibleQuestProfiles.map((p) => p.eventId),
          equals([DecimalId('8001')]),
        );
        expect(
          upgraded.excludedEvents[DecimalId('8004')],
          equals(EventExclusionReason.notSelected),
        );
        final viewD = upgraded.eventViews
            .singleWhere((v) => v.event.eventId == DecimalId('8004'));
        expect(viewD.isSelected, isFalse);
      },
    );
  });
}
