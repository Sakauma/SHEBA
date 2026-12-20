// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/roster/roster_snapshot_mapper.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

void main() {
  group('P2.01 Desktop Roster & Catalog Dex UI', () {
    testWidgets(
      'renders 1,000+ virtualized entries smoothly, filters accurately, preserves DataPresent(0) vs 待补充, and shows vector placeholder offline',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _SyntheticRosterTransport(
          cnVersion: '2026.12.scale',
          servantCount: 1020,
        );
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '1001',
          alias: '千人图鉴测试号',
        )!;
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-scale-1',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 1),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.01',
            dataVersion: '2026.12.scale',
            completeness: SnapshotCompleteness.complete,
            ownedCards: [
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('101'),
                svtId: DecimalId('100100'),
                cardKind: OwnedCardKind.servant,
                lv: 100,
                limitCount: 4,
                skillLv1: 10,
                skillLv2: 10,
                skillLv3: 10,
                npLv: 5,
              ),
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('102'),
                svtId: DecimalId('150000'),
                cardKind: OwnedCardKind.servant,
                inStorage: true,
                lv: 70,
                npLv: 1,
              ),
            ],
            inventory: [
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(0),
              ),
              SnapshotInventoryEntry(
                itemId: DecimalId('6502'),
                quantity: const DataPresence<int>.missing(),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 1,
          ),
        );
        deps.workspaceController.refreshAccounts();
        await deps.workspaceController.refreshCatalog();

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_roster')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('roster_dex_view')), findsOneWidget);
        expect(find.text('资料版本：2026.12.scale'), findsOneWidget);
        expect(find.text('当前匹配 1,020 条'), findsOneWidget);

        // Offline artwork degrades cleanly to crisp vector placeholder.
        expect(find.byKey(const Key('roster_vector_placeholder')), findsAtLeastNWidgets(1));

        // Virtualized ListView.builder scrolls smoothly across 1,000+ entries.
        await tester.drag(
          find.byKey(const Key('roster_virtual_list')),
          const Offset(0, -1800),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Filter to inStorage only -> exactly 1 servant matched.
        await tester.tap(find.byKey(const Key('roster_ownership_inStorage')));
        await tester.pumpAndSettle();
        expect(find.text('当前匹配 1 条'), findsOneWidget);

        // Reset and search by specific servant name deep in the 1,000+ list.
        await tester.tap(find.byKey(const Key('roster_reset_filters_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('roster_search_field')),
          '合成从者_1015',
        );
        await tester.pumpAndSettle();
        expect(find.text('当前匹配 1 条'), findsOneWidget);
        expect(find.text('合成从者_1015'), findsAtLeastNWidgets(1));

        // Switch to Items category and verify explicit 0 vs missing 待补充.
        await tester.tap(find.byKey(const Key('roster_reset_filters_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('roster_tab_items')));
        await tester.pumpAndSettle();

        final itemZeroRow = find.byKey(const Key('roster_item_row_6501'));
        final itemMissingRow = find.byKey(const Key('roster_item_row_6502'));
        expect(
          find.descendant(of: itemZeroRow, matching: find.text('0')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: itemMissingRow, matching: find.text('待补充')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'displays multi-instance servant breakdown with single shared bond, resolves 待图鉴映射 on v2 update, and creates plan draft',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _SyntheticRosterTransport(
          cnVersion: '2026.01.v1',
          servantCount: 3,
          includeExtraServant999500: false,
        );
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '1002',
          alias: '多实例验证号',
        )!;
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-multi-1',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 2),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.01',
            dataVersion: '2026.01.v1',
            completeness: SnapshotCompleteness.complete,
            ownedCards: [
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('301'),
                svtId: DecimalId('100100'),
                cardKind: OwnedCardKind.servant,
                inStorage: false,
                lv: 120,
                limitCount: 4,
                skillLv1: 10,
                skillLv2: 10,
                skillLv3: 10,
                npLv: 5,
              ),
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('302'),
                svtId: DecimalId('100100'),
                cardKind: OwnedCardKind.servant,
                inStorage: true,
                lv: 80,
                limitCount: 2,
                skillLv1: 4,
                skillLv2: 4,
                skillLv3: 4,
                npLv: 1,
              ),
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('303'),
                svtId: DecimalId('999500'),
                cardKind: OwnedCardKind.unknown,
                lv: 90,
                npLv: 2,
              ),
            ],
            bonds: [
              SnapshotBondEntry(
                bondGroupId: DecimalId('100100'),
                svtId: DecimalId('100100'),
                status: 2,
                points: const DataPresence<int>.present(1090000),
                rank: const DataPresence<int>.present(10),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(15),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 1,
          ),
        );
        deps.workspaceController.refreshAccounts();
        await deps.workspaceController.refreshCatalog();

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_roster')));
        await tester.pumpAndSettle();

        // Multi-instance detail inspector for 100100: both instances shown, single shared bond.
        await tester.tap(find.byKey(const Key('roster_svt_row_100100')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('roster_detail_shared_bond')), findsOneWidget);
        expect(find.text('1,090,000'), findsOneWidget);
        expect(find.byKey(const Key('roster_instance_card_301')), findsOneWidget);
        expect(find.byKey(const Key('roster_instance_card_302')), findsOneWidget);
        expect(find.text('保管室实例（默认不加入可部署阵容）'), findsOneWidget);

        // Unknown ID 999500 shows 待图鉴映射 badge under v1.
        expect(find.byKey(const Key('roster_unknown_count_badge')), findsOneWidget);
        await tester.tap(find.byKey(const Key('roster_ownership_unknown')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('roster_svt_row_999500')), findsOneWidget);
        expect(find.textContaining('待图鉴映射'), findsAtLeastNWidgets(1));

        // Upgrade catalog to v2 including 999500 -> 待图鉴映射 resolves cleanly!
        transport
          ..cnVersion = '2026.02.v2'
          ..includeExtraServant999500 = true;
        await tester.tap(find.byKey(const Key('roster_refresh_catalog_button')));
        await tester.pumpAndSettle();

        expect(find.text('资料版本：2026.02.v2'), findsOneWidget);
        expect(find.byKey(const Key('roster_unknown_count_badge')), findsNothing);

        await tester.tap(find.byKey(const Key('roster_ownership_all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('roster_svt_row_999500')));
        await tester.pumpAndSettle();
        expect(find.text('新增实装从者'), findsAtLeastNWidgets(1));

        // Create explicit development target from servant instance -> persists Layer-3 target and switches to 养成.
        await tester.tap(find.byKey(const Key('roster_create_plan_303')));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.route, equals(ShellRoute.development));
        expect(
          deps.workspaceController.activeMaterialState.servantTargets,
          hasLength(1),
        );
        expect(
          deps.workspaceController.activeMaterialState.servantTargets.single.svtId,
          equals(DecimalId('999500')),
        );
      },
    );

    testWidgets(
      'isolates CN and JP rosters on account switch and renders cleanly at 800x600 with zero overflow or anti-patterns',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _SyntheticRosterTransport(
          cnVersion: '2026.cn.v1',
          jpVersion: '2026.jp.v2',
          servantCount: 5,
        );
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final cnProfile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '2001',
          alias: '国服主号',
        )!;
        final jpProfile = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '2001',
          alias: '日服主号',
        )!;

        // Seed distinct CN and JP catalogs.
        deps.workspaceController.selectCatalogRegion(Region.cn);
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.selectCatalogRegion(Region.jp);
        await deps.workspaceController.refreshCatalog();

        // Start on CN account.
        deps.workspaceController.selectAccount(cnProfile.accountKey);
        deps.workspaceController.selectRoute(ShellRoute.roster);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('roster_dex_view')), findsOneWidget);
        expect(find.text('资料版本：2026.cn.v1'), findsOneWidget);
        expect(find.text('国服'), findsAtLeastNWidgets(1));

        // Anti-pattern check: zero disclaimers, dev jargon, or unbuilt nav buttons.
        for (final forbidden in [
          '仅供参考',
          '风险自负',
          '本工具不负责',
          'TODO',
          'P2.01',
          '开发中',
          '敬请期待',
        ]) {
          expect(find.textContaining(forbidden), findsNothing);
        }
        expect(find.text('召唤'), findsNothing);
        expect(find.text('战斗'), findsNothing);

        // Switch to JP account -> immediately shows JP catalog version and region with zero cross-bleed.
        deps.workspaceController.selectAccount(jpProfile.accountKey);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('资料版本：2026.jp.v2'), findsOneWidget);
        expect(find.text('日服'), findsAtLeastNWidgets(1));
        expect(find.text('资料版本：2026.cn.v1'), findsNothing);
      },
    );

    testWidgets(
      'end-to-end P1.02 CaptureImportPipeline -> mapSnapshotToRosterInput -> RosterDexView binds userEquip mystic code and userSvtCoin with zero unknown entries',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _SyntheticRosterTransport(
          cnVersion: '2026.12.e2e',
          servantCount: 2,
        );
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        await deps.workspaceController.refreshCatalog();

        // Feed a real P1.02 toplogin-shaped payload including userSvt,
        // userSvtStorage, userSvtCollection, userItem, userSvtCoin, userEquip.
        final capturePayload = jsonEncode({
          'cache': {
            'replaced': {
              'userGame': [
                {
                  'userId': 3001,
                  'name': '端到端验证御主',
                  'lv': 160,
                  'qp': 50000000,
                  'freeStone': 120,
                  'chargeStone': 30,
                  'stone': 150,
                  'mana': 5000,
                  'rarePri': 20,
                  'actMax': 142,
                },
              ],
              'userSvt': [
                {
                  'userId': 3001,
                  'id': 70001,
                  'svtId': 100100,
                  'lv': 100,
                  'limitCount': 4,
                  'skillLv1': 10,
                  'skillLv2': 10,
                  'skillLv3': 10,
                  'treasureDeviceLv1': 3,
                  'exceedCount': 2,
                  'status': 0,
                  'isLock': true,
                },
              ],
              'userSvtStorage': [
                {
                  'userId': 3001,
                  'id': 70002,
                  'svtId': 100100,
                  'lv': 70,
                  'limitCount': 2,
                  'skillLv1': 4,
                  'skillLv2': 4,
                  'skillLv3': 4,
                  'treasureDeviceLv1': 1,
                  'status': 0,
                },
              ],
              'userSvtCollection': [
                {
                  'userId': 3001,
                  'svtId': 100100,
                  'status': 2,
                  'friendship': 1090000,
                  'friendshipRank': 10,
                  'friendshipExceedCount': 2,
                },
              ],
              'userItem': [
                {'userId': 3001, 'itemId': 6501, 'num': 42},
                {'userId': 3001, 'itemId': 6502, 'num': 0},
              ],
              'userSvtCoin': [
                {'userId': 3001, 'svtId': 100100, 'num': 240},
              ],
              'userEquip': [
                {'userId': 3001, 'equipId': 200, 'lv': 10},
              ],
            },
          },
        });

        final report = CaptureImportPipeline.parseBytes(
          Uint8List.fromList(utf8.encode(capturePayload)),
          context: const ImportParseContext(
            confirmedRegion: Region.cn,
            confirmedChannel: AccountChannel.bilibiliAndroid,
            dataVersion: '2026.12.e2e',
          ),
        );
        expect(report.isValid, isTrue);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '3001',
          alias: '端到端验证御主',
        )!;
        final snapshot = report.draft.toSnapshotRecord(
          accountKey: profile.accountKey,
          snapshotId: 'snap-e2e-p102',
        );

        // Verify pure mapper + builder invariants directly on real P1.02 output.
        final mappedInput = mapSnapshotToRosterInput(
          snapshot: snapshot,
          region: Region.cn,
        );
        final builtDataset = RosterViewBuilder.build(
          region: Region.cn,
          catalog: deps.workspaceController.activeRosterCatalog,
          account: mappedInput,
        );
        expect(builtDataset.totalUnknownCount, equals(0));
        expect(
          builtDataset.mysticCodesById[DecimalId('200')]!.level.valueOrNull,
          equals(10),
        );
        expect(
          builtDataset.servantsById[DecimalId('100100')]!.coinQuantity.valueOrNull,
          equals(240),
        );
        expect(
          builtDataset.servantsById[DecimalId('100100')]!.deployableInstances,
          hasLength(1),
        );
        expect(
          builtDataset.servantsById[DecimalId('100100')]!.storageInstances,
          hasLength(1),
        );

        // Commit into SQLite and verify RosterDexView renders coins & mystic code cleanly.
        deps.accountStore!.commitSnapshot(
          snapshot: snapshot,
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 1,
          ),
        );
        deps.workspaceController.refreshAccounts();

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_roster')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('roster_unknown_count_badge')), findsNothing);
        await tester.tap(find.byKey(const Key('roster_svt_row_100100')));
        await tester.pumpAndSettle();

        // Servant detail inspector shows Servant Coin count (240) and both instances.
        expect(find.text('从者硬币'), findsOneWidget);
        expect(find.text('240'), findsOneWidget);
        expect(find.byKey(const Key('roster_instance_card_70001')), findsOneWidget);
        expect(find.byKey(const Key('roster_instance_card_70002')), findsOneWidget);

        // Mystic Codes tab shows decoded equipId 200 at Lv.10 / 10 (never 待补充).
        await tester.tap(find.byKey(const Key('roster_tab_mysticCodes')));
        await tester.pumpAndSettle();
        final mcRow = find.byKey(const Key('roster_mc_row_200'));
        expect(mcRow, findsOneWidget);
        expect(
          find.descendant(of: mcRow, matching: find.textContaining('Lv.10 / 10')),
          findsOneWidget,
        );
      },
    );
  });
}

final class _SyntheticRosterTransport implements CatalogTransportPort {
  _SyntheticRosterTransport({
    required this.cnVersion,
    this.jpVersion = '2026.jp.v1',
    this.servantCount = 10,
    this.includeExtraServant999500 = false,
  });

  String cnVersion;
  String jpVersion;
  int servantCount;
  bool includeExtraServant999500;

  Map<String, Uint8List> _shards(Region region) {
    final servants = <Map<String, Object?>>[
      for (var i = 1; i <= servantCount; i++)
        {
          'id': 100000 + i * 100,
          'collectionNo': i,
          'name': region == Region.cn ? '合成从者_$i' : 'JP合成从者_$i',
          'classId': (i % 7) + 1,
          'rarity': (i % 5) + 1,
          'cost': 16,
          'regions': ['CN', 'JP'],
          'bondGrowth': [0, 1000, 3000, 6000, 10000, 20000, 50000, 100000, 200000, 500000, 1000000, 1200000],
          'icon': 'https://example.invalid/svt/${100000 + i * 100}.png',
        },
      if (includeExtraServant999500)
        {
          'id': 999500,
          'collectionNo': 450,
          'name': '新增实装从者',
          'classId': 5,
          'rarity': 5,
          'cost': 16,
          'regions': ['CN', 'JP'],
          'skillMaterials': {
            '1': {
              'items': [
                {'itemId': 6501, 'amount': 8},
              ],
              'qp': 100000,
            },
          },
        },
    ];

    final map = <String, String>{
      'servants.json': jsonEncode(servants),
      'craft_essences.json': jsonEncode([
        {
          'id': 940001,
          'collectionNo': 34,
          'name': '合成礼装甲',
          'rarity': 5,
          'cost': 12,
          'regions': ['CN', 'JP'],
        },
      ]),
      'command_codes.json': jsonEncode([
        {
          'id': 3001,
          'collectionNo': 1,
          'name': '合成纹章甲',
          'rarity': 5,
          'regions': ['CN', 'JP'],
        },
      ]),
      'mystic_codes.json': jsonEncode({
        '200': {
          'id': 200,
          'name': '合成御主礼装',
          'maxLevel': 10,
          'regions': ['CN', 'JP'],
        },
      }),
      'items.json': jsonEncode({
        '6501': {'id': 6501, 'name': '合成素材甲', 'category': 'material', 'priority': 20},
        '6502': {'id': 6502, 'name': '合成素材乙', 'category': 'material', 'priority': 10},
      }),
    };
    return {
      for (final e in map.entries) e.key: Uint8List.fromList(utf8.encode(e.value)),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards(region);
    final keyMap = {
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'command_codes.json': 'commandCodes',
      'mystic_codes.json': 'mysticCodes',
      'items.json': 'items',
    };
    final files = <String, Object?>{
      for (final e in shards.entries)
        e.key: {
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000200,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'timestamp': 1796000200,
          'dataVersion': region == Region.cn ? cnVersion : jpVersion,
          'regions': ['CN', 'JP'],
          'files': files,
        }),
      ),
    );
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async {
    return _shards(region)[shard.filename]!;
  }
}
