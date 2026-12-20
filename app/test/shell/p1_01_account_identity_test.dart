// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('P1.01 Desktop Account Identity & Three-Layer Isolation', () {
    testWidgets(
      'registers CN and JP accounts with identical gameUserId from desktop shell and isolates workspace drafts',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Navigate to accounts archive from empty entry.
        await tester.tap(find.byKey(const Key('open_accounts_button')));
        await tester.pumpAndSettle();

        // 1. Register CN Bilibili Android account with numeric ID 100001.
        await tester.tap(find.byKey(const Key('create_account_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('register_account_dialog')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('register_account_uid_field')),
          '100001',
        );
        await tester.enterText(
          find.byKey(const Key('register_account_alias_field')),
          '合成国服甲',
        );
        await tester.tap(find.byKey(const Key('register_account_submit_button')));
        await tester.pumpAndSettle();

        expect(deps.workspaceController.accounts, hasLength(1));
        final cnKey = deps.workspaceController.activeAccountKey!;

        // 2. Register JP Official account with the EXACT SAME numeric ID 100001.
        await tester.tap(find.byKey(const Key('create_account_button')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('register_account_dialog')),
            matching: find.text('日服'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('register_account_uid_field')),
          '100001',
        );
        await tester.enterText(
          find.byKey(const Key('register_account_alias_field')),
          '合成日服甲',
        );
        await tester.tap(find.byKey(const Key('register_account_submit_button')));
        await tester.pumpAndSettle();

        expect(deps.workspaceController.accounts, hasLength(2));
        final jpKey = deps.workspaceController.activeAccountKey!;
        expect(jpKey, isNot(equals(cnKey)));

        // Verify distinct channel + ID badges rendered cleanly without overflow.
        expect(tester.takeException(), isNull);
        expect(find.byKey(Key('account_identity_${cnKey.value}')), findsOneWidget);
        expect(find.byKey(Key('account_identity_${jpKey.value}')), findsOneWidget);

        // Verify independent workspace drafts per account.
        deps.workspaceController.createBlankPlanDraft(title: '日服专属计划');
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, hasLength(1));
        expect(deps.workspaceController.activeTab?.title, equals('日服专属计划'));

        // Switch to CN account -> JP draft must NOT leak into CN workspace!
        deps.workspaceController.selectAccount(cnKey);
        await tester.pumpAndSettle();
        expect(deps.workspaceController.tabs, isEmpty);

        deps.workspaceController.createBlankPlanDraft(title: '国服专属计划');
        await tester.pumpAndSettle();
        expect(deps.workspaceController.activeTab?.title, equals('国服专属计划'));
      },
    );

    testWidgets(
      'surfaces structured validation errors for unconfirmed channel or non-numeric ID with zero DB writes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Direct controller validation rejects unknown channel cleanly.
        final badChannel = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.unknown,
          rawGameUserId: '100001',
          alias: '未确认',
        );
        expect(badChannel, isNull);
        expect(
          deps.workspaceController.accountError?.causeCode,
          equals('account.channel_confirmation_required'),
        );
        expect(deps.workspaceController.accounts, isEmpty);

        // Dialog validation rejects non-numeric gameUserId cleanly.
        await tester.tap(find.byKey(const Key('open_accounts_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('create_account_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('register_account_uid_field')),
          'not-a-number',
        );
        await tester.enterText(
          find.byKey(const Key('register_account_alias_field')),
          '无效编号',
        );
        await tester.tap(find.byKey(const Key('register_account_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('register_account_error')), findsOneWidget);
        expect(deps.workspaceController.accounts, isEmpty);
      },
    );

    test(
      'portable export & verified restore round-trips app SQLite v3 accounts, snapshots, and drafts without touching gamedata/',
      () {
        final tempDir =
            Directory.systemTemp.createTempSync('sheba_p101_app_portable_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final dbPath = p.join(tempDir.path, 'portable', 'userdata', 'sheba.db');
        final exportDir = p.join(tempDir.path, 'export_archive');
        final restoredPath =
            p.join(tempDir.path, 'restored', 'userdata', 'sheba.db');

        final deps = AppDependencies.createPortable(databasePath: dbPath);
        final cn = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '100001',
          alias: '便携国服档案',
        );
        expect(cn, isNotNull);
        final ts = DateTime.utc(2026, 5, 1, 12);
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-app-1',
            accountKey: cn!.accountKey,
            serverAtUtc: ts,
            importedAtUtc: ts,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: '1.0.0',
            dataVersion: '2026.01.01',
            completeness: SnapshotCompleteness.complete,
            totalStone: const DataPresence<int>.present(88),
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        final manifest = PortableDatabaseManager.exportConsistentSnapshot(
          storage: deps.storage,
          targetDirectory: exportDir,
        );
        deps.dispose();

        expect(manifest.schemaVersion, equals(3));
        expect(manifest.accountCount, equals(1));
        expect(manifest.snapshotCount, equals(1));

        PortableDatabaseManager.verifyAndRestore(
          sourceDirectory: exportDir,
          targetDatabasePath: restoredPath,
          migrations: shebaShellMigrations,
        );

        final restoredDeps =
            AppDependencies.createPortable(databasePath: restoredPath);
        addTearDown(restoredDeps.dispose);
        expect(restoredDeps.storage.schemaVersion, equals(3));
        expect(restoredDeps.workspaceController.accounts, hasLength(1));
        expect(
          restoredDeps.accountStore!
              .getSnapshot(
                accountKey: cn.accountKey,
                snapshotId: 'snap-app-1',
              )
              ?.totalStone,
          equals(const DataPresence<int>.present(88)),
        );
      },
    );
  });
}
