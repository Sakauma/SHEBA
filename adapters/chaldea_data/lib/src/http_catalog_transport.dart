// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';
import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Standard Chaldea static dataset hosts (`Hosts0` in Chaldea `980ee5c`).
const String kChaldeaDataHostGlobal = 'https://data.chaldea.center';
const String kChaldeaDataHostCn = 'https://data-cn.chaldea.center';

/// Production HTTP transport for explicit manual catalog refresh.
///
/// Never invoked automatically during offline startup; maps network errors to
/// structured [ShebaFailureKind.externalSourceUnavailable].
final class HttpCatalogTransport implements CatalogTransportPort {
  HttpCatalogTransport({
    String? baseUrl,
    this.connectTimeout = const Duration(seconds: 10),
    this.receiveTimeout = const Duration(seconds: 30),
    this.maxShardBytes = 64 * 1024 * 1024,
  }) : _explicitBaseUrl = baseUrl;

  final String? _explicitBaseUrl;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final int maxShardBytes;

  String baseUrlFor(Region region) {
    if (_explicitBaseUrl != null && _explicitBaseUrl.isNotEmpty) {
      return _explicitBaseUrl;
    }
    return region == Region.cn ? kChaldeaDataHostCn : kChaldeaDataHostGlobal;
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) {
    final uri = Uri.parse('${baseUrlFor(region)}/version.json');
    return _getBytes(uri, label: 'version.json');
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) {
    final uri = Uri.parse('${baseUrlFor(region)}/${shard.filename}');
    return _getBytes(uri, label: shard.filename);
  }

  Future<Uint8List> _getBytes(Uri uri, {required String label}) async {
    final client = HttpClient()..connectionTimeout = connectTimeout;
    try {
      final request = await client.getUrl(uri).timeout(connectTimeout);
      final response = await request.close().timeout(receiveTimeout);
      if (response.statusCode != HttpStatus.ok) {
        throw ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: '无法获取上游游戏资料（HTTP ${response.statusCode}）',
          nextAction: '保留本地缓存，稍后手动重试',
          diagnosticDetail: 'http_status=${response.statusCode} file=$label',
          causeCode: 'catalog_http_status',
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(receiveTimeout)) {
        if (builder.length + chunk.length > maxShardBytes) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '上游资料分片体积超出允许上限，已中止下载',
            nextAction: '保留本地缓存并核查数据源',
            diagnosticDetail: 'max_bytes_exceeded file=$label',
            causeCode: 'catalog_shard_too_large',
          );
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on ShebaError {
      rethrow;
    } catch (error) {
      throw ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: '当前网络无法连接资料源，已保持本地缓存可用',
        nextAction: '检查网络后手动刷新',
        diagnosticDetail: 'catalog_fetch_failed: ${error.runtimeType}',
        causeCode: 'catalog_network_unavailable',
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// Offline-only transport used in strict offline tests or air-gapped mode.
final class OfflineCatalogTransport implements CatalogTransportPort {
  const OfflineCatalogTransport();

  @override
  Future<Uint8List> fetchManifestBytes(Region region) {
    return Future<Uint8List>.error(
      const ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: '当前处于离线状态，无法拉取最新资料',
        nextAction: '继续使用本地缓存或联网后手动刷新',
        causeCode: 'catalog_offline',
      ),
    );
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) =>
      fetchManifestBytes(region);
}
