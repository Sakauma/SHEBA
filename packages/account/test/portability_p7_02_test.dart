// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'P7.02 pre-upgrade export, v1->v3 cross-version migration restore, exact parity, and zero forbidden files',
    () {
      final Directory root =
          Directory.systemTemp.createTempSync('sheba_p702_acc_');
      addTearDown(() => root.deleteSync(recursive: true));

      // Writable portable directory guard passes on normal temp root, fails on read-only.
      PortableDirectoryGuard.assertWritableUserDataDirectory(root.path);
      expect(
        () => PortableDirectoryGuard.assertWritableUserDataDirectory(
          root.path,
          simulateReadOnlyForTest: true,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.readonly_directory',
          ),
        ),
      );

      // 1. Build a v3 DB with CN + JP accounts, snapshots, plan revision & execution.
      final String dbPath = p.join(root.path, 'userdata', 'sheba.db');
      final AccountSqliteDatabase db = AccountSqliteDatabase.file(
        databasePath: dbPath,
        migrations: shebaAccountStandaloneMigrations,
      )..open();
      final AccountStore store = AccountStore(db);

      final AccountProfile cn = store.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        gameUserId: DecimalId('10001'),
        alias: '国服迁移号',
      );
      final AccountProfile jp = store.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        gameUserId: DecimalId('20002'),
        alias: '日服迁移号',
      );

      final DateTime t0 = DateTime.utc(2026, 9, 1, 0, 0);
      store.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-cn-p702',
          accountKey: cn.accountKey,
          serverAtUtc: t0,
          importedAtUtc: t0,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p7.02',
          dataVersion: '2026.p702',
          completeness: SnapshotCompleteness.complete,
          freeStone: const DataPresence<int>.present(180),
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
      );
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: cn.accountKey,
          planId: 'plan_alpha',
          revision: 1,
          ruleVersion: 'v1',
          dataVersion: '2026.p702',
          inputsJson: '{"target":100}',
          locksJson: '[{"lockId":"L1","min":500,"max":500}]',
          createdAtUtc: t0,
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
      );
      store.recordExecution(
        event: PlanExecutionEventRecord(
          accountKey: cn.accountKey,
          planId: 'plan_alpha',
          stepId: 'step_0',
          eventId: 'ev_1',
          runsDelta: 200,
          recordedAtUtc: t0,
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 3),
      );

      // Export consistent VACUUM INTO archive.
      final String archiveDir = p.join(root.path, 'export_v3');
      final PortableArchiveManifest manifest =
          PortableDatabaseManager.exportConsistentSnapshot(
        storage: db,
        targetDirectory: archiveDir,
      );
      expect(manifest.accountCount, equals(2));
      expect(manifest.snapshotCount, equals(1));
      expect(manifest.planRevisionCount, equals(1));
      expect(manifest.executionLogCount, equals(1));
      expect(manifest.entries.length, equals(1));
      expect(manifest.accountSummaries.length, equals(2));

      // Verify archive directory contains ONLY manifest.json + sheba_portable.db
      // (zero raw capture files, zero auth.json, zero cached images, zero exe).
      final List<String> exportedNames = Directory(archiveDir)
          .listSync()
          .map((FileSystemEntity e) => p.basename(e.path))
          .toList()
        ..sort();
      expect(
        exportedNames,
        equals(const <String>['manifest.json', 'sheba_portable.db']),
      );

      // 2. Inspect conflict preview against live DB (overlapping CN & JP!).
      final RestoreConflictPreview preview =
          PortableDatabaseManager.inspectRestoreArchive(
        sourceDirectory: archiveDir,
        migrations: shebaAccountStandaloneMigrations,
        currentLiveStorage: db,
      );
      expect(preview.hasConflicts, isTrue);
      expect(preview.overlappingAccountKeys.length, equals(2));
      expect(preview.newAccountKeys, isEmpty);

      // Unconfirmed restore is rejected without touching live DB.
      expect(
        () => PortableDatabaseManager.applyRestore(
          sourceDirectory: archiveDir,
          targetDatabasePath: dbPath,
          migrations: shebaAccountStandaloneMigrations,
          userConfirmed: false,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.confirmation_required',
          ),
        ),
      );
      db.close();

      // 3. Confirmed restore into a brand-new DB path verifies exact parity.
      final String restoredDbPath = p.join(root.path, 'restored', 'sheba.db');
      PortableDatabaseManager.applyRestore(
        sourceDirectory: archiveDir,
        targetDatabasePath: restoredDbPath,
        migrations: shebaAccountStandaloneMigrations,
        userConfirmed: true,
      );
      final AccountSqliteDatabase restoredDb = AccountSqliteDatabase.file(
        databasePath: restoredDbPath,
        migrations: shebaAccountStandaloneMigrations,
      )..open();
      final AccountStore restoredStore = AccountStore(restoredDb);
      expect(restoredStore.listAccounts().length, equals(2));
      expect(
        restoredStore.listSnapshots(cn.accountKey).first.freeStone.valueOrNull,
        equals(180),
      );
      expect(
        restoredStore
            .listPlanRevisions(accountKey: cn.accountKey, planId: 'plan_alpha')
            .first
            .locksJson,
        contains('L1'),
      );
      expect(
        restoredStore.sumExecutedRuns(
          accountKey: cn.accountKey,
          planId: 'plan_alpha',
        ),
        equals(200),
      );
      expect(
        restoredStore.listAccounts().any((a) => a.accountKey == jp.accountKey),
        isTrue,
      );
      restoredDb.close();

      // 4. Cross-version v1 -> v3 migration & restore drill!
      final String v1DbPath = p.join(root.path, 'v1', 'old.db');
      final AccountSqliteDatabase v1Db = AccountSqliteDatabase.file(
        databasePath: v1DbPath,
        migrations: <StorageMigration>[shebaAccountStandaloneMigrations.first],
      )..open();
      expect(v1Db.schemaVersion, equals(1));
      final String v1ArchiveDir = p.join(root.path, 'export_v1');
      PortableDatabaseManager.exportConsistentSnapshot(
        storage: v1Db,
        targetDirectory: v1ArchiveDir,
      );
      v1Db.close();

      final RestoreConflictPreview v1Preview =
          PortableDatabaseManager.inspectRestoreArchive(
        sourceDirectory: v1ArchiveDir,
        migrations: shebaAccountStandaloneMigrations,
      );
      expect(v1Preview.archiveSchemaVersion, equals(1));
      expect(v1Preview.migratedSchemaVersion, equals(4));
      expect(v1Preview.requiresMigration, isTrue);

      final String upgradedPath = p.join(root.path, 'upgraded', 'sheba.db');
      PortableDatabaseManager.applyRestore(
        sourceDirectory: v1ArchiveDir,
        targetDatabasePath: upgradedPath,
        migrations: shebaAccountStandaloneMigrations,
        userConfirmed: true,
      );
      final AccountSqliteDatabase upDb = AccountSqliteDatabase.file(
        databasePath: upgradedPath,
        migrations: shebaAccountStandaloneMigrations,
      )..open();
      expect(upDb.schemaVersion, equals(4));
      upDb.close();
    },
  );

  test(
    'P7.02 tampered SHA-256, path traversal, duplicate entries, corrupt DB, and mid-restore crash leave live DB byte-identical',
    () {
      final Directory root =
          Directory.systemTemp.createTempSync('sheba_p702_neg_');
      addTearDown(() => root.deleteSync(recursive: true));

      final String livePath = p.join(root.path, 'live', 'sheba.db');
      final AccountSqliteDatabase liveDb = AccountSqliteDatabase.file(
        databasePath: livePath,
        migrations: shebaAccountStandaloneMigrations,
      )..open();
      final AccountStore liveStore = AccountStore(liveDb);
      liveStore.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        gameUserId: DecimalId('30003'),
        alias: '原活库账号',
      );
      final String archiveDir = p.join(root.path, 'archive');
      PortableDatabaseManager.exportConsistentSnapshot(
        storage: liveDb,
        targetDirectory: archiveDir,
      );
      liveDb.close();

      final List<int> originalLiveBytes = File(livePath).readAsBytesSync();

      // 1. Simulated mid-restore crash rolls back cleanly.
      expect(
        () => PortableDatabaseManager.applyRestore(
          sourceDirectory: archiveDir,
          targetDatabasePath: livePath,
          migrations: shebaAccountStandaloneMigrations,
          userConfirmed: true,
          beforeSwapForTest: () =>
              throw const FileSystemException('simulated_mid_restore_crash'),
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.swap_failed',
          ),
        ),
      );
      expect(File(livePath).readAsBytesSync(), equals(originalLiveBytes));

      // 2. Path traversal in manifest rejected.
      final String badPathDir = p.join(root.path, 'bad_path');
      Directory(badPathDir).createSync(recursive: true);
      final Map<String, Object?> mJson = Map<String, Object?>.from(
        jsonDecode(
          File(p.join(archiveDir, 'manifest.json')).readAsStringSync(),
        ) as Map<Object?, Object?>,
      );
      mJson['databaseFileName'] = '../escape.db';
      File(p.join(badPathDir, 'manifest.json'))
          .writeAsStringSync(jsonEncode(mJson));
      expect(
        () => PortableDatabaseManager.inspectRestoreArchive(
          sourceDirectory: badPathDir,
          migrations: shebaAccountStandaloneMigrations,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.unsafe_path',
          ),
        ),
      );

      // 3. Duplicate entries rejected.
      final String dupDir = p.join(root.path, 'dup_entry');
      Directory(dupDir).createSync(recursive: true);
      final Map<String, Object?> dupJson = Map<String, Object?>.from(
        jsonDecode(
          File(p.join(archiveDir, 'manifest.json')).readAsStringSync(),
        ) as Map<Object?, Object?>,
      );
      final List<Object?> ents =
          List<Object?>.of(dupJson['entries']! as List<Object?>);
      ents.add(ents.first);
      dupJson['entries'] = ents;
      File(p.join(dupDir, 'manifest.json'))
          .writeAsStringSync(jsonEncode(dupJson));
      expect(
        () => PortableDatabaseManager.inspectRestoreArchive(
          sourceDirectory: dupDir,
          migrations: shebaAccountStandaloneMigrations,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.duplicate_entry',
          ),
        ),
      );

      // 4. Tampered DB bytes (SHA-256 mismatch) rejected without touching live DB.
      final File archivedDb = File(p.join(archiveDir, 'sheba_portable.db'));
      final List<int> tampered = List<int>.of(archivedDb.readAsBytesSync());
      tampered[0] ^= 0xFF;
      archivedDb.writeAsBytesSync(tampered, flush: true);
      expect(
        () => PortableDatabaseManager.applyRestore(
          sourceDirectory: archiveDir,
          targetDatabasePath: livePath,
          migrations: shebaAccountStandaloneMigrations,
          userConfirmed: true,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'portability.checksum_mismatch',
          ),
        ),
      );
      expect(File(livePath).readAsBytesSync(), equals(originalLiveBytes));
    },
  );
}
