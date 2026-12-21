// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import '../shell/workspace_models.dart';

/// Ordered schema migrations for the desktop shell and multi-tab workspace.
final List<StorageMigration> shebaShellMigrations =
    List<StorageMigration>.unmodifiable([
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
  StorageMigration(
    version: 2,
    description: 'Create workspace draft and per-account layout tables',
    statements: const [
      '''
      CREATE TABLE IF NOT EXISTS sheba_workspace_drafts (
        account_key TEXT NOT NULL,
        tab_key TEXT NOT NULL,
        object_type TEXT NOT NULL,
        instance_uuid TEXT NOT NULL,
        revision_or_draft_id TEXT,
        title TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        updated_at_utc TEXT NOT NULL,
        PRIMARY KEY (account_key, tab_key)
      );
      ''',
      '''
      CREATE TABLE IF NOT EXISTS sheba_workspace_layout (
        account_key TEXT PRIMARY KEY,
        inspector_width REAL NOT NULL,
        updated_at_utc TEXT NOT NULL
      );
      ''',
    ],
  ),
  accountStorageMigrationV3,
  accountStorageMigrationV4,
]);

/// SQLite-backed persistence for shell display preferences.
final class SqliteAppPreferencesRepository
    implements
        AppPreferencesPort,
        CatalogRegionPreferencePort,
        CapturePreferencesPort {
  SqliteAppPreferencesRepository(this._storage);

  static const String _themeKey = 'theme_preference';
  static const String _catalogRegionKey = 'catalog_region';
  static const String _captureExePathKey = 'fgocapture_exe_path';
  static const String _captureEnvConfirmedKey = 'fgocapture_env_confirmed';

  final StoragePort _storage;

  @override
  Region loadCatalogRegion() {
    final rows = _storage.select(
      'SELECT value FROM sheba_preferences WHERE key = ?;',
      [_catalogRegionKey],
    );
    if (rows.isEmpty) {
      return Region.cn;
    }
    try {
      return Region.fromCode(rows.first['value']! as String);
    } catch (_) {
      return Region.cn;
    }
  }

  @override
  void saveCatalogRegion(Region region) {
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
          _catalogRegionKey,
          region.code,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }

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

  @override
  String? loadCaptureExecutablePath() {
    final rows = _storage.select(
      'SELECT value FROM sheba_preferences WHERE key = ?;',
      [_captureExePathKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    final raw = (rows.first['value'] as String?)?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  @override
  void saveCaptureExecutablePath(String? executablePath) {
    final trimmed = executablePath?.trim();
    _storage.runInTransaction<void>((tx) {
      if (trimmed == null || trimmed.isEmpty) {
        tx.execute(
          'DELETE FROM sheba_preferences WHERE key = ?;',
          [_captureExePathKey],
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
          _captureExePathKey,
          trimmed,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }

  @override
  bool loadCaptureEnvConfirmed() {
    final rows = _storage.select(
      'SELECT value FROM sheba_preferences WHERE key = ?;',
      [_captureEnvConfirmedKey],
    );
    if (rows.isEmpty) {
      return false;
    }
    return rows.first['value'] == 'true';
  }

  @override
  void saveCaptureEnvConfirmed(bool confirmed) {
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
          _captureEnvConfirmedKey,
          confirmed ? 'true' : 'false',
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
      WHERE deleted_at_utc IS NULL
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

/// SQLite-backed persistence for workspace object drafts and split-pane width.
final class SqliteWorkspaceDraftRepository
    implements WorkspaceDraftPersistencePort {
  SqliteWorkspaceDraftRepository(this._storage);

  final StoragePort _storage;

  @override
  Future<void> saveDraft(WorkspaceTab tab) async {
    final payload = tab.planDraft == null
        ? '{}'
        : jsonEncode(tab.planDraft!.toJson());
    _storage.runInTransaction<void>((tx) {
      tx.execute(
        '''
        INSERT INTO sheba_workspace_drafts (
          account_key, tab_key, object_type, instance_uuid, revision_or_draft_id,
          title, payload_json, updated_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_key, tab_key) DO UPDATE SET
          title = excluded.title,
          payload_json = excluded.payload_json,
          updated_at_utc = excluded.updated_at_utc;
        ''',
        [
          tab.key.accountKey.value,
          tab.key.storageKey,
          tab.key.objectType.code,
          tab.key.instanceUuid,
          tab.key.revisionOrDraftId,
          tab.title,
          payload,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }

  @override
  List<WorkspaceTab> loadDraftsForAccount(AccountKey accountKey) {
    final rows = _storage.select(
      '''
      SELECT object_type, instance_uuid, revision_or_draft_id, title, payload_json
      FROM sheba_workspace_drafts
      WHERE account_key = ?
      ORDER BY updated_at_utc ASC, instance_uuid ASC;
      ''',
      [accountKey.value],
    );
    final result = <WorkspaceTab>[];
    for (final row in rows) {
      final objectType = WorkspaceObjectType.fromCode(
        row['object_type']! as String,
      );
      final rawPayload = row['payload_json']! as String;
      PlanDraftConfig? draft;
      if (objectType == WorkspaceObjectType.planDraft) {
        final decoded = jsonDecode(rawPayload) as Map<String, Object?>;
        draft = decoded.isEmpty
            ? PlanDraftConfig()
            : PlanDraftConfig.fromJson(decoded);
      }
      result.add(
        WorkspaceTab(
          key: WorkspaceTabKey(
            accountKey: accountKey,
            objectType: objectType,
            instanceUuid: row['instance_uuid']! as String,
            revisionOrDraftId: row['revision_or_draft_id'] as String?,
          ),
          title: row['title']! as String,
          planDraft: draft,
          isDirty: false,
          jobStatus: WorkspaceJobStatus.waitingData,
        ),
      );
    }
    return result;
  }

  @override
  void saveInspectorWidth({
    required AccountKey accountKey,
    required double width,
  }) {
    _storage.runInTransaction<void>((tx) {
      tx.execute(
        '''
        INSERT INTO sheba_workspace_layout (
          account_key, inspector_width, updated_at_utc
        ) VALUES (?, ?, ?)
        ON CONFLICT(account_key) DO UPDATE SET
          inspector_width = excluded.inspector_width,
          updated_at_utc = excluded.updated_at_utc;
        ''',
        [
          accountKey.value,
          width,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }

  @override
  double? loadInspectorWidth(AccountKey accountKey) {
    final rows = _storage.select(
      'SELECT inspector_width FROM sheba_workspace_layout WHERE account_key = ?;',
      [accountKey.value],
    );
    if (rows.isEmpty) {
      return null;
    }
    return (rows.first['inspector_width'] as num?)?.toDouble();
  }
}
