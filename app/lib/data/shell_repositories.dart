// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Baseline schema migrations for the P0.02 desktop shell.
final List<StorageMigration> shebaShellMigrations = List<StorageMigration>.unmodifiable([
  StorageMigration(
    version: 1,
    description: 'Create shell preferences and account summary tables',
    statements: const [
      '''
      CREATE TABLE IF NOT EXISTS sheba_preferences (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at_utc TEXT NOT NULL
      );
      ''',
      '''
      CREATE TABLE IF NOT EXISTS sheba_accounts (
        account_key TEXT PRIMARY KEY,
        region TEXT NOT NULL,
        alias TEXT NOT NULL,
        active_snapshot_id TEXT,
        last_synced_at_utc TEXT,
        created_at_utc TEXT NOT NULL
      );
      ''',
    ],
  ),
]);

/// SQLite-backed persistence for shell display preferences.
final class SqliteAppPreferencesRepository implements AppPreferencesPort {
  SqliteAppPreferencesRepository(this._storage);

  static const String _themeKey = 'theme_preference';

  final StoragePort _storage;

  @override
  ThemePreference loadThemePreference() {
    final rows = _storage.select(
      'SELECT value FROM sheba_preferences WHERE key = ?;',
      [_themeKey],
    );
    if (rows.isEmpty) {
      return ThemePreference.system;
    }
    return switch (rows.first['value']) {
      'light' => ThemePreference.light,
      'dark' => ThemePreference.dark,
      _ => ThemePreference.system,
    };
  }

  @override
  void saveThemePreference(ThemePreference preference) {
    _storage.runInTransaction<void>((tx) {
      tx.execute(
        '''
        INSERT INTO sheba_preferences (key, value, updated_at_utc)
        VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
          value = excluded.value,
          updated_at_utc = excluded.updated_at_utc;
        ''',
        [
          _themeKey,
          preference.name,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }
}

/// SQLite-backed read/active-selection store for shell account summaries.
final class SqliteAccountSummaryRepository implements AccountSummaryPort {
  SqliteAccountSummaryRepository(this._storage);

  static const String _activeAccountPrefKey = 'active_account_key';

  final StoragePort _storage;

  @override
  List<AccountSummary> listAccounts() {
    final rows = _storage.select(
      '''
      SELECT account_key, region, alias, active_snapshot_id, last_synced_at_utc
      FROM sheba_accounts
      ORDER BY created_at_utc ASC, account_key ASC;
      ''',
    );
    return [
      for (final row in rows)
        AccountSummary(
          accountKey: AccountKey(row['account_key']! as String),
          region: Region.fromCode(row['region']! as String),
          alias: row['alias']! as String,
          activeSnapshotId: row['active_snapshot_id'] as String?,
          lastSyncedAtUtc: row['last_synced_at_utc'] == null
              ? null
              : DateTime.parse(row['last_synced_at_utc']! as String).toUtc(),
        ),
    ];
  }

  @override
  AccountKey? loadActiveAccountKey() {
    final rows = _storage.select(
      'SELECT value FROM sheba_preferences WHERE key = ?;',
      [_activeAccountPrefKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final raw = rows.first['value'] as String?;
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    return AccountKey(raw);
  }

  @override
  void saveActiveAccountKey(AccountKey? accountKey) {
    _storage.runInTransaction<void>((tx) {
      if (accountKey == null) {
        tx.execute(
          'DELETE FROM sheba_preferences WHERE key = ?;',
          [_activeAccountPrefKey],
        );
        return;
      }
      tx.execute(
        '''
        INSERT INTO sheba_preferences (key, value, updated_at_utc)
        VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
          value = excluded.value,
          updated_at_utc = excluded.updated_at_utc;
        ''',
        [
          _activeAccountPrefKey,
          accountKey.value,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }
}
