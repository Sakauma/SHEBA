// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

void main() {
  group('P2.04 Event Shop, Points, Lottery & Cashflow Desktop UI', () {
    testWidgets(
      'displays mutually exclusive shop branches (10 coins vs two price-8 items), Box-2 start excluding Box 1, and persists choices in Layer 3',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P204CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '6001',
          alias: '箱池验证号',
        )!;
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 5),
        );
        deps.workspaceController.setEventSelected(DecimalId('9001'), true);
        // Set confirmed starting currency: 10 gold coins (competing two price-8
        // shop entries) and 11 silver coins (price-4 limit-2 entry).
        deps.workspaceController.setEventCashflowParams(
          eventId: DecimalId('9001'),
          previewRuns: 0,
          startingNaturalAp: 40,
          startingCurrencyBalances: {
            DecimalId('9401'): 11,
            DecimalId('9402'): 10,
          },
        );

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_events')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('event_tab_rewards')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('event_rewards_panel')), findsOneWidget);
        expect(find.byKey(const Key('shop_mutex_badge_9402')), findsOneWidget);
        expect(find.byKey(const Key('shop_branch_chip_9402_0')), findsOneWidget);
        expect(find.byKey(const Key('shop_branch_chip_9402_1')), findsOneWidget);

        // Single-item currency 9401 (11 coins @ price 4 limit 2 -> spend 8, left 3).
        expect(
          tester
              .widget<Text>(find.byKey(const Key('shop_branch_summary_9401')))
              .data,
          equals('当前分支：消耗 8 · 余额 3'),
        );

        // Switch mutually exclusive branch for currency 9402 from 0 -> 1.
        await tester.tap(find.byKey(const Key('shop_branch_chip_9402_1')));
        await tester.pumpAndSettle();
        expect(
          deps.workspaceController.activeEventScopeState
              .rewardConfigFor(DecimalId('9001'))
              .selectedShopBranchIndexByCurrency[DecimalId('9402')],
          1,
        );

        // Set lottery start to Box 2 mid-box (150 draws remaining out of 300).
        await tester.ensureVisible(
          find.byKey(const Key('lottery_edit_start_701')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('lottery_edit_start_701')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('lottery_start_box_field')),
          '2',
        );
        await tester.enterText(
          find.byKey(const Key('lottery_start_rem_field')),
          '150',
        );
        await tester.tap(find.byKey(const Key('lottery_start_save_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('lottery_prior_excluded_701')),
          findsOneWidget,
        );
        expect(find.text('缺箱内分布：仅完整清箱计入返还'), findsOneWidget);

        // Verify Layer-3 revision persisted in SQLite.
        final revisions = deps.accountStore!.listPlanRevisions(
          accountKey: profile.accountKey,
          planId: 'event_drop_scope',
        );
        expect(revisions, isNotEmpty);
        final decoded =
            jsonDecode(revisions.last.inputsJson) as Map<String, Object?>;
        final configs =
            decoded['rewardConfigsByEventId']! as Map<String, Object?>;
        final evCfg = configs['9001']! as Map<String, Object?>;
        final boxMap =
            evCfg['startingLotteryBoxIndexById']! as Map<String, Object?>;
        expect(boxMap['701'], 2);
      },
    );

    testWidgets(
      'enforces 0 AP no-borrow guard and shows exact AP/apple conservation when Run-1 return funds Runs 2-4',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P204CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '6002',
          alias: '现金流验证号',
        );
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 5),
        );
        deps.workspaceController.setEventSelected(DecimalId('9001'), true);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_events')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('event_tab_rewards')));
        await tester.pumpAndSettle();

        // 0 AP + 0 apples for 5 runs -> blocked at 0/5 (NEVER borrows future return).
        await tester.enterText(
          find.byKey(const Key('cashflow_runs_field')),
          '5',
        );
        await tester.enterText(
          find.byKey(const Key('cashflow_ap_field')),
          '0',
        );
        await tester.tap(find.byKey(const Key('cashflow_apply_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cashflow_insufficient_ap_banner')),
          findsOneWidget,
        );
        expect(find.text('0/5'), findsOneWidget);
        expect(find.text('AP / 苹果守恒已校验'), findsOneWidget);
        expect(find.byKey(const Key('cashflow_apple_golden')), findsNothing);

        // 40 AP + 0 apples for 5 runs -> Run 1 triggers 1 Golden Apple (+140 AP)
        // funding Runs 2-4 (total 4/5 runs, 20 AP ending, gross 1 / ret 1 / net 0).
        await tester.enterText(
          find.byKey(const Key('cashflow_ap_field')),
          '40',
        );
        await tester.tap(find.byKey(const Key('cashflow_apply_button')));
        await tester.pumpAndSettle();

        expect(find.text('4/5'), findsOneWidget);
        expect(find.byKey(const Key('cashflow_apple_golden')), findsOneWidget);
        expect(
          find.text('黄金果实：毛耗 1 · 返还 1 · 净耗 0 · 结余 0'),
          findsOneWidget,
        );
        expect(find.text('AP / 苹果守恒已校验'), findsOneWidget);
      },
    );

    testWidgets(
      'isolates CN and JP reward states on account switch, fits 800x600 without overflow, and avoids anti-patterns',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P204CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final cnProfile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '6003',
          alias: '国服箱池号',
        )!;
        deps.workspaceController.selectCatalogRegion(Region.cn);
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 5),
        );
        deps.workspaceController.setEventSelected(DecimalId('9001'), true);
        deps.workspaceController.setEventLotteryStart(
          eventId: DecimalId('9001'),
          lotteryId: DecimalId('701'),
          boxIndex: 2,
          remainingDraws: 150,
        );

        final jpProfile = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '6003',
          alias: '日服箱池号',
        )!;
        deps.workspaceController.selectCatalogRegion(Region.jp);
        await deps.workspaceController.refreshCatalog();

        // Switch back to CN and open rewards tab at 800x600 (compact mode uses drawer/route).
        deps.workspaceController.selectAccount(cnProfile.accountKey);
        deps.workspaceController.selectRoute(ShellRoute.events);
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // In compact mode (< 680px content width), tap event row to open detail pane.
        final eventRow = find.byKey(const Key('event_row_9001'));
        if (eventRow.evaluate().isNotEmpty) {
          await tester.tap(eventRow);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const Key('event_tab_rewards')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          deps.workspaceController
              .buildEventRewardPreview(DecimalId('9001'))!
              .baselineState
              .lotteryStates[DecimalId('701')]!
              .currentBoxIndex,
          2,
        );

        // Switch to JP: CN's Box-2 start must NOT leak into JP!
        deps.workspaceController.selectAccount(jpProfile.accountKey);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          deps.workspaceController
              .buildEventRewardPreview(DecimalId('9001'))!
              .baselineState
              .lotteryStates[DecimalId('701')]!
              .currentBoxIndex,
          1,
        );

        // Anti-pattern checks: unbuilt modules stay absent; zero disclaimers/TODOs.
        expect(find.text('召唤'), findsNothing);
        expect(find.text('战斗'), findsNothing);
        expect(find.textContaining('TODO'), findsNothing);
        expect(find.textContaining('免责声明'), findsNothing);
        expect(find.textContaining('敬请期待'), findsNothing);
      },
    );
  });
}

final class _P204CatalogTransport implements CatalogTransportPort {
  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _buildShards(region);
    final files = <String, Object?>{};
    for (final entry in shards.entries) {
      files[entry.key] = {
        'key': entry.key.replaceAll('.json', ''),
        'filename': entry.key,
        'size': entry.value.length,
        'hash': crypto.md5.convert(entry.value).toString(),
      };
    }
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schemaVersion': 1,
          'region': region.code,
          'dataVersion': '2026.12.p204-${region.code.toLowerCase()}',
          'timestamp': 1796083200,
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
    return _buildShards(region)[shard.filename]!;
  }

  Map<String, Uint8List> _buildShards(Region region) {
    final startEpoch =
        DateTime.utc(2026, 12, 1).millisecondsSinceEpoch ~/ 1000;
    final endEpoch =
        DateTime.utc(2026, 12, 15).millisecondsSinceEpoch ~/ 1000;
    final shopCloseEpoch =
        DateTime.utc(2026, 12, 22).millisecondsSinceEpoch ~/ 1000;

    final map = <String, Object?>{
      'servants.json': [
        {
          'id': 100100,
          'collectionNo': 2,
          'name': '阿尔托莉雅',
          'rarity': 5,
          'cost': 16,
          'regions': ['CN', 'JP'],
        },
      ],
      'items.json': [
        {'id': 6501, 'name': '龙牙', 'category': 'material'},
        {'id': 6502, 'name': '凶骨', 'category': 'material'},
        {'id': 6503, 'name': '虚影之尘', 'category': 'material'},
        {'id': 100, 'name': '黄金果实', 'category': 'special'},
        {'id': 101, 'name': '白银果实', 'category': 'special'},
        {'id': 102, 'name': '赤铜果实', 'category': 'special'},
        {'id': 6999, 'name': '传承结晶', 'category': 'special'},
        {'id': 9401, 'name': '银币', 'type': 'eventItem'},
        {'id': 9402, 'name': '金币', 'type': 'eventItem'},
        {'id': 9409, 'name': '抽箱券', 'type': 'eventItem'},
        {'id': 9410, 'name': '活动点数', 'type': 'eventPoint'},
      ],
      'events.json': [
        {
          'id': 9001,
          'name': region == Region.cn ? '国服冬日无限池' : '日服冬日无限池',
          'warIds': [9101],
          'startedAt': startEpoch,
          'endedAt': endEpoch,
          'shopClosedAt': shopCloseEpoch,
          'shop': [
            {
              'id': 501,
              'name': '龙牙',
              'costItemId': 9401,
              'price': 4,
              'limitNum': 2,
            },
            {
              'id': 601,
              'name': '凶骨',
              'costItemId': 9402,
              'price': 8,
              'limitNum': 1,
            },
            {
              'id': 602,
              'name': '虚影之尘',
              'costItemId': 9402,
              'price': 8,
              'limitNum': 1,
            },
          ],
          'itemShop': {
            '501': {'6501': 1},
            '601': {'6502': 1},
            '602': {'6503': 1},
          },
          'pointRewards': [
            {
              'pointItemId': 9410,
              'threshold': 100,
              'items': {'100': 1},
            },
          ],
          'lotteries': [
            {
              'id': 701,
              'name': '冬日无限池',
              'currencyItemId': 9409,
              'ticketCostPerDraw': 2,
              'drawsPerBox': 300,
              'limited': false,
            },
          ],
          'itemLottery': {
            '701': {
              '0': {'6999': 1, '100': 2, '6501': 5},
              '1': {'100': 1, '6501': 4},
              '2': {'102': 3, '6501': 3},
            },
          },
          'missions': [
            {
              'id': 801,
              'name': '首通主线任务',
              'requiredProgress': 1,
              'items': {'6501': 2},
            },
          ],
        },
      ],
      'wiki.json': {
        'events': {
          '9001': {
            'startTime': {'cn': startEpoch},
            'endTime': {'cn': endEpoch},
            'shopClosedAt': {'cn': shopCloseEpoch},
          },
        },
      },
      'quests.json': [
        {
          'id': 910101,
          'warId': 9101,
          'eventId': 9001,
          'name': '90++ 主刷本',
          'consume': 40,
          'type': 'free',
          'bond': 1318,
        },
      ],
      'dropData.json': {
        'freeDrops': {
          '91010101': {
            'runs': 100,
            'sampleRegion': 'JP',
            'items': {
              '9410': 10000,
              '9409': 10000,
            },
            'groups': {
              '9410': 100,
              '9409': 1000,
            },
          },
        },
      },
    };

    return {
      for (final e in map.entries)
        e.key: Uint8List.fromList(utf8.encode(jsonEncode(e.value))),
    };
  }
}
