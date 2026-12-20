// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

List<int> _growth16() => List<int>.generate(16, (int i) => (i + 1) * 120);

final class _SyntheticBondCatalogTransport implements CatalogTransportPort {
  Map<String, Uint8List> _shards() {
    final List<Map<String, Object?>> servants = <Map<String, Object?>>[
      <String, Object?>{
        'id': 701,
        'collectionNo': 701,
        'name': '合成五星701',
        'classId': 1,
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _growth16(),
      },
      <String, Object?>{
        'id': 702,
        'collectionNo': 702,
        'name': '合成五星702',
        'classId': 5,
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _growth16(),
      },
      <String, Object?>{
        'id': 703,
        'collectionNo': 703,
        'name': '缺点数从者703',
        'classId': 2,
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _growth16(),
      },
      <String, Object?>{
        'id': 800100,
        'collectionNo': 1,
        'name': '玛修',
        'classId': 8,
        'rarity': 4,
        'cost': 0,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _growth16(),
      },
    ];
    final Map<String, String> map = <String, String>{
      'servants.json': jsonEncode(servants),
      'craft_essences.json': jsonEncode(const <Object?>[]),
      'command_codes.json': jsonEncode(const <Object?>[]),
      'mystic_codes.json': jsonEncode(const <String, Object?>{}),
      'items.json': jsonEncode(<String, Object?>{
        '2': <String, Object?>{
          'id': 2,
          'name': '圣晶石',
          'category': 'special',
          'priority': 2,
        },
        '1000': <String, Object?>{
          'id': 1000,
          'name': '迦勒底梦火',
          'category': 'special',
          'priority': 1,
        },
      }),
    };
    return <String, Uint8List>{
      for (final MapEntry<String, String> e in map.entries)
        e.key: Uint8List.fromList(utf8.encode(e.value)),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final Map<String, Uint8List> shards = _shards();
    final Map<String, String> keyMap = <String, String>{
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'command_codes.json': 'commandCodes',
      'mystic_codes.json': 'mysticCodes',
      'items.json': 'items',
    };
    final Map<String, Object?> files = <String, Object?>{
      for (final MapEntry<String, Uint8List> e in shards.entries)
        e.key: <String, Object?>{
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000300,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': 1796000300,
          'dataVersion': region == Region.cn ? '2026.p301.cn' : '2026.p301.jp',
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
  }) async =>
      _shards()[shard.filename]!;
}

void main() {
  group('P3.01 Desktop Bond Thresholds & Unlocked Cap UI', () {
    testWidgets(
      'displays verified unlocked caps, excludes DataMissing, keeps dreamfire advisory isolated from formal SQ, updates on real snapshot unlock, isolates CN/JP, and fits 800x600 without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest(
          catalogTransport: _SyntheticBondCatalogTransport(),
        );
        addTearDown(deps.dispose);

        final cn = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '100001',
          alias: '国服羁绊号',
        )!;
        final jp = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '100001',
          alias: '日服羁绊号',
        )!;

        // Refresh CN & JP offline test catalogs.
        deps.workspaceController.selectCatalogRegion(Region.cn);
        expect(
          await deps.workspaceController.refreshCatalog(),
          isTrue,
          reason: 'CN catalog refresh failed: ${deps.workspaceController.catalogError}',
        );
        deps.workspaceController.selectCatalogRegion(Region.jp);
        expect(
          await deps.workspaceController.refreshCatalog(),
          isTrue,
          reason: 'JP catalog refresh failed: ${deps.workspaceController.catalogError}',
        );
        deps.workspaceController.selectCatalogRegion(Region.cn);

        final t1 = DateTime.utc(2026, 6, 1, 12);
        final t2 = DateTime.utc(2026, 6, 2, 12);

        // CN snapshot 1:
        // - 701: capped at Lv10 (1200 pts, exceed 0) -> 0 formal SQ unlocked
        // - 702: Lv5 (712 pts, exceed 0) -> Lv6..9 unlocked = 3*4 = 12 SQ (next Lv6: +3 石, 还差 8 点)
        // - 800100 (Mash): Lv5 (600 pts, exceed 2 -> cap Lv7) -> Lv6..7 = 2*2 = 4 SQ
        // - 703: missing points -> excluded (`待补充`)
        // - Dreamfire inventory: 5 (MUST NOT inflate formal SQ!)
        // Total formal unlocked SQ = 12 + 4 = 16 石.
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-1',
            accountKey: cn.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.01',
            dataVersion: '2026.p301.cn',
            completeness: SnapshotCompleteness.complete,
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('1000'),
                quantity: const DataPresence<int>.present(5),
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(1200),
                rank: const DataPresence<int>.present(10),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                status: 2,
                points: const DataPresence<int>.present(712),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('800100'),
                svtId: DecimalId('800100'),
                status: 2,
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(2),
                unlockedMaxRank: const DataPresence<int>.present(7),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('703'),
                svtId: DecimalId('703'),
                status: 2,
                points: const DataPresence<int>.missing(reason: 'omitted'),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        // JP snapshot: 701 already unlocked to Lv11 (exceed 1, 1200 pts) -> 30 SQ formal!
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-1',
            accountKey: jp.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.01',
            dataVersion: '2026.p301.jp',
            completeness: SnapshotCompleteness.complete,
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(1200),
                rank: const DataPresence<int>.present(10),
                exceedCount: const DataPresence<int>.present(1),
                unlockedMaxRank: const DataPresence<int>.present(11),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: jp.accountKey, requestId: 1),
        );

        deps.workspaceController.refreshAccounts();
        deps.workspaceController.selectAccount(cn.accountKey);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_bond')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bond_overview_view')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('bond_formal_unlocked_sq'))).data,
          equals('16 石'),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bond_dreamfire_stock_badge'))).data,
          equals('5 枚'),
        );

        // Next threshold for 702 shows Lv6 (+3 石) and 还差 8 点.
        expect(
          tester.widget<Text>(find.byKey(const Key('bond_servant_next_702'))).data,
          allOf(contains('Lv.6'), contains('+3 石'), contains('还差 8 点')),
        );
        // 703 with DataMissing points is visibly excluded (`待补充`).
        expect(
          tester.widget<Text>(find.byKey(const Key('bond_servant_exclusion_703'))).data,
          contains('缺少精确羁绊点数'),
        );

        // Open read-only dreamfire advisory -> suggests 701 (+30 石潜力) while
        // formal unlocked SQ remains STRICTLY 16 石 (never inflated!).
        await tester.tap(find.byKey(const Key('bond_toggle_advisory_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bond_dreamfire_advisory_panel')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('bond_advisory_item_701')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('bond_formal_unlocked_sq'))).data,
          equals('16 石'),
        );

        // Compact 800x600 viewport check with advisory open -> zero overflow!
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Real CN snapshot 2 confirms 701 exceedCount=1 -> formal unlocked SQ updates 16 -> 46 石!
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-2',
            accountKey: cn.accountKey,
            serverAtUtc: t2,
            importedAtUtc: t2,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.01',
            dataVersion: '2026.p301.cn',
            completeness: SnapshotCompleteness.complete,
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('1000'),
                quantity: const DataPresence<int>.present(4),
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(1200),
                rank: const DataPresence<int>.present(10),
                exceedCount: const DataPresence<int>.present(1),
                unlockedMaxRank: const DataPresence<int>.present(11),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                status: 2,
                points: const DataPresence<int>.present(712),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('800100'),
                svtId: DecimalId('800100'),
                status: 2,
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(2),
                unlockedMaxRank: const DataPresence<int>.present(7),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
        );
        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bond_formal_unlocked_sq'))).data,
          equals('46 石'),
        );

        // Switch to JP account -> strictly isolated (30 石, 0 CN servants like 702/Mash).
        deps.workspaceController.selectAccount(jp.accountKey);
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bond_formal_unlocked_sq'))).data,
          equals('30 石'),
        );
        expect(find.byKey(const Key('bond_servant_row_701')), findsOneWidget);
        expect(find.byKey(const Key('bond_servant_row_702')), findsNothing);
      },
    );
  });
}
