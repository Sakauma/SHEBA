// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'identity.dart';
import 'snapshot.dart';

/// Transactional three-layer account store managing:
/// - Canonical account identities (`AccountKey` <-> `(region, channel, gameUserId)`)
/// - Layer 2 immutable account snapshots & audit events
/// - Layer 3 personal plan revisions & idempotent execution progress
///
/// Every read and mutation is strictly scoped by `accountKey` and validated
/// against [RequestContext], guaranteeing CN/JP isolation and ensuring
/// snapshot ingestion never overwrites user plans or drafts.
final class AccountStore implements AccountSummaryPort {
  AccountStore(this._storage);

  static const String _activeAccountPrefKey = 'active_account_key';

  final StoragePort _storage;
  int _eventSerial = 0;

  // ---------------------------------------------------------------------------
  // Account Identity Operations
  // ---------------------------------------------------------------------------

  /// Registers or idempotently binds an account profile for the validated
  /// `(region, channel, gameUserId)` tuple.
  ///
  /// Throws [ShebaError] if [channel] is unconfirmed (`AccountChannel.unknown`)
  /// or incompatible with [region]. CN and JP accounts sharing identical
  /// [gameUserId] always receive distinct opaque [AccountKey]s.
  AccountProfile registerAccount({
    required Region region,
    required AccountChannel channel,
    required DecimalId gameUserId,
    required String alias,
    DecimalId? appUid,
    DateTime? nowUtc,
  }) {
    final trimmedAlias = alias.trim();
    if (trimmedAlias.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '账号别名不能为空。',
        nextAction: '请输入便于区分的本地档案别名后重试。',
        causeCode: 'account.empty_alias',
      );
    }

    final identity = AccountIdentityKey(
      region: region,
      channel: channel,
      gameUserId: gameUserId,
    );
    final accountKey = AccountIdentityResolver.deriveAccountKey(identity);
    final timestamp = (nowUtc ?? DateTime.now().toUtc()).toUtc();

    return _storage.runInTransaction<AccountProfile>((tx) {
      final existing = tx.select(
        '''
        SELECT account_key, region, channel, game_user_id, alias,
               active_snapshot_id, last_synced_at_utc, created_at_utc,
               app_uid, deleted_at_utc
        FROM sheba_accounts
        WHERE account_key = ?;
        ''',
        <Object?>[accountKey.value],
      );

      if (existing.isNotEmpty) {
        final row = existing.first;
        if (row['deleted_at_utc'] != null) {
          tx.execute(
            '''
            UPDATE sheba_accounts
            SET alias = ?, app_uid = COALESCE(?, app_uid), deleted_at_utc = NULL
            WHERE account_key = ?;
            ''',
            <Object?>[trimmedAlias, appUid?.value, accountKey.value],
          );
        } else if (appUid != null && row['app_uid'] != appUid.value) {
          tx.execute(
            'UPDATE sheba_accounts SET app_uid = ? WHERE account_key = ?;',
            <Object?>[appUid.value, accountKey.value],
          );
        }
        return _profileFromRow(
          tx.select(
            '''
            SELECT account_key, region, channel, game_user_id, alias,
                   active_snapshot_id, last_synced_at_utc, created_at_utc,
                   app_uid, deleted_at_utc
            FROM sheba_accounts
            WHERE account_key = ?;
            ''',
            <Object?>[accountKey.value],
          ).first,
        );
      }

      tx.execute(
        '''
        INSERT INTO sheba_accounts (
          account_key, region, channel, game_user_id, alias,
          active_snapshot_id, last_synced_at_utc, created_at_utc, app_uid
        ) VALUES (?, ?, ?, ?, ?, NULL, NULL, ?, ?);
        ''',
        <Object?>[
          accountKey.value,
          region.code,
          channel.code,
          gameUserId.value,
          trimmedAlias,
          timestamp.toIso8601String(),
          appUid?.value,
        ],
      );

      return AccountProfile(
        accountKey: accountKey,
        identity: identity,
        alias: trimmedAlias,
        createdAtUtc: timestamp,
        appUid: appUid,
      );
    });
  }

  /// Looks up an active profile by its opaque [accountKey].
  AccountProfile? getAccount(AccountKey accountKey) {
    final rows = _storage.select(
      '''
      SELECT account_key, region, channel, game_user_id, alias,
             active_snapshot_id, last_synced_at_utc, created_at_utc,
             app_uid, deleted_at_utc
      FROM sheba_accounts
      WHERE account_key = ? AND deleted_at_utc IS NULL AND game_user_id IS NOT NULL;
      ''',
      <Object?>[accountKey.value],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _profileFromRow(rows.first);
  }

  /// Looks up an active profile by canonical `(region, channel, gameUserId)`.
  AccountProfile? findByIdentity(AccountIdentityKey identity) {
    AccountIdentityResolver.validateIdentity(identity);
    final rows = _storage.select(
      '''
      SELECT account_key, region, channel, game_user_id, alias,
             active_snapshot_id, last_synced_at_utc, created_at_utc,
             app_uid, deleted_at_utc
      FROM sheba_accounts
      WHERE region = ? AND channel = ? AND game_user_id = ?
        AND deleted_at_utc IS NULL;
      ''',
      <Object?>[
        identity.region.code,
        identity.channel.code,
        identity.gameUserId.value,
      ],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _profileFromRow(rows.first);
  }

  /// Lists all active profiles bound with a canonical identity, optionally
  /// filtered by [region].
  List<AccountProfile> listProfiles({Region? region}) {
    final rows = region == null
        ? _storage.select(
            '''
            SELECT account_key, region, channel, game_user_id, alias,
                   active_snapshot_id, last_synced_at_utc, created_at_utc,
                   app_uid, deleted_at_utc
            FROM sheba_accounts
            WHERE deleted_at_utc IS NULL AND game_user_id IS NOT NULL
            ORDER BY created_at_utc ASC, account_key ASC;
            ''',
          )
        : _storage.select(
            '''
            SELECT account_key, region, channel, game_user_id, alias,
                   active_snapshot_id, last_synced_at_utc, created_at_utc,
                   app_uid, deleted_at_utc
            FROM sheba_accounts
            WHERE deleted_at_utc IS NULL AND game_user_id IS NOT NULL
              AND region = ?
            ORDER BY created_at_utc ASC, account_key ASC;
            ''',
            <Object?>[region.code],
          );
    return <AccountProfile>[for (final row in rows) _profileFromRow(row)];
  }

  /// Renames the local display alias for [accountKey] without affecting its
  /// canonical identity or opaque key.
  void renameAlias({
    required AccountKey accountKey,
    required String newAlias,
  }) {
    final trimmed = newAlias.trim();
    if (trimmed.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '账号别名不能为空。',
        causeCode: 'account.empty_alias',
      );
    }
    _storage.runInTransaction<void>((tx) {
      tx.execute(
        '''
        UPDATE sheba_accounts
        SET alias = ?
        WHERE account_key = ? AND deleted_at_utc IS NULL;
        ''',
        <Object?>[trimmed, accountKey.value],
      );
    });
  }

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
    return <AccountSummary>[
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
      <Object?>[_activeAccountPrefKey],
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
          <Object?>[_activeAccountPrefKey],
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
        <Object?>[
          _activeAccountPrefKey,
          accountKey.value,
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Layer 2: Immutable Account Snapshots
  // ---------------------------------------------------------------------------

  /// Atomically commits an immutable Layer-2 snapshot for its owning account.
  ///
  /// Enforces:
  /// - Cross-account guard (`requestContext.accountKey == snapshot.accountKey`).
  /// - Idempotent deduplication by `(accountKey, contentSha256, serverAtUtc)`.
  /// - Same-timestamp different-content conflict blocking (no silent overwrite).
  /// - Out-of-order historical snapshots stored without regressing
  ///   `active_snapshot_id`.
  /// - Zero mutation of Layer-3 plans, executions, or workspace drafts.
  SnapshotCommitResult commitSnapshot({
    required AccountSnapshotRecord snapshot,
    required RequestContext requestContext,
    void Function(StorageTransaction tx)? afterChildWritesTestHook,
  }) {
    _assertMatchingAccount(
      expected: snapshot.accountKey,
      actual: requestContext.accountKey,
      operation: 'commitSnapshot',
    );

    final dedupServerKey = snapshot.serverAtUtc?.toIso8601String() ?? '';

    final result = _storage.runInTransaction<SnapshotCommitResult>((tx) {
      final accountRows = tx.select(
        '''
        SELECT account_key, active_snapshot_id
        FROM sheba_accounts
        WHERE account_key = ? AND deleted_at_utc IS NULL;
        ''',
        <Object?>[snapshot.accountKey.value],
      );
      if (accountRows.isEmpty) {
        throw ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '目标账号档案不存在，无法写入快照。',
          causeCode: 'account.not_found',
        );
      }
      final currentActiveId = accountRows.first['active_snapshot_id'] as String?;

      // 1. Exact duplicate check (same account + normalized content + server time).
      final dupRows = tx.select(
        '''
        SELECT snapshot_id
        FROM account_snapshots
        WHERE account_key = ? AND content_sha256 = ? AND dedup_server_key = ?
          AND soft_deleted_at_utc IS NULL;
        ''',
        <Object?>[
          snapshot.accountKey.value,
          snapshot.contentSha256,
          dedupServerKey,
        ],
      );
      if (dupRows.isNotEmpty) {
        final existingId = dupRows.first['snapshot_id']! as String;
        _insertSyncEvent(
          tx,
          accountKey: snapshot.accountKey,
          requestId: requestContext.requestId,
          snapshotId: existingId,
          outcome: SyncOutcome.duplicateNoop,
          occurredAtUtc: snapshot.importedAtUtc,
          summary: '重复导入相同快照内容，保留现有记录',
        );
        return SnapshotCommitResult(
          snapshotId: existingId,
          outcome: SyncOutcome.duplicateNoop,
          activeSnapshotId: currentActiveId,
          requestContext: requestContext,
        );
      }

      // 2. Same server timestamp with different content -> commit audit event
      // with ZERO snapshot writes, then throw outside the transaction so the
      // `conflictBlocked` record persists.
      if (snapshot.serverAtUtc != null) {
        final sameTimeRows = tx.select(
          '''
          SELECT snapshot_id, content_sha256
          FROM account_snapshots
          WHERE account_key = ? AND dedup_server_key = ?
            AND soft_deleted_at_utc IS NULL;
          ''',
          <Object?>[snapshot.accountKey.value, dedupServerKey],
        );
        if (sameTimeRows.isNotEmpty) {
          _insertSyncEvent(
            tx,
            accountKey: snapshot.accountKey,
            requestId: requestContext.requestId,
            snapshotId: snapshot.snapshotId,
            outcome: SyncOutcome.conflictBlocked,
            occurredAtUtc: snapshot.importedAtUtc,
            summary: '同一服务器时间存在不同内容快照，已阻止静默覆盖',
          );
          return SnapshotCommitResult(
            snapshotId: snapshot.snapshotId,
            outcome: SyncOutcome.conflictBlocked,
            activeSnapshotId: currentActiveId,
            requestContext: requestContext,
          );
        }
      }

      // 3. Write immutable header + child tables inside single transaction.
      final headerPresenceMeta = _encodeHeaderPresenceMeta(snapshot);
      tx.execute(
        '''
        INSERT INTO account_snapshots (
          snapshot_id, account_key, server_at_utc, imported_at_utc,
          source_kind, source_version, data_version, completeness,
          content_sha256, dedup_server_key, reverted_from_snapshot_id,
          soft_deleted_at_utc,
          master_lv_presence, master_lv, master_name,
          qp_presence, qp,
          free_stone_presence, free_stone,
          charge_stone_presence, charge_stone,
          total_stone_presence, total_stone, stone_conflict_delta,
          mana_prism_presence, mana_prism,
          rare_prism_presence, rare_prism,
          act_max_presence, act_max,
          total_login_presence, total_login_count,
          seq_login_presence, seq_login_count,
          last_login_at_utc, header_presence_meta_json, issues_json
        ) VALUES (
          ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
          ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
          ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
        );
        ''',
        <Object?>[
          snapshot.snapshotId,
          snapshot.accountKey.value,
          snapshot.serverAtUtc?.toIso8601String(),
          snapshot.importedAtUtc.toIso8601String(),
          snapshot.sourceKind.code,
          snapshot.sourceVersion,
          snapshot.dataVersion,
          snapshot.completeness.code,
          snapshot.contentSha256,
          dedupServerKey,
          snapshot.revertedFromSnapshotId,
          snapshot.softDeletedAtUtc?.toIso8601String(),
          DataPresenceCodec.kindOf(snapshot.masterLv),
          DataPresenceCodec.valueOf(snapshot.masterLv),
          snapshot.masterName,
          DataPresenceCodec.kindOf(snapshot.qp),
          DataPresenceCodec.valueOf(snapshot.qp),
          DataPresenceCodec.kindOf(snapshot.freeStone),
          DataPresenceCodec.valueOf(snapshot.freeStone),
          DataPresenceCodec.kindOf(snapshot.chargeStone),
          DataPresenceCodec.valueOf(snapshot.chargeStone),
          DataPresenceCodec.kindOf(snapshot.totalStone),
          DataPresenceCodec.valueOf(snapshot.totalStone),
          snapshot.stoneConflictDelta,
          DataPresenceCodec.kindOf(snapshot.manaPrism),
          DataPresenceCodec.valueOf(snapshot.manaPrism),
          DataPresenceCodec.kindOf(snapshot.rarePrism),
          DataPresenceCodec.valueOf(snapshot.rarePrism),
          DataPresenceCodec.kindOf(snapshot.actMax),
          DataPresenceCodec.valueOf(snapshot.actMax),
          DataPresenceCodec.kindOf(snapshot.totalLoginCount),
          DataPresenceCodec.valueOf(snapshot.totalLoginCount),
          DataPresenceCodec.kindOf(snapshot.seqLoginCount),
          DataPresenceCodec.valueOf(snapshot.seqLoginCount),
          snapshot.lastLoginAtUtc?.toIso8601String(),
          headerPresenceMeta,
          jsonEncode(snapshot.issues),
        ],
      );

      for (final item in snapshot.inventory) {
        tx.execute(
          '''
          INSERT INTO snapshot_inventory (
            snapshot_id, item_id, quantity_presence, quantity,
            missing_reason, inherited_from_snapshot_id, item_kind, source_table
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          <Object?>[
            snapshot.snapshotId,
            item.itemId.value,
            DataPresenceCodec.kindOf(item.quantity),
            DataPresenceCodec.valueOf(item.quantity),
            DataPresenceCodec.reasonOf(item.quantity),
            DataPresenceCodec.inheritedFromOf(item.quantity),
            item.itemKind.code,
            item.sourceTable,
          ],
        );
      }

      for (final card in snapshot.ownedCards) {
        tx.execute(
          '''
          INSERT INTO snapshot_owned_cards (
            snapshot_id, instance_id, svt_id, card_kind, in_storage,
            status_flags, is_locked, is_grand, lv, limit_count,
            disp_limit_count, transform_val, disp_limit_count_2,
            skill_lv1, skill_lv2, skill_lv3, np_lv, grail_exceed_count,
            adjust_hp, adjust_atk, append_unlock_mask, append_lvs_json,
            cmd_codes_json, cmd_card_strengthen_json, created_at_utc
          ) VALUES (
            ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
          );
          ''',
          <Object?>[
            snapshot.snapshotId,
            card.instanceId.value,
            card.svtId.value,
            card.cardKind.code,
            card.inStorage ? 1 : 0,
            card.statusFlags,
            card.isLocked ? 1 : 0,
            card.isGrand ? 1 : 0,
            card.lv,
            card.limitCount,
            card.dispLimitCount,
            card.transformVal,
            card.dispLimitCount2,
            card.skillLv1,
            card.skillLv2,
            card.skillLv3,
            card.npLv,
            card.grailExceedCount,
            card.adjustHp,
            card.adjustAtk,
            card.appendUnlockMask,
            jsonEncode(card.appendLvs),
            jsonEncode(card.cmdCodes),
            jsonEncode(card.cmdCardStrengthen),
            card.createdAtUtc?.toUtc().toIso8601String(),
          ],
        );
      }

      for (final bond in snapshot.bonds) {
        tx.execute(
          '''
          INSERT INTO snapshot_bonds (
            snapshot_id, bond_group_id, svt_id, status,
            points_presence, points, points_missing_reason, points_inherited_from,
            rank_presence, rank, rank_missing_reason, rank_inherited_from,
            exceed_presence, exceed_count, exceed_missing_reason, exceed_inherited_from,
            unlocked_max_rank_presence, unlocked_max_rank,
            unlocked_max_rank_missing_reason, unlocked_max_rank_inherited_from,
            unlocked_rank_source, costume_ids_json
          ) VALUES (
            ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?
          );
          ''',
          <Object?>[
            snapshot.snapshotId,
            bond.bondGroupId.value,
            bond.svtId.value,
            bond.status,
            DataPresenceCodec.kindOf(bond.points),
            DataPresenceCodec.valueOf(bond.points),
            DataPresenceCodec.reasonOf(bond.points),
            DataPresenceCodec.inheritedFromOf(bond.points),
            DataPresenceCodec.kindOf(bond.rank),
            DataPresenceCodec.valueOf(bond.rank),
            DataPresenceCodec.reasonOf(bond.rank),
            DataPresenceCodec.inheritedFromOf(bond.rank),
            DataPresenceCodec.kindOf(bond.exceedCount),
            DataPresenceCodec.valueOf(bond.exceedCount),
            DataPresenceCodec.reasonOf(bond.exceedCount),
            DataPresenceCodec.inheritedFromOf(bond.exceedCount),
            DataPresenceCodec.kindOf(bond.unlockedMaxRank),
            DataPresenceCodec.valueOf(bond.unlockedMaxRank),
            DataPresenceCodec.reasonOf(bond.unlockedMaxRank),
            DataPresenceCodec.inheritedFromOf(bond.unlockedMaxRank),
            bond.unlockedRankSource,
            jsonEncode(bond.costumeIds),
          ],
        );
      }

      for (final gacha in snapshot.gachaRecords) {
        tx.execute(
          '''
          INSERT INTO snapshot_gacha_records (
            snapshot_id, gacha_id, num, free_draw_at_utc, status,
            created_at_utc, updated_at_utc
          ) VALUES (?, ?, ?, ?, ?, ?, ?);
          ''',
          <Object?>[
            snapshot.snapshotId,
            gacha.gachaId.value,
            gacha.num,
            gacha.freeDrawAtUtc?.toUtc().toIso8601String(),
            gacha.status,
            gacha.createdAtUtc?.toUtc().toIso8601String(),
            gacha.updatedAtUtc?.toUtc().toIso8601String(),
          ],
        );
      }

      for (final ev in snapshot.eventProgress) {
        tx.execute(
          '''
          INSERT INTO snapshot_event_progress (
            snapshot_id, table_name, record_key, payload_json
          ) VALUES (?, ?, ?, ?);
          ''',
          <Object?>[
            snapshot.snapshotId,
            ev.tableName,
            ev.recordKey,
            ev.payloadJson,
          ],
        );
      }

      if (afterChildWritesTestHook != null) {
        afterChildWritesTestHook(tx);
      }

      // 4. Determine whether this snapshot should become active (ordered by
      // serverAtUtc primary, importedAtUtc secondary).
      var shouldPromote = true;
      if (currentActiveId != null) {
        final activeRows = tx.select(
          '''
          SELECT server_at_utc, imported_at_utc
          FROM account_snapshots
          WHERE snapshot_id = ? AND account_key = ?;
          ''',
          <Object?>[currentActiveId, snapshot.accountKey.value],
        );
        if (activeRows.isNotEmpty) {
          final activeServerRaw = activeRows.first['server_at_utc'] as String?;
          final activeImported = DateTime.parse(
            activeRows.first['imported_at_utc']! as String,
          ).toUtc();
          final activeServer = activeServerRaw == null
              ? null
              : DateTime.parse(activeServerRaw).toUtc();

          if (activeServer != null && snapshot.serverAtUtc != null) {
            shouldPromote = snapshot.serverAtUtc!.isAfter(activeServer);
          } else if (activeServer != null && snapshot.serverAtUtc == null) {
            shouldPromote = false;
          } else if (activeServer == null && snapshot.serverAtUtc == null) {
            shouldPromote = !snapshot.importedAtUtc.isBefore(activeImported);
          }
        }
      }

      final SyncOutcome outcome;
      final String? nextActiveId;
      if (shouldPromote) {
        tx.execute(
          '''
          UPDATE sheba_accounts
          SET active_snapshot_id = ?, last_synced_at_utc = ?
          WHERE account_key = ?;
          ''',
          <Object?>[
            snapshot.snapshotId,
            snapshot.importedAtUtc.toIso8601String(),
            snapshot.accountKey.value,
          ],
        );
        outcome = SyncOutcome.committed;
        nextActiveId = snapshot.snapshotId;
      } else {
        outcome = SyncOutcome.historicalOnly;
        nextActiveId = currentActiveId;
      }

      _insertSyncEvent(
        tx,
        accountKey: snapshot.accountKey,
        requestId: requestContext.requestId,
        snapshotId: snapshot.snapshotId,
        outcome: outcome,
        occurredAtUtc: snapshot.importedAtUtc,
        summary: outcome == SyncOutcome.committed
            ? '已提交并切换当前快照'
            : '已保存历史快照，保持当前最新快照不变',
      );

      return SnapshotCommitResult(
        snapshotId: snapshot.snapshotId,
        outcome: outcome,
        activeSnapshotId: nextActiveId,
        requestContext: requestContext,
      );
    });

    if (result.outcome == SyncOutcome.conflictBlocked) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '同一采集时间已存在内容不同的快照，不能静默覆盖。',
        nextAction: '请核对两份快照差异后再决定保留项。',
        causeCode: 'snapshot.same_timestamp_conflict',
      );
    }
    return result;
  }

  /// Reads a single immutable snapshot strictly scoped to [accountKey].
  AccountSnapshotRecord? getSnapshot({
    required AccountKey accountKey,
    required String snapshotId,
  }) {
    final rows = _storage.select(
      '''
      SELECT *
      FROM account_snapshots
      WHERE snapshot_id = ? AND account_key = ?;
      ''',
      <Object?>[snapshotId, accountKey.value],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _hydrateSnapshot(rows.first);
  }

  /// Looks up a non-deleted snapshot owned by [accountKey] matching an exact
  /// [serverAtUtc] timestamp (used to produce conflict diff previews).
  AccountSnapshotRecord? findSameTimestampSnapshot({
    required AccountKey accountKey,
    required DateTime serverAtUtc,
  }) {
    final rows = _storage.select(
      '''
      SELECT *
      FROM account_snapshots
      WHERE account_key = ? AND dedup_server_key = ?
        AND soft_deleted_at_utc IS NULL
      LIMIT 1;
      ''',
      <Object?>[accountKey.value, serverAtUtc.toUtc().toIso8601String()],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _hydrateSnapshot(rows.first);
  }

  /// Lists immutable snapshots owned by [accountKey], newest first.
  List<AccountSnapshotRecord> listSnapshots(
    AccountKey accountKey, {
    bool includeSoftDeleted = false,
  }) {
    final rows = _storage.select(
      '''
      SELECT *
      FROM account_snapshots
      WHERE account_key = ?
        ${includeSoftDeleted ? '' : 'AND soft_deleted_at_utc IS NULL'}
      ORDER BY COALESCE(server_at_utc, '') DESC, imported_at_utc DESC, snapshot_id DESC;
      ''',
      <Object?>[accountKey.value],
    );
    return <AccountSnapshotRecord>[
      for (final row in rows) _hydrateSnapshot(row),
    ];
  }

  /// Atomically switches `active_snapshot_id` to an existing non-deleted
  /// historical snapshot owned by [accountKey].
  void revertActiveSnapshot({
    required AccountKey accountKey,
    required String targetSnapshotId,
    required RequestContext requestContext,
    DateTime? nowUtc,
  }) {
    _assertMatchingAccount(
      expected: accountKey,
      actual: requestContext.accountKey,
      operation: 'revertActiveSnapshot',
    );
    final timestamp = (nowUtc ?? DateTime.now().toUtc()).toUtc();
    _storage.runInTransaction<void>((tx) {
      final rows = tx.select(
        '''
        SELECT snapshot_id
        FROM account_snapshots
        WHERE snapshot_id = ? AND account_key = ? AND soft_deleted_at_utc IS NULL;
        ''',
        <Object?>[targetSnapshotId, accountKey.value],
      );
      if (rows.isEmpty) {
        throw const ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '指定的历史快照不存在或已移除。',
          causeCode: 'snapshot.not_found',
        );
      }
      tx.execute(
        '''
        UPDATE sheba_accounts
        SET active_snapshot_id = ?
        WHERE account_key = ?;
        ''',
        <Object?>[targetSnapshotId, accountKey.value],
      );
      _insertSyncEvent(
        tx,
        accountKey: accountKey,
        requestId: requestContext.requestId,
        snapshotId: targetSnapshotId,
        outcome: SyncOutcome.reverted,
        occurredAtUtc: timestamp,
        summary: '已回切当前活动快照至指定历史记录',
      );
    });
  }

  /// Soft-deletes a snapshot without breaking foreign-key history; if it was
  /// active, promotes the next newest remaining snapshot (or null).
  void softDeleteSnapshot({
    required AccountKey accountKey,
    required String snapshotId,
    required RequestContext requestContext,
    DateTime? nowUtc,
  }) {
    _assertMatchingAccount(
      expected: accountKey,
      actual: requestContext.accountKey,
      operation: 'softDeleteSnapshot',
    );
    final timestamp = (nowUtc ?? DateTime.now().toUtc()).toUtc();
    _storage.runInTransaction<void>((tx) {
      tx.execute(
        '''
        UPDATE account_snapshots
        SET soft_deleted_at_utc = ?
        WHERE snapshot_id = ? AND account_key = ?;
        ''',
        <Object?>[
          timestamp.toIso8601String(),
          snapshotId,
          accountKey.value,
        ],
      );

      final accountRows = tx.select(
        'SELECT active_snapshot_id FROM sheba_accounts WHERE account_key = ?;',
        <Object?>[accountKey.value],
      );
      if (accountRows.isNotEmpty &&
          accountRows.first['active_snapshot_id'] == snapshotId) {
        final fallbackRows = tx.select(
          '''
          SELECT snapshot_id
          FROM account_snapshots
          WHERE account_key = ? AND soft_deleted_at_utc IS NULL
          ORDER BY COALESCE(server_at_utc, '') DESC, imported_at_utc DESC
          LIMIT 1;
          ''',
          <Object?>[accountKey.value],
        );
        final nextActive = fallbackRows.isEmpty
            ? null
            : fallbackRows.first['snapshot_id'] as String?;
        tx.execute(
          '''
          UPDATE sheba_accounts
          SET active_snapshot_id = ?
          WHERE account_key = ?;
          ''',
          <Object?>[nextActive, accountKey.value],
        );
      }
    });
  }

  /// Lists sync audit events for [accountKey], newest first.
  List<SyncEventRecord> listSyncEvents(AccountKey accountKey) {
    final rows = _storage.select(
      '''
      SELECT event_id, account_key, request_id, snapshot_id, outcome,
             occurred_at_utc, summary
      FROM sync_events
      WHERE account_key = ?
      ORDER BY occurred_at_utc DESC, event_id DESC;
      ''',
      <Object?>[accountKey.value],
    );
    return <SyncEventRecord>[
      for (final row in rows)
        SyncEventRecord(
          eventId: row['event_id']! as String,
          accountKey: AccountKey(row['account_key']! as String),
          requestId: (row['request_id']! as num).toInt(),
          snapshotId: row['snapshot_id'] as String?,
          outcome: SyncOutcome.fromCode(row['outcome']! as String),
          occurredAtUtc:
              DateTime.parse(row['occurred_at_utc']! as String).toUtc(),
          summary: row['summary']! as String,
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Layer 3: Personal Plan Revisions & Idempotent Executions
  // ---------------------------------------------------------------------------

  /// Saves an immutable personal plan revision strictly scoped to its owning
  /// account. Never overwritten by Layer-2 snapshot ingestion.
  void savePlanRevision({
    required AccountPlanRevisionRecord revision,
    required RequestContext requestContext,
  }) {
    _assertMatchingAccount(
      expected: revision.accountKey,
      actual: requestContext.accountKey,
      operation: 'savePlanRevision',
    );
    _storage.runInTransaction<void>((tx) {
      if (revision.baseSnapshotId != null) {
        final snapRows = tx.select(
          '''
          SELECT snapshot_id
          FROM account_snapshots
          WHERE snapshot_id = ? AND account_key = ?;
          ''',
          <Object?>[revision.baseSnapshotId, revision.accountKey.value],
        );
        if (snapRows.isEmpty) {
          throw const ShebaError(
            kind: ShebaFailureKind.inputConflict,
            summary: '计划引用的基准快照不属于当前账号。',
            causeCode: 'plan.cross_account_snapshot_ref',
          );
        }
      }
      tx.execute(
        '''
        INSERT INTO account_plan_revisions (
          account_key, plan_id, revision, base_snapshot_id,
          rule_version, data_version, inputs_json, locks_json, created_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        <Object?>[
          revision.accountKey.value,
          revision.planId,
          revision.revision,
          revision.baseSnapshotId,
          revision.ruleVersion,
          revision.dataVersion,
          revision.inputsJson,
          revision.locksJson,
          revision.createdAtUtc.toIso8601String(),
        ],
      );
    });
  }

  /// Lists plan revisions owned by [accountKey], optionally filtered by
  /// [planId].
  List<AccountPlanRevisionRecord> listPlanRevisions({
    required AccountKey accountKey,
    String? planId,
  }) {
    final rows = planId == null
        ? _storage.select(
            '''
            SELECT *
            FROM account_plan_revisions
            WHERE account_key = ?
            ORDER BY plan_id ASC, revision ASC;
            ''',
            <Object?>[accountKey.value],
          )
        : _storage.select(
            '''
            SELECT *
            FROM account_plan_revisions
            WHERE account_key = ? AND plan_id = ?
            ORDER BY revision ASC;
            ''',
            <Object?>[accountKey.value, planId],
          );
    return <AccountPlanRevisionRecord>[
      for (final row in rows) _planRevisionFromRow(row),
    ];
  }

  /// Records a plan execution delta idempotently keyed by
  /// `(accountKey, planId, stepId, eventId)`.
  ///
  /// Returns `true` if the event was newly inserted, or `false` if an event
  /// with the exact same composite key was already recorded (counted once!).
  bool recordExecution({
    required PlanExecutionEventRecord event,
    required RequestContext requestContext,
  }) {
    _assertMatchingAccount(
      expected: event.accountKey,
      actual: requestContext.accountKey,
      operation: 'recordExecution',
    );
    return _storage.runInTransaction<bool>((tx) {
      final existing = tx.select(
        '''
        SELECT event_id
        FROM plan_executions
        WHERE account_key = ? AND plan_id = ? AND step_id = ? AND event_id = ?;
        ''',
        <Object?>[
          event.accountKey.value,
          event.planId,
          event.stepId,
          event.eventId,
        ],
      );
      if (existing.isNotEmpty) {
        return false;
      }
      tx.execute(
        '''
        INSERT INTO plan_executions (
          account_key, plan_id, step_id, event_id, runs_delta,
          recorded_at_utc, status, confirmed_by_snapshot_id, reverted_event_id,
          plan_revision, actual_choice_id, applicable_lock_ids_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''',
        <Object?>[
          event.accountKey.value,
          event.planId,
          event.stepId,
          event.eventId,
          event.runsDelta,
          event.recordedAtUtc.toIso8601String(),
          event.status.code,
          event.confirmedBySnapshotId,
          event.revertedEventId,
          event.planRevision,
          event.actualChoiceId,
          jsonEncode(event.applicableLockIds),
        ],
      );
      return true;
    });
  }

  /// Sums non-reverted execution run deltas for `(accountKey, planId)` (and
  /// optionally [stepId]).
  int sumExecutedRuns({
    required AccountKey accountKey,
    required String planId,
    String? stepId,
  }) {
    final rows = stepId == null
        ? _storage.select(
            '''
            SELECT COALESCE(SUM(runs_delta), 0) AS total
            FROM plan_executions
            WHERE account_key = ? AND plan_id = ? AND status != 'reverted';
            ''',
            <Object?>[accountKey.value, planId],
          )
        : _storage.select(
            '''
            SELECT COALESCE(SUM(runs_delta), 0) AS total
            FROM plan_executions
            WHERE account_key = ? AND plan_id = ? AND step_id = ?
              AND status != 'reverted';
            ''',
            <Object?>[accountKey.value, planId, stepId],
          );
    return (rows.first['total'] as num?)?.toInt() ?? 0;
  }

  /// Lists recorded execution events for `(accountKey, planId)`.
  List<PlanExecutionEventRecord> listExecutions({
    required AccountKey accountKey,
    required String planId,
  }) {
    final rows = _storage.select(
      '''
      SELECT *
      FROM plan_executions
      WHERE account_key = ? AND plan_id = ?
      ORDER BY recorded_at_utc ASC, event_id ASC, step_id ASC;
      ''',
      <Object?>[accountKey.value, planId],
    );
    return <PlanExecutionEventRecord>[
      for (final row in rows) _executionFromRow(row),
    ];
  }

  /// Lists all execution events owned by [accountKey] across all plans.
  List<PlanExecutionEventRecord> listAllExecutions(AccountKey accountKey) {
    final rows = _storage.select(
      '''
      SELECT *
      FROM plan_executions
      WHERE account_key = ?
      ORDER BY plan_id ASC, step_id ASC, recorded_at_utc ASC, event_id ASC;
      ''',
      <Object?>[accountKey.value],
    );
    return <PlanExecutionEventRecord>[
      for (final row in rows) _executionFromRow(row),
    ];
  }

  /// Marks specified pending execution events as covered/confirmed by a newer
  /// snapshot owned by [accountKey], never modifying the snapshot itself.
  int confirmExecutionsCoveredBySnapshot({
    required AccountKey accountKey,
    required String planId,
    required String snapshotId,
    required List<String> eventIds,
    required RequestContext requestContext,
  }) {
    _assertMatchingAccount(
      expected: accountKey,
      actual: requestContext.accountKey,
      operation: 'confirmExecutionsCoveredBySnapshot',
    );
    if (eventIds.isEmpty) {
      return 0;
    }
    return _storage.runInTransaction<int>((tx) {
      final snapRows = tx.select(
        '''
        SELECT snapshot_id
        FROM account_snapshots
        WHERE snapshot_id = ? AND account_key = ? AND soft_deleted_at_utc IS NULL;
        ''',
        <Object?>[snapshotId, accountKey.value],
      );
      if (snapRows.isEmpty) {
        throw const ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '用于确认执行进度的快照不存在或不属于当前账号。',
          causeCode: 'execution.snapshot_not_found',
        );
      }

      var updated = 0;
      for (final eventId in eventIds) {
        final pending = tx.select(
          '''
          SELECT event_id
          FROM plan_executions
          WHERE account_key = ? AND plan_id = ? AND event_id = ?
            AND status = 'pending_sync';
          ''',
          <Object?>[accountKey.value, planId, eventId],
        );
        if (pending.isEmpty) {
          continue;
        }
        tx.execute(
          '''
          UPDATE plan_executions
          SET status = 'confirmed', confirmed_by_snapshot_id = ?
          WHERE account_key = ? AND plan_id = ? AND event_id = ?
            AND status = 'pending_sync';
          ''',
          <Object?>[snapshotId, accountKey.value, planId, eventId],
        );
        updated += pending.length;
      }
      return updated;
    });
  }

  PlanExecutionEventRecord _executionFromRow(StorageRow row) {
    return PlanExecutionEventRecord(
      accountKey: AccountKey(row['account_key']! as String),
      planId: row['plan_id']! as String,
      stepId: row['step_id']! as String,
      eventId: row['event_id']! as String,
      runsDelta: (row['runs_delta']! as num).toInt(),
      recordedAtUtc:
          DateTime.parse(row['recorded_at_utc']! as String).toUtc(),
      status: ExecutionStatus.fromCode(row['status']! as String),
      confirmedBySnapshotId: row['confirmed_by_snapshot_id'] as String?,
      revertedEventId: row['reverted_event_id'] as String?,
      planRevision: (row['plan_revision'] as num?)?.toInt() ?? 1,
      actualChoiceId: row['actual_choice_id'] as String? ?? '',
      applicableLockIds: switch (row['applicable_lock_ids_json']) {
        final String raw =>
          <String>[
            for (final Object? id
                in (jsonDecode(raw) as List<Object?>? ?? const <Object?>[]))
              '$id',
          ],
        _ => const <String>[],
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _assertMatchingAccount({
    required AccountKey expected,
    required AccountKey actual,
    required String operation,
  }) {
    if (expected != actual) {
      throw ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '请求上下文与目标账号不匹配，已阻止跨账号写入。',
        diagnosticDetail:
            '$operation: expected=${expected.value}, actual=${actual.value}',
        causeCode: 'account.cross_account_context',
      );
    }
  }

  void _insertSyncEvent(
    StorageTransaction tx, {
    required AccountKey accountKey,
    required int requestId,
    required String? snapshotId,
    required SyncOutcome outcome,
    required DateTime occurredAtUtc,
    required String summary,
  }) {
    final nextRowId =
        (tx.select('SELECT COALESCE(MAX(rowid), 0) + 1 AS n FROM sync_events;')
                .first['n']! as num)
            .toInt();
    _eventSerial++;
    final eventId =
        'sync_${occurredAtUtc.microsecondsSinceEpoch}_${requestId}_${nextRowId}_$_eventSerial';
    tx.execute(
      '''
      INSERT INTO sync_events (
        event_id, account_key, request_id, snapshot_id, outcome,
        occurred_at_utc, summary
      ) VALUES (?, ?, ?, ?, ?, ?, ?);
      ''',
      <Object?>[
        eventId,
        accountKey.value,
        requestId,
        snapshotId,
        outcome.code,
        occurredAtUtc.toUtc().toIso8601String(),
        summary,
      ],
    );
  }

  static String _encodeHeaderPresenceMeta(AccountSnapshotRecord snapshot) {
    final fields = <String, DataPresence<int>>{
      'masterLv': snapshot.masterLv,
      'qp': snapshot.qp,
      'freeStone': snapshot.freeStone,
      'chargeStone': snapshot.chargeStone,
      'totalStone': snapshot.totalStone,
      'manaPrism': snapshot.manaPrism,
      'rarePrism': snapshot.rarePrism,
      'actMax': snapshot.actMax,
      'totalLoginCount': snapshot.totalLoginCount,
      'seqLoginCount': snapshot.seqLoginCount,
    };
    final meta = <String, Map<String, Object?>>{};
    for (final entry in fields.entries) {
      final reason = DataPresenceCodec.reasonOf(entry.value);
      final inheritedFrom = DataPresenceCodec.inheritedFromOf(entry.value);
      if (reason != null || inheritedFrom != null) {
        meta[entry.key] = <String, Object?>{
          'reason': ?reason,
          'from': ?inheritedFrom,
        };
      }
    }
    return jsonEncode(meta);
  }

  static DataPresence<int> _decodeHeaderPresence({
    required String fieldKey,
    required Map<String, Map<String, Object?>> headerMeta,
    required String? kind,
    required Object? rawValue,
  }) {
    final meta = headerMeta[fieldKey];
    return DataPresenceCodec.decode(
      kind: kind,
      rawValue: rawValue,
      reason: meta?['reason'] as String?,
      inheritedFrom: meta?['from'] as String?,
    );
  }

  AccountProfile _profileFromRow(StorageRow row) {
    final appUidRaw = row['app_uid'] as String?;
    final lastSyncedRaw = row['last_synced_at_utc'] as String?;
    final deletedRaw = row['deleted_at_utc'] as String?;
    return AccountProfile(
      accountKey: AccountKey(row['account_key']! as String),
      identity: AccountIdentityKey(
        region: Region.fromCode(row['region']! as String),
        channel: AccountChannel.fromCode(row['channel']! as String),
        gameUserId: DecimalId(row['game_user_id']! as String),
      ),
      alias: row['alias']! as String,
      activeSnapshotId: row['active_snapshot_id'] as String?,
      lastSyncedAtUtc: lastSyncedRaw == null
          ? null
          : DateTime.parse(lastSyncedRaw).toUtc(),
      createdAtUtc: DateTime.parse(row['created_at_utc']! as String).toUtc(),
      appUid: appUidRaw == null ? null : DecimalId(appUidRaw),
      deletedAtUtc:
          deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
    );
  }

  AccountSnapshotRecord _hydrateSnapshot(StorageRow row) {
    final snapshotId = row['snapshot_id']! as String;
    final invRows = _storage.select(
      'SELECT * FROM snapshot_inventory WHERE snapshot_id = ? ORDER BY item_id ASC;',
      <Object?>[snapshotId],
    );
    final cardRows = _storage.select(
      'SELECT * FROM snapshot_owned_cards WHERE snapshot_id = ? ORDER BY instance_id ASC;',
      <Object?>[snapshotId],
    );
    final bondRows = _storage.select(
      'SELECT * FROM snapshot_bonds WHERE snapshot_id = ? ORDER BY bond_group_id ASC;',
      <Object?>[snapshotId],
    );
    final gachaRows = _storage.select(
      'SELECT * FROM snapshot_gacha_records WHERE snapshot_id = ? ORDER BY gacha_id ASC;',
      <Object?>[snapshotId],
    );
    final eventRows = _storage.select(
      'SELECT * FROM snapshot_event_progress WHERE snapshot_id = ? ORDER BY table_name ASC, record_key ASC;',
      <Object?>[snapshotId],
    );

    final issuesDecoded =
        (jsonDecode(row['issues_json']! as String) as List<Object?>)
            .map((e) => '$e')
            .toList(growable: false);
    final rawHeaderMeta =
        jsonDecode((row['header_presence_meta_json'] as String?) ?? '{}')
            as Map<Object?, Object?>;
    final headerMeta = <String, Map<String, Object?>>{
      for (final entry in rawHeaderMeta.entries)
        if (entry.value is Map<Object?, Object?>)
          '${entry.key}': <String, Object?>{
            for (final sub in (entry.value! as Map<Object?, Object?>).entries)
              '${sub.key}': sub.value,
          },
    };

    return AccountSnapshotRecord(
      snapshotId: snapshotId,
      accountKey: AccountKey(row['account_key']! as String),
      serverAtUtc: row['server_at_utc'] == null
          ? null
          : DateTime.parse(row['server_at_utc']! as String).toUtc(),
      importedAtUtc: DateTime.parse(row['imported_at_utc']! as String).toUtc(),
      sourceKind: SnapshotSourceKind.fromCode(row['source_kind']! as String),
      sourceVersion: row['source_version']! as String,
      dataVersion: row['data_version']! as String,
      completeness:
          SnapshotCompleteness.fromCode(row['completeness']! as String),
      contentSha256: row['content_sha256']! as String,
      revertedFromSnapshotId: row['reverted_from_snapshot_id'] as String?,
      softDeletedAtUtc: row['soft_deleted_at_utc'] == null
          ? null
          : DateTime.parse(row['soft_deleted_at_utc']! as String).toUtc(),
      masterLv: _decodeHeaderPresence(
        fieldKey: 'masterLv',
        headerMeta: headerMeta,
        kind: row['master_lv_presence'] as String?,
        rawValue: row['master_lv'],
      ),
      masterName: row['master_name'] as String?,
      qp: _decodeHeaderPresence(
        fieldKey: 'qp',
        headerMeta: headerMeta,
        kind: row['qp_presence'] as String?,
        rawValue: row['qp'],
      ),
      freeStone: _decodeHeaderPresence(
        fieldKey: 'freeStone',
        headerMeta: headerMeta,
        kind: row['free_stone_presence'] as String?,
        rawValue: row['free_stone'],
      ),
      chargeStone: _decodeHeaderPresence(
        fieldKey: 'chargeStone',
        headerMeta: headerMeta,
        kind: row['charge_stone_presence'] as String?,
        rawValue: row['charge_stone'],
      ),
      totalStone: _decodeHeaderPresence(
        fieldKey: 'totalStone',
        headerMeta: headerMeta,
        kind: row['total_stone_presence'] as String?,
        rawValue: row['total_stone'],
      ),
      stoneConflictDelta: (row['stone_conflict_delta'] as num?)?.toInt(),
      manaPrism: _decodeHeaderPresence(
        fieldKey: 'manaPrism',
        headerMeta: headerMeta,
        kind: row['mana_prism_presence'] as String?,
        rawValue: row['mana_prism'],
      ),
      rarePrism: _decodeHeaderPresence(
        fieldKey: 'rarePrism',
        headerMeta: headerMeta,
        kind: row['rare_prism_presence'] as String?,
        rawValue: row['rare_prism'],
      ),
      actMax: _decodeHeaderPresence(
        fieldKey: 'actMax',
        headerMeta: headerMeta,
        kind: row['act_max_presence'] as String?,
        rawValue: row['act_max'],
      ),
      totalLoginCount: _decodeHeaderPresence(
        fieldKey: 'totalLoginCount',
        headerMeta: headerMeta,
        kind: row['total_login_presence'] as String?,
        rawValue: row['total_login_count'],
      ),
      seqLoginCount: _decodeHeaderPresence(
        fieldKey: 'seqLoginCount',
        headerMeta: headerMeta,
        kind: row['seq_login_presence'] as String?,
        rawValue: row['seq_login_count'],
      ),
      lastLoginAtUtc: row['last_login_at_utc'] == null
          ? null
          : DateTime.parse(row['last_login_at_utc']! as String).toUtc(),
      issues: issuesDecoded,
      inventory: <SnapshotInventoryEntry>[
        for (final inv in invRows)
          SnapshotInventoryEntry(
            itemId: DecimalId(inv['item_id']! as String),
            quantity: DataPresenceCodec.decode(
              kind: inv['quantity_presence'] as String?,
              rawValue: inv['quantity'],
              reason: inv['missing_reason'] as String?,
              inheritedFrom: inv['inherited_from_snapshot_id'] as String?,
            ),
            itemKind: InventoryItemKind.fromCode(inv['item_kind']! as String),
            sourceTable: inv['source_table']! as String,
          ),
      ],
      ownedCards: <SnapshotOwnedCardEntry>[
        for (final card in cardRows)
          SnapshotOwnedCardEntry(
            instanceId: DecimalId(card['instance_id']! as String),
            svtId: DecimalId(card['svt_id']! as String),
            cardKind: OwnedCardKind.fromCode(card['card_kind']! as String),
            inStorage: (card['in_storage']! as num).toInt() != 0,
            statusFlags: (card['status_flags']! as num).toInt(),
            isLocked: (card['is_locked']! as num).toInt() != 0,
            isGrand: (card['is_grand']! as num).toInt() != 0,
            lv: (card['lv']! as num).toInt(),
            limitCount: (card['limit_count']! as num).toInt(),
            dispLimitCount: (card['disp_limit_count']! as num).toInt(),
            transformVal: (card['transform_val']! as num).toInt(),
            dispLimitCount2: (card['disp_limit_count_2']! as num).toInt(),
            skillLv1: (card['skill_lv1']! as num).toInt(),
            skillLv2: (card['skill_lv2']! as num).toInt(),
            skillLv3: (card['skill_lv3']! as num).toInt(),
            npLv: (card['np_lv']! as num).toInt(),
            grailExceedCount: (card['grail_exceed_count']! as num).toInt(),
            adjustHp: (card['adjust_hp']! as num).toInt(),
            adjustAtk: (card['adjust_atk']! as num).toInt(),
            appendUnlockMask: (card['append_unlock_mask']! as num).toInt(),
            appendLvs: (jsonDecode(card['append_lvs_json']! as String)
                    as List<Object?>)
                .map((e) => (e! as num).toInt())
                .toList(growable: false),
            cmdCodes: (jsonDecode(card['cmd_codes_json']! as String)
                    as List<Object?>)
                .map((e) => (e as num?)?.toInt())
                .toList(growable: false),
            cmdCardStrengthen:
                (jsonDecode(card['cmd_card_strengthen_json']! as String)
                        as List<Object?>)
                    .map((e) => (e! as num).toInt())
                    .toList(growable: false),
            createdAtUtc: card['created_at_utc'] == null
                ? null
                : DateTime.parse(card['created_at_utc']! as String).toUtc(),
          ),
      ],
      bonds: <SnapshotBondEntry>[
        for (final b in bondRows)
          SnapshotBondEntry(
            bondGroupId: DecimalId(b['bond_group_id']! as String),
            svtId: DecimalId(b['svt_id']! as String),
            status: (b['status']! as num).toInt(),
            points: DataPresenceCodec.decode(
              kind: b['points_presence'] as String?,
              rawValue: b['points'],
              reason: b['points_missing_reason'] as String?,
              inheritedFrom: b['points_inherited_from'] as String?,
            ),
            rank: DataPresenceCodec.decode(
              kind: b['rank_presence'] as String?,
              rawValue: b['rank'],
              reason: b['rank_missing_reason'] as String?,
              inheritedFrom: b['rank_inherited_from'] as String?,
            ),
            exceedCount: DataPresenceCodec.decode(
              kind: b['exceed_presence'] as String?,
              rawValue: b['exceed_count'],
              reason: b['exceed_missing_reason'] as String?,
              inheritedFrom: b['exceed_inherited_from'] as String?,
            ),
            unlockedMaxRank: DataPresenceCodec.decode(
              kind: b['unlocked_max_rank_presence'] as String?,
              rawValue: b['unlocked_max_rank'],
              reason: b['unlocked_max_rank_missing_reason'] as String?,
              inheritedFrom: b['unlocked_max_rank_inherited_from'] as String?,
            ),
            unlockedRankSource: b['unlocked_rank_source'] as String?,
            costumeIds: (jsonDecode(b['costume_ids_json']! as String)
                    as List<Object?>)
                .map((e) => (e! as num).toInt())
                .toList(growable: false),
          ),
      ],
      gachaRecords: <SnapshotGachaEntry>[
        for (final g in gachaRows)
          SnapshotGachaEntry(
            gachaId: DecimalId(g['gacha_id']! as String),
            num: (g['num']! as num).toInt(),
            freeDrawAtUtc: g['free_draw_at_utc'] == null
                ? null
                : DateTime.parse(g['free_draw_at_utc']! as String).toUtc(),
            status: (g['status']! as num).toInt(),
            createdAtUtc: g['created_at_utc'] == null
                ? null
                : DateTime.parse(g['created_at_utc']! as String).toUtc(),
            updatedAtUtc: g['updated_at_utc'] == null
                ? null
                : DateTime.parse(g['updated_at_utc']! as String).toUtc(),
          ),
      ],
      eventProgress: <SnapshotEventProgressEntry>[
        for (final e in eventRows)
          SnapshotEventProgressEntry(
            tableName: e['table_name']! as String,
            recordKey: e['record_key']! as String,
            payloadJson: e['payload_json']! as String,
          ),
      ],
    );
  }

  AccountPlanRevisionRecord _planRevisionFromRow(StorageRow row) {
    return AccountPlanRevisionRecord(
      accountKey: AccountKey(row['account_key']! as String),
      planId: row['plan_id']! as String,
      revision: (row['revision']! as num).toInt(),
      baseSnapshotId: row['base_snapshot_id'] as String?,
      ruleVersion: row['rule_version']! as String,
      dataVersion: row['data_version']! as String,
      inputsJson: row['inputs_json']! as String,
      locksJson: row['locks_json']! as String,
      createdAtUtc: DateTime.parse(row['created_at_utc']! as String).toUtc(),
    );
  }
}
