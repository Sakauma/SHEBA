// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'sqlite_port.dart';

/// Machine-readable manifest written alongside a consistent SHEBA portable
/// SQLite archive (`VACUUM INTO`), recording schema version, exact byte
/// length, and SHA-256 checksum for integrity-checked restore.
final class PortableArchiveManifest {
  const PortableArchiveManifest({
    required this.formatVersion,
    required this.schemaVersion,
    required this.databaseFileName,
    required this.byteLength,
    required this.sha256,
    required this.createdAtUtc,
    required this.accountCount,
    required this.snapshotCount,
  });

  static const int currentFormatVersion = 1;
  static const String manifestFileName = 'manifest.json';

  final int formatVersion;
  final int schemaVersion;
  final String databaseFileName;
  final int byteLength;
  final String sha256;
  final DateTime createdAtUtc;
  final int accountCount;
  final int snapshotCount;

  Map<String, Object?> toJson() => <String, Object?>{
        'formatVersion': formatVersion,
        'schemaVersion': schemaVersion,
        'databaseFileName': databaseFileName,
        'byteLength': byteLength,
        'sha256': sha256,
        'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
        'accountCount': accountCount,
        'snapshotCount': snapshotCount,
      };

  static PortableArchiveManifest fromJson(Map<String, Object?> json) {
    final formatVersion = (json['formatVersion'] as num?)?.toInt();
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt();
    final databaseFileName = json['databaseFileName'] as String?;
    final byteLength = (json['byteLength'] as num?)?.toInt();
    final sha256Hex = json['sha256'] as String?;
    final createdAtRaw = json['createdAtUtc'] as String?;
    final accountCount = (json['accountCount'] as num?)?.toInt();
    final snapshotCount = (json['snapshotCount'] as num?)?.toInt();

    if (formatVersion != currentFormatVersion ||
        schemaVersion == null ||
        schemaVersion <= 0 ||
        databaseFileName == null ||
        databaseFileName.trim().isEmpty ||
        databaseFileName.contains('/') ||
        databaseFileName.contains(r'\') ||
        byteLength == null ||
        byteLength <= 0 ||
        sha256Hex == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256Hex) ||
        createdAtRaw == null ||
        accountCount == null ||
        snapshotCount == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '导出清单格式无效或版本不受支持。',
        nextAction: '请确认所选目录为示巴生成的完整导出归档。',
        causeCode: 'portability.invalid_manifest',
      );
    }

    return PortableArchiveManifest(
      formatVersion: formatVersion!,
      schemaVersion: schemaVersion,
      databaseFileName: databaseFileName,
      byteLength: byteLength,
      sha256: sha256Hex,
      createdAtUtc: DateTime.parse(createdAtRaw).toUtc(),
      accountCount: accountCount,
      snapshotCount: snapshotCount,
    );
  }
}

/// Manages consistent `VACUUM INTO` exports and temp-DB-verified atomic
/// restores for SHEBA's own portable SQLite database.
///
/// Strictly rejects corrupted SQLite files, checksum mismatches, missing
/// manifests, and non-SHEBA databases without modifying the active database.
final class PortableDatabaseManager {
  const PortableDatabaseManager._();

  /// Exports a consistent point-in-time snapshot of [storage] into
  /// [targetDirectory] together with `manifest.json`.
  static PortableArchiveManifest exportConsistentSnapshot({
    required StoragePort storage,
    required String targetDirectory,
    String databaseFileName = 'sheba_portable.db',
    DateTime? nowUtc,
  }) {
    if (!storage.isOpen) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '本地数据库尚未打开，无法导出归档。',
        causeCode: 'portability.storage_closed',
      );
    }
    if (databaseFileName.trim().isEmpty ||
        databaseFileName.contains('/') ||
        databaseFileName.contains(r'\')) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件名无效。',
        causeCode: 'portability.invalid_filename',
      );
    }

    final dir = Directory(targetDirectory);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }

    final tempDbPath = p.join(dir.path, '$databaseFileName.staging');
    final finalDbPath = p.join(dir.path, databaseFileName);
    final manifestPath =
        p.join(dir.path, PortableArchiveManifest.manifestFileName);

    try {
      storage.backupTo(tempDbPath);
      final bytes = File(tempDbPath).readAsBytesSync();
      final digestHex = sha256.convert(bytes).toString();

      final accountRows = storage.select(
        'SELECT COUNT(*) AS cnt FROM sheba_accounts WHERE deleted_at_utc IS NULL;',
      );
      final accountCount = (accountRows.first['cnt'] as num?)?.toInt() ?? 0;

      var snapshotCount = 0;
      final snapTableCheck = storage.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'account_snapshots';",
      );
      if (snapTableCheck.isNotEmpty) {
        final snapRows = storage.select(
          'SELECT COUNT(*) AS cnt FROM account_snapshots WHERE soft_deleted_at_utc IS NULL;',
        );
        snapshotCount = (snapRows.first['cnt'] as num?)?.toInt() ?? 0;
      }

      if (File(finalDbPath).existsSync()) {
        File(finalDbPath).deleteSync();
      }
      File(tempDbPath).renameSync(finalDbPath);

      final manifest = PortableArchiveManifest(
        formatVersion: PortableArchiveManifest.currentFormatVersion,
        schemaVersion: storage.schemaVersion,
        databaseFileName: databaseFileName,
        byteLength: bytes.length,
        sha256: digestHex,
        createdAtUtc: (nowUtc ?? DateTime.now().toUtc()).toUtc(),
        accountCount: accountCount,
        snapshotCount: snapshotCount,
      );
      final encoded =
          '${const JsonEncoder.withIndent('  ').convert(manifest.toJson())}\n';
      File(manifestPath).writeAsStringSync(encoded, flush: true);
      return manifest;
    } catch (error) {
      final tempFile = File(tempDbPath);
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
      if (error is ShebaError) {
        rethrow;
      }
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '导出一致数据库归档失败。',
        nextAction: '请检查目标目录可用空间与写入权限后重试。',
        diagnosticDetail: 'portability_export_failed: ${error.runtimeType}',
        causeCode: 'portability.export_failed',
      );
    }
  }

  /// Validates an exported archive inside an isolated temporary database
  /// (manifest -> byte length -> SHA-256 -> `PRAGMA integrity_check` ->
  /// schema migration check), and only after full verification atomically
  /// swaps it into [targetDatabasePath].
  ///
  /// The caller must close any open handle to [targetDatabasePath] before
  /// calling this method. If verification fails, [targetDatabasePath] is left
  /// completely untouched.
  static PortableArchiveManifest verifyAndRestore({
    required String sourceDirectory,
    required String targetDatabasePath,
    required List<StorageMigration> migrations,
  }) {
    final manifestFile = File(
      p.join(sourceDirectory, PortableArchiveManifest.manifestFileName),
    );
    if (!manifestFile.existsSync()) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '归档目录缺少 manifest.json，已取消恢复。',
        nextAction: '请选择包含完整校验清单的示巴归档目录。',
        causeCode: 'portability.missing_manifest',
      );
    }

    final PortableArchiveManifest manifest;
    try {
      final decoded = jsonDecode(manifestFile.readAsStringSync());
      if (decoded is! Map<Object?, Object?>) {
        throw const FormatException('manifest root is not a JSON object');
      }
      manifest = PortableArchiveManifest.fromJson(
        <String, Object?>{
          for (final entry in decoded.entries) '${entry.key}': entry.value,
        },
      );
    } catch (error) {
      if (error is ShebaError) {
        rethrow;
      }
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '无法解析归档校验清单，已保持现有数据不变。',
        nextAction: '请确认 manifest.json 未损坏。',
        diagnosticDetail: 'manifest_parse_failed: ${error.runtimeType}',
        causeCode: 'portability.invalid_manifest',
      );
    }

    final archiveDbFile = File(p.join(sourceDirectory, manifest.databaseFileName));
    if (!archiveDbFile.existsSync()) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '归档数据库文件不存在，已取消恢复。',
        causeCode: 'portability.missing_database',
      );
    }

    final archiveBytes = archiveDbFile.readAsBytesSync();
    if (archiveBytes.length != manifest.byteLength) {
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '归档文件长度与清单不符，可能已截断或损坏。',
        nextAction: '已中止恢复并保留当前数据，请更换完整归档。',
        diagnosticDetail:
            'expected=${manifest.byteLength}, actual=${archiveBytes.length}',
        causeCode: 'portability.size_mismatch',
      );
    }

    final actualSha = sha256.convert(archiveBytes).toString();
    if (actualSha != manifest.sha256) {
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '归档文件 SHA-256 校验失败，已拒绝恢复。',
        nextAction: '已保留现有本地数据，请检查归档来源是否被篡改或损坏。',
        diagnosticDetail: 'expected=${manifest.sha256}, actual=$actualSha',
        causeCode: 'portability.checksum_mismatch',
      );
    }

    final tempDir = Directory.systemTemp.createTempSync('sheba_restore_check_');
    try {
      final stagedPath = p.join(tempDir.path, 'candidate.db');
      File(stagedPath).writeAsBytesSync(archiveBytes, flush: true);

      // 1. Low-level SQLite integrity_check on the candidate DB.
      sql.Database? rawDb;
      try {
        rawDb = sql.sqlite3.open(stagedPath);
        final integrity = rawDb.select('PRAGMA integrity_check;');
        final ok = integrity.length == 1 &&
            integrity.first.values.first?.toString().toLowerCase() == 'ok';
        if (!ok) {
          throw const ShebaError(
            kind: ShebaFailureKind.storageFailure,
            summary: '归档数据库完整性校验未通过，已拒绝恢复。',
            causeCode: 'portability.integrity_check_failed',
          );
        }
        final migrationTable = rawDb.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sheba_schema_migrations';",
        );
        if (migrationTable.isEmpty) {
          throw const ShebaError(
            kind: ShebaFailureKind.storageFailure,
            summary: '所选文件不是有效的示巴数据库归档。',
            causeCode: 'portability.not_sheba_database',
          );
        }
      } catch (error) {
        if (error is ShebaError) {
          rethrow;
        }
        throw ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '归档数据库已损坏或无法打开，已保持原有数据不变。',
          diagnosticDetail: 'sqlite_verify_failed: ${error.runtimeType}',
          causeCode: 'portability.corrupt_database',
        );
      } finally {
        rawDb?.close();
      }

      // 2. Dry-run migrations in the isolated temp DB to ensure forward
      // compatibility before touching the live target path.
      final stagedStorage = AccountSqliteDatabase.file(
        databasePath: stagedPath,
        migrations: migrations,
      );
      try {
        stagedStorage.open();
        final migratedCleanPath = p.join(tempDir.path, 'verified_clean.db');
        stagedStorage.backupTo(migratedCleanPath);
        stagedStorage.close();

        // 3. Swap verified file into targetDatabasePath with rollback guard.
        final targetFile = File(targetDatabasePath);
        if (!targetFile.parent.existsSync()) {
          targetFile.parent.createSync(recursive: true);
        }
        final previousCopyPath = p.join(tempDir.path, 'previous_target.db');
        final hadOriginal = targetFile.existsSync();
        if (hadOriginal) {
          targetFile.copySync(previousCopyPath);
        }

        // Remove stale WAL/SHM sidecars beside target DB before swap.
        for (final suffix in const <String>['-wal', '-shm']) {
          final sidecar = File('$targetDatabasePath$suffix');
          if (sidecar.existsSync()) {
            sidecar.deleteSync();
          }
        }

        try {
          File(migratedCleanPath).copySync(targetDatabasePath);
        } catch (swapError) {
          if (hadOriginal && File(previousCopyPath).existsSync()) {
            File(previousCopyPath).copySync(targetDatabasePath);
          }
          throw ShebaError(
            kind: ShebaFailureKind.storageFailure,
            summary: '替换目标数据库文件失败，已恢复原文件。',
            diagnosticDetail: 'swap_failed: ${swapError.runtimeType}',
            causeCode: 'portability.swap_failed',
          );
        }
      } finally {
        if (stagedStorage.isOpen) {
          stagedStorage.close();
        }
      }

      return manifest;
    } finally {
      if (tempDir.existsSync()) {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }
}
