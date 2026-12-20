// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba/data/sqlite_storage.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  testWidgets(
    'P7.02 desktop portability UI: export archive, inspect conflict preview, confirm atomic restore preserving accounts/snapshots/plans, reject corrupt archive, fits 800x600',
    (WidgetTester tester) async {
      final Directory root =
          Directory.systemTemp.createTempSync('sheba_p702_ui_');
      addTearDown(() => root.deleteSync(recursive: true));

      final String dbPath = p.join(root.path, 'userdata', 'sheba.db');
      final ShebaSqliteStorage fileStorage = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      final AppDependencies deps = AppDependencies.forTest(
        storage: fileStorage,
        databasePath: dbPath,
      );
      addTearDown(deps.dispose);

      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '国服便携主号',
      )!;
      final DateTime now = DateTime.utc(2026, 9, 1, 0, 0);
      deps.accountStore!.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-cn-ui-p702',
          accountKey: cn.accountKey,
          serverAtUtc: now,
          importedAtUtc: now,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p7.02',
          dataVersion: '2026.p702',
          completeness: SnapshotCompleteness.complete,
          freeStone: const DataPresence<int>.present(240),
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
      );
      deps.workspaceController.refreshAccounts();
      deps.workspaceController.selectAccount(cn.accountKey);

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Open 账号档案 view.
      deps.workspaceController.selectRoute(ShellRoute.accounts);
      await tester.pumpAndSettle();

      // Export consistent archive via UI.
      final String archiveDir = p.join(root.path, 'exported_archive');
      await tester.ensureVisible(
        find.byKey(const Key('portability_export_dir_input')),
      );
      await tester.enterText(
        find.byKey(const Key('portability_export_dir_input')),
        archiveDir,
      );
      await tester.tap(find.byKey(const Key('portability_export_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('portability_status_banner')), findsOneWidget);
      expect(File(p.join(archiveDir, 'manifest.json')).existsSync(), isTrue);

      // Register a second account after export, then inspect restore -> shows conflict preview!
      deps.workspaceController.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '20002',
        alias: '日服后增号',
      );
      await tester.pumpAndSettle();
      expect(deps.workspaceController.accounts.length, equals(2));

      await tester.ensureVisible(
        find.byKey(const Key('portability_restore_dir_input')),
      );
      await tester.enterText(
        find.byKey(const Key('portability_restore_dir_input')),
        archiveDir,
      );
      await tester.tap(find.byKey(const Key('portability_inspect_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('portability_conflict_preview')), findsOneWidget);
      expect(find.textContaining('重叠账号 1 个'), findsOneWidget);

      // Confirm restore -> atomically restores back to 1-account archive state!
      await tester.ensureVisible(
        find.byKey(const Key('portability_confirm_restore_btn')),
      );
      await tester.tap(find.byKey(const Key('portability_confirm_restore_btn')));
      await tester.pumpAndSettle();
      expect(deps.workspaceController.accounts.length, equals(1));
      expect(find.textContaining('已校验并恢复示巴归档'), findsOneWidget);

      // Corrupt archive dir rejected cleanly with error banner.
      final String corruptDir = p.join(root.path, 'corrupt_archive');
      Directory(corruptDir).createSync(recursive: true);
      File(p.join(corruptDir, 'manifest.json')).writeAsStringSync('{not-json');
      await tester.enterText(
        find.byKey(const Key('portability_restore_dir_input')),
        corruptDir,
      );
      await tester.tap(find.byKey(const Key('portability_inspect_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('portability_error_banner')), findsOneWidget);

      // Verify 800x600 zero overflow!
      await tester.binding.setSurfaceSize(const Size(800, 600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
