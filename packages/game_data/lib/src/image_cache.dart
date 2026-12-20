// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

/// Explicit licensing separation between original code/UI assets and external
/// game artwork cached lazily on the user's machine.
enum ImageLicenseScope {
  externalGameArtwork('external_game_artwork'),
  originalVector('original_vector');

  const ImageLicenseScope(this.code);

  final String code;
}

/// Network transport port for lazy on-demand image caching.
abstract interface class ImageFetchPort {
  Future<Uint8List?> fetchBytes(Uri url);
}

/// Offline-only image transport returning null immediately.
final class OfflineImageFetchPort implements ImageFetchPort {
  const OfflineImageFetchPort();

  @override
  Future<Uint8List?> fetchBytes(Uri url) async => null;
}

/// Resolution result for a lazily cached image asset.
final class CachedImageResolution {
  const CachedImageResolution({
    required this.licenseScope,
    required this.fromCache,
    this.localFilePath,
    this.placeholderRequired = false,
  });

  final ImageLicenseScope licenseScope;
  final bool fromCache;
  final String? localFilePath;
  final bool placeholderRequired;
}

/// Lazy, read-only image cache isolated under `<portableRoot>/cache/images/`.
///
/// Never bundled in Git or portable release ZIPs, never included in user
/// backups, and degrades cleanly to placeholders when offline.
final class LazyImageCache {
  LazyImageCache({required this.cacheRoot});

  final String cacheRoot;

  sql.Database? _db;

  String get indexPath => p.join(cacheRoot, 'image_index.db');
  String get imagesRoot => p.join(cacheRoot, 'images');

  void open() {
    if (_db != null) {
      return;
    }
    Directory(imagesRoot).createSync(recursive: true);
    final db = sql.sqlite3.open(indexPath);
    try {
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('''
        CREATE TABLE IF NOT EXISTS cached_images (
          cache_key TEXT PRIMARY KEY,
          url TEXT NOT NULL,
          region TEXT NOT NULL,
          language TEXT NOT NULL,
          license_scope TEXT NOT NULL,
          sha256 TEXT NOT NULL,
          byte_size INTEGER NOT NULL,
          fetched_at_utc TEXT NOT NULL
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

  /// Resolves an image lazily from cache or via [fetcher] when [allowNetwork]
  /// is true. Never throws on missing/offline artwork — returns
  /// `placeholderRequired: true` so UI renders a vector placeholder without
  /// blocking calculations.
  Future<CachedImageResolution> resolve({
    required Uri url,
    required Region region,
    required String language,
    ImageLicenseScope licenseScope = ImageLicenseScope.externalGameArtwork,
    ImageFetchPort fetcher = const OfflineImageFetchPort(),
    bool allowNetwork = false,
  }) async {
    final db = _db;
    if (db == null) {
      return CachedImageResolution(
        licenseScope: licenseScope,
        fromCache: false,
        placeholderRequired: true,
      );
    }
    final safeLang = language.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final key = '${region.code}|$safeLang|${url.toString()}';
    final keyHash = crypto.sha256.convert(utf8.encode(key)).toString();
    final targetPath = p.join(imagesRoot, region.code, safeLang, '$keyHash.png');

    final existing = db.select(
      'SELECT sha256 FROM cached_images WHERE cache_key = ?;',
      [key],
    );
    if (existing.isNotEmpty) {
      final file = File(targetPath);
      if (file.existsSync() && file.lengthSync() > 0) {
        return CachedImageResolution(
          licenseScope: licenseScope,
          fromCache: true,
          localFilePath: targetPath,
        );
      }
    }

    if (!allowNetwork) {
      return CachedImageResolution(
        licenseScope: licenseScope,
        fromCache: false,
        placeholderRequired: true,
      );
    }

    Uint8List? bytes;
    try {
      bytes = await fetcher.fetchBytes(url);
    } catch (_) {
      bytes = null;
    }

    if (bytes == null || bytes.isEmpty) {
      return CachedImageResolution(
        licenseScope: licenseScope,
        fromCache: false,
        placeholderRequired: true,
      );
    }

    final file = File(targetPath);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes, flush: true);
    final sha256 = crypto.sha256.convert(bytes).toString();
    db.execute(
      '''
      INSERT INTO cached_images (
        cache_key, url, region, language, license_scope, sha256, byte_size, fetched_at_utc
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(cache_key) DO UPDATE SET
        sha256 = excluded.sha256,
        byte_size = excluded.byte_size,
        fetched_at_utc = excluded.fetched_at_utc;
      ''',
      [
        key,
        url.toString(),
        region.code,
        safeLang,
        licenseScope.code,
        sha256,
        bytes.length,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );

    return CachedImageResolution(
      licenseScope: licenseScope,
      fromCache: false,
      localFilePath: targetPath,
    );
  }
}
