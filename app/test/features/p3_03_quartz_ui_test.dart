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
import 'package:sheba_quartz/sheba_quartz.dart';

List<int> _growth16() => List<int>.generate(16, (int i) => (i + 1) * 120);

final class _SyntheticP303CatalogTransport implements CatalogTransportPort {
  Map<String, Uint8List> _shards() {
    final List<Map<String, Object?>> servants = <Map<String, Object?>>[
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
        'id': 705,
        'collectionNo': 705,
        'name': '合成五星705',
        'classId': 1,
        'rarity': 5,
        'cost': 16,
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
          'timestamp': 1796000500,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': 1796000500,
          'dataVersion': region == Region.cn ? '2026.p303.cn' : '2026.p303.jp',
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
  group('P3.03 Desktop Quartz Savings Ledger & Bond Linkage UI', () {
    testWidgets(
      'shows integer currencies, 4 layer toggles, 2-banner deduction, CN Future Sight separation, bidirectional bond adoption & snapshot re-sync dedup, CN/JP isolation, and 800x600 zero overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppDependencies deps = AppDependencies.forTest(
          catalogTransport: _SyntheticP303CatalogTransport(),
        );
        addTearDown(deps.dispose);

        final cn = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '300001',
          alias: '国服攒石号',
        )!;
        final jp = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '300001',
          alias: '日服攒石号',
        )!;

        deps.workspaceController.selectCatalogRegion(Region.cn);
        expect(await deps.workspaceController.refreshCatalog(), isTrue);
        deps.workspaceController.selectCatalogRegion(Region.jp);
        expect(await deps.workspaceController.refreshCatalog(), isTrue);
        deps.workspaceController.selectCatalogRegion(Region.cn);

        final DateTime t1 = DateTime.utc(2026, 7, 1, 0, 0);
        final DateTime t2 = DateTime.utc(2026, 7, 6, 0, 0);

        // CN snapshot 1: 100 free SQ, 15 paid SQ, 2 tickets, 14 fragments (=2 SQ),
        // servant 702 at Lv.5 (712 pts, 8 pts away from Lv.6 +3 SQ!), 705 at Lv.5 (+3 SQ).
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-q1',
            accountKey: cn.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.03',
            dataVersion: '2026.p303.cn',
            completeness: SnapshotCompleteness.complete,
            freeStone: const DataPresence<int>.present(100),
            chargeStone: const DataPresence<int>.present(15),
            totalStone: const DataPresence<int>.present(115),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('4001'),
                quantity: const DataPresence<int>.present(2),
              ),
              SnapshotInventoryEntry(
                itemId: DecimalId('16'),
                quantity: const DataPresence<int>.present(14),
              ),
            ],
            bonds: <SnapshotBondEntry>[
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
                bondGroupId: DecimalId('705'),
                svtId: DecimalId('705'),
                status: 2,
                points: const DataPresence<int>.present(710),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        // JP snapshot: 300 free SQ, 0 paid SQ, 5 tickets (strictly isolated!).
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-q1',
            accountKey: jp.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.03',
            dataVersion: '2026.p303.jp',
            completeness: SnapshotCompleteness.complete,
            freeStone: const DataPresence<int>.present(300),
            chargeStone: const DataPresence<int>.present(0),
            totalStone: const DataPresence<int>.present(300),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('4001'),
                quantity: const DataPresence<int>.present(5),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: jp.accountKey, requestId: 1),
        );

        deps.workspaceController.refreshAccounts();
        deps.workspaceController.selectAccount(cn.accountKey);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Navigate to 召唤 (`nav_summon`); 战斗 is now wired in P5.03.
        expect(find.byKey(const Key('nav_battle')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nav_summon')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('quartz_ledger_view')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_free_stone_readout'))).data,
          equals('100 石'),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_paid_stone_readout'))).data,
          equals('15 石'),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_ticket_readout'))).data,
          equals('2 枚'),
        );

        // Add exact P3.03 2-banner scenario + confirmed +10 SQ + CN Future Sight banner!
        deps.workspaceController.upsertQuartzBanner(
          BannerBudgetPlan(
            bannerId: 'banner_a',
            name: 'A 池',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 10, 12, 0),
            dateSource: ScheduleDateSource.confirmedOfficial,
            plannedFreeStone: 60,
            plannedTickets: 1,
          ),
        );
        deps.workspaceController.upsertQuartzBanner(
          BannerBudgetPlan(
            bannerId: 'banner_b',
            name: 'B 池（未来视）',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 20, 12, 0),
            dateSource: ScheduleDateSource.estimatedFromJp,
            plannedFreeStone: 60,
          ),
        );
        deps.workspaceController.upsertQuartzCustomEntry(
          LedgerEntry(
            sourceKey: 'cn/campaign/confirmed_10',
            availableAtUtc: DateTime.utc(2026, 7, 15, 0, 0),
            currency: QuartzCurrency.freeStone,
            quantity: 10,
            evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
            status: LedgerEntryStatus.active,
            accountKey: cn.accountKey,
            scenarioId: 'sc-cn',
            label: '官方签到 10 石',
          ),
        );
        // Adopt 702 Lv.6 (+3 SQ) arriving before Banner A!
        deps.workspaceController.adoptVerifiedBondEvents(
          <ProjectedBondRewardEvent>[
            ProjectedBondRewardEvent(
              rewardId: 'bond/702/6',
              bondGroupId: DecimalId('702'),
              svtId: DecimalId('702'),
              targetRank: 6,
              requiredPoints: 720,
              remainingPoints: 8,
              freeStone: 3,
              isConfirmedUnlocked: true,
              reliableUpperBoundUtc: DateTime.utc(2026, 7, 5, 0, 0),
            ),
          ],
        );
        await tester.pumpAndSettle();

        // Verify CN confirmed vs Future Sight sections are visibly separated!
        expect(
          find.byKey(const Key('quartz_confirmed_section_header')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('quartz_future_sight_section_header')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('quartz_future_sight_badge_banner_b')),
          findsOneWidget,
        );

        // Conditional ON: A closing 43, B avail 53 / shortfall 7!
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_banner_free_banner_a'))).data,
          allOf(contains('可用 103石'), contains('结余 43石')),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_banner_free_banner_b'))).data,
          allOf(contains('可用 53石'), contains('缺口 7')),
        );

        // Toggle conditional layer OFF via UI -> B shortfall becomes 10!
        await tester.tap(find.byKey(const Key('quartz_toggle_conditional')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_banner_free_banner_b'))).data,
          allOf(contains('可用 50石'), contains('缺口 10')),
        );

        // Toggle conditional layer back ON -> B shortfall returns to 7!
        await tester.tap(find.byKey(const Key('quartz_toggle_conditional')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_banner_free_banner_b'))).data,
          allOf(contains('可用 53石'), contains('缺口 7')),
        );

        // Reverse bond query from Banner B shortfall -> prompts explicit confirmation!
        await tester.ensureVisible(
          find.byKey(const Key('quartz_reverse_bond_banner_b')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('quartz_reverse_bond_banner_b')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('quartz_pending_bond_adoption_banner')),
          findsOneWidget,
        );
        // Explicitly confirm adoption -> creates new Layer-3 revision without altering snapshot 100 SQ!
        await tester.tap(
          find.byKey(const Key('quartz_confirm_adopt_bond_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('quartz_pending_bond_adoption_banner')),
          findsNothing,
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_free_stone_readout'))).data,
          equals('100 石'),
          reason: 'Adopted conditional bond SQ must never mutate snapshot baseline',
        );

        // Sync newer Layer-2 snapshot (103 free SQ, 702 crossed Lv.6 at 724 pts):
        // old `bond/702/6` MUST be invalidated (Banner A available == 103, NEVER 106!).
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-q2',
            accountKey: cn.accountKey,
            serverAtUtc: t2,
            importedAtUtc: t2,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.03',
            dataVersion: '2026.p303.cn',
            completeness: SnapshotCompleteness.complete,
            freeStone: const DataPresence<int>.present(103),
            chargeStone: const DataPresence<int>.present(15),
            totalStone: const DataPresence<int>.present(118),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('4001'),
                quantity: const DataPresence<int>.present(2),
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                status: 2,
                points: const DataPresence<int>.present(724),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('705'),
                svtId: DecimalId('705'),
                status: 2,
                points: const DataPresence<int>.present(710),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
        );
        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_banner_free_banner_a'))).data,
          allOf(contains('期初 103'), contains('新增 0'), contains('可用 103石')),
        );
        expect(
          find.byKey(const Key('quartz_banner_invalidated_banner_a')),
          findsOneWidget,
        );

        // Verify Layer-3 persistence in SQLite (`account_plan_revisions`).
        expect(
          deps.accountStore!.listPlanRevisions(
            accountKey: cn.accountKey,
            planId: 'quartz_banner_ledger',
          ),
          isNotEmpty,
        );

        // Compact 800x600 viewport check -> zero overflow!
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Switch to JP account -> strictly isolated (300 SQ, 0 CN banners, no Future Sight section).
        deps.workspaceController.selectAccount(jp.accountKey);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('quartz_free_stone_readout'))).data,
          equals('300 石'),
        );
        expect(find.byKey(const Key('quartz_banner_card_banner_a')), findsNothing);
        expect(
          find.byKey(const Key('quartz_future_sight_section_header')),
          findsNothing,
        );
      },
    );
  });
}
