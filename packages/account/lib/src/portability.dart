// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'sqlite_port.dart';

/// Single file entry recorded in [PortableArchiveManifest.entries].
final class PortableArchiveEntry {
  const PortableArchiveEntry({
    required this.relativePath,
    required this.byteLength,
    required this.sha256,
  });

  final String relativePath;
  final int byteLength;
  final String sha256;

  Map<String, Object?> toJson() => <String, Object?>{
        'relativePath': relativePath,
        'byteLength': byteLength,
        'sha256': sha256,
      };

  static PortableArchiveEntry fromJson(Map<String, Object?> json) {
    final rel = json['relativePath'] as String?;
    final len = (json['byteLength'] as num?)?.toInt();
    final hash = json['sha256'] as String?;
    if (rel == null ||
        rel.trim().isEmpty ||
        len == null ||
        len <= 0 ||
        hash == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '归档清单包含无效的文件条目。',
        causeCode: 'portability.invalid_manifest',
      );
    }
    PortableDatabaseManager.assertSafeRelativePath(rel);
    return PortableArchiveEntry(
      relativePath: rel,
      byteLength: len,
      sha256: hash,
    );
  }
}

/// Sanitized account summary embedded in [PortableArchiveManifest] (no raw
/// capture payloads or credentials).
final class PortableAccountSummary {
  const PortableAccountSummary({
    required this.accountKey,
    required this.regionCode,
    required this.alias,
  });

  final String accountKey;
  final String regionCode;
  final String alias;

  Map<String, Object?> toJson() => <String, Object?>{
        'accountKey': accountKey,
        'region': regionCode,
        'alias': alias,
      };

  factory PortableAccountSummary.fromJson(Map<String, Object?> json) =>
      PortableAccountSummary(
        accountKey: (json['accountKey'] as String?) ?? '',
        regionCode: (json['region'] as String?) ?? 'cn',
        alias: (json['alias'] as String?) ?? '',
      );
}

/// Non-destructive preview returned by [PortableDatabaseManager.inspectRestoreArchive]
/// before touching the live database (`01-ROADMAP.md` § P7.02).
final class RestoreConflictPreview {
  RestoreConflictPreview({
    required this.manifest,
    required this.archiveSchemaVersion,
    required this.migratedSchemaVersion,
    required this.liveAccountCount,
    required List<String> overlappingAccountKeys,
    required List<String> newAccountKeys,
  })  : overlappingAccountKeys = List<String>.unmodifiable(overlappingAccountKeys),
        newAccountKeys = List<String>.unmodifiable(newAccountKeys);

  final PortableArchiveManifest manifest;
  final int archiveSchemaVersion;
  final int migratedSchemaVersion;
  final int liveAccountCount;
  final List<String> overlappingAccountKeys;
  final List<String> newAccountKeys;

  bool get hasConflicts => overlappingAccountKeys.isNotEmpty;
  bool get requiresMigration => migratedSchemaVersion > archiveSchemaVersion;
}

/// Guard verifying `<portableRoot>/userdata/` is writable without ever writing
/// into program asset directories (`01-ROADMAP.md` § P7.02).
abstract final class PortableDirectoryGuard {
  static void assertWritableUserDataDirectory(
    String portableRoot, {
    bool simulateReadOnlyForTest = false,
  }) {
    if (simulateReadOnlyForTest) {
      throw const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '当前便携目录不可写（只读目录），无法保存用户数据。',
        nextAction: '请将示巴移至可写目录或另选用户数据目录，程序不会静默混用其他目录。',
        causeCode: 'portability.readonly_directory',
      );
    }
    final userDataDir = Directory(p.join(portableRoot, 'userdata'));
    final probeFile = File(
      p.join(
        userDataDir.path,
        '.sheba_write_probe_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      if (!userDataDir.existsSync()) {
        userDataDir.createSync(recursive: true);
      }
      probeFile.writeAsStringSync('ok', flush: true);
      probeFile.deleteSync();
    } catch (err) {
      if (probeFile.existsSync()) {
        try {
          probeFile.deleteSync();
        } catch (_) {}
      }
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '当前便携目录不可写（只读目录），无法保存用户数据。',
        nextAction: '请将示巴移至可写目录或另选用户数据目录，程序不会静默混用其他目录。',
        diagnosticDetail: 'readonly_probe_failed: ${err.runtimeType}',
        causeCode: 'portability.readonly_directory',
      );
    }
  }
}

/// Machine-readable manifest written alongside a consistent SHEBA portable
/// SQLite archive (`VACUUM INTO`), recording schema version, exact byte
/// length, and SHA-256 checksum for integrity-checked restore.
final class PortableArchiveManifest {
  PortableArchiveManifest({
    required this.formatVersion,
    required this.schemaVersion,
    required this.databaseFileName,
    required this.byteLength,
    required this.sha256,
    required this.createdAtUtc,
    required this.accountCount,
    required this.snapshotCount,
    this.planRevisionCount = 0,
    this.executionLogCount = 0,
    List<PortableArchiveEntry> entries = const <PortableArchiveEntry>[],
    List<PortableAccountSummary> accountSummaries =
        const <PortableAccountSummary>[],
  })  : entries = List<PortableArchiveEntry>.unmodifiable(entries),
        accountSummaries =
            List<PortableAccountSummary>.unmodifiable(accountSummaries);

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
  final int planRevisionCount;
  final int executionLogCount;
  final List<PortableArchiveEntry> entries;
  final List<PortableAccountSummary> accountSummaries;

  Map<String, Object?> toJson() => <String, Object?>{
        'formatVersion': formatVersion,
        'schemaVersion': schemaVersion,
        'databaseFileName': databaseFileName,
        'byteLength': byteLength,
        'sha256': sha256,
        'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
        'accountCount': accountCount,
        'snapshotCount': snapshotCount,
        'planRevisionCount': planRevisionCount,
        'executionLogCount': executionLogCount,
        'entries': <Object?>[for (final e in entries) e.toJson()],
        'accountSummaries': <Object?>[
          for (final a in accountSummaries) a.toJson(),
        ],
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
    final planRevisionCount = (json['planRevisionCount'] as num?)?.toInt() ?? 0;
    final executionLogCount = (json['executionLogCount'] as num?)?.toInt() ?? 0;

    if (formatVersion != currentFormatVersion ||
        schemaVersion == null ||
        schemaVersion <= 0 ||
        databaseFileName == null ||
        databaseFileName.trim().isEmpty ||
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

    PortableDatabaseManager.assertSafeRelativePath(databaseFileName);

    final parsedEntries = <PortableArchiveEntry>[];
    final seenPaths = <String>{};
    final rawEntries = json['entries'];
    if (rawEntries is List<Object?>) {
      for (final item in rawEntries) {
        if (item is! Map<Object?, Object?>) {
          throw const ShebaError(
            kind: ShebaFailureKind.storageFailure,
            summary: '归档清单条目结构无效。',
            causeCode: 'portability.invalid_manifest',
          );
        }
        final entry = PortableArchiveEntry.fromJson(
          Map<String, Object?>.from(item),
        );
        if (!seenPaths.add(entry.relativePath.toLowerCase())) {
          throw const ShebaError(
            kind: ShebaFailureKind.storageFailure,
            summary: '归档清单包含重复路径条目，已拒绝恢复。',
            causeCode: 'portability.duplicate_entry',
          );
        }
        parsedEntries.add(entry);
      }
    }

    final parsedAccounts = <PortableAccountSummary>[];
    final rawAccounts = json['accountSummaries'];
    if (rawAccounts is List<Object?>) {
      for (final item in rawAccounts) {
        if (item is Map<Object?, Object?>) {
          parsedAccounts.add(
            PortableAccountSummary.fromJson(Map<String, Object?>.from(item)),
          );
        }
      }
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
      planRevisionCount: planRevisionCount,
      executionLogCount: executionLogCount,
      entries: parsedEntries,
      accountSummaries: parsedAccounts,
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

  /// Rejects path traversal (`..`), drive/root prefixes, and path separators.
  static void assertSafeRelativePath(String relPath) {
    final trimmed = relPath.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('..') ||
        trimmed.startsWith('/') ||
        trimmed.startsWith(r'\') ||
        trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        RegExp(r'^[A-Za-z]:').hasMatch(trimmed)) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '归档路径非法（禁止越界、绝对路径或驱动器前缀）：$relPath',
        nextAction: '已拒绝不安全归档并保留现有本地数据。',
        causeCode: 'portability.unsafe_path',
      );
    }
  }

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

      final hasDeletedAt = storage
          .select('PRAGMA table_info(sheba_accounts);')
          .any((row) => '${row['name']}' == 'deleted_at_utc');
      final accountRows = storage.select(
        hasDeletedAt
            ? 'SELECT account_key, region, alias FROM sheba_accounts WHERE deleted_at_utc IS NULL ORDER BY account_key;'
            : 'SELECT account_key, region, alias FROM sheba_accounts ORDER BY account_key;',
      );
      final accountCount = accountRows.length;
      final accountSummaries = <PortableAccountSummary>[
        for (final row in accountRows)
          PortableAccountSummary(
            accountKey: '${row['account_key'] ?? ''}',
            regionCode: '${row['region'] ?? 'cn'}',
            alias: '${row['alias'] ?? ''}',
          ),
      ];

      int countTableIfExists(String table, {String? where}) {
        final check = storage.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?;",
          <Object?>[table],
        );
        if (check.isEmpty) return 0;
        final clause = where == null ? '' : ' WHERE $where';
        final rows = storage.select('SELECT COUNT(*) AS cnt FROM $table$clause;');
        return (rows.first['cnt'] as num?)?.toInt() ?? 0;
      }

      final snapshotCount = countTableIfExists(
        'account_snapshots',
        where: 'soft_deleted_at_utc IS NULL',
      );
      final planRevisionCount = countTableIfExists('account_plan_revisions');
      final executionLogCount = countTableIfExists('plan_executions');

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
        planRevisionCount: planRevisionCount,
        executionLogCount: executionLogCount,
        entries: <PortableArchiveEntry>[
          PortableArchiveEntry(
            relativePath: databaseFileName,
            byteLength: bytes.length,
            sha256: digestHex,
          ),
        ],
        accountSummaries: accountSummaries,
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

  /// Non-destructively inspects and verifies an archive in an isolated temp
  /// directory (manifest -> relative paths -> symlink check -> size -> SHA-256
  /// -> `PRAGMA integrity_check` -> forward migration dry-run) and computes
  /// account conflict preview WITHOUT touching the live database.
  static RestoreConflictPreview inspectRestoreArchive({
    required String sourceDirectory,
    required List<StorageMigration> migrations,
    StoragePort? currentLiveStorage,
  }) {
    final loaded = _loadAndVerifyArchiveBytes(sourceDirectory);
    final tempDir = Directory.systemTemp.createTempSync('sheba_inspect_');
    try {
      final stagedPath = p.join(tempDir.path, 'candidate.db');
      File(stagedPath).writeAsBytesSync(loaded.bytes, flush: true);
      _verifySqliteIntegrity(stagedPath);

      final stagedStorage = AccountSqliteDatabase.file(
        databasePath: stagedPath,
        migrations: migrations,
      );
      try {
        stagedStorage.open();
        final migratedVersion = stagedStorage.schemaVersion;
        final archiveKeys = <String>{
          for (final row in stagedStorage.select(
            'SELECT account_key FROM sheba_accounts WHERE deleted_at_utc IS NULL;',
          ))
            '${row['account_key'] ?? ''}',
        };
        stagedStorage.close();

        final liveHasDeleted = currentLiveStorage != null &&
            currentLiveStorage.isOpen &&
            currentLiveStorage
                .select('PRAGMA table_info(sheba_accounts);')
                .any((row) => '${row['name']}' == 'deleted_at_utc');
        final liveKeys = <String>{};
        if (currentLiveStorage != null && currentLiveStorage.isOpen) {
          for (final row in currentLiveStorage.select(
            liveHasDeleted
                ? 'SELECT account_key FROM sheba_accounts WHERE deleted_at_utc IS NULL;'
                : 'SELECT account_key FROM sheba_accounts;',
          )) {
            liveKeys.add('${row['account_key'] ?? ''}');
          }
        }
        final overlapping = <String>[
          for (final k in archiveKeys)
            if (liveKeys.contains(k)) k,
        ]..sort();
        final fresh = <String>[
          for (final k in archiveKeys)
            if (!liveKeys.contains(k)) k,
        ]..sort();

        return RestoreConflictPreview(
          manifest: loaded.manifest,
          archiveSchemaVersion: loaded.manifest.schemaVersion,
          migratedSchemaVersion: migratedVersion,
          liveAccountCount: liveKeys.length,
          overlappingAccountKeys: overlapping,
          newAccountKeys: fresh,
        );
      } finally {
        if (stagedStorage.isOpen) {
          stagedStorage.close();
        }
      }
    } finally {
      if (tempDir.existsSync()) {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Applies a verified restore ONLY when [userConfirmed] is `true`, with
  /// rollback protection leaving the live DB untouched on any error.
  static PortableArchiveManifest applyRestore({
    required String sourceDirectory,
    required String targetDatabasePath,
    required List<StorageMigration> migrations,
    required bool userConfirmed,
    void Function()? beforeSwapForTest,
  }) {
    if (!userConfirmed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '未确认恢复操作，现有本地数据保持不变。',
        nextAction: '请先审阅冲突预览并显式确认后再执行恢复。',
        causeCode: 'portability.confirmation_required',
      );
    }
    return verifyAndRestore(
      sourceDirectory: sourceDirectory,
      targetDatabasePath: targetDatabasePath,
      migrations: migrations,
      beforeSwapForTest: beforeSwapForTest,
    );
  }

  static ({PortableArchiveManifest manifest, List<int> bytes})
      _loadAndVerifyArchiveBytes(String sourceDirectory) {
    final manifestPath =
        p.join(sourceDirectory, PortableArchiveManifest.manifestFileName);
    if (FileSystemEntity.isLinkSync(manifestPath)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '归档清单为符号链接，已拒绝恢复。',
        causeCode: 'portability.symlink_rejected',
      );
    }
    final manifestFile = File(manifestPath);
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

    final dbPath = p.join(sourceDirectory, manifest.databaseFileName);
    if (FileSystemEntity.isLinkSync(dbPath)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '归档数据库文件为符号链接，已拒绝恢复。',
        causeCode: 'portability.symlink_rejected',
      );
    }
    final archiveDbFile = File(dbPath);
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

    for (final entry in manifest.entries) {
      final ePath = p.join(sourceDirectory, entry.relativePath);
      if (FileSystemEntity.isLinkSync(ePath)) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '归档条目为符号链接，已拒绝恢复。',
          causeCode: 'portability.symlink_rejected',
        );
      }
      final eFile = File(ePath);
      if (!eFile.existsSync()) {
        throw const ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '归档清单引用的文件缺失，已取消恢复。',
          causeCode: 'portability.missing_database',
        );
      }
      final eBytes = eFile.readAsBytesSync();
      if (eBytes.length != entry.byteLength ||
          sha256.convert(eBytes).toString() != entry.sha256) {
        throw const ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '归档条目校验失败，已拒绝恢复。',
          causeCode: 'portability.checksum_mismatch',
        );
      }
    }

    return (manifest: manifest, bytes: archiveBytes);
  }

  static void _verifySqliteIntegrity(String stagedPath) {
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
    void Function()? beforeSwapForTest,
  }) {
    final loaded = _loadAndVerifyArchiveBytes(sourceDirectory);
    final manifest = loaded.manifest;
    final archiveBytes = loaded.bytes;

    final tempDir = Directory.systemTemp.createTempSync('sheba_restore_check_');
    try {
      final stagedPath = p.join(tempDir.path, 'candidate.db');
      File(stagedPath).writeAsBytesSync(archiveBytes, flush: true);

      // 1. Low-level SQLite integrity_check on the candidate DB.
      _verifySqliteIntegrity(stagedPath);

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
          beforeSwapForTest?.call();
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
