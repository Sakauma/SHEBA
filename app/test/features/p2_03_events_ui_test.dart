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
  group('P2.03 Event Selection & Verified Direct Drops Desktop UI', () {
    testWidgets(
      'enforces stat-less non-selectability, live +k/+p% CE bonus recalculation, and reversible drop override + 1-click revert',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P203CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '5001',
          alias: '活动掉落验证号',
        );
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 5),
        );

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_events')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('events_drops_view')), findsOneWidget);

        // Event B (8002) has no stats -> checkbox is disabled and tagged 无掉落统计.
        final cbB = tester.widget<Checkbox>(
          find.byKey(const Key('event_checkbox_8002')),
        );
        expect(cbB.onChanged, isNull);
        expect(find.text('无掉落统计'), findsAtLeastNWidgets(1));

        // Select Event A (8001) -> eligible quest 910101 appears; stat-less 910102 excluded.
        await tester.tap(find.byKey(const Key('event_checkbox_8001')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('event_quest_card_910101')), findsOneWidget);
        expect(find.byKey(const Key('event_excluded_quest_910102')), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_94001')),
              )
              .data,
          equals('期望 54/场'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_94002')),
              )
              .data,
          equals('期望 100/场'),
        );

        // Apply +1 per-stack bonus on 94001 -> live update to 72/场.
        deps.workspaceController.upsertEventDropBonus(
          eventId: DecimalId('8001'),
          bonus: ItemDropBonus(
            itemId: DecimalId('94001'),
            mode: DropBonusMode.flatPerStack,
            amount: 1,
          ),
        );
        // Apply +50% percent bonus on 94002 -> live update to 150/场.
        deps.workspaceController.upsertEventDropBonus(
          eventId: DecimalId('8001'),
          bonus: ItemDropBonus(
            itemId: DecimalId('94002'),
            mode: DropBonusMode.percentTotal,
            amount: 50,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_94001')),
              )
              .data,
          equals('期望 72/场'),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_94002')),
              )
              .data,
          equals('期望 150/场'),
        );

        // Reversible user drop override on Chaldea-recorded 910101 item 6501 (120 -> 150 / 100 = 1.5).
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_6501')),
              )
              .data,
          equals('期望 1.2/场'),
        );
        await tester.tap(find.byKey(const Key('quest_drop_edit_910101_6501')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('override_items_field')),
          '150',
        );
        await tester.tap(find.byKey(const Key('override_save_button')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_6501')),
              )
              .data,
          equals('期望 1.5/场'),
        );
        expect(
          find.byKey(const Key('quest_drop_revert_910101_6501')),
          findsOneWidget,
        );

        // 1-click revert restores original 1.2/场 cleanly.
        await tester.tap(find.byKey(const Key('quest_drop_revert_910101_6501')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('quest_drop_effective_910101_6501')),
              )
              .data,
          equals('期望 1.2/场'),
        );
        expect(
          find.byKey(const Key('quest_drop_revert_910101_6501')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'persists Layer-3 selections across catalog v2 update (never auto-selects new events) & snapshot sync, and flags exchange-only window',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P203CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final profile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '5002',
          alias: '更新隔离验证号',
        )!;
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 5),
        );
        deps.workspaceController.setEventSelected(DecimalId('8001'), true);

        // Verify persisted in Layer-3 account_plan_revisions.
        final revisions = deps.accountStore!.listPlanRevisions(
          accountKey: profile.accountKey,
          planId: 'event_drop_scope',
        );
        expect(revisions, isNotEmpty);

        // Upgrade catalog to v2 introducing new Event D (8004) with valid stats ->
        // MUST NOT auto-select 8004!
        transport
          ..cnVersion = '2026.12.v2'
          ..includeEvent8004 = true;
        await deps.workspaceController.refreshCatalog();

        // Also sync a newer Layer-2 snapshot -> Layer-3 selection survives untouched.
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-p203-1',
            accountKey: profile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 6),
            serverAtUtc: DateTime.utc(2026, 12, 6),
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p2.03',
            dataVersion: '2026.12.v2',
            completeness: SnapshotCompleteness.complete,
          ),
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 1,
          ),
        );
        deps.workspaceController.refreshAccounts();

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nav_events')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Checkbox>(find.byKey(const Key('event_checkbox_8001')))
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<Checkbox>(find.byKey(const Key('event_checkbox_8004')))
              .value,
          isFalse,
        );

        // Move time to post-event shop exchange window (Dec 18) -> 0 farmable quests & badge shown.
        deps.workspaceController.setEventEvaluationTimeUtc(
          DateTime.utc(2026, 12, 18),
        );
        await tester.pumpAndSettle();

        expect(find.text('兑换期（不可刷本）'), findsAtLeastNWidgets(1));
        expect(
          deps.workspaceController.activeEventDropResolution.eligibleQuestProfiles,
          isEmpty,
        );
      },
    );

    testWidgets(
      'isolates CN and JP event scopes on account switch and renders cleanly at 800x600 with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final transport = _P203CatalogTransport();
        final deps = AppDependencies.forTest(catalogTransport: transport);
        addTearDown(deps.dispose);

        final cnProfile = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '5003',
          alias: '国服活动号',
        )!;
        deps.workspaceController.selectCatalogRegion(Region.cn);
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventSelected(DecimalId('8001'), true);

        final jpProfile = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '5003',
          alias: '日服活动号',
        )!;
        deps.workspaceController.selectCatalogRegion(Region.jp);
        await deps.workspaceController.refreshCatalog();
        deps.workspaceController.setEventSelected(DecimalId('8101'), true);

        deps.workspaceController.selectAccount(cnProfile.accountKey);
        deps.workspaceController.selectRoute(ShellRoute.events);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('events_drops_view')), findsOneWidget);
        expect(find.byKey(const Key('event_row_8001')), findsOneWidget);
        expect(find.byKey(const Key('event_row_8101')), findsNothing);

        // Zero anti-patterns or unbuilt modules.
        for (final forbidden in [
          '仅供参考',
          '风险自负',
          '本工具不负责',
          'TODO',
          'P2.03',
          '开发中',
          '敬请期待',
        ]) {
          expect(find.textContaining(forbidden), findsNothing);
        }
        expect(find.text('召唤'), findsNothing);
        expect(find.text('战斗'), findsNothing);

        // Switch to JP account -> isolated JP event scope.
        deps.workspaceController.selectAccount(jpProfile.accountKey);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('event_row_8101')), findsOneWidget);
        expect(find.byKey(const Key('event_row_8001')), findsNothing);
      },
    );
  });
}

final class _P203CatalogTransport implements CatalogTransportPort {
  String cnVersion = '2026.12.v1';
  String jpVersion = '2026.jp.v1';
  bool includeEvent8004 = false;

  Map<String, Uint8List> _shards(Region region) {
    final isCn = region == Region.cn;
    final events = isCn
        ? <String, Object?>{
            '8001': {
              'id': 8001,
              'name': '国服活动甲',
              'startedAt': 1764547200, // 2025-12-01 JP
              'endedAt': 1765756800,
              'shopClosedAt': 1766361600,
              'warIds': [9101],
            },
            '8002': {
              'id': 8002,
              'name': '未来视无统计活动乙',
              'startedAt': 1764547200,
              'endedAt': 1765756800,
              'warIds': [9102],
            },
            if (includeEvent8004)
              '8004': {
                'id': 8004,
                'name': '更新后新增活动丁',
                'startedAt': 1764547200,
                'endedAt': 1765756800,
                'warIds': [9104],
              },
          }
        : <String, Object?>{
            '8101': {
              'id': 8101,
              'name': '日服专属活动',
              'startedAt': 1764547200,
              'endedAt': 1765756800,
              'shopClosedAt': 1766361600,
              'warIds': [9201],
            },
          };

    final wikiEvents = isCn
        ? <String, Object?>{
            '8001': {
              'id': 8001,
              'startTime': {'cn': 1796083200}, // 2026-12-01 UTC
              'endTime': {'cn': 1797292800}, // 2026-12-15 UTC
              'shopClosedAt': {'cn': 1797897600}, // 2026-12-22 UTC
            },
            if (includeEvent8004)
              '8004': {
                'id': 8004,
                'startTime': {'cn': 1796083200},
                'endTime': {'cn': 1797292800},
                'shopClosedAt': {'cn': 1797897600},
              },
          }
        : <String, Object?>{};

    final wars = isCn
        ? <String, Object?>{
            '9101': {
              'id': 9101,
              'quests': [
                {'id': 910101, 'warId': 9101, 'name': '90++ 关卡', 'type': 'free', 'consume': 40, 'bond': 1318},
                {'id': 910102, 'warId': 9101, 'name': '无统计子关', 'type': 'free', 'consume': 40},
              ],
            },
            '9102': {
              'id': 9102,
              'quests': [
                {'id': 910201, 'warId': 9102, 'name': '未来视子关', 'type': 'free', 'consume': 40},
              ],
            },
            if (includeEvent8004)
              '9104': {
                'id': 9104,
                'quests': [
                  {'id': 910401, 'warId': 9104, 'name': '新增子关', 'type': 'free', 'consume': 40},
                ],
              },
          }
        : <String, Object?>{
            '9201': {
              'id': 9201,
              'quests': [
                {'id': 920101, 'warId': 9201, 'name': '日服 90++', 'type': 'free', 'consume': 40},
              ],
            },
          };

    final freeDrops = isCn
        ? <String, Object?>{
            '91010101': {
              'runs': 100,
              'sampleRegion': 'JP',
              'items': {'6501': 120, '94001': 5400, '94002': 10000},
              'groups': {'6501': 120, '94001': 1800},
            },
            if (includeEvent8004)
              '91040101': {
                'runs': 40,
                'sampleRegion': 'JP',
                'items': {'6501': 40},
                'groups': {'6501': 40},
              },
          }
        : <String, Object?>{
            '92010101': {
              'runs': 80,
              'sampleRegion': 'JP',
              'items': {'6501': 80},
              'groups': {'6501': 80},
            },
          };

    final map = <String, String>{
      'servants.json': jsonEncode([
        {'id': 100100, 'collectionNo': 2, 'name': '合成从者', 'rarity': 5, 'cost': 16, 'regions': ['CN', 'JP']},
      ]),
      'items.json': jsonEncode({
        '6501': {'id': 6501, 'name': '合成素材甲', 'category': 'material'},
        '94001': {'id': 94001, 'name': '活动货币甲', 'category': 'event'},
        '94002': {'id': 94002, 'name': '活动积分', 'category': 'eventPoint'},
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(wikiEvents),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode({'freeDrops': freeDrops}),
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
      'items.json': 'items',
      'events.json': 'events',
      'wiki_events.json': 'wiki.events',
      'wars.json': 'wars',
      'drop_data.json': 'dropData',
    };
    final files = <String, Object?>{
      for (final e in shards.entries)
        e.key: {
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000400,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'timestamp': 1796000400,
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
  }) async =>
      _shards(region)[shard.filename]!;
}
