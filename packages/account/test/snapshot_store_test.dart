// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

AccountSnapshotRecord _buildSnapshot({
  required String snapshotId,
  required AccountKey accountKey,
  required DateTime serverAtUtc,
  required DateTime importedAtUtc,
  required int totalStone,
  int freeStone = 100,
  int chargeStone = 0,
  List<SnapshotInventoryEntry> inventory = const <SnapshotInventoryEntry>[],
  List<SnapshotOwnedCardEntry> ownedCards = const <SnapshotOwnedCardEntry>[],
  List<SnapshotBondEntry> bonds = const <SnapshotBondEntry>[],
  List<SnapshotGachaEntry> gachaRecords = const <SnapshotGachaEntry>[],
}) {
  return AccountSnapshotRecord(
    snapshotId: snapshotId,
    accountKey: accountKey,
    serverAtUtc: serverAtUtc,
    importedAtUtc: importedAtUtc,
    sourceKind: SnapshotSourceKind.syntheticFixture,
    sourceVersion: '1.0.0',
    dataVersion: '2026.01.01',
    completeness: SnapshotCompleteness.complete,
    masterLv: const DataPresence<int>.present(140),
    masterName: 'SyntheticMaster',
    qp: const DataPresence<int>.present(125000000),
    freeStone: DataPresence<int>.present(freeStone),
    chargeStone: DataPresence<int>.present(chargeStone),
    totalStone: DataPresence<int>.present(totalStone),
    manaPrism: const DataPresence<int>.present(500),
    rarePrism: const DataPresence<int>.present(0),
    actMax: const DataPresence<int>.present(142),
    totalLoginCount: const DataPresence<int>.present(365),
    seqLoginCount: const DataPresence<int>.present(14),
    lastLoginAtUtc: serverAtUtc,
    inventory: inventory,
    ownedCards: ownedCards,
    bonds: bonds,
    gachaRecords: gachaRecords,
  );
}

void main() {
  group('P1.01 AccountIdentityResolver & CN/JP Isolation', () {
    test(
      'CN and JP accounts with identical numeric gameUserId produce distinct opaque AccountKeys and remain isolated',
      () {
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        final sharedUid = DecimalId('100001');
        // CN channel appUid deliberately exceeds signed int64 max (9223372036854775807).
        final largeAppUid = DecimalId('18446744073709551617');

        final cnBili = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: sharedUid,
          alias: '合成主号',
          appUid: largeAppUid,
          nowUtc: DateTime.utc(2026, 1, 1, 10),
        );
        final cnHuawei = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.huawei,
          gameUserId: sharedUid,
          alias: '合成主号',
          nowUtc: DateTime.utc(2026, 1, 1, 10, 1),
        );
        final jpMain = store.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          gameUserId: sharedUid,
          alias: '合成主号',
          nowUtc: DateTime.utc(2026, 1, 1, 10, 2),
        );

        expect(cnBili.accountKey, isNot(equals(jpMain.accountKey)));
        expect(cnBili.accountKey, isNot(equals(cnHuawei.accountKey)));
        expect(cnHuawei.accountKey, isNot(equals(jpMain.accountKey)));
        expect(cnBili.appUid, equals(largeAppUid));
        expect(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ).hasMatch(cnBili.accountKey.value),
          isTrue,
        );

        // Idempotent re-registration returns the exact same AccountKey.
        final cnAgain = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: sharedUid,
          alias: '合成主号',
        );
        expect(cnAgain.accountKey, equals(cnBili.accountKey));
        expect(store.listProfiles(), hasLength(3));
        expect(store.listProfiles(region: Region.cn), hasLength(2));
        expect(store.listProfiles(region: Region.jp), hasLength(1));

        // Round-trip lookup verifies int64+ appUid preserved verbatim as decimal string.
        final reloadedCn = store.getAccount(cnBili.accountKey);
        expect(reloadedCn, isNotNull);
        expect(reloadedCn!.appUid?.value, equals('18446744073709551617'));
      },
    );

    test(
      'rejects unconfirmed channel, region/channel mismatch, and non-decimal IDs with zero DB mutation',
      () {
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        expect(
          () => store.registerAccount(
            region: Region.cn,
            channel: AccountChannel.unknown,
            gameUserId: DecimalId('100001'),
            alias: '未确认渠道',
          ),
          throwsA(
            isA<ShebaError>()
                .having((e) => e.kind, 'kind', ShebaFailureKind.invalidInput)
                .having(
                  (e) => e.causeCode,
                  'causeCode',
                  'account.channel_confirmation_required',
                ),
          ),
        );

        expect(
          () => store.registerAccount(
            region: Region.jp,
            channel: AccountChannel.huawei,
            gameUserId: DecimalId('100001'),
            alias: '错配渠道',
          ),
          throwsA(
            isA<ShebaError>()
                .having((e) => e.kind, 'kind', ShebaFailureKind.inputConflict)
                .having(
                  (e) => e.causeCode,
                  'causeCode',
                  'account.region_channel_mismatch',
                ),
          ),
        );

        expect(
          () => AccountIdentityResolver.parseDecimalId(
            'abc-123',
            fieldLabel: '游戏 ID',
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'account.invalid_decimal_id',
            ),
          ),
        );

        expect(store.listAccounts(), isEmpty);
      },
    );
  });

  group('P1.01 Schema Migrations (v1 -> v2 -> v3) & Rollback', () {
    test(
      'upgrades cleanly v1 -> v2 -> v3 preserving prior rows and rolls back failed v4 cleanly',
      () {
        final tempDir = Directory.systemTemp.createTempSync('sheba_p101_mig_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final dbPath = p.join(tempDir.path, 'sheba.db');

        // 1. Open at v1 and seed legacy preference + legacy account row.
        final v1 = AccountSqliteDatabase.file(
          databasePath: dbPath,
          migrations: <StorageMigration>[shebaAccountStandaloneMigrations[0]],
        );
        v1.open();
        expect(v1.schemaVersion, equals(1));
        v1.runInTransaction<void>((tx) {
          tx.execute(
            '''
            INSERT INTO sheba_preferences (key, value, updated_at_utc)
            VALUES ('theme_preference', 'dark', '2026-01-01T00:00:00.000Z');
            ''',
          );
          tx.execute(
            '''
            INSERT INTO sheba_accounts (
              account_key, region, alias, active_snapshot_id, last_synced_at_utc, created_at_utc
            ) VALUES ('legacy-v1-acc', 'CN', '旧版档案', NULL, NULL, '2026-01-01T00:00:00.000Z');
            ''',
          );
        });
        v1.close();

        // 2. Upgrade to v2 and seed a workspace draft + layout row.
        final v2 = AccountSqliteDatabase.file(
          databasePath: dbPath,
          migrations: shebaAccountStandaloneMigrations.sublist(0, 2),
        );
        v2.open();
        expect(v2.schemaVersion, equals(2));
        v2.runInTransaction<void>((tx) {
          tx.execute(
            '''
            INSERT INTO sheba_workspace_drafts (
              account_key, tab_key, object_type, instance_uuid, revision_or_draft_id,
              title, payload_json, updated_at_utc
            ) VALUES (
              'legacy-v1-acc', 'k1', 'plan_draft', 'p1', 'd1',
              '旧草稿', '{}', '2026-01-02T00:00:00.000Z'
            );
            ''',
          );
          tx.execute(
            '''
            INSERT INTO sheba_workspace_layout (account_key, inspector_width, updated_at_utc)
            VALUES ('legacy-v1-acc', 340.0, '2026-01-02T00:00:00.000Z');
            ''',
          );
        });
        v2.close();

        // 3. Upgrade to v3 and confirm all prior v1/v2 data survives intact.
        final v3 = AccountSqliteDatabase.file(
          databasePath: dbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        v3.open();
        expect(v3.schemaVersion, equals(3));
        final store = AccountStore(v3);
        expect(store.listAccounts(), hasLength(1));
        expect(store.listAccounts().single.alias, equals('旧版档案'));
        expect(
          v3.select('SELECT title FROM sheba_workspace_drafts;').single['title'],
          equals('旧草稿'),
        );
        expect(
          v3
              .select('SELECT inspector_width FROM sheba_workspace_layout;')
              .single['inspector_width'],
          equals(340.0),
        );

        // Register a new canonical P1.01 account alongside legacy row.
        final cnAcc = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('100001'),
          alias: '新国服档案',
        );
        expect(store.listAccounts(), hasLength(2));
        expect(store.getAccount(cnAcc.accountKey), isNotNull);
        v3.close();

        // 4. Inject a broken v4 migration -> fails & rolls back completely.
        final brokenV4 = AccountSqliteDatabase.file(
          databasePath: dbPath,
          migrations: <StorageMigration>[
            ...shebaAccountStandaloneMigrations,
            StorageMigration(
              version: 4,
              description: 'Simulated broken v4 migration',
              statements: const <String>[
                'CREATE TABLE broken_v4_partial (id INTEGER PRIMARY KEY);',
                'INVALID SQL SYNTAX HERE;',
              ],
            ),
          ],
        );
        expect(
          brokenV4.open,
          throwsA(
            isA<ShebaError>().having(
              (e) => e.kind,
              'kind',
              ShebaFailureKind.storageFailure,
            ),
          ),
        );
        expect(brokenV4.isOpen, isFalse);

        // 5. Previous v3 database still opens cleanly with zero corruption.
        final reopened = AccountSqliteDatabase.file(
          databasePath: dbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(reopened.close);
        reopened.open();
        expect(reopened.schemaVersion, equals(3));
        expect(
          reopened.select(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'broken_v4_partial';",
          ),
          isEmpty,
        );
        expect(AccountStore(reopened).listAccounts(), hasLength(2));
      },
    );
  });

  group('P1.01 Layer-2 Snapshots, DataPresence, Layer-3 Plans & Concurrency', () {
    test(
      'preserves DataPresent(0) vs DataMissing vs DataInherited, isolates snapshots from plans, handles dedup/out-of-order/conflict/rollback, and counts duplicate execution once',
      () {
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        final cn = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('100001'),
          alias: '国服甲',
        );
        final jp = store.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          gameUserId: DecimalId('100001'),
          alias: '日服甲',
        );

        final t1 = DateTime.utc(2026, 2, 1, 12);
        final snap1 = _buildSnapshot(
          snapshotId: 'snap-cn-1',
          accountKey: cn.accountKey,
          serverAtUtc: t1,
          importedAtUtc: t1.add(const Duration(minutes: 1)),
          totalStone: 103,
          freeStone: 103,
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('102'),
              quantity: const DataPresence<int>.present(0),
            ),
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.missing(
                reason: 'table_omitted',
              ),
            ),
            SnapshotInventoryEntry(
              itemId: DecimalId('7999'),
              quantity: const DataPresence<int>.inherited(
                value: 4,
                fromSnapshotId: 'snap-cn-0',
              ),
              itemKind: InventoryItemKind.unknown,
            ),
          ],
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500001'),
              svtId: DecimalId('100100'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              limitCount: 4,
              skillLv1: 10,
              skillLv2: 10,
              skillLv3: 10,
              npLv: 2,
              isLocked: true,
              isGrand: true,
              appendLvs: const <int>[10, 0, 0, 0, 0],
            ),
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('600002'),
              svtId: DecimalId('9400340'),
              cardKind: OwnedCardKind.craftEssence,
              inStorage: true,
              lv: 20,
              limitCount: 0,
            ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              status: 2,
              points: const DataPresence<int>.present(1095000),
              rank: const DataPresence<int>.present(9),
              exceedCount: const DataPresence<int>.present(1),
              unlockedMaxRank: const DataPresence<int>.present(11),
              unlockedRankSource: 'default10+exceed',
            ),
            SnapshotBondEntry(
              bondGroupId: DecimalId('504500'),
              svtId: DecimalId('504500'),
              status: 2,
              points: const DataPresence<int>.missing(reason: 'omitted'),
              rank: const DataPresence<int>.present(6),
              exceedCount: const DataPresence<int>.missing(reason: 'omitted'),
              unlockedMaxRank: const DataPresence<int>.missing(
                reason: 'exceed_missing',
              ),
            ),
          ],
          gachaRecords: <SnapshotGachaEntry>[
            SnapshotGachaEntry(
              gachaId: DecimalId('90001'),
              num: 33,
              updatedAtUtc: t1,
            ),
          ],
        );

        final ctx1 = RequestContext(
          accountKey: cn.accountKey,
          requestId: 1,
          dataVersion: '2026.01.01',
        );
        final commit1 = store.commitSnapshot(
          snapshot: snap1,
          requestContext: ctx1,
        );
        expect(commit1.outcome, equals(SyncOutcome.committed));
        expect(commit1.activeSnapshotId, equals('snap-cn-1'));

        // Verify DataPresent(0) vs DataMissing vs DataInherited round-trip.
        final loaded1 = store.getSnapshot(
          accountKey: cn.accountKey,
          snapshotId: 'snap-cn-1',
        )!;
        expect(loaded1.rarePrism, equals(const DataPresence<int>.present(0)));
        expect(
          loaded1.inventory
              .firstWhere((e) => e.itemId == DecimalId('102'))
              .quantity,
          equals(const DataPresence<int>.present(0)),
        );
        expect(
          loaded1.inventory
              .firstWhere((e) => e.itemId == DecimalId('6501'))
              .quantity,
          equals(const DataPresence<int>.missing(reason: 'table_omitted')),
        );
        expect(
          loaded1.inventory
              .firstWhere((e) => e.itemId == DecimalId('7999'))
              .quantity,
          equals(
            const DataPresence<int>.inherited(
              value: 4,
              fromSnapshotId: 'snap-cn-0',
            ),
          ),
        );
        final bondExact =
            loaded1.bonds.firstWhere((b) => b.svtId == DecimalId('100100'));
        final bondMissing =
            loaded1.bonds.firstWhere((b) => b.svtId == DecimalId('504500'));
        expect(bondExact.isEligibleForExactBondPlanning, isTrue);
        expect(bondMissing.isEligibleForExactBondPlanning, isFalse);

        // Cross-account read returns null; cross-account commit throws.
        expect(
          store.getSnapshot(
            accountKey: jp.accountKey,
            snapshotId: 'snap-cn-1',
          ),
          isNull,
        );
        expect(
          () => store.commitSnapshot(
            snapshot: snap1,
            requestContext: RequestContext(
              accountKey: jp.accountKey,
              requestId: 2,
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'account.cross_account_context',
            ),
          ),
        );

        // Layer 3: save a plan revision referencing snap-cn-1 + record execution.
        store.savePlanRevision(
          revision: AccountPlanRevisionRecord(
            accountKey: cn.accountKey,
            planId: 'plan-winter',
            revision: 1,
            baseSnapshotId: 'snap-cn-1',
            ruleVersion: 'v1',
            dataVersion: '2026.01.01',
            inputsJson: '{"targetRuns":500}',
            locksJson: '{"locked":["F1"]}',
            createdAtUtc: t1.add(const Duration(minutes: 5)),
          ),
          requestContext: ctx1.nextRequest(requestId: 2),
        );

        final execEvent = PlanExecutionEventRecord(
          accountKey: cn.accountKey,
          planId: 'plan-winter',
          stepId: 'step-1',
          eventId: 'exec-ev-1',
          runsDelta: 200,
          recordedAtUtc: t1.add(const Duration(minutes: 10)),
        );
        expect(
          store.recordExecution(
            event: execEvent,
            requestContext: ctx1.nextRequest(requestId: 3),
          ),
          isTrue,
        );
        // Duplicate replay MUST return false and count only once!
        expect(
          store.recordExecution(
            event: execEvent,
            requestContext: ctx1.nextRequest(requestId: 4),
          ),
          isFalse,
        );
        expect(
          store.sumExecutedRuns(
            accountKey: cn.accountKey,
            planId: 'plan-winter',
          ),
          equals(200),
        );

        // Commit newer snapshot S2 -> promotes active, leaves S1 & Layer-3 plan intact.
        final t2 = DateTime.utc(2026, 2, 2, 12);
        final snap2 = _buildSnapshot(
          snapshotId: 'snap-cn-2',
          accountKey: cn.accountKey,
          serverAtUtc: t2,
          importedAtUtc: t2.add(const Duration(minutes: 1)),
          totalStone: 120,
          freeStone: 100,
          chargeStone: 20,
        );
        final commit2 = store.commitSnapshot(
          snapshot: snap2,
          requestContext: ctx1.nextRequest(requestId: 5),
        );
        expect(commit2.outcome, equals(SyncOutcome.committed));
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-2'),
        );
        // Old snapshot remains readable & unchanged; plans & executions untouched!
        expect(
          store
              .getSnapshot(accountKey: cn.accountKey, snapshotId: 'snap-cn-1')!
              .totalStone,
          equals(const DataPresence<int>.present(103)),
        );
        final plans = store.listPlanRevisions(
          accountKey: cn.accountKey,
          planId: 'plan-winter',
        );
        expect(plans, hasLength(1));
        expect(plans.single.baseSnapshotId, equals('snap-cn-1'));
        expect(
          store.sumExecutedRuns(
            accountKey: cn.accountKey,
            planId: 'plan-winter',
          ),
          equals(200),
        );

        // Duplicate re-import of S2 content -> duplicateNoop (no duplicate row).
        final snap2Dup = _buildSnapshot(
          snapshotId: 'snap-cn-2-dup',
          accountKey: cn.accountKey,
          serverAtUtc: t2,
          importedAtUtc: t2.add(const Duration(minutes: 20)),
          totalStone: 120,
          freeStone: 100,
          chargeStone: 20,
        );
        final dupResult = store.commitSnapshot(
          snapshot: snap2Dup,
          requestContext: ctx1.nextRequest(requestId: 6),
        );
        expect(dupResult.outcome, equals(SyncOutcome.duplicateNoop));
        expect(dupResult.snapshotId, equals('snap-cn-2'));
        expect(store.listSnapshots(cn.accountKey), hasLength(2));

        // Out-of-order older snapshot S0 -> historicalOnly, active stays snap-cn-2.
        final t0 = DateTime.utc(2026, 1, 20, 12);
        final snap0 = _buildSnapshot(
          snapshotId: 'snap-cn-0',
          accountKey: cn.accountKey,
          serverAtUtc: t0,
          importedAtUtc: t2.add(const Duration(minutes: 30)),
          totalStone: 100,
          freeStone: 100,
        );
        final histResult = store.commitSnapshot(
          snapshot: snap0,
          requestContext: ctx1.nextRequest(requestId: 7),
        );
        expect(histResult.outcome, equals(SyncOutcome.historicalOnly));
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-2'),
        );

        // Same timestamp as S2 with different content -> conflictBlocked
        // persists in sync_events while inserting ZERO conflicting snapshot row.
        final snap2Conflict = _buildSnapshot(
          snapshotId: 'snap-cn-2-conflict',
          accountKey: cn.accountKey,
          serverAtUtc: t2,
          importedAtUtc: t2.add(const Duration(minutes: 40)),
          totalStone: 999,
          freeStone: 999,
        );
        expect(
          () => store.commitSnapshot(
            snapshot: snap2Conflict,
            requestContext: ctx1.nextRequest(requestId: 8),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'snapshot.same_timestamp_conflict',
            ),
          ),
        );
        expect(
          store.getSnapshot(
            accountKey: cn.accountKey,
            snapshotId: 'snap-cn-2-conflict',
          ),
          isNull,
        );
        expect(
          store
              .listSyncEvents(cn.accountKey)
              .any((e) => e.outcome == SyncOutcome.conflictBlocked),
          isTrue,
        );

        // Mid-transaction failure rolls back completely, preserving active snap-cn-2.
        final t3 = DateTime.utc(2026, 2, 3, 12);
        final snap3 = _buildSnapshot(
          snapshotId: 'snap-cn-3-fail',
          accountKey: cn.accountKey,
          serverAtUtc: t3,
          importedAtUtc: t3,
          totalStone: 150,
          freeStone: 150,
        );
        expect(
          () => store.commitSnapshot(
            snapshot: snap3,
            requestContext: ctx1.nextRequest(requestId: 9),
            afterChildWritesTestHook: (_) =>
                throw StateError('injected failure after child inserts'),
          ),
          throwsStateError,
        );
        expect(
          store.getSnapshot(
            accountKey: cn.accountKey,
            snapshotId: 'snap-cn-3-fail',
          ),
          isNull,
        );
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-2'),
        );

        // Revert active snapshot to snap-cn-1 & soft-delete snap-cn-1 -> promotes snap-cn-2.
        store.revertActiveSnapshot(
          accountKey: cn.accountKey,
          targetSnapshotId: 'snap-cn-1',
          requestContext: ctx1.nextRequest(requestId: 10),
        );
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-1'),
        );
        store.softDeleteSnapshot(
          accountKey: cn.accountKey,
          snapshotId: 'snap-cn-1',
          requestContext: ctx1.nextRequest(requestId: 11),
        );
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-2'),
        );

        // Re-importing the exact same content/timestamp as soft-deleted snap-cn-1
        // must succeed cleanly under partial unique index (no SqliteException 2067).
        final reimportedAfterSoftDelete = _buildSnapshot(
          snapshotId: 'snap-cn-1-reimported',
          accountKey: cn.accountKey,
          serverAtUtc: t1,
          importedAtUtc: t3.add(const Duration(minutes: 5)),
          totalStone: 103,
          freeStone: 103,
          inventory: snap1.inventory,
          ownedCards: snap1.ownedCards,
          bonds: snap1.bonds,
          gachaRecords: snap1.gachaRecords,
        );
        final reimportResult = store.commitSnapshot(
          snapshot: reimportedAfterSoftDelete,
          requestContext: ctx1.nextRequest(requestId: 12),
        );
        expect(reimportResult.outcome, equals(SyncOutcome.historicalOnly));
        expect(
          store.getSnapshot(
            accountKey: cn.accountKey,
            snapshotId: 'snap-cn-1-reimported',
          ),
          isNotNull,
        );

        // Header DataInherited and DataMissing(reason) round-trip cleanly.
        final t4 = DateTime.utc(2026, 2, 4, 12);
        final headerPresenceSnap = AccountSnapshotRecord(
          snapshotId: 'snap-cn-header-presence',
          accountKey: cn.accountKey,
          serverAtUtc: t4,
          importedAtUtc: t4,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: '1.0.0',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.partial,
          totalStone: const DataPresence<int>.present(0),
          actMax: const DataPresence<int>.inherited(
            value: 142,
            fromSnapshotId: 'snap-cn-2',
          ),
          seqLoginCount: const DataPresence<int>.missing(
            reason: 'userLogin_omitted',
          ),
        );
        store.commitSnapshot(
          snapshot: headerPresenceSnap,
          requestContext: ctx1.nextRequest(requestId: 13),
        );
        final hydratedHeader = store.getSnapshot(
          accountKey: cn.accountKey,
          snapshotId: 'snap-cn-header-presence',
        )!;
        expect(
          hydratedHeader.totalStone,
          equals(const DataPresence<int>.present(0)),
        );
        expect(
          hydratedHeader.actMax,
          equals(
            const DataPresence<int>.inherited(
              value: 142,
              fromSnapshotId: 'snap-cn-2',
            ),
          ),
        );
        expect(
          hydratedHeader.seqLoginCount,
          equals(const DataPresence<int>.missing(reason: 'userLogin_omitted')),
        );

        // Cross-account baseSnapshotId reference rejected in Layer 3.
        expect(
          () => store.savePlanRevision(
            revision: AccountPlanRevisionRecord(
              accountKey: jp.accountKey,
              planId: 'plan-jp',
              revision: 1,
              baseSnapshotId: 'snap-cn-2',
              ruleVersion: 'v1',
              dataVersion: '2026.01.01',
              inputsJson: '{}',
              locksJson: '{}',
              createdAtUtc: t3,
            ),
            requestContext: RequestContext(
              accountKey: jp.accountKey,
              requestId: 1,
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'plan.cross_account_snapshot_ref',
            ),
          ),
        );
      },
    );

    test(
      'concurrent interleaved two-account sync operations never cross-contaminate',
      () async {
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        final cn = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('200001'),
          alias: '并发国服',
        );
        final jp = store.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          gameUserId: DecimalId('200001'),
          alias: '并发日服',
        );

        Future<void> syncWorker(
          AccountProfile account,
          int baseStone,
          String prefix,
        ) async {
          for (var i = 1; i <= 5; i++) {
            await Future<void>.delayed(Duration(milliseconds: i * 2));
            final ts = DateTime.utc(2026, 3, i, 12);
            store.commitSnapshot(
              snapshot: _buildSnapshot(
                snapshotId: '$prefix-snap-$i',
                accountKey: account.accountKey,
                serverAtUtc: ts,
                importedAtUtc: ts,
                totalStone: baseStone + i,
                freeStone: baseStone + i,
              ),
              requestContext: RequestContext(
                accountKey: account.accountKey,
                requestId: i,
              ),
            );
          }
        }

        await Future.wait(<Future<void>>[
          syncWorker(cn, 100, 'cn'),
          syncWorker(jp, 500, 'jp'),
        ]);

        expect(store.listSnapshots(cn.accountKey), hasLength(5));
        expect(store.listSnapshots(jp.accountKey), hasLength(5));
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('cn-snap-5'),
        );
        expect(
          store.getAccount(jp.accountKey)!.activeSnapshotId,
          equals('jp-snap-5'),
        );
        expect(
          store
              .getSnapshot(accountKey: cn.accountKey, snapshotId: 'cn-snap-5')!
              .totalStone,
          equals(const DataPresence<int>.present(105)),
        );
        expect(
          store
              .getSnapshot(accountKey: jp.accountKey, snapshotId: 'jp-snap-5')!
              .totalStone,
          equals(const DataPresence<int>.present(505)),
        );
      },
    );
  });

  group('P1.01 Consistent Portable Export & Verified Restore', () {
    test(
      'exports via VACUUM INTO + SHA-256 manifest, verifies & restores cleanly, and rejects tampered or corrupt archives without damaging target DB',
      () {
        final tempDir =
            Directory.systemTemp.createTempSync('sheba_p101_portable_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final liveDbPath = p.join(tempDir.path, 'live', 'sheba.db');
        final exportDir = p.join(tempDir.path, 'exported_bundle');
        final targetDbPath = p.join(tempDir.path, 'restored', 'sheba.db');

        // Seed live DB with accounts, snapshot, plan, and execution.
        final liveDb = AccountSqliteDatabase.file(
          databasePath: liveDbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        liveDb.open();
        final liveStore = AccountStore(liveDb);
        final cn = liveStore.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('300001'),
          alias: '可迁移国服',
        );
        final ts = DateTime.utc(2026, 4, 1, 8);
        liveStore.commitSnapshot(
          snapshot: _buildSnapshot(
            snapshotId: 'snap-export-1',
            accountKey: cn.accountKey,
            serverAtUtc: ts,
            importedAtUtc: ts,
            totalStone: 240,
            freeStone: 240,
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );
        liveStore.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: cn.accountKey,
            planId: 'plan-p1',
            stepId: 's1',
            eventId: 'e1',
            runsDelta: 42,
            recordedAtUtc: ts,
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
        );

        final manifest = PortableDatabaseManager.exportConsistentSnapshot(
          storage: liveDb,
          targetDirectory: exportDir,
        );
        liveDb.close();

        expect(manifest.schemaVersion, equals(kAccountStorageSchemaVersion));
        expect(manifest.accountCount, equals(1));
        expect(manifest.snapshotCount, equals(1));
        expect(manifest.byteLength, greaterThan(0));
        expect(manifest.sha256, hasLength(64));

        // 1. Valid verified restore into targetDbPath.
        final restoredManifest = PortableDatabaseManager.verifyAndRestore(
          sourceDirectory: exportDir,
          targetDatabasePath: targetDbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        expect(restoredManifest.sha256, equals(manifest.sha256));

        final restoredDb = AccountSqliteDatabase.file(
          databasePath: targetDbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        restoredDb.open();
        final restoredStore = AccountStore(restoredDb);
        expect(
          restoredStore.getAccount(cn.accountKey)?.alias,
          equals('可迁移国服'),
        );
        expect(
          restoredStore
              .getSnapshot(
                accountKey: cn.accountKey,
                snapshotId: 'snap-export-1',
              )
              ?.totalStone,
          equals(const DataPresence<int>.present(240)),
        );
        expect(
          restoredStore.sumExecutedRuns(
            accountKey: cn.accountKey,
            planId: 'plan-p1',
          ),
          equals(42),
        );
        restoredDb.close();

        // 2. Tampered DB byte -> checksum mismatch; targetDbPath untouched.
        final tamperedDir = p.join(tempDir.path, 'tampered');
        Directory(tamperedDir).createSync(recursive: true);
        File(p.join(exportDir, PortableArchiveManifest.manifestFileName))
            .copySync(
          p.join(tamperedDir, PortableArchiveManifest.manifestFileName),
        );
        final tamperedBytes =
            File(p.join(exportDir, manifest.databaseFileName))
                .readAsBytesSync();
        tamperedBytes[0] ^= 0xff;
        File(p.join(tamperedDir, manifest.databaseFileName))
            .writeAsBytesSync(tamperedBytes);

        expect(
          () => PortableDatabaseManager.verifyAndRestore(
            sourceDirectory: tamperedDir,
            targetDatabasePath: targetDbPath,
            migrations: shebaAccountStandaloneMigrations,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'portability.checksum_mismatch',
            ),
          ),
        );

        // 3. Corrupt non-SQLite payload with matching manifest SHA -> integrity failure.
        final corruptDir = p.join(tempDir.path, 'corrupt_sqlite');
        Directory(corruptDir).createSync(recursive: true);
        final garbage = utf8.encode('not a sqlite database at all');
        File(p.join(corruptDir, 'bad.db')).writeAsBytesSync(garbage);
        final badManifest = PortableArchiveManifest(
          formatVersion: 1,
          schemaVersion: 3,
          databaseFileName: 'bad.db',
          byteLength: garbage.length,
          sha256: sha256.convert(garbage).toString(),
          createdAtUtc: ts,
          accountCount: 0,
          snapshotCount: 0,
        );
        File(p.join(corruptDir, PortableArchiveManifest.manifestFileName))
            .writeAsStringSync(jsonEncode(badManifest.toJson()));

        expect(
          () => PortableDatabaseManager.verifyAndRestore(
            sourceDirectory: corruptDir,
            targetDatabasePath: targetDbPath,
            migrations: shebaAccountStandaloneMigrations,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'portability.corrupt_database',
            ),
          ),
        );

        // Verify targetDbPath remained completely intact after both failed restores!
        final stillGood = AccountSqliteDatabase.file(
          databasePath: targetDbPath,
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(stillGood.close);
        stillGood.open();
        final stillGoodStore = AccountStore(stillGood);
        expect(
          stillGoodStore.getAccount(cn.accountKey)?.alias,
          equals('可迁移国服'),
        );

        // Verify sync_events.event_id never collides after DB reopen with same
        // occurredAtUtc & requestId (restart-safe rowid sequence).
        final dupAfterReopen = stillGoodStore.commitSnapshot(
          snapshot: _buildSnapshot(
            snapshotId: 'snap-export-1-reopen-dup',
            accountKey: cn.accountKey,
            serverAtUtc: ts,
            importedAtUtc: ts,
            totalStone: 240,
            freeStone: 240,
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );
        expect(dupAfterReopen.outcome, equals(SyncOutcome.duplicateNoop));
        expect(stillGoodStore.listSyncEvents(cn.accountKey), hasLength(2));
      },
    );
  });
}
