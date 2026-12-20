// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'catalog.dart';
import 'manifest.dart';

/// Outcome classification of a catalog update attempt.
enum CatalogUpdateOutcome {
  updated,
  upToDate,
}

/// Summary of an atomic catalog update execution.
final class CatalogUpdateResult {
  const CatalogUpdateResult({
    required this.outcome,
    required this.metadata,
    required this.downloadedShards,
    required this.reusedShards,
    required this.digestTrustNote,
  });

  final CatalogUpdateOutcome outcome;
  final DataCatalogMetadata metadata;
  final int downloadedShards;
  final int reusedShards;
  final String digestTrustNote;
}

/// Garbage collection summary for obsolete unpinned catalog versions.
final class CatalogGcReport {
  const CatalogGcReport({
    required this.removedVersions,
    required this.removedBlobs,
    required this.retainedVersions,
  });

  final int removedVersions;
  final int removedBlobs;
  final int retainedVersions;
}

/// Versioned, crash-safe game data catalog store rooted in its own directory
/// (`<portableRoot>/gamedata/`), completely isolated from `userdata/sheba.db`.
final class GameDataCatalogStore {
  GameDataCatalogStore({
    required this.rootDirectory,
    this.diskSpaceProbe,
  });

  final String rootDirectory;
  final DiskSpaceProbe? diskSpaceProbe;

  sql.Database? _db;
  int _txnSeq = 0;

  String get databasePath => p.join(rootDirectory, 'catalog.db');
  String get blobsDirectory => p.join(rootDirectory, 'blobs');
  String get stagingDirectory => p.join(rootDirectory, 'staging');
  bool get isOpen => _db != null;

  /// Opens `catalog.db`, initializes schema, and purges any orphaned staging
  /// directories left by a prior interrupted update without altering committed
  /// active versions.
  void open() {
    if (_db != null) {
      return;
    }
    Directory(rootDirectory).createSync(recursive: true);
    Directory(blobsDirectory).createSync(recursive: true);
    final stagingDir = Directory(stagingDirectory);
    if (stagingDir.existsSync()) {
      for (final entity in stagingDir.listSync()) {
        try {
          entity.deleteSync(recursive: true);
        } catch (_) {
          // Best-effort cleanup of stale staging remnants.
        }
      }
    } else {
      stagingDir.createSync(recursive: true);
    }

    final db = sql.sqlite3.open(databasePath);
    try {
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('PRAGMA busy_timeout = 5000;');
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('''
        CREATE TABLE IF NOT EXISTS catalog_versions (
          catalog_id TEXT PRIMARY KEY,
          region TEXT NOT NULL,
          data_version TEXT NOT NULL,
          schema_version INTEGER NOT NULL,
          source TEXT NOT NULL,
          source_commit TEXT,
          fetched_at_utc TEXT NOT NULL,
          manifest_sha256 TEXT NOT NULL,
          manifest_json TEXT NOT NULL,
          status TEXT NOT NULL,
          byte_size INTEGER NOT NULL
        );
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS catalog_files (
          catalog_id TEXT NOT NULL,
          logical_key TEXT NOT NULL,
          filename TEXT NOT NULL,
          sha256 TEXT NOT NULL,
          byte_size INTEGER NOT NULL,
          upstream_md5 TEXT,
          PRIMARY KEY (catalog_id, filename),
          FOREIGN KEY (catalog_id) REFERENCES catalog_versions(catalog_id) ON DELETE CASCADE
        );
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS catalog_active_pointer (
          region TEXT PRIMARY KEY,
          active_catalog_id TEXT NOT NULL,
          previous_catalog_id TEXT,
          switched_at_utc TEXT NOT NULL
        );
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS catalog_plan_pins (
          plan_id TEXT NOT NULL,
          catalog_id TEXT NOT NULL,
          pinned_at_utc TEXT NOT NULL,
          PRIMARY KEY (plan_id, catalog_id)
        );
      ''');
      _db = db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void close() {
    final db = _db;
    if (db == null) {
      return;
    }
    _db = null;
    db.close();
  }

  DataCatalogMetadata? getActiveMetadata(Region region) {
    final db = _requireDb();
    final pointer = db.select(
      'SELECT active_catalog_id FROM catalog_active_pointer WHERE region = ?;',
      [region.code],
    );
    if (pointer.isEmpty) {
      return null;
    }
    return getMetadataById(pointer.first['active_catalog_id']! as String);
  }

  String? getPreviousCatalogId(Region region) {
    final db = _requireDb();
    final pointer = db.select(
      'SELECT previous_catalog_id FROM catalog_active_pointer WHERE region = ?;',
      [region.code],
    );
    if (pointer.isEmpty) {
      return null;
    }
    return pointer.first['previous_catalog_id'] as String?;
  }

  DataCatalogMetadata? getMetadataById(String catalogId) {
    final db = _requireDb();
    final rows = db.select(
      'SELECT * FROM catalog_versions WHERE catalog_id = ?;',
      [catalogId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.first;
    final fileRows = db.select(
      'SELECT filename, sha256 FROM catalog_files WHERE catalog_id = ?;',
      [catalogId],
    );
    final digests = <String, String>{
      for (final f in fileRows)
        f['filename']! as String: f['sha256']! as String,
    };
    return DataCatalogMetadata(
      catalogId: row['catalog_id']! as String,
      region: Region.fromCode(row['region']! as String),
      dataVersion: row['data_version']! as String,
      schemaVersion: row['schema_version']! as int,
      source: row['source']! as String,
      sourceCommit: row['source_commit'] as String?,
      fetchedAtUtc: DateTime.parse(row['fetched_at_utc']! as String).toUtc(),
      digest: row['manifest_sha256']! as String,
      status: CatalogVersionStatus.fromCode(row['status']! as String),
      byteSize: row['byte_size']! as int,
      fileDigests: Map<String, String>.unmodifiable(digests),
    );
  }

  List<DataCatalogMetadata> listVersions({Region? region}) {
    final db = _requireDb();
    final rows = region == null
        ? db.select(
            'SELECT catalog_id FROM catalog_versions ORDER BY fetched_at_utc DESC;',
          )
        : db.select(
            'SELECT catalog_id FROM catalog_versions WHERE region = ? ORDER BY fetched_at_utc DESC;',
            [region.code],
          );
    return [
      for (final row in rows)
        ?getMetadataById(row['catalog_id']! as String),
    ];
  }

  /// Loads the currently active catalog for [region] strictly from local
  /// content-addressed blobs with zero network access.
  DataCatalog? loadActiveCatalog({
    required Region region,
    required CatalogParserPort parser,
  }) {
    final active = getActiveMetadata(region);
    if (active == null) {
      return null;
    }
    return loadCatalogById(catalogId: active.catalogId, parser: parser);
  }

  /// Loads any retained catalog version (including versions pinned by old
  /// plans) strictly from local blobs with SHA-256 verification.
  DataCatalog loadCatalogById({
    required String catalogId,
    required CatalogParserPort parser,
  }) {
    final db = _requireDb();
    final rows = db.select(
      'SELECT * FROM catalog_versions WHERE catalog_id = ?;',
      [catalogId],
    );
    if (rows.isEmpty) {
      throw ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '本地未找到指定版本的游戏资料',
        nextAction: '请重新更新资料或切换至可用版本',
        diagnosticDetail: 'missing_catalog_id: $catalogId',
        causeCode: 'catalog_not_found',
      );
    }
    final meta = getMetadataById(catalogId)!;
    final manifestJson = jsonDecode(rows.first['manifest_json']! as String)
        as Map<String, Object?>;
    final manifest = CatalogManifest.fromJson(manifestJson);

    final fileRows = db.select(
      'SELECT filename, sha256 FROM catalog_files WHERE catalog_id = ?;',
      [catalogId],
    );
    final shardBytes = <String, Uint8List>{};
    for (final row in fileRows) {
      final filename = row['filename']! as String;
      final expectedSha = row['sha256']! as String;
      final blobFile = File(p.join(blobsDirectory, expectedSha));
      if (!blobFile.existsSync()) {
        throw ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '本地缓存分片缺失，无法读取该资料版本',
          nextAction: '尝试回滚到上一版本或重新更新资料',
          diagnosticDetail: 'missing_blob: $filename ($expectedSha)',
          causeCode: 'catalog_blob_missing',
        );
      }
      final bytes = blobFile.readAsBytesSync();
      final actualSha = _sha256Hex(bytes);
      if (actualSha != expectedSha) {
        throw ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '本地资料缓存校验失败，文件可能已损坏',
          nextAction: '回滚到上一版本或重新更新资料',
          diagnosticDetail: 'corrupt_blob: $filename',
          causeCode: 'catalog_blob_corrupt',
        );
      }
      shardBytes[filename] = bytes;
    }

    final catalog = parser.parseStagedCatalog(
      manifest: manifest,
      metadata: meta,
      shardBytesByFilename: shardBytes,
    );
    catalog.validateIntegrity();
    return catalog;
  }

  /// Downloads changed shards into an isolated staging directory, validates
  /// digests, region, schema, and referential integrity, and atomically swaps
  /// the active pointer in a single SQLite transaction.
  Future<CatalogUpdateResult> updateCatalog({
    required Region region,
    required CatalogTransportPort transport,
    required CatalogParserPort parser,
    int requiredFreeBytesMargin = 4 * 1024 * 1024,
    void Function()? onBeforePointerSwap,
  }) async {
    final db = _requireDb();
    final rawManifestBytes = await transport.fetchManifestBytes(region);
    final manifest = parser.parseManifest(
      expectedRegion: region,
      rawBytes: rawManifestBytes,
    );

    if (manifest.region != region) {
      throw ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary: '资料清单区服不匹配，已拒绝更新',
        nextAction: '检查当前所选区服或数据源配置',
        diagnosticDetail:
            'expected=${region.code} actual=${manifest.region.code}',
        causeCode: 'catalog_region_mismatch',
      );
    }

    final currentActive = getActiveMetadata(region);
    if (currentActive != null &&
        currentActive.dataVersion == manifest.dataVersion &&
        currentActive.digest == manifest.manifestSha256 &&
        _allBlobsIntact(currentActive)) {
      return CatalogUpdateResult(
        outcome: CatalogUpdateOutcome.upToDate,
        metadata: currentActive,
        downloadedShards: 0,
        reusedShards: manifest.files.length,
        digestTrustNote: manifest.digestTrustNote,
      );
    }

    // Identify reusable existing blobs before downloading or checking space.
    final reusableByFilename = <String, _ReusableBlob>{};
    var bytesToDownload = 0;
    for (final shard in manifest.files) {
      final reused = _findReusableBlob(db, shard);
      if (reused != null) {
        reusableByFilename[shard.filename] = reused;
      } else {
        bytesToDownload += shard.size;
      }
    }

    if (diskSpaceProbe != null) {
      final freeBytes = diskSpaceProbe!(rootDirectory);
      if (freeBytes != null &&
          freeBytes < bytesToDownload + requiredFreeBytesMargin) {
        throw ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '可用磁盘空间不足，无法下载新版本资料',
          nextAction: '清理磁盘空间后重试，当前已保留旧版本资料',
          diagnosticDetail:
              'free=$freeBytes required=${bytesToDownload + requiredFreeBytesMargin}',
          causeCode: 'catalog_low_disk_space',
        );
      }
    }

    final txnDir = Directory(
      p.join(stagingDirectory, 'txn_${++_txnSeq}_${DateTime.now().microsecondsSinceEpoch}'),
    )..createSync(recursive: true);

    var downloadedCount = 0;
    var reusedCount = 0;
    final shardBytesByFilename = <String, Uint8List>{};
    final fileRecords = <CatalogFileRecord>[];

    try {
      for (final shard in manifest.files) {
        final reused = reusableByFilename[shard.filename];
        if (reused != null) {
          reusedCount++;
          shardBytesByFilename[shard.filename] = reused.bytes;
          fileRecords.add(
            CatalogFileRecord(
              logicalKey: shard.key,
              filename: shard.filename,
              sha256: reused.sha256,
              byteSize: reused.bytes.length,
              upstreamMd5: shard.upstreamMd5,
            ),
          );
          continue;
        }

        final downloaded = await transport.fetchShardBytes(
          region: region,
          shard: shard,
        );
        _verifyShardIntegrity(shard, downloaded);

        final partFile = File(
          p.join(txnDir.path, '${shard.filename.replaceAll('/', '_')}.part'),
        );
        partFile.writeAsBytesSync(downloaded, flush: true);

        final sha256 = _sha256Hex(downloaded);
        final blobFile = File(p.join(blobsDirectory, sha256));
        if (!blobFile.existsSync()) {
          partFile.renameSync(blobFile.path);
        } else {
          partFile.deleteSync();
        }

        downloadedCount++;
        shardBytesByFilename[shard.filename] = downloaded;
        fileRecords.add(
          CatalogFileRecord(
            logicalKey: shard.key,
            filename: shard.filename,
            sha256: sha256,
            byteSize: downloaded.length,
            upstreamMd5: shard.upstreamMd5,
          ),
        );
      }

      final totalBytes =
          fileRecords.fold<int>(0, (sum, r) => sum + r.byteSize);
      final catalogId =
          '${region.code}_${manifest.dataVersion}_${manifest.manifestSha256.substring(0, 12)}';
      final stagedMeta = DataCatalogMetadata(
        catalogId: catalogId,
        region: region,
        dataVersion: manifest.dataVersion,
        schemaVersion: manifest.schemaVersion,
        source: manifest.source,
        sourceCommit: manifest.sourceCommit,
        fetchedAtUtc: manifest.fetchedAtUtc,
        digest: manifest.manifestSha256,
        status: CatalogVersionStatus.active,
        byteSize: totalBytes,
        fileDigests: {
          for (final rec in fileRecords) rec.filename: rec.sha256,
        },
      );

      // Parse and validate the full staged catalog BEFORE touching the pointer.
      final stagedCatalog = parser.parseStagedCatalog(
        manifest: manifest,
        metadata: stagedMeta,
        shardBytesByFilename: shardBytesByFilename,
      );
      stagedCatalog.validateIntegrity();

      onBeforePointerSwap?.call();

      // Atomic SQLite transaction pointer swap.
      db.execute('BEGIN IMMEDIATE;');
      try {
        final previousId = currentActive?.catalogId;
        if (previousId != null && previousId != catalogId) {
          db.execute(
            'UPDATE catalog_versions SET status = ? WHERE catalog_id = ?;',
            [CatalogVersionStatus.archived.code, previousId],
          );
        }
        db.execute(
          '''
          INSERT INTO catalog_versions (
            catalog_id, region, data_version, schema_version, source,
            source_commit, fetched_at_utc, manifest_sha256, manifest_json,
            status, byte_size
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(catalog_id) DO UPDATE SET
            status = excluded.status,
            fetched_at_utc = excluded.fetched_at_utc,
            manifest_json = excluded.manifest_json,
            byte_size = excluded.byte_size;
          ''',
          [
            catalogId,
            region.code,
            manifest.dataVersion,
            manifest.schemaVersion,
            manifest.source,
            manifest.sourceCommit,
            manifest.fetchedAtUtc.toIso8601String(),
            manifest.manifestSha256,
            jsonEncode(manifest.toJson()),
            CatalogVersionStatus.active.code,
            totalBytes,
          ],
        );
        db.execute(
          'DELETE FROM catalog_files WHERE catalog_id = ?;',
          [catalogId],
        );
        for (final rec in fileRecords) {
          db.execute(
            '''
            INSERT INTO catalog_files (
              catalog_id, logical_key, filename, sha256, byte_size, upstream_md5
            ) VALUES (?, ?, ?, ?, ?, ?);
            ''',
            [
              catalogId,
              rec.logicalKey,
              rec.filename,
              rec.sha256,
              rec.byteSize,
              rec.upstreamMd5,
            ],
          );
        }
        db.execute(
          '''
          INSERT INTO catalog_active_pointer (
            region, active_catalog_id, previous_catalog_id, switched_at_utc
          ) VALUES (?, ?, ?, ?)
          ON CONFLICT(region) DO UPDATE SET
            previous_catalog_id = CASE
              WHEN catalog_active_pointer.active_catalog_id != excluded.active_catalog_id
                THEN catalog_active_pointer.active_catalog_id
              ELSE catalog_active_pointer.previous_catalog_id
            END,
            active_catalog_id = excluded.active_catalog_id,
            switched_at_utc = excluded.switched_at_utc;
          ''',
          [
            region.code,
            catalogId,
            previousId == catalogId ? null : previousId,
            DateTime.now().toUtc().toIso8601String(),
          ],
        );
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }

      return CatalogUpdateResult(
        outcome: CatalogUpdateOutcome.updated,
        metadata: getMetadataById(catalogId)!,
        downloadedShards: downloadedCount,
        reusedShards: reusedCount,
        digestTrustNote: manifest.digestTrustNote,
      );
    } finally {
      if (txnDir.existsSync()) {
        try {
          txnDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Atomically swaps the active catalog pointer for [region] back to its
  /// previous successful version.
  DataCatalogMetadata rollback(Region region) {
    final db = _requireDb();
    final pointer = db.select(
      '''
      SELECT active_catalog_id, previous_catalog_id
      FROM catalog_active_pointer
      WHERE region = ?;
      ''',
      [region.code],
    );
    if (pointer.isEmpty || pointer.first['previous_catalog_id'] == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '没有可回滚的上一版本资料',
        nextAction: '当前版本已是唯一可用版本',
        causeCode: 'catalog_no_previous_version',
      );
    }
    final activeId = pointer.first['active_catalog_id']! as String;
    final prevId = pointer.first['previous_catalog_id']! as String;
    final prevMeta = getMetadataById(prevId);
    if (prevMeta == null || !_allBlobsIntact(prevMeta)) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '上一版本资料分片已不完整，无法回滚',
        nextAction: '保持当前版本或重新获取完整资料',
        causeCode: 'catalog_previous_corrupt',
      );
    }

    db.execute('BEGIN IMMEDIATE;');
    try {
      db.execute(
        'UPDATE catalog_versions SET status = ? WHERE catalog_id = ?;',
        [CatalogVersionStatus.archived.code, activeId],
      );
      db.execute(
        'UPDATE catalog_versions SET status = ? WHERE catalog_id = ?;',
        [CatalogVersionStatus.active.code, prevId],
      );
      db.execute(
        '''
        UPDATE catalog_active_pointer
        SET active_catalog_id = ?,
            previous_catalog_id = ?,
            switched_at_utc = ?
        WHERE region = ?;
        ''',
        [
          prevId,
          activeId,
          DateTime.now().toUtc().toIso8601String(),
          region.code,
        ],
      );
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
    return getMetadataById(prevId)!;
  }

  /// Pins [catalogId] for [planId] so garbage collection never removes a
  /// catalog version referenced by a historical plan.
  void pinCatalogForPlan({
    required String planId,
    required String catalogId,
  }) {
    final db = _requireDb();
    db.execute(
      '''
      INSERT INTO catalog_plan_pins (plan_id, catalog_id, pinned_at_utc)
      VALUES (?, ?, ?)
      ON CONFLICT(plan_id, catalog_id) DO UPDATE SET
        pinned_at_utc = excluded.pinned_at_utc;
      ''',
      [planId, catalogId, DateTime.now().toUtc().toIso8601String()],
    );
  }

  void unpinPlan(String planId) {
    final db = _requireDb();
    db.execute('DELETE FROM catalog_plan_pins WHERE plan_id = ?;', [planId]);
  }

  Set<String> pinnedCatalogIds() {
    final db = _requireDb();
    final rows = db.select('SELECT DISTINCT catalog_id FROM catalog_plan_pins;');
    return {for (final r in rows) r['catalog_id']! as String};
  }

  /// Deletes unpinned obsolete catalog versions and unreferenced blobs while
  /// strictly retaining all active versions, previous rollback targets, and
  /// plan-pinned versions.
  CatalogGcReport collectGarbage() {
    final db = _requireDb();
    final retained = <String>{...pinnedCatalogIds()};
    for (final row in db.select(
      'SELECT active_catalog_id, previous_catalog_id FROM catalog_active_pointer;',
    )) {
      retained.add(row['active_catalog_id']! as String);
      final prev = row['previous_catalog_id'] as String?;
      if (prev != null) {
        retained.add(prev);
      }
    }

    final allVersions = db.select('SELECT catalog_id FROM catalog_versions;');
    final toRemove = <String>[
      for (final row in allVersions)
        if (!retained.contains(row['catalog_id']! as String))
          row['catalog_id']! as String,
    ];

    db.execute('BEGIN IMMEDIATE;');
    try {
      for (final id in toRemove) {
        db.execute(
          'DELETE FROM catalog_versions WHERE catalog_id = ?;',
          [id],
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }

    final liveShas = <String>{
      for (final row in db.select('SELECT DISTINCT sha256 FROM catalog_files;'))
        row['sha256']! as String,
    };
    var removedBlobs = 0;
    final dir = Directory(blobsDirectory);
    if (dir.existsSync()) {
      for (final entity in dir.listSync()) {
        if (entity is File && !liveShas.contains(p.basename(entity.path))) {
          try {
            entity.deleteSync();
            removedBlobs++;
          } catch (_) {}
        }
      }
    }

    final remainingCount = db
        .select('SELECT COUNT(*) AS cnt FROM catalog_versions;')
        .first['cnt']! as int;
    return CatalogGcReport(
      removedVersions: toRemove.length,
      removedBlobs: removedBlobs,
      retainedVersions: remainingCount,
    );
  }

  bool _allBlobsIntact(DataCatalogMetadata meta) {
    if (meta.fileDigests.isEmpty) {
      return false;
    }
    for (final entry in meta.fileDigests.entries) {
      final file = File(p.join(blobsDirectory, entry.value));
      if (!file.existsSync()) {
        return false;
      }
    }
    return true;
  }

  _ReusableBlob? _findReusableBlob(sql.Database db, CatalogShardSpec shard) {
    final rows = db.select(
      '''
      SELECT DISTINCT sha256, byte_size, upstream_md5
      FROM catalog_files
      WHERE filename = ?;
      ''',
      [shard.filename],
    );
    for (final row in rows) {
      final sha = row['sha256']! as String;
      final file = File(p.join(blobsDirectory, sha));
      if (!file.existsSync()) {
        continue;
      }
      final bytes = file.readAsBytesSync();
      if (_matchesShardIntegrity(shard, bytes)) {
        return _ReusableBlob(sha256: sha, bytes: bytes);
      }
    }
    return null;
  }

  void _verifyShardIntegrity(CatalogShardSpec shard, Uint8List bytes) {
    if (!_matchesShardIntegrity(shard, bytes)) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '资料分片下载不完整或校验不通过，已中止更新',
        nextAction: '检查网络后重试，原有版本不受影响',
        diagnosticDetail:
            'shard_integrity_failed: ${shard.filename} got=${bytes.length}B expected=${shard.size}B',
        causeCode: 'catalog_shard_integrity_failed',
      );
    }
  }

  bool _matchesShardIntegrity(CatalogShardSpec shard, Uint8List bytes) {
    final actualMd5 = crypto.md5.convert(bytes).toString().toLowerCase();
    final fullSizeOk = shard.size == 0 || bytes.length == shard.size;
    final fullHashOk = shard.upstreamMd5 == null ||
        shard.upstreamMd5!.isEmpty ||
        actualMd5.startsWith(shard.upstreamMd5!.toLowerCase());
    if (fullSizeOk && fullHashOk) {
      return true;
    }
    if (shard.minSize != null && shard.minMd5 != null) {
      return bytes.length == shard.minSize &&
          actualMd5.startsWith(shard.minMd5!.toLowerCase());
    }
    return false;
  }

  static String _sha256Hex(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();

  sql.Database _requireDb() {
    final db = _db;
    if (db == null) {
      throw StateError('GameDataCatalogStore must be opened before use');
    }
    return db;
  }
}

final class _ReusableBlob {
  const _ReusableBlob({
    required this.sha256,
    required this.bytes,
  });

  final String sha256;
  final Uint8List bytes;
}
