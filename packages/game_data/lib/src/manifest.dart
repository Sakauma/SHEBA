// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';

/// Descriptor for a single shard declared by an upstream dataset manifest.
///
/// Shard filenames come strictly from the manifest (`files.values`) and are
/// never hardcoded by numeric shard index.
final class CatalogShardSpec {
  CatalogShardSpec({
    required this.key,
    required this.filename,
    required this.size,
    required this.timestamp,
    this.upstreamMd5,
    this.minSize,
    this.minMd5,
  }) {
    if (key.trim().isEmpty) {
      throw const FormatException('CatalogShardSpec.key must not be empty');
    }
    if (filename.trim().isEmpty ||
        filename.contains('..') ||
        filename.contains('\\')) {
      throw FormatException('Unsafe shard filename: "$filename"');
    }
    if (size < 0) {
      throw RangeError.value(size, 'size', 'size must be non-negative');
    }
  }

  final String key;
  final String filename;
  final int size;
  final int timestamp;

  /// Optional upstream transfer-integrity hash (e.g. MD5 from Chaldea
  /// `version.json`). Used for transfer integrity only, not cryptographic
  /// publisher authentication.
  final String? upstreamMd5;
  final int? minSize;
  final String? minMd5;

  Map<String, Object?> toJson() => {
        'key': key,
        'filename': filename,
        'size': size,
        'timestamp': timestamp,
        'upstreamMd5': upstreamMd5,
        'minSize': minSize,
        'minMd5': minMd5,
      };

  factory CatalogShardSpec.fromJson(Map<String, Object?> json) {
    return CatalogShardSpec(
      key: json['key']! as String,
      filename: json['filename']! as String,
      size: json['size']! as int,
      timestamp: (json['timestamp'] as int?) ?? 0,
      upstreamMd5: json['upstreamMd5'] as String?,
      minSize: json['minSize'] as int?,
      minMd5: json['minMd5'] as String?,
    );
  }
}

/// Parsed dataset manifest describing a specific versioned catalog snapshot.
final class CatalogManifest {
  CatalogManifest({
    required this.region,
    required this.dataVersion,
    required this.schemaVersion,
    required this.source,
    required this.fetchedAtUtc,
    required this.manifestSha256,
    required List<CatalogShardSpec> files,
    this.sourceCommit,
    this.minimalApp,
    this.upstreamProvidesDigest = false,
  }) : files = List<CatalogShardSpec>.unmodifiable(files) {
    if (dataVersion.trim().isEmpty) {
      throw const FormatException('dataVersion must not be empty');
    }
    if (schemaVersion <= 0) {
      throw const FormatException('schemaVersion must be > 0');
    }
    if (source.trim().isEmpty) {
      throw const FormatException('source must not be empty');
    }
    if (!fetchedAtUtc.isUtc) {
      throw const FormatException('fetchedAtUtc must be UTC');
    }
    if (this.files.isEmpty) {
      throw const FormatException('manifest must declare at least one shard');
    }
  }

  final Region region;
  final String dataVersion;
  final int schemaVersion;
  final String source;
  final String? sourceCommit;
  final String? minimalApp;
  final DateTime fetchedAtUtc;
  final String manifestSha256;
  final bool upstreamProvidesDigest;
  final List<CatalogShardSpec> files;

  int get totalDeclaredBytes =>
      files.fold<int>(0, (sum, shard) => sum + shard.size);

  /// Local SHA-256 hashes provide content consistency and deduplication only;
  /// they do not claim cryptographic publisher authentication when upstream
  /// does not ship signed digests.
  String get digestTrustNote => upstreamProvidesDigest
      ? 'Upstream per-file transfer digest checked; local SHA-256 used for deduplication and integrity (not publisher signature).'
      : 'Upstream manifest omits file digests; local SHA-256 used strictly for local consistency and deduplication (publisher unauthenticated).';

  Map<String, Object?> toJson() => {
        'region': region.code,
        'dataVersion': dataVersion,
        'schemaVersion': schemaVersion,
        'source': source,
        'sourceCommit': sourceCommit,
        'minimalApp': minimalApp,
        'fetchedAtUtc': fetchedAtUtc.toIso8601String(),
        'manifestSha256': manifestSha256,
        'upstreamProvidesDigest': upstreamProvidesDigest,
        'files': [for (final f in files) f.toJson()],
      };

  factory CatalogManifest.fromJson(Map<String, Object?> json) {
    final rawFiles = (json['files'] as List<Object?>?) ?? const [];
    return CatalogManifest(
      region: Region.fromCode(json['region']! as String),
      dataVersion: json['dataVersion']! as String,
      schemaVersion: json['schemaVersion']! as int,
      source: json['source']! as String,
      sourceCommit: json['sourceCommit'] as String?,
      minimalApp: json['minimalApp'] as String?,
      fetchedAtUtc: DateTime.parse(json['fetchedAtUtc']! as String).toUtc(),
      manifestSha256: json['manifestSha256']! as String,
      upstreamProvidesDigest:
          (json['upstreamProvidesDigest'] as bool?) ?? false,
      files: [
        for (final entry in rawFiles)
          CatalogShardSpec.fromJson(
            Map<String, Object?>.from(entry! as Map<Object?, Object?>),
          ),
      ],
    );
  }
}

/// Recorded local file metadata for a committed catalog version.
final class CatalogFileRecord {
  const CatalogFileRecord({
    required this.logicalKey,
    required this.filename,
    required this.sha256,
    required this.byteSize,
    this.upstreamMd5,
  });

  final String logicalKey;
  final String filename;
  final String sha256;
  final int byteSize;
  final String? upstreamMd5;
}

/// Lifecycle state of a catalog version stored in `catalog.db`.
enum CatalogVersionStatus {
  staging('staging'),
  validated('validated'),
  active('active'),
  archived('archived'),
  corrupt('corrupt');

  const CatalogVersionStatus(this.code);

  final String code;

  static CatalogVersionStatus fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return CatalogVersionStatus.corrupt;
  }
}

/// Immutable version metadata (`DataCatalog` header) returned to callers.
final class DataCatalogMetadata {
  const DataCatalogMetadata({
    required this.catalogId,
    required this.region,
    required this.dataVersion,
    required this.schemaVersion,
    required this.source,
    required this.fetchedAtUtc,
    required this.digest,
    required this.status,
    required this.byteSize,
    required this.fileDigests,
    this.sourceCommit,
  });

  final String catalogId;
  final Region region;
  final String dataVersion;
  final int schemaVersion;
  final String source;
  final String? sourceCommit;
  final DateTime fetchedAtUtc;
  final String digest;
  final CatalogVersionStatus status;
  final int byteSize;
  final Map<String, String> fileDigests;

  DataVersion toContractVersion() => DataVersion(
        region: region,
        version: dataVersion,
        schemaVersion: schemaVersion,
        source: source,
        fetchedAtUtc: fetchedAtUtc,
        digest: digest,
      );
}

/// Network/fixture transport port used exclusively during explicit catalog
/// updates (never during offline startup).
abstract interface class CatalogTransportPort {
  Future<Uint8List> fetchManifestBytes(Region region);
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  });
}

/// Parser port converting raw manifest & shard bytes into normalized SHEBA
/// catalog DTOs.
abstract interface class CatalogParserPort {
  CatalogManifest parseManifest({
    required Region expectedRegion,
    required Uint8List rawBytes,
  });

  DataCatalog parseStagedCatalog({
    required CatalogManifest manifest,
    required DataCatalogMetadata metadata,
    required Map<String, Uint8List> shardBytesByFilename,
  });
}

/// Optional probe returning available free bytes for the target directory.
typedef DiskSpaceProbe = int? Function(String directoryPath);
