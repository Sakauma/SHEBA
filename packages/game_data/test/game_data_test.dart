// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

void main() {
  group('P0.07 GameDataCatalogStore Atomic Update, Offline Cache & Rollback', () {
    test('Case 1 & 7: first import, incremental v1->v2 blob reuse, and idempotent re-update', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_inc_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final userDbFile = File(p.join(tempDir.path, 'userdata', 'sheba.db'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('user-layer-sentinel');

      final store = GameDataCatalogStore(
        rootDirectory: p.join(tempDir.path, 'gamedata'),
      )..open();
      addTearDown(store.close);

      final v1Transport = _FixtureTransport(
        manifest: _buildManifest(region: Region.cn, version: '2026.01', dropRuns: 100),
      );
      final r1 = await store.updateCatalog(
        region: Region.cn,
        transport: v1Transport,
        parser: const _SimpleTestParser(),
      );
      expect(r1.outcome, equals(CatalogUpdateOutcome.updated));
      expect(r1.downloadedShards, equals(4));
      expect(r1.reusedShards, equals(0));
      expect(r1.metadata.dataVersion, equals('2026.01'));
      expect(r1.digestTrustNote, contains('not publisher signature'));

      // Case 7: Idempotent duplicate re-update downloads 0 shards.
      v1Transport.fetchedShards.clear();
      final rDup = await store.updateCatalog(
        region: Region.cn,
        transport: v1Transport,
        parser: const _SimpleTestParser(),
      );
      expect(rDup.outcome, equals(CatalogUpdateOutcome.upToDate));
      expect(rDup.downloadedShards, equals(0));
      expect(rDup.reusedShards, equals(4));
      expect(v1Transport.fetchedShards, isEmpty);

      // Incremental v2: only drop_data.json changes; 3 shards reused from blobs/.
      final v2Transport = _FixtureTransport(
        manifest: _buildManifest(region: Region.cn, version: '2026.02', dropRuns: 250),
      );
      final r2 = await store.updateCatalog(
        region: Region.cn,
        transport: v2Transport,
        parser: const _SimpleTestParser(),
      );
      expect(r2.outcome, equals(CatalogUpdateOutcome.updated));
      expect(r2.downloadedShards, equals(1));
      expect(r2.reusedShards, equals(3));
      expect(v2Transport.fetchedShards, equals(['drop_data.json']));
      expect(store.getActiveMetadata(Region.cn)?.dataVersion, equals('2026.02'));
      expect(store.getPreviousCatalogId(Region.cn), equals(r1.metadata.catalogId));

      // Verify complete isolation from userdata layer.
      expect(userDbFile.readAsStringSync(), equals('user-layer-sentinel'));
    });

    test('Case 2 & 3: truncated download, bad JSON, broken refs, and low disk space keep v1 active', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_fail_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      var simulatedFreeBytes = 100 * 1024 * 1024;
      final store = GameDataCatalogStore(
        rootDirectory: p.join(tempDir.path, 'gamedata'),
        diskSpaceProbe: (_) => simulatedFreeBytes,
      )..open();
      addTearDown(store.close);

      // Seed valid v1.
      final v1 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.01', dropRuns: 100),
        ),
        parser: const _SimpleTestParser(),
      );

      // Case 2: Truncated/partial shard download rejected before swap.
      final truncated = _FixtureTransport(
        manifest: _buildManifest(region: Region.cn, version: '2026.02', dropRuns: 180),
        corruptShard: 'drop_data.json',
        truncateCorrupt: true,
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: truncated,
          parser: const _SimpleTestParser(),
        ),
        throwsA(
          isA<ShebaError>().having((e) => e.causeCode, 'causeCode', 'catalog_shard_integrity_failed'),
        ),
      );
      expect(store.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));

      // Case 3a: Malformed JSON inside a hash-matching shard rejected pre-swap.
      final badJsonBundle = _buildManifest(
        region: Region.cn,
        version: '2026.03',
        rawOverride: {'items.json': '{not-valid-json'},
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: _FixtureTransport(manifest: badJsonBundle),
          parser: const _SimpleTestParser(),
        ),
        throwsA(isA<ShebaError>()),
      );
      expect(store.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));

      // Case 3b: Missing required servants table rejected pre-swap.
      final missingServants = _buildManifest(
        region: Region.cn,
        version: '2026.04',
        rawOverride: {'servants.json': '[]'},
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: _FixtureTransport(manifest: missingServants),
          parser: const _SimpleTestParser(),
        ),
        throwsA(
          isA<ShebaError>().having((e) => e.causeCode, 'causeCode', 'catalog_empty_servants'),
        ),
      );
      expect(store.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));

      // Case 3c: Broken drop itemId reference rejected pre-swap.
      final brokenRef = _buildManifest(
        region: Region.cn,
        version: '2026.05',
        rawOverride: {
          'drop_data.json': jsonEncode({
            '9001': {
              'runs': 50,
              'items': {'999999': 10},
              'groups': {'999999': 10},
              'source': 'chaldea',
            },
          }),
        },
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: _FixtureTransport(manifest: brokenRef),
          parser: const _SimpleTestParser(),
        ),
        throwsA(
          isA<ShebaError>().having((e) => e.causeCode, 'causeCode', 'catalog_unknown_drop_item'),
        ),
      );
      expect(store.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));

      // Low disk space pre-flight blocks before downloading shards.
      simulatedFreeBytes = 1024;
      final lowSpaceTransport = _FixtureTransport(
        manifest: _buildManifest(region: Region.cn, version: '2026.06', dropRuns: 300),
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: lowSpaceTransport,
          parser: const _SimpleTestParser(),
        ),
        throwsA(
          isA<ShebaError>().having((e) => e.causeCode, 'causeCode', 'catalog_low_disk_space'),
        ),
      );
      expect(lowSpaceTransport.fetchedShards, isEmpty);
      expect(store.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));
    });

    test('Case 4: wrong-region manifest rejected with versionMismatch', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_region_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final store = GameDataCatalogStore(
        rootDirectory: p.join(tempDir.path, 'gamedata'),
      )..open();
      addTearDown(store.close);

      final jpManifestForCn = _FixtureTransport(
        manifest: _buildManifest(region: Region.jp, version: '2026.01', dropRuns: 100),
      );
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: jpManifestForCn,
          parser: const _SimpleTestParser(),
        ),
        throwsA(
          isA<ShebaError>().having((e) => e.kind, 'kind', ShebaFailureKind.versionMismatch),
        ),
      );
      expect(store.getActiveMetadata(Region.cn), isNull);
    });

    test('Case 5 & 6: mid-update crash recovery cleans staging and rollback restores v1 atomically', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_crash_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final gdRoot = p.join(tempDir.path, 'gamedata');

      final store = GameDataCatalogStore(rootDirectory: gdRoot)..open();
      final v1 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.01', dropRuns: 100),
        ),
        parser: const _SimpleTestParser(),
      );

      // Simulate a crash right before pointer swap + leave an orphaned staging dir.
      Directory(p.join(gdRoot, 'staging', 'orphaned_txn')).createSync(recursive: true);
      await expectLater(
        store.updateCatalog(
          region: Region.cn,
          transport: _FixtureTransport(
            manifest: _buildManifest(region: Region.cn, version: '2026.02', dropRuns: 200),
          ),
          parser: const _SimpleTestParser(),
          onBeforePointerSwap: () => throw StateError('simulated power loss'),
        ),
        throwsStateError,
      );
      store.close();

      // Reopen cleans orphaned staging and boots cleanly on v1.
      final rebooted = GameDataCatalogStore(rootDirectory: gdRoot)..open();
      addTearDown(rebooted.close);
      expect(Directory(p.join(gdRoot, 'staging')).listSync(), isEmpty);
      expect(rebooted.getActiveMetadata(Region.cn)?.catalogId, equals(v1.metadata.catalogId));
      final loadedV1 = rebooted.loadActiveCatalog(
        region: Region.cn,
        parser: const _SimpleTestParser(),
      )!;
      expect(loadedV1.eventFreeDropsByQuestId[DecimalId('9001')]!.runs, equals(100));

      // Now upgrade to v2 and rollback to v1 atomically.
      final v2 = await rebooted.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.02', dropRuns: 200),
        ),
        parser: const _SimpleTestParser(),
      );
      expect(v2.metadata.dataVersion, equals('2026.02'));
      expect(
        rebooted
            .loadActiveCatalog(region: Region.cn, parser: const _SimpleTestParser())!
            .eventFreeDropsByQuestId[DecimalId('9001')]!
            .runs,
        equals(200),
      );

      final rolledBack = rebooted.rollback(Region.cn);
      expect(rolledBack.catalogId, equals(v1.metadata.catalogId));
      expect(
        rebooted
            .loadActiveCatalog(region: Region.cn, parser: const _SimpleTestParser())!
            .eventFreeDropsByQuestId[DecimalId('9001')]!
            .runs,
        equals(100),
      );
    });

    test('Case 8: offline startup reads cached catalog and LazyImageCache degrades to placeholder offline', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_offline_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final gdRoot = p.join(tempDir.path, 'gamedata');
      final store = GameDataCatalogStore(rootDirectory: gdRoot)..open();
      await store.updateCatalog(
        region: Region.jp,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.jp, version: '2026.01', dropRuns: 150),
        ),
        parser: const _SimpleTestParser(),
      );
      store.close();

      // Reopen strictly offline — no transport passed.
      final offlineStore = GameDataCatalogStore(rootDirectory: gdRoot)..open();
      addTearDown(offlineStore.close);
      final catalog = offlineStore.loadActiveCatalog(
        region: Region.jp,
        parser: const _SimpleTestParser(),
      );
      expect(catalog, isNotNull);
      expect(catalog!.region, equals(Region.jp));
      expect(catalog.eventFreeDropsByQuestId[DecimalId('9001')]!.runs, equals(150));

      // Lazy image cache: offline miss returns placeholder without throwing.
      final imgCache = LazyImageCache(cacheRoot: p.join(tempDir.path, 'cache'))
        ..open();
      addTearDown(imgCache.close);

      final assetUrl = Uri.parse('https://static.atlasacademy.io/JP/Items/1001.png');
      final miss = await imgCache.resolve(
        url: assetUrl,
        region: Region.jp,
        language: 'zh-Hans',
        allowNetwork: false,
      );
      expect(miss.placeholderRequired, isTrue);
      expect(miss.localFilePath, isNull);
      expect(miss.licenseScope, equals(ImageLicenseScope.externalGameArtwork));

      // Online fetch caches locally, then subsequent offline resolve succeeds from cache.
      final fetched = await imgCache.resolve(
        url: assetUrl,
        region: Region.jp,
        language: 'zh-Hans',
        allowNetwork: true,
        fetcher: _FakeImageFetcher(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])),
      );
      expect(fetched.placeholderRequired, isFalse);
      expect(fetched.fromCache, isFalse);
      expect(File(fetched.localFilePath!).existsSync(), isTrue);

      final offlineHit = await imgCache.resolve(
        url: assetUrl,
        region: Region.jp,
        language: 'zh-Hans',
        allowNetwork: false,
      );
      expect(offlineHit.placeholderRequired, isFalse);
      expect(offlineHit.fromCache, isTrue);
      expect(offlineHit.localFilePath, equals(fetched.localFilePath));
    });

    test('Case 9: plan-pinned v1 survives upgrades to v2/v3 and GC so historical plan replays identically', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_gd_pin_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final store = GameDataCatalogStore(
        rootDirectory: p.join(tempDir.path, 'gamedata'),
      )..open();
      addTearDown(store.close);

      final v1 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.01', dropRuns: 100),
        ),
        parser: const _SimpleTestParser(),
      );
      store.pinCatalogForPlan(planId: 'plan-old-1', catalogId: v1.metadata.catalogId);

      final v15 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.015', dropRuns: 150),
        ),
        parser: const _SimpleTestParser(),
      );
      final v2 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.02', dropRuns: 200),
        ),
        parser: const _SimpleTestParser(),
      );
      final v3 = await store.updateCatalog(
        region: Region.cn,
        transport: _FixtureTransport(
          manifest: _buildManifest(region: Region.cn, version: '2026.03', dropRuns: 300),
        ),
        parser: const _SimpleTestParser(),
      );

      final gc = store.collectGarbage();
      expect(gc.removedVersions, equals(1)); // v15 unpinned & not active/previous
      expect(gc.retainedVersions, equals(3)); // v1 (pinned), v2 (previous), v3 (active)
      expect(store.getMetadataById(v15.metadata.catalogId), isNull);
      expect(store.getMetadataById(v2.metadata.catalogId), isNotNull);
      expect(store.getMetadataById(v3.metadata.catalogId), isNotNull);

      // Historical plan replays exact v1 drop count despite active v3.
      final pinnedReplay = store.loadCatalogById(
        catalogId: v1.metadata.catalogId,
        parser: const _SimpleTestParser(),
      );
      expect(pinnedReplay.eventFreeDropsByQuestId[DecimalId('9001')]!.runs, equals(100));
      final activeLatest = store.loadActiveCatalog(
        region: Region.cn,
        parser: const _SimpleTestParser(),
      )!;
      expect(activeLatest.eventFreeDropsByQuestId[DecimalId('9001')]!.runs, equals(300));
    });

    test('Case 10: EventScopeFilter enforces Chaldea stats gate, CN future-sight boundary, and DataMissing stacks', () {
      final farmingStart = DateTime.utc(2026, 12, 1);
      final farmingEnd = DateTime.utc(2026, 12, 15);
      final shopClose = DateTime.utc(2026, 12, 22);
      final insideFarming = DateTime.utc(2026, 12, 10);
      final insideExchangeOnly = DateTime.utc(2026, 12, 18);

      final evA = DecimalId('8001'); // Selected + Q1 has stats, Q2 missing stats
      final evB = DecimalId('8002'); // Selected + CN Future Sight (no stats)
      final evC = DecimalId('8003'); // Unselected + valid stats

      final catalog = DataCatalog(
        metadata: DataCatalogMetadata(
          catalogId: 'CN_2026.12_test',
          region: Region.cn,
          dataVersion: '2026.12',
          schemaVersion: 1,
          source: 'chaldea',
          fetchedAtUtc: DateTime.utc(2026, 12, 1),
          digest: 'abc',
          status: CatalogVersionStatus.active,
          byteSize: 100,
          fileDigests: const {},
        ),
        servantsById: {
          DecimalId('100100'): CatalogServant(
            svtId: DecimalId('100100'),
            collectionNo: 1,
            name: '合成从者甲',
            rarity: 5,
            cost: 16,
            releasedRegions: {Region.cn, Region.jp},
          ),
        },
        itemsById: {
          DecimalId('6501'): CatalogItem(itemId: DecimalId('6501'), name: '素材甲', category: 'material'),
          DecimalId('6502'): CatalogItem(itemId: DecimalId('6502'), name: '素材乙', category: 'material'),
        },
        eventsById: {
          evA: CatalogEvent(
            eventId: evA,
            name: '活动甲',
            warIds: [DecimalId('9101')],
            windowsByRegion: {
              Region.cn: CatalogEventWindow(
                region: Region.cn,
                evidenceKind: TimeEvidenceKind.confirmed,
                farmingStartUtc: farmingStart,
                farmingEndUtc: farmingEnd,
                shopCloseUtc: shopClose,
              ),
            },
          ),
          evB: CatalogEvent(
            eventId: evB,
            name: '活动乙（未来视）',
            warIds: [DecimalId('9102')],
            windowsByRegion: {
              Region.cn: CatalogEventWindow(
                region: Region.cn,
                evidenceKind: TimeEvidenceKind.estimatedFromJp,
                farmingStartUtc: farmingStart,
                farmingEndUtc: farmingEnd,
                shopCloseUtc: shopClose,
              ),
            },
          ),
          evC: CatalogEvent(
            eventId: evC,
            name: '活动丙（未选）',
            warIds: [DecimalId('9103')],
            windowsByRegion: {
              Region.cn: CatalogEventWindow(
                region: Region.cn,
                evidenceKind: TimeEvidenceKind.confirmed,
                farmingStartUtc: farmingStart,
                farmingEndUtc: farmingEnd,
                shopCloseUtc: shopClose,
              ),
            },
          ),
        },
        questsById: {
          DecimalId('9001'): CatalogQuest(
            questId: DecimalId('9001'),
            warId: DecimalId('9101'),
            eventId: evA,
            name: '90++',
            apCost: 40,
            isRepeatableFree: true,
          ),
          DecimalId('9002'): CatalogQuest(
            questId: DecimalId('9002'),
            warId: DecimalId('9101'),
            eventId: evA,
            name: '90+（无统计）',
            apCost: 40,
            isRepeatableFree: true,
          ),
          DecimalId('9003'): CatalogQuest(
            questId: DecimalId('9003'),
            warId: DecimalId('9102'),
            eventId: evB,
            name: '未来视关卡',
            apCost: 40,
            isRepeatableFree: true,
          ),
          DecimalId('9004'): CatalogQuest(
            questId: DecimalId('9004'),
            warId: DecimalId('9103'),
            eventId: evC,
            name: '未选活动关卡',
            apCost: 40,
            isRepeatableFree: true,
          ),
        },
        eventFreeDropsByQuestId: {
          DecimalId('9001'): CatalogQuestDropStat(
            questId: DecimalId('9001'),
            runs: 100,
            items: {DecimalId('6501'): 5400, DecimalId('6502'): 300},
            groups: {
              DecimalId('6501'): const DataPresence<int>.present(1800),
              DecimalId('6502'): const DataPresence<int>.missing(reason: 'missing_group_stack_count'),
            },
            source: 'chaldea',
            dataVersion: '2026.12',
            ruleVersion: 'v1',
          ),
          DecimalId('9004'): CatalogQuestDropStat(
            questId: DecimalId('9004'),
            runs: 200,
            items: {DecimalId('6501'): 1000},
            groups: {DecimalId('6501'): const DataPresence<int>.present(500)},
            source: 'chaldea',
            dataVersion: '2026.12',
            ruleVersion: 'v1',
          ),
        },
      );

      final report = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {evA, evB},
        checkFarmingWindowAtUtc: insideFarming,
      );

      expect(report.eligibleQuests, hasLength(1));
      expect(report.eligibleQuests.single.quest.questId, equals(DecimalId('9001')));
      expect(report.excludedQuests[DecimalId('9002')], equals(EventExclusionReason.noValidChaldeaStats));
      expect(report.excludedQuests[DecimalId('9003')], equals(EventExclusionReason.futureSightWithoutStats));
      expect(report.excludedEvents[evB], equals(EventExclusionReason.futureSightWithoutStats));
      expect(report.excludedEvents[evC], equals(EventExclusionReason.notSelected));

      // Missing stack counts stay DataMissing (never coerced to 1.0/run).
      final stat = report.eligibleQuests.single.dropStat;
      expect(stat.basePerRun(DecimalId('6501')), equals(RationalQuantity(54, 1)));
      expect(stat.groupsPerRun(DecimalId('6501')).valueOrNull, equals(RationalQuantity(18, 1)));
      expect(stat.groupsPerRun(DecimalId('6502')).isMissing, isTrue);

      // Post-event exchange window is NOT farmable.
      final exchangeOnlyReport = EventScopeFilter.resolve(
        catalog: catalog,
        region: Region.cn,
        selectedEventIds: {evA},
        checkFarmingWindowAtUtc: insideExchangeOnly,
      );
      expect(exchangeOnlyReport.eligibleQuests, isEmpty);
      expect(exchangeOnlyReport.excludedEvents[evA], equals(EventExclusionReason.outsideFarmingWindow));
    });
  });
}

final class _Bundle {
  _Bundle(this.manifestBytes, this.shards);

  final Uint8List manifestBytes;
  final Map<String, Uint8List> shards;
}

_Bundle _buildManifest({
  required Region region,
  required String version,
  int dropRuns = 100,
  Map<String, String> rawOverride = const {},
}) {
  final shardTexts = <String, String>{
    'servants.json': jsonEncode([
      {'id': 100100, 'collectionNo': 1, 'name': '合成从者甲', 'rarity': 5, 'cost': 16},
    ]),
    'items.json': jsonEncode([
      {'id': 6501, 'name': '素材甲', 'category': 'material'},
      {'id': 6502, 'name': '素材乙', 'category': 'event'},
    ]),
    'events_wars.json': jsonEncode({
      'events': [
        {'id': 8001, 'name': '活动甲', 'warIds': [9101]},
      ],
      'quests': [
        {'id': 9001, 'warId': 9101, 'eventId': 8001, 'name': '90++', 'apCost': 40},
      ],
    }),
    'drop_data.json': jsonEncode({
      '9001': {
        'runs': dropRuns,
        'items': {'6501': dropRuns * 2},
        'groups': {'6501': dropRuns},
        'source': 'chaldea',
      },
    }),
    ...rawOverride,
  };

  final shardBytes = <String, Uint8List>{};
  final filesJson = <Map<String, Object?>>[];
  for (final entry in shardTexts.entries) {
    final bytes = Uint8List.fromList(utf8.encode(entry.value));
    shardBytes[entry.key] = bytes;
    filesJson.add({
      'key': entry.key.replaceAll('.json', ''),
      'filename': entry.key,
      'size': bytes.length,
      'timestamp': 1767225600,
      'upstreamMd5': crypto.md5.convert(bytes).toString(),
    });
  }

  final manifestObj = {
    'region': region.code,
    'dataVersion': version,
    'schemaVersion': 1,
    'source': 'chaldea',
    'fetchedAtUtc': '2026-01-01T00:00:00Z',
    'upstreamProvidesDigest': true,
    'files': filesJson,
  };
  return _Bundle(
    Uint8List.fromList(utf8.encode(jsonEncode(manifestObj))),
    shardBytes,
  );
}

final class _FixtureTransport implements CatalogTransportPort {
  _FixtureTransport({
    required this.manifest,
    this.corruptShard,
    this.truncateCorrupt = false,
  });

  final _Bundle manifest;
  final String? corruptShard;
  final bool truncateCorrupt;
  final List<String> fetchedShards = [];

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async =>
      manifest.manifestBytes;

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async {
    fetchedShards.add(shard.filename);
    final bytes = manifest.shards[shard.filename]!;
    if (shard.filename == corruptShard && truncateCorrupt) {
      return Uint8List.sublistView(bytes, 0, bytes.length ~/ 2);
    }
    return bytes;
  }
}

final class _SimpleTestParser implements CatalogParserPort {
  const _SimpleTestParser();

  @override
  CatalogManifest parseManifest({
    required Region expectedRegion,
    required Uint8List rawBytes,
  }) {
    final map = jsonDecode(utf8.decode(rawBytes)) as Map<String, Object?>;
    final region = Region.fromCode(map['region']! as String);
    if (region != expectedRegion) {
      throw const ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary: '区服不匹配',
        causeCode: 'region_mismatch',
      );
    }
    final filesRaw = map['files']! as List<Object?>;
    return CatalogManifest(
      region: region,
      dataVersion: map['dataVersion']! as String,
      schemaVersion: map['schemaVersion']! as int,
      source: map['source']! as String,
      fetchedAtUtc: DateTime.parse(map['fetchedAtUtc']! as String).toUtc(),
      manifestSha256: crypto.sha256.convert(rawBytes).toString(),
      upstreamProvidesDigest: true,
      files: [
        for (final f in filesRaw)
          CatalogShardSpec.fromJson(
            Map<String, Object?>.from(f! as Map<Object?, Object?>),
          ),
      ],
    );
  }

  @override
  DataCatalog parseStagedCatalog({
    required CatalogManifest manifest,
    required DataCatalogMetadata metadata,
    required Map<String, Uint8List> shardBytesByFilename,
  }) {
    Object? decodeShard(String name) {
      try {
        return jsonDecode(utf8.decode(shardBytesByFilename[name]!));
      } catch (e) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '分片 JSON 损坏',
          diagnosticDetail: '$name: ${e.runtimeType}',
          causeCode: 'bad_shard_json',
        );
      }
    }

    final svtList = decodeShard('servants.json')! as List<Object?>;
    final itemList = decodeShard('items.json')! as List<Object?>;
    final evWars = decodeShard('events_wars.json')! as Map<String, Object?>;
    final dropsMap = decodeShard('drop_data.json')! as Map<String, Object?>;

    final servants = <DecimalId, CatalogServant>{};
    for (final s in svtList) {
      final m = Map<String, Object?>.from(s! as Map<Object?, Object?>);
      final id = DecimalId(m['id'].toString());
      servants[id] = CatalogServant(
        svtId: id,
        collectionNo: m['collectionNo']! as int,
        name: m['name']! as String,
        rarity: m['rarity']! as int,
        cost: m['cost']! as int,
        releasedRegions: {manifest.region},
      );
    }

    final items = <DecimalId, CatalogItem>{};
    for (final it in itemList) {
      final m = Map<String, Object?>.from(it! as Map<Object?, Object?>);
      final id = DecimalId(m['id'].toString());
      items[id] = CatalogItem(
        itemId: id,
        name: m['name']! as String,
        category: m['category']! as String,
      );
    }

    final events = <DecimalId, CatalogEvent>{};
    for (final ev in (evWars['events']! as List<Object?>)) {
      final m = Map<String, Object?>.from(ev! as Map<Object?, Object?>);
      final id = DecimalId(m['id'].toString());
      events[id] = CatalogEvent(
        eventId: id,
        name: m['name']! as String,
        warIds: [
          for (final w in (m['warIds']! as List<Object?>)) DecimalId(w.toString()),
        ],
        windowsByRegion: {
          manifest.region: CatalogEventWindow(
            region: manifest.region,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 1, 1),
            farmingEndUtc: DateTime.utc(2026, 1, 15),
          ),
        },
      );
    }

    final quests = <DecimalId, CatalogQuest>{};
    for (final q in (evWars['quests']! as List<Object?>)) {
      final m = Map<String, Object?>.from(q! as Map<Object?, Object?>);
      final id = DecimalId(m['id'].toString());
      quests[id] = CatalogQuest(
        questId: id,
        warId: DecimalId(m['warId'].toString()),
        eventId: DecimalId(m['eventId'].toString()),
        name: m['name']! as String,
        apCost: m['apCost']! as int,
        isRepeatableFree: true,
      );
    }

    final drops = <DecimalId, CatalogQuestDropStat>{};
    for (final entry in dropsMap.entries) {
      final qId = DecimalId(entry.key);
      final m = Map<String, Object?>.from(entry.value! as Map<Object?, Object?>);
      final rawItems = m['items']! as Map<Object?, Object?>;
      final rawGroups = (m['groups'] as Map<Object?, Object?>?) ?? const {};
      final itemMap = {
        for (final e in rawItems.entries)
          DecimalId(e.key.toString()): (e.value! as num).toInt(),
      };
      final groupMap = {
        for (final id in itemMap.keys)
          id: rawGroups[id.value] == null
              ? const DataPresence<int>.missing()
              : DataPresence<int>.present((rawGroups[id.value]! as num).toInt()),
      };
      drops[qId] = CatalogQuestDropStat(
        questId: qId,
        runs: m['runs']! as int,
        items: itemMap,
        groups: groupMap,
        source: m['source']! as String,
        dataVersion: manifest.dataVersion,
        ruleVersion: 'v1',
      );
    }

    return DataCatalog(
      metadata: metadata,
      servantsById: servants,
      itemsById: items,
      eventsById: events,
      questsById: quests,
      eventFreeDropsByQuestId: drops,
    );
  }
}

final class _FakeImageFetcher implements ImageFetchPort {
  const _FakeImageFetcher(this._bytes);

  final Uint8List _bytes;

  @override
  Future<Uint8List?> fetchBytes(Uri url) async => _bytes;
}
