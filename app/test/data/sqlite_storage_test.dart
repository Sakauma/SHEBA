// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba/data/sqlite_storage.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('ShebaSqliteStorage', () {
    test('opens in-memory database, runs migrations, and persists preferences', () {
      final storage = ShebaSqliteStorage.inMemory(
        migrations: shebaShellMigrations,
      );
      addTearDown(storage.close);

      storage.open();
      expect(storage.isOpen, isTrue);
      expect(storage.schemaVersion, equals(3));

      final prefs = SqliteAppPreferencesRepository(storage);
      expect(prefs.loadThemePreference(), equals(ThemePreference.system));

      prefs.saveThemePreference(ThemePreference.dark);
      expect(prefs.loadThemePreference(), equals(ThemePreference.dark));
    });

    test('upgrades cleanly from schema v1 to v2 and persists workspace drafts/layout', () async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_sqlite_v1v2_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final dbPath = p.join(tempDir.path, 'sheba.db');
      final v1 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: [shebaShellMigrations.first],
      );
      v1.open();
      expect(v1.schemaVersion, equals(1));
      SqliteAppPreferencesRepository(v1)
          .saveThemePreference(ThemePreference.light);
      v1.close();

      final v2 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations.sublist(0, 2),
      );
      v2.open();
      expect(v2.schemaVersion, equals(2));
      expect(
        SqliteAppPreferencesRepository(v2).loadThemePreference(),
        equals(ThemePreference.light),
      );

      final draftRepo = SqliteWorkspaceDraftRepository(v2);
      final accountKey = AccountKey('acc-cn-upgrade');
      draftRepo.saveInspectorWidth(accountKey: accountKey, width: 320);
      await draftRepo.saveDraft(
        WorkspaceTab(
          key: WorkspaceTabKey(
            accountKey: accountKey,
            objectType: WorkspaceObjectType.planDraft,
            instanceUuid: 'plan-1',
            revisionOrDraftId: 'draft-1',
          ),
          title: '合成升级计划',
          planDraft: PlanDraftConfig(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 24,
            events: const [
              PlanEventToggle(eventId: 'ev-1', name: '活动甲', selected: true),
            ],
          ),
        ),
      );
      v2.close();

      final reopened = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      addTearDown(reopened.close);
      reopened.open();
      expect(reopened.schemaVersion, equals(3));
      final repo2 = SqliteWorkspaceDraftRepository(reopened);
      expect(repo2.loadInspectorWidth(accountKey), equals(320));
      final loaded = repo2.loadDraftsForAccount(accountKey);
      expect(loaded, hasLength(1));
      expect(loaded.single.title, equals('合成升级计划'));
      expect(loaded.single.planDraft?.budgetUnits, equals(24));
      expect(
        loaded.single.planDraft?.mode,
        equals(PlannerPreferenceMode.materialFirst),
      );
    });

    test('rolls back failed transactions without corrupting prior state', () {
      final storage = ShebaSqliteStorage.inMemory(
        migrations: shebaShellMigrations,
      );
      addTearDown(storage.close);
      storage.open();

      final prefs = SqliteAppPreferencesRepository(storage);
      prefs.saveThemePreference(ThemePreference.light);

      expect(
        () => storage.runInTransaction<void>((tx) {
          tx.execute(
            '''
            UPDATE sheba_preferences
            SET value = 'dark'
            WHERE key = 'theme_preference';
            ''',
          );
          throw StateError('simulated write failure');
        }),
        throwsStateError,
      );

      expect(prefs.loadThemePreference(), equals(ThemePreference.light));
    });

    test('rolls back failed migration and keeps prior schema version intact', () {
      final tempDir = Directory.systemTemp.createTempSync('sheba_sqlite_mig_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final dbPath = p.join(tempDir.path, 'sheba.db');
      final v2 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      v2.open();
      SqliteAppPreferencesRepository(v2)
          .saveThemePreference(ThemePreference.dark);
      v2.close();

      final brokenV4 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: [
          ...shebaShellMigrations,
          StorageMigration(
            version: 4,
            description: 'Broken migration for rollback test',
            statements: const [
              'CREATE TABLE temp_partial (id INTEGER PRIMARY KEY);',
              'THIS IS INVALID SQL;',
            ],
          ),
        ],
      );
      expect(brokenV4.open, throwsA(isA<ShebaError>()));
      expect(brokenV4.isOpen, isFalse);

      final reopened = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      addTearDown(reopened.close);
      reopened.open();
      expect(reopened.schemaVersion, equals(3));
      expect(
        SqliteAppPreferencesRepository(reopened).loadThemePreference(),
        equals(ThemePreference.dark),
      );
      final tables = reopened.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'temp_partial';",
      );
      expect(tables, isEmpty);
    });

    test('persists file-backed DB across reopen and writes consistent backup', () {
      final tempDir = Directory.systemTemp.createTempSync('sheba_sqlite_file_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final dbPath = p.join(tempDir.path, 'userdata', 'sheba.db');
      final snapshotPath = p.join(tempDir.path, 'export', 'snapshot.db');

      final first = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      first.open();
      first.runInTransaction<void>((tx) {
        tx.execute(
          '''
          INSERT INTO sheba_accounts (
            account_key, region, alias, active_snapshot_id, last_synced_at_utc, created_at_utc
          ) VALUES (?, ?, ?, ?, ?, ?);
          ''',
          [
            'acc-cn-1',
            'CN',
            '合成国服档案',
            null,
            null,
            DateTime.utc(2026, 1, 1).toIso8601String(),
          ],
        );
      });
      SqliteAccountSummaryRepository(first)
          .saveActiveAccountKey(AccountKey('acc-cn-1'));
      first.backupTo(snapshotPath);
      first.close();

      final restored = ShebaSqliteStorage.file(
        databasePath: snapshotPath,
        migrations: shebaShellMigrations,
      );
      addTearDown(restored.close);
      restored.open();

      final repo = SqliteAccountSummaryRepository(restored);
      final accounts = repo.listAccounts();
      expect(accounts, hasLength(1));
      expect(accounts.single.accountKey, equals(AccountKey('acc-cn-1')));
      expect(accounts.single.region, equals(Region.cn));
      expect(accounts.single.alias, equals('合成国服档案'));
      expect(repo.loadActiveAccountKey(), equals(AccountKey('acc-cn-1')));
    });
  });
}
