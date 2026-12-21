// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

final class _TestFakeCaptureRunner implements FgoCaptureRunnerPort {
  Future<int> Function(FgoCaptureLaunchSpec spec)? onRun;

  @override
  Future<int> run(FgoCaptureLaunchSpec spec) {
    return onRun!(spec);
  }

  @override
  Future<void> cancel(String taskId) async {}
}

/// Synthetic transport only: supplies deterministic catalog shards and version
/// switches. It does not compute any production classification or report.
final class _ClassificationCatalogTransport implements CatalogTransportPort {
  String cnVersion = 'v1';
  String jpVersion = 'v1';

  Map<String, Uint8List> _shards(Region region) {
    final bool isCn = region == Region.cn;
    final bool advanced = isCn && cnVersion == 'v2';
    final servants = <Map<String, Object?>>[
      _servant(100201, '合成从者100201'),
      if (isCn) _servant(888001, '合成国服从者888001'),
      if (!isCn) _servant(888002, '合成日服从者888002'),
      if (advanced) _servant(770001, '合成二版从者770001'),
    ];
    final craftEssences = <Map<String, Object?>>[
      _ce(940101, '合成礼装940101'),
      if (isCn) _ce(888002, '合成国服礼装888002'),
      if (!isCn) _ce(888001, '合成日服礼装888001'),
    ];
    final items = <String, Object?>{
      '2': <String, Object?>{'id': 2, 'name': '圣晶石', 'category': 'special'},
      if (isCn)
        '6501': <String, Object?>{
          'id': 6501,
          'name': '合成国服素材',
          'category': 'material',
        }
      else
        '6502': <String, Object?>{
          'id': 6502,
          'name': '合成日服素材',
          'category': 'material',
        },
    };
    final files = <String, String>{
      'servants.json': jsonEncode(servants),
      'craft_essences.json': jsonEncode(craftEssences),
      'command_codes.json': jsonEncode(const <Object?>[]),
      'mystic_codes.json': jsonEncode(const <String, Object?>{}),
      'items.json': jsonEncode(items),
    };
    return <String, Uint8List>{
      for (final entry in files.entries)
        entry.key: Uint8List.fromList(utf8.encode(entry.value)),
    };
  }

  Map<String, Object?> _servant(int id, String name) => <String, Object?>{
    'id': id,
    'collectionNo': id % 100000,
    'name': name,
    'classId': 1,
    'rarity': 5,
    'cost': 16,
    'regions': <String>['CN', 'JP'],
  };

  Map<String, Object?> _ce(int id, String name) => <String, Object?>{
    'id': id,
    'collectionNo': id % 100000,
    'name': name,
    'rarity': 5,
    'cost': 12,
    'regions': <String>['CN', 'JP'],
  };

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards(region);
    final version = region == Region.cn ? cnVersion : jpVersion;
    final timestamp = version == 'v2' ? 1796000300 : 1796000200;
    final keyMap = <String, String>{
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'command_codes.json': 'commandCodes',
      'mystic_codes.json': 'mysticCodes',
      'items.json': 'items',
    };
    final files = <String, Object?>{
      for (final entry in shards.entries)
        entry.key: <String, Object?>{
          'key': keyMap[entry.key],
          'filename': entry.key,
          'size': entry.value.length,
          'timestamp': timestamp,
          'hash': crypto.md5.convert(entry.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': timestamp,
          'dataVersion': region == Region.cn
              ? '2026.p1103.cn.$cnVersion'
              : '2026.p1103.jp.$jpVersion',
          'regions': <String>['CN', 'JP'],
          'files': files,
        }),
      ),
    );
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async => _shards(region)[shard.filename]!;
}

Uint8List _syntheticExportBytes() {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, Object?>{
        'cache': <String, Object?>{
          'serverTime': 1777636800,
          'replaced': <String, Object?>{
            'userGame': <Object?>[
              <String, Object?>{
                'userId': '10001',
                'name': 'SYNTHETIC',
                'lv': '70',
                'qp': '12000',
                'stone': 15,
                'freeStone': '10',
                'chargeStone': '5',
                'mana': '12',
                'rarePri': '1',
                'actMax': '85',
              },
            ],
            'userItem': <Object?>[
              <String, Object?>{'itemId': '6501', 'num': '10'},
              <String, Object?>{'itemId': '6502', 'num': '0'},
            ],
            'userSvt': <Object?>[
              <String, Object?>{
                'id': '50001',
                'svtId': '100201',
                'lv': '90',
                'limitCount': '4',
                'skillLv1': '10',
                'skillLv2': '8',
                'skillLv3': '1',
                'status': '0',
              },
              <String, Object?>{
                'id': '50002',
                'svtId': '100201',
                'lv': '80',
                'limitCount': '2',
                'status': '0',
              },
              <String, Object?>{
                'id': '50004',
                'svtId': '940101',
                'lv': '1',
                'status': '0',
              },
              <String, Object?>{
                'id': '50005',
                'svtId': '888001',
                'lv': '1',
                'status': '0',
              },
              <String, Object?>{
                'id': '50006',
                'svtId': '888002',
                'lv': '1',
                'status': '0',
              },
              <String, Object?>{
                'id': '50007',
                'svtId': '770001',
                'lv': '1',
                'status': '0',
              },
              <String, Object?>{
                'id': '50008',
                'svtId': '100201',
                'status': '4',
              },
            ],
            'userSvtStorage': <Object?>[
              <String, Object?>{
                'id': '50003',
                'svtId': '100201',
                'status': '0',
                'lv': '1',
              },
            ],
            'userSvtCollection': <Object?>[
              <String, Object?>{
                'svtId': '100201',
                'status': '2',
                'friendship': '10',
                'friendshipRank': '0',
                'friendshipExceedCount': '0',
              },
            ],
            'userSvtCoin': <Object?>[],
            'userEquip': <Object?>[],
            'userGacha': <Object?>[],
          },
          'updated': <String, Object?>{},
          'deleted': <String, Object?>{},
        },
      }),
    ),
  );
}

void _expectProjection(
  WorkspaceController controller, {
  required Region region,
}) {
  final bool isCn = region == Region.cn;
  final snapshot = controller.activeAccountSnapshot!;
  final cardKindByInstance = <String, OwnedCardKind>{
    for (final card in snapshot.ownedCards)
      card.instanceId.value: card.cardKind,
  };
  expect(cardKindByInstance['50001'], OwnedCardKind.servant);
  expect(cardKindByInstance['50002'], OwnedCardKind.servant);
  expect(cardKindByInstance['50003'], OwnedCardKind.servant);
  expect(cardKindByInstance['50004'], OwnedCardKind.craftEssence);
  expect(
    cardKindByInstance['50005'],
    isCn ? OwnedCardKind.servant : OwnedCardKind.craftEssence,
  );
  expect(
    cardKindByInstance['50006'],
    isCn ? OwnedCardKind.craftEssence : OwnedCardKind.servant,
  );
  expect(cardKindByInstance['50007'], OwnedCardKind.unknown);
  expect(cardKindByInstance.containsKey('50008'), isFalse);
  expect(
    snapshot.ownedCards
        .where((card) => card.svtId == DecimalId('100201'))
        .length,
    3,
  );
  expect(
    snapshot.ownedCards
        .singleWhere((card) => card.instanceId == DecimalId('50003'))
        .inStorage,
    isTrue,
  );

  final itemKindById = <String, InventoryItemKind>{
    for (final item in snapshot.inventory) item.itemId.value: item.itemKind,
  };
  expect(
    itemKindById['6501'],
    isCn ? InventoryItemKind.item : InventoryItemKind.unknown,
  );
  expect(
    itemKindById['6502'],
    isCn ? InventoryItemKind.unknown : InventoryItemKind.item,
  );

  final report = controller.activeAccountReport!;
  expect(report.cardDistribution.totalServantInstances, 4);
  expect(report.cardDistribution.uniqueServantIds, 2);
  expect(report.cardDistribution.inStorageServants, 1);
  expect(report.cardDistribution.totalCeInstances, 2);
  expect(report.cardDistribution.inStorageCes, 0);
  expect(report.cardDistribution.unknownCards, 1);
  expect(report.bondDistribution.totalTrackedServants, 1);
  expect(report.bondDistribution.exactBondCount, 1);

  final unknownKeys = <String>{
    for (final entry in report.unknownCatalogEntries)
      '${entry.kind}:${entry.externalId.value}',
  };
  expect(unknownKeys, contains('card:770001'));
  expect(unknownKeys, contains(isCn ? 'item:6502' : 'item:6501'));
  expect(unknownKeys, isNot(contains(isCn ? 'item:6501' : 'item:6502')));

  final roster = controller.activeRosterDataset;
  final servant100201 = roster.servants.singleWhere(
    (entry) => entry.svtId == DecimalId('100201'),
  );
  expect(servant100201.allInstances.length, 3);
  expect(servant100201.sharedBond?.points.valueOrNull, 10);
  expect(
    roster.servants.any((entry) => entry.svtId == DecimalId('940101')),
    isFalse,
  );
  final ce940101 = roster.craftEssences.singleWhere(
    (entry) => entry.ceId == DecimalId('940101'),
  );
  expect(ce940101.allInstances.length, 1);
  final int regionSpecificServantId = isCn ? 888001 : 888002;
  final int regionSpecificCeId = isCn ? 888002 : 888001;
  expect(
    roster.servants.any(
      (entry) => entry.svtId == DecimalId('$regionSpecificServantId'),
    ),
    isTrue,
  );
  expect(
    roster.craftEssences.any(
      (entry) => entry.ceId == DecimalId('$regionSpecificCeId'),
    ),
    isTrue,
  );
}

List<String> _projectionSignature(WorkspaceController controller) {
  final snapshot = controller.activeAccountSnapshot!;
  final report = controller.activeAccountReport!;
  return <String>[
    for (final card in snapshot.ownedCards)
      'card:${card.instanceId.value}:${card.svtId.value}:${card.cardKind.code}:${card.inStorage}',
    for (final item in snapshot.inventory)
      'item:${item.itemId.value}:${item.quantity}:${item.itemKind.code}',
    'report:${report.cardDistribution.totalServantInstances}:${report.cardDistribution.uniqueServantIds}:${report.cardDistribution.totalCeInstances}:${report.cardDistribution.unknownCards}:${report.cardDistribution.inStorageServants}',
    'unknown:${report.unknownCatalogEntries.map((e) => '${e.kind}:${e.externalId.value}').join(',')}',
  ];
}

AppDependencies _deps(_ClassificationCatalogTransport transport) {
  final deps = AppDependencies.forTest(catalogTransport: transport);
  addTearDown(deps.dispose);
  return deps;
}

Future<void> _loadCatalog(WorkspaceController controller, Region region) async {
  controller.selectCatalogRegion(region);
  expect(await controller.refreshCatalog(), isTrue);
}

void _expectRawSnapshotUnclassified(
  AccountStore store,
  AccountKey accountKey,
  String snapshotId,
) {
  final raw = store.getSnapshot(
    accountKey: accountKey,
    snapshotId: snapshotId,
  )!;
  for (final card in raw.ownedCards) {
    expect(card.cardKind, OwnedCardKind.unknown);
  }
  for (final item in raw.inventory) {
    expect(item.itemKind, InventoryItemKind.unknown);
  }
}

void main() {
  group('P1.103 production import classification projection', () {
    test('catalog→import and import→catalog converge; raw snapshot stays immutable and import stays idempotent', () async {
      final bytes = _syntheticExportBytes();
      final transport = _ClassificationCatalogTransport();

      // Order 1: catalog → preview/commit through previewExportBytes.
      final deps1 = _deps(transport);
      final c1 = deps1.workspaceController;
      await _loadCatalog(c1, Region.cn);
      final preview1 = c1.previewExportBytes(
        bytes: bytes,
        confirmedRegion: Region.cn,
        confirmedChannel: AccountChannel.bilibiliAndroid,
      );
      expect(preview1?.isValid, isTrue);
      final previewCardKinds1 = <String, OwnedCardKind>{
        for (final card in preview1!.draft.ownedCards)
          card.instanceId.value: card.cardKind,
      };
      expect(previewCardKinds1['50001'], OwnedCardKind.servant);
      expect(previewCardKinds1['50004'], OwnedCardKind.craftEssence);
      expect(previewCardKinds1['50005'], OwnedCardKind.servant);
      expect(previewCardKinds1['50007'], OwnedCardKind.unknown);
      final commit1 = c1.commitPendingImport(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      );
      expect(commit1?.outcome, SyncOutcome.committed);
      final account1 = c1.activeAccountKey!;
      final rawId1 = commit1!.snapshotId;
      final rawHash1 = deps1.accountStore!
          .getSnapshot(accountKey: account1, snapshotId: rawId1)!
          .contentSha256;
      _expectRawSnapshotUnclassified(deps1.accountStore!, account1, rawId1);
      _expectProjection(c1, region: Region.cn);
      final signature1 = _projectionSignature(c1);

      // Order 2: import first (unknown), then catalog becomes ready.
      final tempDir = Directory.systemTemp.createTempSync('sheba_p1103_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final exportFile = File(p.join(tempDir.path, 'synthetic_export.json'))
        ..writeAsBytesSync(bytes);
      final deps2 = _deps(_ClassificationCatalogTransport());
      final c2 = deps2.workspaceController;
      final preview2 = c2.previewExportFile(
        filePath: exportFile.path,
        confirmedRegion: Region.cn,
        confirmedChannel: AccountChannel.bilibiliAndroid,
      );
      expect(preview2?.isValid, isTrue);
      expect(
        preview2!.draft.ownedCards.every(
          (card) => card.cardKind == OwnedCardKind.unknown,
        ),
        isTrue,
      );
      final commit2 = c2.commitPendingImport(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      );
      expect(commit2?.outcome, SyncOutcome.committed);
      final account2 = c2.activeAccountKey!;
      final rawId2 = commit2!.snapshotId;
      final raw2 = deps2.accountStore!.getSnapshot(
        accountKey: account2,
        snapshotId: rawId2,
      )!;
      expect(raw2.contentSha256, rawHash1);
      _expectRawSnapshotUnclassified(deps2.accountStore!, account2, rawId2);
      expect(c2.activeAccountReport!.cardDistribution.totalServantInstances, 0);
      expect(c2.activeAccountReport!.cardDistribution.unknownCards, 7);

      await _loadCatalog(c2, Region.cn);
      _expectProjection(c2, region: Region.cn);
      expect(_projectionSignature(c2), signature1);
      final rawAfterCatalog = deps2.accountStore!.getSnapshot(
        accountKey: account2,
        snapshotId: rawId2,
      )!;
      expect(rawAfterCatalog.contentSha256, raw2.contentSha256);
      _expectRawSnapshotUnclassified(deps2.accountStore!, account2, rawId2);

      // Re-import the same file after catalog readiness: classified preview,
      // but commit deduplicates against the same immutable raw snapshot.
      final previewAgain = c2.previewExportFile(
        filePath: exportFile.path,
        confirmedRegion: Region.cn,
        confirmedChannel: AccountChannel.bilibiliAndroid,
      );
      expect(previewAgain?.isValid, isTrue);
      expect(
        previewAgain!.draft.ownedCards
            .singleWhere((card) => card.instanceId.value == '50001')
            .cardKind,
        OwnedCardKind.servant,
      );
      final duplicate = c2.commitPendingImport(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      );
      expect(duplicate?.outcome, SyncOutcome.duplicateNoop);
      expect(duplicate?.snapshotId, rawId2);
      expect(deps2.accountStore!.listSnapshots(account2), hasLength(1));
      _expectProjection(c2, region: Region.cn);
    });

    test(
      'previewExportBytes and previewExportFile isolate same-ID CN/JP catalogs',
      () async {
        final bytes = _syntheticExportBytes();
        for (final pathKind in <String>['bytes', 'file']) {
          for (final region in Region.values) {
            final tempDir = Directory.systemTemp.createTempSync(
              'sheba_p1103_path_',
            );
            addTearDown(() => tempDir.deleteSync(recursive: true));
            final exportFile = File(p.join(tempDir.path, 'synthetic.json'))
              ..writeAsBytesSync(bytes);
            final deps = _deps(_ClassificationCatalogTransport());
            final controller = deps.workspaceController;
            await _loadCatalog(controller, Region.cn);
            await _loadCatalog(controller, Region.jp);
            final channel = region == Region.cn
                ? AccountChannel.bilibiliAndroid
                : AccountChannel.jpOfficial;
            final preview = pathKind == 'bytes'
                ? controller.previewExportBytes(
                    bytes: bytes,
                    confirmedRegion: region,
                    confirmedChannel: channel,
                  )
                : controller.previewExportFile(
                    filePath: exportFile.path,
                    confirmedRegion: region,
                    confirmedChannel: channel,
                  );
            expect(preview?.isValid, isTrue, reason: '$pathKind-$region');
            final previewCard = <String, OwnedCardKind>{
              for (final card in preview!.draft.ownedCards)
                card.instanceId.value: card.cardKind,
            };
            expect(
              previewCard['50005'],
              region == Region.cn
                  ? OwnedCardKind.servant
                  : OwnedCardKind.craftEssence,
              reason: '$pathKind-$region-50005',
            );
            expect(
              previewCard['50006'],
              region == Region.cn
                  ? OwnedCardKind.craftEssence
                  : OwnedCardKind.servant,
              reason: '$pathKind-$region-50006',
            );
            final previewItems = <String, InventoryItemKind>{
              for (final item in preview.draft.inventory)
                item.itemId.value: item.itemKind,
            };
            expect(
              previewItems['6501'],
              region == Region.cn
                  ? InventoryItemKind.item
                  : InventoryItemKind.unknown,
              reason: '$pathKind-$region-6501',
            );
            final commit = controller.commitPendingImport(
              region: region,
              channel: channel,
            );
            expect(commit?.outcome, SyncOutcome.committed);
            _expectProjection(controller, region: region);
          }
        }
      },
    );

    test('FGOCapture file bridge commits CN and JP separately without cross-region classification', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'sheba_p1103_bridge_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final transport = _ClassificationCatalogTransport();
      final fakeRunner = _TestFakeCaptureRunner();
      final deps = AppDependencies.forTest(
        catalogTransport: transport,
        captureRunner: fakeRunner,
        captureLocator: FgoCaptureOutputLocator(
          pollInterval: const Duration(milliseconds: 5),
        ),
        captureTasksRootDir: p.join(tempDir.path, 'sync_tasks'),
      );
      addTearDown(deps.dispose);
      final controller = deps.workspaceController;
      await _loadCatalog(controller, Region.cn);
      await _loadCatalog(controller, Region.jp);
      final bytes = _syntheticExportBytes();
      fakeRunner.onRun = (spec) async {
        final summaryDir = Directory(
          p.join(
            spec.isolatedOutputDir,
            FgoCaptureUpstreamPin.exportSummarySubdir,
          ),
        )..createSync(recursive: true);
        File(p.join(summaryDir.path, '01_cn_toplogin.json'))
            .writeAsBytesSync(bytes);
        File(p.join(summaryDir.path, '02_jp_toplogin.json'))
            .writeAsBytesSync(bytes);
        return 0;
      };
      controller.saveCaptureExecutablePath(
        p.join(tempDir.path, 'FGOCapture.exe'),
      );
      controller.setCaptureEnvConfirmed(true);
      await controller.startCaptureSync();
      expect(controller.captureCandidates, hasLength(2));

      final cnCandidate = controller.captureCandidates[0];
      final jpCandidate = controller.captureCandidates[1];
      final cnCommit = await controller.commitCaptureCandidate(
        candidateId: cnCandidate.candidateId,
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      );
      expect(cnCommit?.outcome, SyncOutcome.committed);
      final cnKey = controller.activeAccountKey!;
      final cnRaw = deps.accountStore!.getSnapshot(
        accountKey: cnKey,
        snapshotId: cnCommit!.snapshotId,
      )!;
      expect(cnRaw.sourceKind, SnapshotSourceKind.fgocaptureBridge);
      _expectProjection(controller, region: Region.cn);

      final jpCommit = await controller.commitCaptureCandidate(
        candidateId: jpCandidate.candidateId,
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
      );
      expect(jpCommit?.outcome, SyncOutcome.committed);
      final jpKey = controller.activeAccountKey!;
      expect(jpKey, isNot(cnKey));
      _expectProjection(controller, region: Region.jp);

      controller.selectAccount(cnKey);
      _expectProjection(controller, region: Region.cn);
      controller.selectAccount(jpKey);
      _expectProjection(controller, region: Region.jp);
      expect(deps.accountStore!.listProfiles(), hasLength(2));
    });

    test('catalog update and rollback recompute projection without rewriting the stored snapshot', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p1103_rb_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final transport = _ClassificationCatalogTransport();
      final deps = _deps(transport);
      final controller = deps.workspaceController;
      await _loadCatalog(controller, Region.cn);
      final preview = controller.previewExportBytes(
        bytes: _syntheticExportBytes(),
        confirmedRegion: Region.cn,
        confirmedChannel: AccountChannel.bilibiliAndroid,
      );
      expect(preview?.isValid, isTrue);
      final commit = controller.commitPendingImport(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      );
      expect(commit?.outcome, SyncOutcome.committed);
      final accountKey = controller.activeAccountKey!;
      final snapshotId = commit!.snapshotId;
      final rawHash = deps.accountStore!
          .getSnapshot(accountKey: accountKey, snapshotId: snapshotId)!
          .contentSha256;
      _expectProjection(controller, region: Region.cn);
      expect(deps.accountStore!.listSnapshots(accountKey), hasLength(1));

      transport.cnVersion = 'v2';
      expect(await controller.refreshCatalog(), isTrue);
      expect(
        controller.activeRosterCatalogMetadata?.dataVersion,
        contains('.v2'),
      );
      expect(
        controller.activeAccountReport!.cardDistribution.totalServantInstances,
        5,
      );
      expect(
        controller.activeAccountReport!.cardDistribution.uniqueServantIds,
        3,
      );
      expect(controller.activeAccountReport!.cardDistribution.unknownCards, 0);
      expect(
        controller.activeAccountSnapshot!.ownedCards
            .singleWhere((card) => card.instanceId.value == '50007')
            .cardKind,
        OwnedCardKind.servant,
      );
      expect(
        deps.accountStore!
            .getSnapshot(accountKey: accountKey, snapshotId: snapshotId)!
            .contentSha256,
        rawHash,
      );
      _expectRawSnapshotUnclassified(
        deps.accountStore!,
        accountKey,
        snapshotId,
      );

      expect(controller.rollbackCatalog(), isTrue);
      expect(
        controller.activeRosterCatalogMetadata?.dataVersion,
        contains('.v1'),
      );
      _expectProjection(controller, region: Region.cn);
      expect(
        deps.accountStore!
            .getSnapshot(accountKey: accountKey, snapshotId: snapshotId)!
            .contentSha256,
        rawHash,
      );
      _expectRawSnapshotUnclassified(
        deps.accountStore!,
        accountKey,
        snapshotId,
      );
    });
  });
}
