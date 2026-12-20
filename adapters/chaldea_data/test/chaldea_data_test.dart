// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:sheba_adapter_chaldea_data/sheba_adapter_chaldea_data.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

void main() {
  group('ChaldeaCatalogParser & GameDataCatalogStore End-to-End', () {
    test('parses dynamic Chaldea version.json shards, merges multi-shard keys, separates CN/JP, and keeps missing groups as DataMissing', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_chaldea_data_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final shardContents = <String, String>{
        'servants_part_a.json': jsonEncode([
          {
            'id': 100100,
            'collectionNo': 1,
            'name': '合成从者甲',
            'rarity': 5,
            'cost': 16,
            'regions': ['JP', 'CN'],
            'bondPoints': [0, 1000, 3000],
          },
        ]),
        'servants_part_b.json': jsonEncode([
          {
            'id': 100200,
            'collectionNo': 2,
            'name': '日服先行从者',
            'rarity': 5,
            'cost': 16,
            'regions': ['JP'],
          },
        ]),
        'items.json': jsonEncode({
          '6501': {'id': 6501, 'name': '合成素材甲', 'category': 'material'},
          '94001': {'id': 94001, 'name': '活动货币甲', 'category': 'event'},
          '94002': {'id': 94002, 'name': '活动点数', 'category': 'eventPoint'},
        }),
        'events.json': jsonEncode({
          '8001': {
            'id': 8001,
            'name': '冬夜合成祭',
            'startedAt': 1764547200, // 2025-12-01 UTC (JP)
            'endedAt': 1765756800, // 2025-12-15 UTC (JP)
            'shopClosedAt': 1766361600,
            'warIds': [9101],
          },
          '8002': {
            'id': 8002,
            'name': '未统计未来视活动',
            'startedAt': 1767225600,
            'endedAt': 1768435200,
            'warIds': [9102],
          },
        }),
        'wiki_events.json': jsonEncode({
          '8001': {
            'id': 8001,
            'startTime': {'cn': 1796083200}, // 2026-12-01 UTC (CN confirmed)
            'endTime': {'cn': 1797292800}, // 2026-12-15 UTC (CN confirmed)
            'shopClosedAt': {'cn': 1797897600},
          },
        }),
        'wars.json': jsonEncode({
          '100': {
            'id': 100,
            'quests': [
              {'id': 100001, 'warId': 100, 'name': '常驻主线自由本', 'type': 'free', 'consume': 21},
            ],
          },
          '9101': {
            'id': 9101,
            'quests': [
              {'id': 910101, 'warId': 9101, 'name': '90++', 'type': 'free', 'consume': 40},
            ],
          },
          '9102': {
            'id': 9102,
            'quests': [
              {'id': 910201, 'warId': 9102, 'name': '未来视90++', 'type': 'free', 'consume': 40},
            ],
          },
        }),
        'drop_data.json': jsonEncode({
          'freeDrops': {
            // Permanent main story free quest (warId=100 < 2000) -> excluded from eventFreeDrops
            '10000101': {
              'runs': 500,
              'items': {'6501': 250},
              'groups': {'6501': 250},
            },
            // Event quest (questId*100+phase = 91010101): retains BOTH material AND event items!
            // Item 94002 omits `groups` -> must stay DataMissing (not 100).
            '91010101': {
              'runs': 100,
              'items': {'6501': 120, '94001': 5400, '94002': 10000},
              'groups': {'6501': 120, '94001': 1800},
            },
          },
        }),
      };

      final shardBytes = <String, Uint8List>{};
      final filesMap = <String, Object?>{};
      void register(String key, String filename) {
        final bytes = Uint8List.fromList(utf8.encode(shardContents[filename]!));
        shardBytes[filename] = bytes;
        filesMap[filename] = {
          'key': key,
          'filename': filename,
          'size': bytes.length,
          'timestamp': 1796000000,
          'hash': crypto.md5.convert(bytes).toString(),
        };
      }

      register('servants', 'servants_part_a.json');
      register('servants', 'servants_part_b.json');
      register('items', 'items.json');
      register('events', 'events.json');
      register('wiki.events', 'wiki_events.json');
      register('wars', 'wars.json');
      register('dropData', 'drop_data.json');

      final manifestBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'timestamp': 1796000000,
            'utc': '2026-11-30 00:00:00',
            'minimalApp': '2.6.0',
            'regions': ['CN', 'JP'],
            'files': filesMap,
          }),
        ),
      );

      final store = GameDataCatalogStore(
        rootDirectory: '${tempDir.path}${Platform.pathSeparator}gamedata',
      )..open();
      addTearDown(store.close);

      const parser = ChaldeaCatalogParser();
      final result = await store.updateCatalog(
        region: Region.cn,
        transport: _MapTransport(manifestBytes, shardBytes),
        parser: parser,
      );
      expect(result.outcome, equals(CatalogUpdateOutcome.updated));
      expect(result.downloadedShards, equals(7));

      final catalog = store.loadActiveCatalog(region: Region.cn, parser: parser)!;
      // Multi-shard merge succeeded without hardcoded shard indices.
      expect(catalog.servantsById.length, equals(2));
      expect(catalog.findServant(DecimalId('100100'))!.isReleasedIn(Region.cn), isTrue);
      expect(catalog.findServant(DecimalId('100200'))!.isReleasedIn(Region.cn), isFalse);

      // Permanent main free quest excluded from eventFreeDrops; event quest retains all 3 item categories.
      expect(catalog.eventFreeDropsByQuestId.containsKey(DecimalId('100001')), isFalse);
      final evDrop = catalog.eventFreeDropsByQuestId[DecimalId('910101')]!;
      expect(evDrop.runs, equals(100));
      expect(evDrop.items[DecimalId('6501')], equals(120));
      expect(evDrop.items[DecimalId('94001')], equals(5400));
      expect(evDrop.items[DecimalId('94002')], equals(10000));
      expect(evDrop.groupsPerRun(DecimalId('94001')).valueOrNull, equals(RationalQuantity(18, 1)));
      expect(evDrop.groupsPerRun(DecimalId('94002')).isMissing, isTrue);

      // Event 8001 has confirmed CN window; Event 8002 is estimatedFromJp & has no stats.
      expect(
        catalog.findEvent(DecimalId('8001'))!.windowFor(Region.cn)!.evidenceKind,
        equals(TimeEvidenceKind.confirmed),
      );
      expect(
        catalog.findEvent(DecimalId('8002'))!.windowFor(Region.cn)!.evidenceKind,
        equals(TimeEvidenceKind.estimatedFromJp),
      );

      final scope = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {DecimalId('8001'), DecimalId('8002')},
        checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
      );
      expect(scope.eligibleQuests, hasLength(1));
      expect(scope.eligibleQuests.single.quest.questId, equals(DecimalId('910101')));
      expect(
        scope.excludedEvents[DecimalId('8002')],
        equals(EventExclusionReason.outsideFarmingWindow),
      );
    });

    test('parses extended P2.01 catalog shards: servant upgrade costs, CEs, CCs, MCs, classBoards, wars, and reverse indices', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_chaldea_p201_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final shardContents = <String, String>{
        'servants.json': jsonEncode([
          {
            'id': 100100,
            'collectionNo': 2,
            'name': '阿尔托莉雅',
            'classId': 1,
            'rarity': 5,
            'cost': 16,
            'lvMax': 90,
            'regions': ['JP', 'CN'],
            'traits': [
              1000,
              {'id': 2001},
            ],
            'bondGrowth': [0, 1000, 3000, 6000],
            'ascensionMaterials': {
              '0': {
                'items': [
                  {
                    'item': {'id': 7001},
                    'amount': 5,
                  },
                ],
                'qp': 100000,
              },
            },
            'skillMaterials': {
              '1': {
                'items': [
                  {'itemId': 6501, 'amount': 12},
                ],
                'qp': 200000,
              },
            },
            'appendSkillMaterials': {
              '1': {
                'items': [
                  {'itemId': 6501, 'amount': 6},
                ],
                'qp': 200000,
              },
            },
            'costumeMaterials': {
              '100101': {
                'items': [
                  {'itemId': 6501, 'amount': 5},
                ],
                'qp': 3000000,
              },
            },
            'coin': {
              'item': {'id': 90100100},
            },
            'extraAssets': {
              'faces': {
                'ascension': {
                  '1': 'https://example.invalid/faces/100100.png',
                },
              },
            },
          },
        ]),
        'craft_essences.json': jsonEncode([
          {
            'id': 940001,
            'collectionNo': 34,
            'name': '宝石翁',
            'rarity': 5,
            'cost': 12,
            'lvMax': 100,
            'regions': ['JP', 'CN'],
            'icon': 'https://example.invalid/ce/940001.png',
          },
        ]),
        'command_codes.json': jsonEncode([
          {
            'id': 3001,
            'collectionNo': 1,
            'name': '幸运之兽',
            'rarity': 5,
            'regions': ['JP', 'CN'],
          },
        ]),
        'mystic_codes.json': jsonEncode({
          '200': {
            'id': 200,
            'name': '决战用迦勒底制服',
            'expRequired': [100, 200, 300, 400, 500, 600, 700, 800, 900],
            'regions': ['JP', 'CN'],
          },
        }),
        'class_boards.json': jsonEncode({
          '1': {
            'id': 1,
            'name': 'Saber 星盘',
            'classes': [
              {'classId': 1},
            ],
            'squares': [
              {
                'id': 101,
                'priority': 1,
                'items': [
                  {
                    'item': {'id': 6501},
                    'amount': 10,
                  },
                ],
                'lock': {
                  'items': [
                    {
                      'item': {'id': 7001},
                      'amount': 2,
                    },
                  ],
                },
              },
            ],
          },
        }),
        'items.json': jsonEncode({
          '6501': {
            'id': 6501,
            'name': '英雄之证',
            'category': 'material',
            'priority': 25,
            'icon': 'https://example.invalid/item/6501.png',
          },
          '7001': {
            'id': 7001,
            'name': '剑阶银棋',
            'category': 'ascension',
            'priority': 10,
          },
        }),
        'wars.json': jsonEncode({
          '100': {
            'id': 100,
            'name': '冬木',
            'quests': [
              {'id': 100001, 'warId': 100, 'name': 'X-F', 'type': 'free', 'consume': 6},
            ],
          },
        }),
      };

      final shardBytes = <String, Uint8List>{};
      final filesMap = <String, Object?>{};
      void register(String key, String filename) {
        final bytes = Uint8List.fromList(utf8.encode(shardContents[filename]!));
        shardBytes[filename] = bytes;
        filesMap[filename] = {
          'key': key,
          'filename': filename,
          'size': bytes.length,
          'timestamp': 1796000100,
          'hash': crypto.md5.convert(bytes).toString(),
        };
      }

      register('servants', 'servants.json');
      register('craftEssences', 'craft_essences.json');
      register('commandCodes', 'command_codes.json');
      register('mysticCodes', 'mystic_codes.json');
      register('classBoards', 'class_boards.json');
      register('items', 'items.json');
      register('wars', 'wars.json');

      final manifestBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'timestamp': 1796000100,
            'dataVersion': '2026.12.p201',
            'regions': ['CN', 'JP'],
            'files': filesMap,
          }),
        ),
      );

      final store = GameDataCatalogStore(
        rootDirectory: '${tempDir.path}${Platform.pathSeparator}gamedata',
      )..open();
      addTearDown(store.close);

      const parser = ChaldeaCatalogParser();
      await store.updateCatalog(
        region: Region.cn,
        transport: _MapTransport(manifestBytes, shardBytes),
        parser: parser,
      );

      final catalog = store.loadActiveCatalog(region: Region.cn, parser: parser)!;
      final svt = catalog.findServantByCollectionNo(2)!;
      expect(svt.svtId, equals(DecimalId('100100')));
      expect(svt.classId, equals(1));
      expect(svt.maxLevel, equals(90));
      expect(svt.traits, equals([1000, 2001]));
      expect(svt.bondThresholds, equals([0, 1000, 3000, 6000]));
      expect(svt.ascensionMaterials[0]!.items[DecimalId('7001')], equals(5));
      expect(svt.ascensionMaterials[0]!.qp, equals(100000));
      expect(svt.skillMaterials[1]!.items[DecimalId('6501')], equals(12));
      expect(svt.appendSkillMaterials[1]!.items[DecimalId('6501')], equals(6));
      expect(svt.costumeMaterials[DecimalId('100101')]!.items[DecimalId('6501')], equals(5));
      expect(svt.coinItemId, equals(DecimalId('90100100')));
      expect(svt.iconUrl, equals('https://example.invalid/faces/100100.png'));

      expect(catalog.findCraftEssenceByCollectionNo(34)!.ceId, equals(DecimalId('940001')));
      expect(catalog.findCommandCode(DecimalId('3001'))!.name, equals('幸运之兽'));
      expect(catalog.findMysticCode(DecimalId('200'))!.maxLevel, equals(10));

      final saberBoard = catalog.findClassBoardForClassId(1)!;
      expect(saberBoard.boardId, equals(DecimalId('1')));
      expect(saberBoard.squares.single.enhanceItems[DecimalId('6501')], equals(10));
      expect(saberBoard.squares.single.lockItems[DecimalId('7001')], equals(2));

      expect(catalog.findItem(DecimalId('6501'))!.priority, equals(25));
      expect(catalog.findWar(DecimalId('100'))!.questIds, equals([DecimalId('100001')]));
      expect(catalog.questsForWar(DecimalId('100')), hasLength(1));
    });

    test('rejects mismatched region and unsupported schemaVersion in manifest', () {
      const parser = ChaldeaCatalogParser();
      final jpOnlyManifest = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'timestamp': 1796000000,
            'utc': '2026-11-30',
            'region': 'JP',
            'files': {
              'items.json': {'key': 'items', 'filename': 'items.json', 'size': 2},
            },
          }),
        ),
      );
      expect(
        () => parser.parseManifest(expectedRegion: Region.cn, rawBytes: jpOnlyManifest),
        throwsA(
          isA<ShebaError>().having((e) => e.kind, 'kind', ShebaFailureKind.versionMismatch),
        ),
      );

      final futureSchema = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'timestamp': 1796000000,
            'schemaVersion': 99,
            'files': {
              'items.json': {'key': 'items', 'filename': 'items.json', 'size': 2},
            },
          }),
        ),
      );
      expect(
        () => parser.parseManifest(expectedRegion: Region.cn, rawBytes: futureSchema),
        throwsA(
          isA<ShebaError>().having((e) => e.causeCode, 'causeCode', 'chaldea_schema_mismatch'),
        ),
      );
    });

    test('OfflineCatalogTransport returns structured externalSourceUnavailable error', () async {
      const offline = OfflineCatalogTransport();
      await expectLater(
        offline.fetchManifestBytes(Region.cn),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.kind,
            'kind',
            ShebaFailureKind.externalSourceUnavailable,
          ),
        ),
      );
    });

    test('parses event shop, pointRewards, 0-based Chaldea itemLottery, and missions offline', () {
      const parser = ChaldeaCatalogParser();
      final shards = <String, Uint8List>{
        'servants.json': Uint8List.fromList(
          utf8.encode(
            jsonEncode([
              {
                'id': 100100,
                'collectionNo': 2,
                'name': '阿尔托莉雅',
                'rarity': 5,
                'cost': 16,
                'regions': ['JP', 'CN'],
              },
            ]),
          ),
        ),
        'items.json': Uint8List.fromList(
          utf8.encode(
            jsonEncode([
              {'id': 6501, 'name': '龙牙', 'category': 'material'},
              {'id': 9401, 'name': '金材料', 'type': 'eventItem'},
              {'id': 9409, 'name': '抽箱券', 'type': 'eventItem'},
              {'id': 9410, 'name': '活动点数', 'type': 'eventPoint'},
              {'id': 100, 'name': '黄金果实', 'category': 'special'},
            ]),
          ),
        ),
        'events.json': Uint8List.fromList(
          utf8.encode(
            jsonEncode([
              {
                'id': 9001,
                'name': '冬日箱池活动',
                'warIds': [9101],
                'startedAt': 1796083200,
                'endedAt': 1797292800,
                'shop': [
                  {
                    'id': 501,
                    'name': '龙牙',
                    'costItemId': 9401,
                    'price': 4,
                    'limitNum': 2,
                  },
                ],
                'itemShop': {
                  '501': {'6501': 1},
                },
                'pointRewards': [
                  {
                    'pointItemId': 9410,
                    'threshold': 1000,
                    'items': {'100': 1},
                  },
                ],
                'lotteries': [
                  {
                    'id': 701,
                    'name': '无限池',
                    'currencyItemId': 9409,
                    'ticketCostPerDraw': 2,
                    'drawsPerBox': 300,
                    'limited': false,
                  },
                ],
                'itemLottery': {
                  '701': {
                    '0': {'100': 2, '6501': 5},
                    '1': {'100': 1, '6501': 4},
                    '2': {'6501': 3},
                  },
                },
                'missions': [
                  {
                    'id': 801,
                    'name': '首通奖励',
                    'requiredProgress': 1,
                    'items': {'6501': 2},
                  },
                ],
              },
            ]),
          ),
        ),
      };
      final manifestBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'timestamp': 1796083200,
            'utc': '2026-12-01',
            'files': {
              for (final e in shards.entries)
                e.key: {
                  'key': e.key.replaceAll('.json', ''),
                  'filename': e.key,
                  'size': e.value.length,
                },
            },
          }),
        ),
      );
      final manifest = parser.parseManifest(
        expectedRegion: Region.jp,
        rawBytes: manifestBytes,
      );
      final meta = DataCatalogMetadata(
        catalogId: 'cat-p204',
        region: Region.jp,
        dataVersion: manifest.dataVersion,
        schemaVersion: manifest.schemaVersion,
        source: manifest.source,
        fetchedAtUtc: manifest.fetchedAtUtc,
        digest: manifest.manifestSha256,
        status: CatalogVersionStatus.active,
        byteSize: 0,
        fileDigests: const {},
      );
      final catalog = parser.parseStagedCatalog(
        manifest: manifest,
        metadata: meta,
        shardBytesByFilename: shards,
      );

      final ev = catalog.findEvent(DecimalId('9001'))!;
      expect(ev.shopEntries, hasLength(1));
      expect(ev.shopEntries.first.unitPrice, 4);
      expect(ev.shopEntries.first.limitNum, 2);
      expect(ev.shopEntries.first.rewardItems[DecimalId('6501')], 1);

      expect(ev.pointMilestones, hasLength(1));
      expect(ev.pointMilestones.first.threshold, 1000);
      expect(ev.pointMilestones.first.rewardItems[DecimalId('100')], 1);

      expect(ev.lotteries, hasLength(1));
      final lot = ev.lotteries.first;
      expect(lot.finiteBoxes.keys, containsAll(<int>[1, 2]));
      expect(lot.finiteBoxes[1]![DecimalId('100')], 2);
      expect(lot.finiteBoxes[2]![DecimalId('6501')], 4);
      expect(lot.repeatBoxItems[DecimalId('6501')], 3);
      expect(lot.hasKnownIntraBoxDistribution, isFalse);

      expect(ev.missions, hasLength(1));
      expect(ev.missions.first.missionId, DecimalId('801'));
    });
  });
}

final class _MapTransport implements CatalogTransportPort {
  const _MapTransport(this._manifest, this._shards);

  final Uint8List _manifest;
  final Map<String, Uint8List> _shards;

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async => _manifest;

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async =>
      _shards[shard.filename]!;
}
