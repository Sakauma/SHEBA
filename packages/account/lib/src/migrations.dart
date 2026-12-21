// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Current unified portable database schema version.
const int kAccountStorageSchemaVersion = 4;

/// Schema migration `v3 -> v4`: attaches plan-revision, actual-choice and
/// applicable-lock metadata to idempotent execution progress records so lock
/// coverage is aggregated at the real choice level (never split by guesswork).
final StorageMigration accountStorageMigrationV4 = StorageMigration(
  version: 4,
  description: 'Add plan execution revision, actual choice and applicable lock metadata',
  statements: const <String>[
    'ALTER TABLE plan_executions ADD COLUMN plan_revision INTEGER NOT NULL DEFAULT 1;',
    "ALTER TABLE plan_executions ADD COLUMN actual_choice_id TEXT NOT NULL DEFAULT '';",
    "ALTER TABLE plan_executions ADD COLUMN applicable_lock_ids_json TEXT NOT NULL DEFAULT '[]';",
  ],
);

/// Schema migration `v2 -> v3`: extends `sheba_accounts` with canonical
/// `(region, channel, game_user_id)` uniqueness + arbitrary-precision `app_uid`,
/// and adds Layer 2 (immutable account snapshots) and Layer 3 (personal plans
/// and idempotent execution records) tables.
final StorageMigration accountStorageMigrationV3 = StorageMigration(
  version: 3,
  description:
      'Add canonical account identity columns, Layer 2 snapshot ledger, and Layer 3 plan/execution tables',
  statements: const <String>[
    // Upgrade legacy v1/v2 `sheba_accounts` without losing pre-existing rows.
    "ALTER TABLE sheba_accounts ADD COLUMN channel TEXT NOT NULL DEFAULT 'unknown';",
    'ALTER TABLE sheba_accounts ADD COLUMN game_user_id TEXT;',
    'ALTER TABLE sheba_accounts ADD COLUMN app_uid TEXT;',
    'ALTER TABLE sheba_accounts ADD COLUMN deleted_at_utc TEXT;',
    '''
    CREATE UNIQUE INDEX IF NOT EXISTS idx_sheba_accounts_identity
      ON sheba_accounts(region, channel, game_user_id)
      WHERE game_user_id IS NOT NULL AND deleted_at_utc IS NULL;
    ''',

    // Layer 2: Immutable account snapshots & child fact tables.
    '''
    CREATE TABLE IF NOT EXISTS account_snapshots (
      snapshot_id TEXT PRIMARY KEY,
      account_key TEXT NOT NULL
        REFERENCES sheba_accounts(account_key) ON DELETE RESTRICT,
      server_at_utc TEXT,
      imported_at_utc TEXT NOT NULL,
      source_kind TEXT NOT NULL,
      source_version TEXT NOT NULL,
      data_version TEXT NOT NULL,
      completeness TEXT NOT NULL,
      content_sha256 TEXT NOT NULL,
      dedup_server_key TEXT NOT NULL,
      reverted_from_snapshot_id TEXT,
      soft_deleted_at_utc TEXT,
      master_lv_presence TEXT NOT NULL,
      master_lv INTEGER,
      master_name TEXT,
      qp_presence TEXT NOT NULL,
      qp INTEGER,
      free_stone_presence TEXT NOT NULL,
      free_stone INTEGER,
      charge_stone_presence TEXT NOT NULL,
      charge_stone INTEGER,
      total_stone_presence TEXT NOT NULL,
      total_stone INTEGER,
      stone_conflict_delta INTEGER,
      mana_prism_presence TEXT NOT NULL,
      mana_prism INTEGER,
      rare_prism_presence TEXT NOT NULL,
      rare_prism INTEGER,
      act_max_presence TEXT NOT NULL,
      act_max INTEGER,
      total_login_presence TEXT NOT NULL,
      total_login_count INTEGER,
      seq_login_presence TEXT NOT NULL,
      seq_login_count INTEGER,
      last_login_at_utc TEXT,
      header_presence_meta_json TEXT NOT NULL DEFAULT '{}',
      issues_json TEXT NOT NULL DEFAULT '[]'
    );
    ''',
    '''
    CREATE UNIQUE INDEX IF NOT EXISTS idx_account_snapshots_dedup
      ON account_snapshots(account_key, content_sha256, dedup_server_key)
      WHERE soft_deleted_at_utc IS NULL;
    ''',
    '''
    CREATE INDEX IF NOT EXISTS idx_account_snapshots_account_time
      ON account_snapshots(account_key, server_at_utc DESC, imported_at_utc DESC);
    ''',
    '''
    CREATE TABLE IF NOT EXISTS snapshot_inventory (
      snapshot_id TEXT NOT NULL
        REFERENCES account_snapshots(snapshot_id) ON DELETE CASCADE,
      item_id TEXT NOT NULL,
      quantity_presence TEXT NOT NULL,
      quantity INTEGER,
      missing_reason TEXT,
      inherited_from_snapshot_id TEXT,
      item_kind TEXT NOT NULL,
      source_table TEXT NOT NULL,
      PRIMARY KEY (snapshot_id, item_id)
    );
    ''',
    '''
    CREATE TABLE IF NOT EXISTS snapshot_owned_cards (
      snapshot_id TEXT NOT NULL
        REFERENCES account_snapshots(snapshot_id) ON DELETE CASCADE,
      instance_id TEXT NOT NULL,
      svt_id TEXT NOT NULL,
      card_kind TEXT NOT NULL,
      in_storage INTEGER NOT NULL DEFAULT 0,
      status_flags INTEGER NOT NULL DEFAULT 0,
      is_locked INTEGER NOT NULL DEFAULT 0,
      is_grand INTEGER NOT NULL DEFAULT 0,
      lv INTEGER NOT NULL DEFAULT 1,
      limit_count INTEGER NOT NULL DEFAULT 0,
      disp_limit_count INTEGER NOT NULL DEFAULT 0,
      transform_val INTEGER NOT NULL DEFAULT 0,
      disp_limit_count_2 INTEGER NOT NULL DEFAULT 0,
      skill_lv1 INTEGER NOT NULL DEFAULT 1,
      skill_lv2 INTEGER NOT NULL DEFAULT 0,
      skill_lv3 INTEGER NOT NULL DEFAULT 0,
      np_lv INTEGER NOT NULL DEFAULT 1,
      grail_exceed_count INTEGER NOT NULL DEFAULT 0,
      adjust_hp INTEGER NOT NULL DEFAULT 0,
      adjust_atk INTEGER NOT NULL DEFAULT 0,
      append_unlock_mask INTEGER NOT NULL DEFAULT 0,
      append_lvs_json TEXT NOT NULL DEFAULT '[]',
      cmd_codes_json TEXT NOT NULL DEFAULT '[]',
      cmd_card_strengthen_json TEXT NOT NULL DEFAULT '[]',
      created_at_utc TEXT,
      PRIMARY KEY (snapshot_id, instance_id)
    );
    ''',
    '''
    CREATE INDEX IF NOT EXISTS idx_snapshot_owned_cards_svt
      ON snapshot_owned_cards(snapshot_id, svt_id);
    ''',
    '''
    CREATE TABLE IF NOT EXISTS snapshot_bonds (
      snapshot_id TEXT NOT NULL
        REFERENCES account_snapshots(snapshot_id) ON DELETE CASCADE,
      bond_group_id TEXT NOT NULL,
      svt_id TEXT NOT NULL,
      status INTEGER NOT NULL,
      points_presence TEXT NOT NULL,
      points INTEGER,
      points_missing_reason TEXT,
      points_inherited_from TEXT,
      rank_presence TEXT NOT NULL,
      rank INTEGER,
      rank_missing_reason TEXT,
      rank_inherited_from TEXT,
      exceed_presence TEXT NOT NULL,
      exceed_count INTEGER,
      exceed_missing_reason TEXT,
      exceed_inherited_from TEXT,
      unlocked_max_rank_presence TEXT NOT NULL,
      unlocked_max_rank INTEGER,
      unlocked_max_rank_missing_reason TEXT,
      unlocked_max_rank_inherited_from TEXT,
      unlocked_rank_source TEXT,
      costume_ids_json TEXT NOT NULL DEFAULT '[]',
      PRIMARY KEY (snapshot_id, bond_group_id)
    );
    ''',
    '''
    CREATE TABLE IF NOT EXISTS snapshot_gacha_records (
      snapshot_id TEXT NOT NULL
        REFERENCES account_snapshots(snapshot_id) ON DELETE CASCADE,
      gacha_id TEXT NOT NULL,
      num INTEGER NOT NULL,
      free_draw_at_utc TEXT,
      status INTEGER NOT NULL DEFAULT 0,
      created_at_utc TEXT,
      updated_at_utc TEXT,
      PRIMARY KEY (snapshot_id, gacha_id)
    );
    ''',
    '''
    CREATE TABLE IF NOT EXISTS snapshot_event_progress (
      snapshot_id TEXT NOT NULL
        REFERENCES account_snapshots(snapshot_id) ON DELETE CASCADE,
      table_name TEXT NOT NULL,
      record_key TEXT NOT NULL,
      payload_json TEXT NOT NULL,
      PRIMARY KEY (snapshot_id, table_name, record_key)
    );
    ''',
    '''
    CREATE TABLE IF NOT EXISTS sync_events (
      event_id TEXT PRIMARY KEY,
      account_key TEXT NOT NULL
        REFERENCES sheba_accounts(account_key) ON DELETE RESTRICT,
      request_id INTEGER NOT NULL,
      snapshot_id TEXT,
      outcome TEXT NOT NULL,
      occurred_at_utc TEXT NOT NULL,
      summary TEXT NOT NULL
    );
    ''',
    '''
    CREATE INDEX IF NOT EXISTS idx_sync_events_account_time
      ON sync_events(account_key, occurred_at_utc DESC);
    ''',

    // Layer 3: Mutable user plans & idempotent execution progress.
    '''
    CREATE TABLE IF NOT EXISTS account_plan_revisions (
      account_key TEXT NOT NULL
        REFERENCES sheba_accounts(account_key) ON DELETE RESTRICT,
      plan_id TEXT NOT NULL,
      revision INTEGER NOT NULL,
      base_snapshot_id TEXT,
      rule_version TEXT NOT NULL,
      data_version TEXT NOT NULL,
      inputs_json TEXT NOT NULL,
      locks_json TEXT NOT NULL,
      created_at_utc TEXT NOT NULL,
      PRIMARY KEY (account_key, plan_id, revision)
    );
    ''',
    '''
    CREATE TABLE IF NOT EXISTS plan_executions (
      account_key TEXT NOT NULL
        REFERENCES sheba_accounts(account_key) ON DELETE RESTRICT,
      plan_id TEXT NOT NULL,
      step_id TEXT NOT NULL,
      event_id TEXT NOT NULL,
      runs_delta INTEGER NOT NULL,
      recorded_at_utc TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending_sync',
      confirmed_by_snapshot_id TEXT,
      reverted_event_id TEXT,
      PRIMARY KEY (account_key, plan_id, step_id, event_id)
    );
    ''',
    '''
    CREATE INDEX IF NOT EXISTS idx_plan_executions_plan
      ON plan_executions(account_key, plan_id, recorded_at_utc ASC);
    ''',
  ],
);

/// Full standalone migration list (`v1 -> v2 -> v3`) mirroring the desktop
/// shell schema so `packages/account` can run isolated DB and upgrade tests
/// without depending on `app/`.
final List<StorageMigration> shebaAccountStandaloneMigrations =
    List<StorageMigration>.unmodifiable(<StorageMigration>[
  StorageMigration(
    version: 1,
    description: 'Create shell preferences and account summary tables',
    statements: const <String>[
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
    statements: const <String>[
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
