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
  group('P0.07 Desktop Shell Catalog Offline, Refresh & Rollback Integration', () {
    testWidgets('boots offline without blocking local workspace and reports offline refresh failure cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Open accounts & catalog panel.
      await tester.tap(find.byKey(const Key('nav_accounts')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('catalog_status_panel')), findsOneWidget);
      expect(find.textContaining('尚未缓存本地资料'), findsOneWidget);
      expect(find.byKey(const Key('catalog_rollback_button')), findsNothing);

      // Manual refresh while offline shows actionable banner without breaking shell.
      await tester.tap(find.byKey(const Key('catalog_refresh_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('catalog_error_banner')), findsOneWidget);
      expect(find.text('重试刷新'), findsOneWidget);

      // Local workspace remains completely responsive after network failure.
      await tester.tap(find.byKey(const Key('back_to_workspace_button')));
      await tester.pumpAndSettle();
      expect(deps.workspaceController.route, equals(ShellRoute.workspace));
    });

    testWidgets('updates catalog v1 -> v2, rolls back to v1, isolates CN/JP regions, and preserves post-save clean undo', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final transport = _SwitchableChaldeaTransport();
      final deps = AppDependencies.forTest(
        accountSummaries: _SingleAccountPort(
          AccountSummary(
            accountKey: AccountKey('acc-cn-cat'),
            region: Region.cn,
            alias: '资料验证号',
          ),
        ),
        catalogTransport: transport,
      );
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Also verify #67 polish: dirty tab that saves on close restores with isDirty=false.
      deps.workspaceController.createBlankPlanDraft(title: '保存后关闭草稿');
      await tester.pumpAndSettle();
      expect(deps.workspaceController.activeTab!.isDirty, isTrue);
      await deps.workspaceController.requestCloseTab(0);
      await tester.pumpAndSettle();
      expect(deps.workspaceController.undoCloseTab(), isTrue);
      expect(deps.workspaceController.activeTab!.isDirty, isFalse);

      // Navigate to catalog status panel and fetch v1.
      await tester.tap(find.byKey(const Key('nav_accounts')));
      await tester.pumpAndSettle();

      transport.setVersion('2026.01', dropRuns: 100);
      await tester.tap(find.byKey(const Key('catalog_refresh_button')));
      await tester.pumpAndSettle();
      expect(find.text('当前版本：2026.01'), findsOneWidget);
      expect(find.byKey(const Key('catalog_rollback_button')), findsNothing);

      // Upgrade to v2 -> rollback button appears.
      transport.setVersion('2026.02', dropRuns: 240);
      await tester.tap(find.byKey(const Key('catalog_refresh_button')));
      await tester.pumpAndSettle();
      expect(find.text('当前版本：2026.02'), findsOneWidget);
      expect(find.byKey(const Key('catalog_rollback_button')), findsOneWidget);

      // Roll back to v1 cleanly.
      await tester.tap(find.byKey(const Key('catalog_rollback_button')));
      await tester.pumpAndSettle();
      expect(find.text('当前版本：2026.01'), findsOneWidget);

      // Switch catalog region to JP -> isolated empty JP cache until updated.
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('catalog_status_panel')),
          matching: find.text('日服'),
        ),
      );
      await tester.pumpAndSettle();
      expect(deps.workspaceController.selectedCatalogRegion, equals(Region.jp));
      expect(find.textContaining('尚未缓存本地资料'), findsOneWidget);
    });
  });
}

final class _SingleAccountPort implements AccountSummaryPort {
  _SingleAccountPort(this._account);

  final AccountSummary _account;
  AccountKey? _active;

  @override
  List<AccountSummary> listAccounts() => [_account];

  @override
  AccountKey? loadActiveAccountKey() => _active;

  @override
  void saveActiveAccountKey(AccountKey? accountKey) {
    _active = accountKey;
  }
}

final class _SwitchableChaldeaTransport implements CatalogTransportPort {
  String _version = '2026.01';
  int _dropRuns = 100;

  void setVersion(String version, {required int dropRuns}) {
    _version = version;
    _dropRuns = dropRuns;
  }

  Map<String, Uint8List> _shards() {
    final map = <String, String>{
      'servants.json': jsonEncode([
        {'id': 100100, 'collectionNo': 1, 'name': '合成从者', 'rarity': 5, 'cost': 16, 'regions': ['CN', 'JP']},
      ]),
      'items.json': jsonEncode({
        '6501': {'id': 6501, 'name': '素材甲', 'category': 'material'},
        '6502': {'id': 6502, 'name': '素材乙', 'category': 'event'},
      }),
      'events.json': jsonEncode({
        '8001': {'id': 8001, 'name': '活动甲', 'startedAt': 1764547200, 'endedAt': 1765756800, 'warIds': [9101]},
      }),
      'wars.json': jsonEncode({
        '9101': {
          'id': 9101,
          'quests': [
            {'id': 910101, 'warId': 9101, 'name': '90++', 'type': 'free', 'consume': 40},
          ],
        },
      }),
      'drop_data.json': jsonEncode({
        'freeDrops': {
          '91010101': {
            'runs': _dropRuns,
            'items': {'6501': _dropRuns * 2},
            'groups': {'6501': _dropRuns},
          },
        },
      }),
    };
    return {
      for (final e in map.entries) e.key: Uint8List.fromList(utf8.encode(e.value)),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards();
    final keyMap = {
      'servants.json': 'servants',
      'items.json': 'items',
      'events.json': 'events',
      'wars.json': 'wars',
      'drop_data.json': 'dropData',
    };
    final files = <String, Object?>{
      for (final e in shards.entries)
        e.key: {
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000000,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'timestamp': 1796000000,
          'dataVersion': _version,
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
    return _shards()[shard.filename]!;
  }
}
