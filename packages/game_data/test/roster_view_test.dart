// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

DataCatalog _buildCatalog({
  required String version,
  Region region = Region.cn,
  Map<DecimalId, CatalogServant>? servants,
  Map<DecimalId, CatalogCraftEssence>? craftEssences,
  Map<DecimalId, CatalogCommandCode>? commandCodes,
  Map<DecimalId, CatalogMysticCode>? mysticCodes,
  Map<DecimalId, CatalogClassBoard>? classBoards,
  Map<DecimalId, CatalogItem>? items,
}) {
  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: '${region.code}_$version',
      region: region,
      dataVersion: version,
      schemaVersion: 1,
      source: 'chaldea',
      fetchedAtUtc: DateTime.utc(2026, 12, 1),
      digest: 'digest_$version',
      status: CatalogVersionStatus.active,
      byteSize: 1024,
      fileDigests: const <String, String>{},
    ),
    servantsById: servants ??
        {
          DecimalId('100100'): CatalogServant(
            svtId: DecimalId('100100'),
            collectionNo: 2,
            name: '阿尔托莉雅',
            classId: 1,
            rarity: 5,
            cost: 16,
            releasedRegions: {Region.jp, Region.cn},
            bondThresholds: const [0, 1000, 3000, 6000, 10000, 15000],
            coinItemId: DecimalId('90100100'),
          ),
        },
    craftEssencesById: craftEssences ??
        {
          DecimalId('940001'): CatalogCraftEssence(
            ceId: DecimalId('940001'),
            collectionNo: 34,
            name: '宝石翁',
            rarity: 5,
            cost: 12,
            releasedRegions: {Region.jp, Region.cn},
          ),
        },
    commandCodesById: commandCodes ??
        {
          DecimalId('3001'): CatalogCommandCode(
            ccId: DecimalId('3001'),
            collectionNo: 1,
            name: '幸运之兽',
            rarity: 5,
            releasedRegions: {Region.jp, Region.cn},
          ),
        },
    mysticCodesById: mysticCodes ??
        {
          DecimalId('200'): CatalogMysticCode(
            mcId: DecimalId('200'),
            name: '决战用迦勒底制服',
            maxLevel: 10,
            releasedRegions: {Region.jp, Region.cn},
          ),
        },
    classBoardsById: classBoards ?? const {},
    itemsById: items ??
        {
          DecimalId('6501'): CatalogItem(
            itemId: DecimalId('6501'),
            name: '英雄之证',
            category: 'material',
            priority: 10,
          ),
          DecimalId('6502'): CatalogItem(
            itemId: DecimalId('6502'),
            name: '虚影之尘',
            category: 'material',
            priority: 9,
          ),
          DecimalId('90100100'): CatalogItem(
            itemId: DecimalId('90100100'),
            name: '从者硬币',
            category: 'coin',
            priority: 1,
          ),
        },
    eventsById: const {},
    questsById: const {},
    eventFreeDropsByQuestId: const {},
  );
}

void main() {
  group('P2.01 DataCatalog indices & RosterViewBuilder', () {
    test(
      'preserves multiple instances of same svtId with individual stats, binds shared bond strictly once, and excludes inStorage from deployable pool',
      () {
        final catalog = _buildCatalog(version: 'v1');
        final account = RosterAccountInput(
          accountKey: AccountKey('acct-cn-1'),
          region: Region.cn,
          snapshotId: 'snap-1',
          ownedCards: [
            RosterOwnedCardInput(
              instanceId: DecimalId('101'),
              cardId: DecimalId('100100'),
              cardKind: RosterCardKind.servant,
              inStorage: false,
              isLocked: true,
              isGrand: true,
              level: 120,
              ascension: 4,
              skillLevels: const [10, 10, 10],
              npLevel: 5,
              hpFou: 2000,
              atkFou: 2000,
              appendLevels: const [10, 10, 0],
              commandCodeIds: [DecimalId('3001'), null, null, null, null],
            ),
            RosterOwnedCardInput(
              instanceId: DecimalId('102'),
              cardId: DecimalId('100100'),
              cardKind: RosterCardKind.servant,
              inStorage: true,
              level: 70,
              ascension: 2,
              skillLevels: const [4, 4, 4],
              npLevel: 1,
            ),
            RosterOwnedCardInput(
              instanceId: DecimalId('201'),
              cardId: DecimalId('940001'),
              cardKind: RosterCardKind.craftEssence,
              inStorage: false,
              level: 100,
              limitBreak: 4,
            ),
            RosterOwnedCardInput(
              instanceId: DecimalId('202'),
              cardId: DecimalId('940001'),
              cardKind: RosterCardKind.craftEssence,
              inStorage: true,
              level: 20,
              limitBreak: 0,
            ),
          ],
          bonds: [
            RosterBondInput(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              points: const DataPresence<int>.present(8500),
              rank: const DataPresence<int>.present(3),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
          ],
          inventory: [
            RosterInventoryInput(
              itemId: DecimalId('90100100'),
              quantity: const DataPresence<int>.present(360),
              itemKind: RosterInventoryKind.svtCoin,
            ),
          ],
        );

        final dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: catalog,
          account: account,
        );

        final svt = dataset.servantsById[DecimalId('100100')]!;
        expect(svt.allInstances, hasLength(2));
        expect(svt.deployableInstances, hasLength(1));
        expect(svt.deployableInstances.single.instanceId, equals(DecimalId('101')));
        expect(svt.deployableInstances.single.level, equals(120));
        expect(svt.deployableInstances.single.npLevel, equals(5));
        expect(svt.storageInstances, hasLength(1));
        expect(svt.storageInstances.single.instanceId, equals(DecimalId('102')));
        expect(svt.storageInstances.single.level, equals(70));
        expect(svt.storageInstances.single.npLevel, equals(1));

        // Deployable pool strictly excludes inStorage instances.
        expect(
          dataset.deployableServantPool.map((c) => c.instanceId),
          equals([DecimalId('101')]),
        );
        expect(
          dataset.deployableCraftEssencePool.map((c) => c.instanceId),
          equals([DecimalId('201')]),
        );

        // Shared bond attached strictly ONCE per servant species.
        expect(svt.sharedBond, isNotNull);
        expect(svt.sharedBond!.points.valueOrNull, equals(8500));
        expect(svt.sharedBond!.rank.valueOrNull, equals(3));
        expect(svt.sharedBond!.pointsToNextRank.valueOrNull, equals(1500));
        expect(svt.coinQuantity.valueOrNull, equals(360));

        // Command code equipped tracking links back to instance 101.
        final cc = dataset.commandCodesById[DecimalId('3001')]!;
        expect(cc.equippedOnInstanceIds, equals([DecimalId('101')]));

        // Storage cards remain inspectable via filter.
        expect(
          dataset.filterServants(
            const RosterFilter(ownership: RosterOwnershipFilter.inStorage),
          ),
          hasLength(1),
        );
      },
    );

    test(
      'retains unknown catalog IDs as 待图鉴映射 under v1 and resolves them cleanly after catalog v2 update',
      () {
        final v1Catalog = _buildCatalog(version: 'v1');
        final account = RosterAccountInput(
          accountKey: AccountKey('acct-cn-2'),
          region: Region.cn,
          snapshotId: 'snap-2',
          ownedCards: [
            RosterOwnedCardInput(
              instanceId: DecimalId('501'),
              cardId: DecimalId('999100'),
              cardKind: RosterCardKind.unknown,
              level: 90,
              npLevel: 2,
            ),
            RosterOwnedCardInput(
              instanceId: DecimalId('502'),
              cardId: DecimalId('999200'),
              cardKind: RosterCardKind.craftEssence,
              level: 50,
              limitBreak: 4,
            ),
          ],
          bonds: [
            RosterBondInput(
              bondGroupId: DecimalId('999100'),
              svtId: DecimalId('999100'),
              points: const DataPresence<int>.present(1200),
              rank: const DataPresence<int>.present(2),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
          ],
          inventory: [
            RosterInventoryInput(
              itemId: DecimalId('999300'),
              quantity: const DataPresence<int>.present(14),
            ),
          ],
        );

        final v1Dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: v1Catalog,
          account: account,
        );

        expect(v1Dataset.totalUnknownCount, equals(3));
        final unknownSvt = v1Dataset.servantsById[DecimalId('999100')]!;
        expect(unknownSvt.isUnknownCatalog, isTrue);
        expect(unknownSvt.displayName, contains(RosterServantEntry.unknownCatalogTag));
        expect(unknownSvt.allInstances.single.level, equals(90));
        expect(unknownSvt.sharedBond!.rank.valueOrNull, equals(2));

        final unknownCe = v1Dataset.craftEssencesById[DecimalId('999200')]!;
        expect(unknownCe.isUnknownCatalog, isTrue);
        expect(unknownCe.displayName, contains(RosterServantEntry.unknownCatalogTag));

        final unknownItem = v1Dataset.itemsById[DecimalId('999300')]!;
        expect(unknownItem.isUnknownCatalog, isTrue);
        expect(unknownItem.quantity.valueOrNull, equals(14));

        // Upgrade to v2 containing previously unknown IDs -> clean mapping with zero data loss.
        final v2Catalog = _buildCatalog(
          version: 'v2',
          servants: {
            ...v1Catalog.servantsById,
            DecimalId('999100'): CatalogServant(
              svtId: DecimalId('999100'),
              collectionNo: 420,
              name: '新实装从者',
              classId: 28,
              rarity: 5,
              cost: 16,
              releasedRegions: {Region.jp, Region.cn},
            ),
          },
          craftEssences: {
            ...v1Catalog.craftEssencesById,
            DecimalId('999200'): CatalogCraftEssence(
              ceId: DecimalId('999200'),
              collectionNo: 2100,
              name: '新活动礼装',
              rarity: 5,
              cost: 12,
              releasedRegions: {Region.jp, Region.cn},
            ),
          },
          items: {
            ...v1Catalog.itemsById,
            DecimalId('999300'): CatalogItem(
              itemId: DecimalId('999300'),
              name: '新章节素材',
              category: 'material',
              priority: 20,
            ),
          },
        );

        final v2Dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: v2Catalog,
          account: account,
        );

        expect(v2Dataset.totalUnknownCount, equals(0));
        final resolvedSvt = v2Dataset.servantsById[DecimalId('999100')]!;
        expect(resolvedSvt.isUnknownCatalog, isFalse);
        expect(resolvedSvt.displayName, equals('新实装从者'));
        expect(resolvedSvt.collectionNo, equals(420));
        expect(resolvedSvt.allInstances.single.level, equals(90));
        expect(resolvedSvt.sharedBond!.rank.valueOrNull, equals(2));

        final resolvedCe = v2Dataset.craftEssencesById[DecimalId('999200')]!;
        expect(resolvedCe.isUnknownCatalog, isFalse);
        expect(resolvedCe.displayName, equals('新活动礼装'));

        final resolvedItem = v2Dataset.itemsById[DecimalId('999300')]!;
        expect(resolvedItem.isUnknownCatalog, isFalse);
        expect(resolvedItem.displayName, equals('新章节素材'));
        expect(resolvedItem.quantity.valueOrNull, equals(14));
      },
    );

    test(
      'strictly distinguishes DataPresent(0) from DataMissing and joins strictly by DecimalId (never display name)',
      () {
        final catalog = _buildCatalog(
          version: 'v1',
          servants: {
            DecimalId('100100'): CatalogServant(
              svtId: DecimalId('100100'),
              collectionNo: 2,
              name: '重名从者',
              classId: 1,
              rarity: 5,
              cost: 16,
              releasedRegions: {Region.jp, Region.cn},
            ),
            DecimalId('100101'): CatalogServant(
              svtId: DecimalId('100101'),
              collectionNo: 3,
              name: '重名从者',
              classId: 2,
              rarity: 4,
              cost: 12,
              releasedRegions: {Region.jp},
            ),
          },
        );

        // Verify collectionNo reverse index resolves by ID without name collision.
        expect(catalog.findServantByCollectionNo(2)!.svtId, equals(DecimalId('100100')));
        expect(catalog.findServantByCollectionNo(3)!.svtId, equals(DecimalId('100101')));

        final account = RosterAccountInput(
          accountKey: AccountKey('acct-cn-3'),
          region: Region.cn,
          snapshotId: 'snap-3',
          ownedCards: [
            RosterOwnedCardInput(
              instanceId: DecimalId('601'),
              cardId: DecimalId('100100'),
              cardKind: RosterCardKind.servant,
              level: 90,
            ),
          ],
          bonds: [
            RosterBondInput(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              points: const DataPresence<int>.present(0),
              rank: const DataPresence<int>.present(0),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
            RosterBondInput(
              bondGroupId: DecimalId('100101'),
              svtId: DecimalId('100101'),
              points: const DataPresence<int>.missing(reason: 'omitted'),
              rank: const DataPresence<int>.missing(reason: 'omitted'),
              exceedCount: const DataPresence<int>.missing(),
              unlockedMaxRank: const DataPresence<int>.missing(),
            ),
          ],
          inventory: [
            RosterInventoryInput(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(0),
            ),
            RosterInventoryInput(
              itemId: DecimalId('6502'),
              quantity: const DataPresence<int>.missing(reason: 'partial_export'),
            ),
            RosterInventoryInput(
              itemId: DecimalId('200'),
              quantity: const DataPresence<int>.present(10),
              itemKind: RosterInventoryKind.mysticCode,
            ),
          ],
        );

        final dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: catalog,
          account: account,
        );

        // Same display name never merges across distinct svtIds.
        expect(dataset.servantsById[DecimalId('100100')]!.isOwned, isTrue);
        expect(dataset.servantsById[DecimalId('100101')]!.isOwned, isFalse);
        expect(dataset.servantsById[DecimalId('100100')]!.isReleasedInRegion, isTrue);
        expect(dataset.servantsById[DecimalId('100101')]!.isReleasedInRegion, isFalse);

        // Explicit 0 stays DataPresent(0); missing stays DataMissing.
        final bondZero = dataset.servantsById[DecimalId('100100')]!.sharedBond!;
        expect(bondZero.points.isPresent, isTrue);
        expect(bondZero.points.valueOrNull, equals(0));
        expect(bondZero.rank.isPresent, isTrue);
        expect(bondZero.rank.valueOrNull, equals(0));

        final bondMissing = dataset.servantsById[DecimalId('100101')]!.sharedBond!;
        expect(bondMissing.points.isMissing, isTrue);
        expect(bondMissing.rank.isMissing, isTrue);
        expect(bondMissing.pointsToNextRank.isMissing, isTrue);

        final itemZero = dataset.itemsById[DecimalId('6501')]!;
        expect(itemZero.quantity.isPresent, isTrue);
        expect(itemZero.quantity.valueOrNull, equals(0));

        final itemMissing = dataset.itemsById[DecimalId('6502')]!;
        expect(itemMissing.quantity.isMissing, isTrue);
        expect(itemMissing.quantity.valueOrNull, isNull);

        // Mystic code separated into mysticCodes list.
        expect(
          dataset.mysticCodesById[DecimalId('200')]!.level.valueOrNull,
          equals(10),
        );
      },
    );

    test(
      'handles 1,000+ catalog & roster entries with accurate offline filtering',
      () {
        final servants = <DecimalId, CatalogServant>{};
        final ownedCards = <RosterOwnedCardInput>[];
        final bonds = <RosterBondInput>[];

        for (var i = 1; i <= 1050; i++) {
          final id = DecimalId('${100000 + i * 100}');
          final rarity = (i % 5) + 1;
          final classId = (i % 7) + 1;
          servants[id] = CatalogServant(
            svtId: id,
            collectionNo: i,
            name: '图鉴从者_$i',
            classId: classId,
            rarity: rarity,
            cost: rarity * 3,
            releasedRegions: i <= 900 ? {Region.jp, Region.cn} : {Region.jp},
          );
          if (i <= 300) {
            ownedCards.add(
              RosterOwnedCardInput(
                instanceId: DecimalId('${10000 + i}'),
                cardId: id,
                cardKind: RosterCardKind.servant,
                inStorage: i % 5 == 0,
                level: i % 2 == 0 ? 100 : 80,
                npLevel: (i % 5) + 1,
              ),
            );
            bonds.add(
              RosterBondInput(
                bondGroupId: id,
                svtId: id,
                points: DataPresence<int>.present(i * 1000),
                rank: DataPresence<int>.present((i % 15) + 1),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(15),
              ),
            );
          }
        }

        final catalog = _buildCatalog(version: 'v1000', servants: servants);
        final account = RosterAccountInput(
          accountKey: AccountKey('acct-scale'),
          region: Region.cn,
          snapshotId: 'snap-scale',
          ownedCards: ownedCards,
          bonds: bonds,
        );

        final dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: catalog,
          account: account,
        );

        expect(dataset.servants, hasLength(1050));
        expect(dataset.ownedServantSpeciesCount, equals(300));
        expect(dataset.storageServantInstanceCount, equals(60));
        expect(dataset.deployableServantInstanceCount, equals(240));

        expect(
          dataset.filterServants(
            const RosterFilter(ownership: RosterOwnershipFilter.owned),
          ),
          hasLength(300),
        );
        expect(
          dataset.filterServants(
            const RosterFilter(ownership: RosterOwnershipFilter.inStorage),
          ),
          hasLength(60),
        );
        expect(
          dataset.filterServants(
            const RosterFilter(ownership: RosterOwnershipFilter.unowned),
          ),
          hasLength(750),
        );
        expect(
          dataset.filterServants(
            const RosterFilter(onlyReleasedInRegion: true),
          ),
          hasLength(900),
        );
        expect(
          dataset.filterServants(
            const RosterFilter(
              ownership: RosterOwnershipFilter.owned,
              rarity: 5,
              classId: 1,
              minNpLevel: 3,
              minBondRank: 10,
            ),
          ),
          everyElement(
            isA<RosterServantEntry>()
                .having((e) => e.rarity, 'rarity', 5)
                .having((e) => e.classId, 'classId', 1)
                .having((e) => e.maxNpLevel, 'maxNpLevel', greaterThanOrEqualTo(3))
                .having((e) => e.bondRankOrNull, 'bondRank', greaterThanOrEqualTo(10)),
          ),
        );
        expect(
          dataset.filterServants(const RosterFilter(query: '图鉴从者_1049')),
          hasLength(1),
        );
        expect(
          dataset.filterServants(const RosterFilter(query: '204900')).single.collectionNo,
          equals(1049),
        );
        expect(
          dataset
              .filterServants(const RosterFilter(query: '1049'))
              .map((e) => e.collectionNo),
          contains(1049),
        );
      },
    );

    test(
      'enforces strict weak ordering across mixed collectionNo > 0, collectionNo == 0, and unknown entries across servants, CEs, and CCs',
      () {
        final svtA = CatalogServant(
          svtId: DecimalId('100100'),
          collectionNo: 2,
          name: '有编号甲',
          classId: 1,
          rarity: 5,
          cost: 16,
          releasedRegions: {Region.cn, Region.jp},
        );
        final svtB = CatalogServant(
          svtId: DecimalId('200000'),
          collectionNo: 0,
          name: '无编号乙',
          classId: 2,
          rarity: 4,
          cost: 12,
          releasedRegions: {Region.cn, Region.jp},
        );
        final svtC = CatalogServant(
          svtId: DecimalId('300000'),
          collectionNo: 1,
          name: '有编号丙',
          classId: 3,
          rarity: 5,
          cost: 16,
          releasedRegions: {Region.cn, Region.jp},
        );

        final ceA = CatalogCraftEssence(
          ceId: DecimalId('940100'),
          collectionNo: 2,
          name: '礼装甲',
          rarity: 5,
          cost: 12,
          releasedRegions: {Region.cn, Region.jp},
        );
        final ceB = CatalogCraftEssence(
          ceId: DecimalId('940200'),
          collectionNo: 0,
          name: '无编号礼装乙',
          rarity: 4,
          cost: 9,
          releasedRegions: {Region.cn, Region.jp},
        );
        final ceC = CatalogCraftEssence(
          ceId: DecimalId('940300'),
          collectionNo: 1,
          name: '礼装丙',
          rarity: 5,
          cost: 12,
          releasedRegions: {Region.cn, Region.jp},
        );

        final ccA = CatalogCommandCode(
          ccId: DecimalId('3001'),
          collectionNo: 2,
          name: '纹装甲',
          rarity: 5,
          releasedRegions: {Region.cn, Region.jp},
        );
        final ccB = CatalogCommandCode(
          ccId: DecimalId('3002'),
          collectionNo: 0,
          name: '无编号纹章乙',
          rarity: 4,
          releasedRegions: {Region.cn, Region.jp},
        );
        final ccC = CatalogCommandCode(
          ccId: DecimalId('3003'),
          collectionNo: 1,
          name: '纹章丙',
          rarity: 5,
          releasedRegions: {Region.cn, Region.jp},
        );

        final permutations = [
          [svtA, svtB, svtC],
          [svtA, svtC, svtB],
          [svtB, svtA, svtC],
          [svtB, svtC, svtA],
          [svtC, svtA, svtB],
          [svtC, svtB, svtA],
        ];
        final account = RosterAccountInput(
          accountKey: AccountKey('acct-order'),
          region: Region.cn,
          snapshotId: 'snap-order',
          ownedCards: [
            RosterOwnedCardInput(
              instanceId: DecimalId('1'),
              cardId: DecimalId('999999'),
              cardKind: RosterCardKind.servant,
              commandCodeIds: [DecimalId('999998')],
            ),
            RosterOwnedCardInput(
              instanceId: DecimalId('2'),
              cardId: DecimalId('999997'),
              cardKind: RosterCardKind.craftEssence,
            ),
          ],
        );

        for (final perm in permutations) {
          final catalog = _buildCatalog(
            version: 'v-order',
            servants: {for (final s in perm) s.svtId: s},
            craftEssences: {
              ceA.ceId: ceA,
              ceB.ceId: ceB,
              ceC.ceId: ceC,
            },
            commandCodes: {
              ccA.ccId: ccA,
              ccB.ccId: ccB,
              ccC.ccId: ccC,
            },
          );
          final dataset = RosterViewBuilder.build(
            region: Region.cn,
            catalog: catalog,
            account: account,
          );
          // Known collectionNo > 0 first (ordered by collectionNo), then
          // known collectionNo == 0, then unknown catalog entries.
          expect(
            dataset.servants.map((e) => e.svtId),
            equals([
              DecimalId('300000'),
              DecimalId('100100'),
              DecimalId('200000'),
              DecimalId('999999'),
            ]),
          );
          expect(
            dataset.craftEssences.map((e) => e.ceId),
            equals([
              DecimalId('940300'),
              DecimalId('940100'),
              DecimalId('940200'),
              DecimalId('999997'),
            ]),
          );
          expect(
            dataset.commandCodes.map((e) => e.ccId),
            equals([
              DecimalId('3003'),
              DecimalId('3001'),
              DecimalId('3002'),
              DecimalId('999998'),
            ]),
          );
        }
      },
    );

    test(
      'binds synthetic servant coins via relatedSvtId without emitting phantom unknown items',
      () {
        final catalog = _buildCatalog(
          version: 'v-coins',
          servants: {
            DecimalId('100100'): CatalogServant(
              svtId: DecimalId('100100'),
              collectionNo: 2,
              name: '带硬币ID从者',
              classId: 1,
              rarity: 5,
              cost: 16,
              releasedRegions: {Region.cn, Region.jp},
              coinItemId: DecimalId('90100100'),
            ),
            DecimalId('100200'): CatalogServant(
              svtId: DecimalId('100200'),
              collectionNo: 3,
              name: '无硬币ID从者',
              classId: 2,
              rarity: 4,
              cost: 12,
              releasedRegions: {Region.cn, Region.jp},
            ),
          },
        );
        final account = RosterAccountInput(
          accountKey: AccountKey('acct-coins'),
          region: Region.cn,
          snapshotId: 'snap-coins',
          inventory: [
            RosterInventoryInput(
              itemId: DecimalId('9900010000100100'),
              quantity: const DataPresence<int>.present(240),
              itemKind: RosterInventoryKind.svtCoin,
              relatedSvtId: DecimalId('100100'),
            ),
            RosterInventoryInput(
              itemId: DecimalId('9900010000100200'),
              quantity: const DataPresence<int>.present(90),
              itemKind: RosterInventoryKind.svtCoin,
              relatedSvtId: DecimalId('100200'),
            ),
          ],
        );

        final dataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: catalog,
          account: account,
        );

        expect(dataset.totalUnknownCount, equals(0));
        expect(
          dataset.servantsById[DecimalId('100100')]!.coinQuantity.valueOrNull,
          equals(240),
        );
        expect(
          dataset.servantsById[DecimalId('100200')]!.coinQuantity.valueOrNull,
          equals(90),
        );
        expect(
          dataset.itemsById[DecimalId('90100100')]!.quantity.valueOrNull,
          equals(240),
        );
        expect(
          dataset.itemsById.containsKey(DecimalId('9900010000100100')),
          isFalse,
        );
        expect(
          dataset.itemsById.containsKey(DecimalId('9900010000100200')),
          isFalse,
        );
      },
    );
  });
}
