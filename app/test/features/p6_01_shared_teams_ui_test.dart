// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  testWidgets(
    'P6.01 desktop shared teams: import URL/G-prefix, reject unconfigured short code, search, 原配/我的账号 diff, copy-as-editable preserving original SHA-256, CN/JP isolation, 800x600 zero overflow',
    (WidgetTester tester) async {
      final AppDependencies deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '国服共享测试',
      )!;
      final jp = deps.workspaceController.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '20002',
        alias: '日服共享测试',
      )!;

      // Commit a Layer-2 snapshot for CN owning 100101 (NP1, 10/8/10) and 100401 (NP2, 10/10/10),
      // missing 100201 and missing CE 400101.
      final DateTime now = DateTime.utc(2026, 8, 1, 0, 0);
      deps.accountStore!.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-cn-p601',
          accountKey: cn.accountKey,
          serverAtUtc: now,
          importedAtUtc: now,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p6.01',
          dataVersion: '2026.p601.cn',
          completeness: SnapshotCompleteness.complete,
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('9001'),
              svtId: DecimalId('100101'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              limitCount: 4,
              npLv: 1,
              skillLv1: 10,
              skillLv2: 8,
              skillLv3: 10,
            ),
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('9002'),
              svtId: DecimalId('100401'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              limitCount: 4,
              npLv: 2,
              skillLv1: 10,
              skillLv2: 10,
              skillLv3: 10,
            ),
          ],
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
      );
      deps.workspaceController.refreshAccounts();
      deps.workspaceController.selectAccount(cn.accountKey);

      final String shareJson = jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'name': '冬日三面蓝卡样本',
        'server': 'CN',
        'questId': 91001,
        'tags': <String>['3T', '蓝卡'],
        'team': <String, Object?>{
          'onFieldSvts': <Object?>[
            <String, Object?>{
              'svtId': 100101,
              'lv': 90,
              'tdLv': 2,
              'skillLvs': <int>[10, 10, 10],
              'equip1': <String, Object?>{'id': 400101, 'lv': 100},
              'supportType': 'none',
            },
            <String, Object?>{
              'svtId': 100201,
              'lv': 90,
              'tdLv': 1,
              'skillLvs': <int>[10, 10, 10],
              'supportType': 'none',
            },
            <String, Object?>{
              'svtId': 100301,
              'lv': 90,
              'tdLv': 1,
              'skillLvs': <int>[10, 10, 10],
              'supportType': 'friend',
            },
          ],
          'backupSvts': <Object?>[
            <String, Object?>{
              'svtId': 100401,
              'lv': 90,
              'tdLv': 1,
              'skillLvs': <int>[10, 10, 10],
              'supportType': 'none',
            },
          ],
        },
        'actions': <Object?>[
          <String, Object?>{
            'type': 'skill',
            'svt': 0,
            'skill': 0,
            'options': <String, Object?>{'playerTarget': 0, 'enemyTarget': 0},
          },
          <String, Object?>{
            'type': 'attack',
            'attacks': <Object?>[
              <String, Object?>{
                'svt': 0,
                'card': null,
                'isTD': true,
                'critical': false,
                'cardType': 'arts',
              },
            ],
            'options': <String, Object?>{'playerTarget': 0, 'enemyTarget': 0},
          },
        ],
      });
      final String shareUrl =
          'https://chaldea.center/laplace?data=${Uri.encodeComponent(BattleShareParser.encodeCompressedShare(shareJson, gPrefix: true))}';
      final String expectedHash =
          const BattleShareParser().parse(shareJson).contentFingerprint;

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Open 战斗 -> 共享配队检索与导入.
      await tester.tap(find.byKey(const Key('nav_battle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('battle_tab_shared_teams')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shared_teams_offline_notice')), findsOneWidget);

      // Short code explicitly fails as unconfigured online service.
      await tester.enterText(
        find.byKey(const Key('shared_team_import_input')),
        'abc12345',
      );
      await tester.tap(find.byKey(const Key('shared_team_import_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shared_team_import_error')), findsOneWidget);
      expect(find.text('短码在线解析未接入'), findsOneWidget);

      // Import long URL with G-prefix -> succeeds and shows accurate diff.
      await tester.enterText(
        find.byKey(const Key('shared_team_import_input')),
        shareUrl,
      );
      await tester.tap(find.byKey(const Key('shared_team_import_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('shared_team_import_error')), findsNothing);
      expect(find.text('冬日三面蓝卡样本'), findsOneWidget);
      expect(find.text('原件 SHA-256: $expectedHash'), findsOneWidget);
      expect(find.textContaining('未持有从者 1 · 练度差 1 · 缺礼装 1'), findsOneWidget);

      // Search filters accurately.
      await tester.enterText(
        find.byKey(const Key('shared_team_search_input')),
        '不存在关键词',
      );
      await tester.pumpAndSettle();
      expect(find.text('本地共享配队目录 (0)'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('shared_team_search_input')),
        '蓝卡',
      );
      await tester.pumpAndSettle();
      expect(find.text('本地共享配队目录 (1)'), findsOneWidget);

      // Copy to editable draft -> switches to editor, edit bumps r2, original hash unchanged!
      await tester.tap(find.byKey(const Key('shared_team_copy_editable_btn')));
      await tester.pumpAndSettle();
      expect(find.text('修订 r1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('battle_add_action_w0_t0')));
      await tester.pumpAndSettle();
      expect(find.text('修订 r2'), findsOneWidget);

      // Return to shared teams -> original SHA-256 hash is 100% immutable!
      await tester.tap(find.byKey(const Key('battle_tab_shared_teams')));
      await tester.pumpAndSettle();
      expect(find.text('原件 SHA-256: $expectedHash'), findsOneWidget);

      // 800x600 compact viewport zero overflow.
      await tester.binding.setSurfaceSize(const Size(800, 600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to JP account -> strictly isolated (zero CN shared teams).
      deps.workspaceController.selectAccount(jp.accountKey);
      await tester.pumpAndSettle();
      expect(find.text('冬日三面蓝卡样本'), findsNothing);
      expect(find.text('本地共享配队目录 (0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
