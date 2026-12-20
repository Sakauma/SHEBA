// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba/data/sqlite_storage.dart';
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
      expect(storage.schemaVersion, equals(1));

      final prefs = SqliteAppPreferencesRepository(storage);
      expect(prefs.loadThemePreference(), equals(ThemePreference.system));

      prefs.saveThemePreference(ThemePreference.dark);
      expect(prefs.loadThemePreference(), equals(ThemePreference.dark));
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
      final v1 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      v1.open();
      SqliteAppPreferencesRepository(v1)
          .saveThemePreference(ThemePreference.dark);
      v1.close();

      final brokenV2 = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: [
          ...shebaShellMigrations,
          StorageMigration(
            version: 2,
            description: 'Broken migration for rollback test',
            statements: const [
              'CREATE TABLE temp_partial (id INTEGER PRIMARY KEY);',
              'THIS IS INVALID SQL;',
            ],
          ),
        ],
      );
      expect(brokenV2.open, throwsA(isA<ShebaError>()));
      expect(brokenV2.isOpen, isFalse);

      final reopened = ShebaSqliteStorage.file(
        databasePath: dbPath,
        migrations: shebaShellMigrations,
      );
      addTearDown(reopened.close);
      reopened.open();
      expect(reopened.schemaVersion, equals(1));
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
