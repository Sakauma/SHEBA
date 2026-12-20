// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

void main() {
  group('P2.02 Development Targets & Material Demand Desktop UI', () {
    testWidgets(
      'creates development target from Roster Dex, prefills 60+30-50=40, edits to 15, shows provenance, and persists in Layer 3',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P202CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '4001',
          alias: '养成预填验证号',
        )!;
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-p202-1',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 10, 1),
            serverAtUtc: DateTime.utc(2026, 12, 10, 1),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.02',
            dataVersion: '2026.12.p202',
            completeness: SnapshotCompleteness.complete,
            ownedCards: [
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('901'),
                svtId: DecimalId('100100'),
                cardKind: OwnedCardKind.servant,
                lv: 50,
                limitCount: 1,
                skillLv1: 1,
                skillLv2: 10,
                skillLv3: 10,
                npLv: 1,
              ),
            ],
            inventory: [
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(50),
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

        // 1. Start from 图鉴 -> select servant 100100 -> click 创建养成计划.
        await tester.tap(find.byKey(const Key('nav_roster')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('roster_svt_row_100100')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('roster_create_plan_901')));
        await tester.pumpAndSettle();

        expect(deps.workspaceController.route, equals(ShellRoute.development));
        expect(find.byKey(const Key('material_development_view')), findsOneWidget);

        // Adjust target 100100 to ascension 1->2 (20) + skill1 1->2 (40) = 60,
        // and add target 100200 skill1 1->2 = 30 -> gross 90.
        deps.workspaceController.upsertServantDevelopmentTarget(
          ServantDevelopmentTarget(
            targetId: 'svt_100100_inst_901',
            svtId: DecimalId('100100'),
            instanceId: DecimalId('901'),
            current: ServantUpgradeState(
              ascension: 1,
              activeSkills: const [1, 10, 10],
            ),
            target: ServantUpgradeState(
              ascension: 2,
              activeSkills: const [2, 10, 10],
            ),
            label: '合成五星甲',
          ),
        );
        deps.workspaceController.upsertServantDevelopmentTarget(
          ServantDevelopmentTarget(
            targetId: 'svt_100200',
            svtId: DecimalId('100200'),
            current: ServantUpgradeState(
              ascension: 4,
              activeSkills: const [1, 10, 10],
            ),
            target: ServantUpgradeState(
              ascension: 4,
              activeSkills: const [2, 10, 10],
            ),
            label: '合成五星乙',
          ),
        );
        await tester.pumpAndSettle();

        // Expand provenance on item 6501 (gross 90 = 20 + 40 + 30).
        await tester.tap(find.byKey(const Key('material_breakdown_item_6501')));
        await tester.pumpAndSettle();
        expect(find.textContaining('灵基再临'), findsAtLeastNWidgets(1));
        expect(find.textContaining('主动技能'), findsAtLeastNWidgets(1));

        // 2. Click 预填至本轮需求 -> 60 + 30 - 50 = 40!
        await tester.tap(find.byKey(const Key('material_apply_prefill_button')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_requested_6501')),
              )
              .data,
          equals('40'),
        );

        // 3. Edit 40 -> 15 via dialog -> solver/UI reflects 15.
        await tester.tap(find.byKey(const Key('material_edit_demand_6501')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('material_edit_qty_field')),
          '15',
        );
        await tester.tap(find.byKey(const Key('material_save_demand_button')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_requested_6501')),
              )
              .data,
          equals('15'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_remaining_6501')),
              )
              .data,
          equals('15'),
        );

        // 4. Verify Layer-3 persistence in account_plan_revisions.
        final revisions = deps.accountStore!.listPlanRevisions(
          accountKey: profile.accountKey,
          planId: 'material_development',
        );
        expect(revisions, isNotEmpty);
        expect(revisions.last.inputsJson, contains('"requested":15'));
      },
    );

    testWidgets(
      'preserves manual target Q=100 across S02 snapshot syncs (B=80 -> S=105 -> S=105 => remaining 100 -> 75 -> 75) and never resurrects deleted targets',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P202CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '4002',
          alias: '对账验证号',
        )!;
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-s02-base',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 11, 1),
            serverAtUtc: DateTime.utc(2026, 12, 11, 1),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.02',
            dataVersion: '2026.12.p202',
            completeness: SnapshotCompleteness.complete,
            inventory: [
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(80),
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

        await tester.tap(find.byKey(const Key('nav_development')));
        await tester.pumpAndSettle();

        // Enter manual demand 6501 -> Q = 100 (stock is 80; first remaining MUST be 100).
        await tester.enterText(
          find.byKey(const Key('material_manual_item_field')),
          '6501',
        );
        await tester.enterText(
          find.byKey(const Key('material_manual_qty_field')),
          '100',
        );
        await tester.tap(find.byKey(const Key('material_add_manual_button')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_requested_6501')),
              )
              .data,
          equals('100'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_remaining_6501')),
              )
              .data,
          equals('100'),
        );

        // Sync newer Layer-2 snapshot with stock 105 -> requested stays 100, remaining drops to 75!
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-s02-sync-1',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 11, 2),
            serverAtUtc: DateTime.utc(2026, 12, 11, 2),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.02',
            dataVersion: '2026.12.p202',
            completeness: SnapshotCompleteness.complete,
            inventory: [
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(105),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 2,
          ),
        );
        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_requested_6501')),
              )
              .data,
          equals('100'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_remaining_6501')),
              )
              .data,
          equals('75'),
        );

        // Second sync still at 105 -> remaining stays 75 (never double-applies +25).
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-s02-sync-2',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 11, 3),
            serverAtUtc: DateTime.utc(2026, 12, 11, 3),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.02',
            dataVersion: '2026.12.p202',
            completeness: SnapshotCompleteness.complete,
            inventory: [
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(105),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 3,
          ),
        );
        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_requested_6501')),
              )
              .data,
          equals('100'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('material_demand_remaining_6501')),
              )
              .data,
          equals('75'),
        );

        // Delete demand line -> disappears and never resurrects on subsequent refresh.
        await tester.tap(find.byKey(const Key('material_demand_delete_6501')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('material_demand_row_6501')), findsNothing);

        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('material_demand_row_6501')), findsNothing);
      },
    );

    testWidgets(
      'isolates CN and JP development targets/demands on account switch and renders cleanly at 800x600 with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P202CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final cnProfile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '4003',
          alias: '国服养成号',
        )!;
        deps.workspaceController.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 100,
        );

        final jpProfile = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '4003',
          alias: '日服养成号',
        )!;
        deps.workspaceController.upsertManualDemandLine(
          itemId: DecimalId('6502'),
          requested: 55,
        );

        deps.workspaceController.selectCatalogRegion(Region.cn);
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.selectCatalogRegion(Region.jp);
        await deps.workspaceController.refreshCatalog();

        deps.workspaceController.selectAccount(cnProfile.accountKey);
        deps.workspaceController.selectRoute(ShellRoute.development);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('material_development_view')), findsOneWidget);
        expect(find.byKey(const Key('material_demand_row_6501')), findsOneWidget);
        expect(find.byKey(const Key('material_demand_row_6502')), findsNothing);

        // Zero anti-patterns or unbuilt modules.
        for (final forbidden in [
          '仅供参考',
          '风险自负',
          '本工具不负责',
          'TODO',
          'P2.02',
          '开发中',
          '敬请期待',
        ]) {
          expect(find.textContaining(forbidden), findsNothing);
        }
        expect(find.text('召唤'), findsNothing);
        expect(find.text('战斗'), findsNothing);

        // Switch to JP account -> isolated JP demand only.
        deps.workspaceController.selectAccount(jpProfile.accountKey);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('material_demand_row_6502')), findsOneWidget);
        expect(find.byKey(const Key('material_demand_row_6501')), findsNothing);
      },
    );
  });
}

final class _P202CatalogTransport implements CatalogTransportPort {
  Map<String, Uint8List> _shards() {
    final map = <String, String>{
      'servants.json': jsonEncode([
        {
          'id': 100100,
          'collectionNo': 2,
          'name': '合成五星甲',
          'classId': 1,
          'rarity': 5,
          'cost': 16,
          'lvMax': 90,
          'regions': ['CN', 'JP'],
          'ascensionMaterials': {
            '1': {
              'items': [
                {'itemId': 6501, 'amount': 20},
              ],
              'qp': 300000,
            },
            '2': {
              'items': [
                {'itemId': 6502, 'amount': 5},
              ],
              'qp': 500000,
            },
            '3': {
              'items': [
                {'itemId': 6502, 'amount': 10},
              ],
              'qp': 1000000,
            },
          },
          'skillMaterials': {
            '1': {
              'items': [
                {'itemId': 6501, 'amount': 40},
              ],
              'qp': 200000,
            },
          },
          'coin': {
            'item': {'id': 90100100},
          },
        },
        {
          'id': 100200,
          'collectionNo': 3,
          'name': '合成五星乙',
          'classId': 5,
          'rarity': 5,
          'cost': 16,
          'lvMax': 90,
          'regions': ['CN', 'JP'],
          'skillMaterials': {
            '1': {
              'items': [
                {'itemId': 6501, 'amount': 30},
              ],
              'qp': 200000,
            },
          },
          'coin': {
            'item': {'id': 90100200},
          },
        },
      ]),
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
    final shards = _shards();
    final keyMap = {'servants.json': 'servants', 'items.json': 'items'};
    final files = <String, Object?>{
      for (final e in shards.entries)
        e.key: {
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000300,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'timestamp': 1796000300,
          'dataVersion': '2026.12.p202',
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
  }) async =>
      _shards()[shard.filename]!;
}
