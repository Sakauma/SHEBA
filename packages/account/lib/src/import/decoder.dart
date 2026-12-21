// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';

import 'models.dart';

/// Pure content-based capture decoder (`decode(bytes) -> SourceDocument`).
///
/// Never guesses server region or wire encoding from file extension, never
/// executes imported content, and rejects credentials, Chaldea personal
/// backups, partial network deltas, and resource-limit violations before
/// normalization.
final class CaptureDecoder {
  const CaptureDecoder._();

  static const Set<String> _forbiddenCredentialFilenames = <String>{
    'auth.json',
    'auth_full.json',
  };

  static const Set<String> _credentialRootKeys = <String>{
    'authkey',
    'auth_key',
    'session_key',
    'sessionkey',
    'secretkey',
    'access_token',
    'accesstoken',
    'refresh_token',
    'refreshtoken',
  };

  static const Set<String> _coreSnapshotTables = <String>{
    'userGame',
    'userSvt',
    'userSvtCollection',
    'userItem',
  };

  /// Decodes raw capture [bytes] into an unwrapped, limit-checked
  /// [SourceDocument] with zero database or disk side effects.
  static SourceDocument decode(
    Uint8List bytes, {
    ImportLimits limits = const ImportLimits(),
    String? sourceFileName,
  }) {
    if (sourceFileName != null && sourceFileName.trim().isNotEmpty) {
      final base = p.basename(sourceFileName.trim()).toLowerCase();
      if (_forbiddenCredentialFilenames.contains(base)) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '检测到凭据文件，已拒绝导入且未读取内容。',
          nextAction: '请选择完整的游戏登录数据导出文件，切勿导入凭据文件。',
          causeCode: 'import.credentials_rejected',
        );
      }
    }

    if (bytes.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '所选文件为空，无法解析账号快照。',
        nextAction: '请重新选择有效的登录导出文件。',
        causeCode: 'import.empty_input',
      );
    }
    if (bytes.length > limits.maxRawBytes) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件超出允许的大小上限，已中止解析。',
        nextAction: '请确认选择的是单个登录导出文件而非压缩归档或日志合集。',
        diagnosticDetail: 'rawBytes=${bytes.length}, limit=${limits.maxRawBytes}',
        causeCode: 'import.oversized_raw',
      );
    }

    final decompressed = _maybeDecompressBounded(bytes, limits.maxDecodedBytes);
    var payloadBytes = decompressed.bytes;
    final wasCompressed = decompressed.wasCompressed;

    var hadBom = false;
    if (payloadBytes.length >= 3 &&
        payloadBytes[0] == 0xef &&
        payloadBytes[1] == 0xbb &&
        payloadBytes[2] == 0xbf) {
      hadBom = true;
      payloadBytes = Uint8List.sublistView(payloadBytes, 3);
    }

    final String rawText;
    try {
      rawText = utf8.decode(payloadBytes, allowMalformed: false);
    } on FormatException {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '文件不是有效的 UTF-8 文本或受支持的压缩导出格式。',
        nextAction: '请确认导出文件完整且未被其他程序损坏。',
        causeCode: 'import.invalid_utf8',
      );
    }

    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件仅包含空白字符，无法解析。',
        causeCode: 'import.empty_input',
      );
    }

    final ImportWireFormat wireFormat;
    final String jsonText;
    final int decodedByteLength;

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      wireFormat = ImportWireFormat.plainJson;
      jsonText = trimmed;
      decodedByteLength = payloadBytes.length;
    } else {
      wireFormat = ImportWireFormat.base64Json;
      final decodedBytes = _decodeBase64Payload(trimmed, limits.maxDecodedBytes);
      decodedByteLength = decodedBytes.length;
      try {
        jsonText = utf8.decode(decodedBytes, allowMalformed: false).trim();
      } on FormatException {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'Base64 解码后的内容不是有效的 UTF-8 JSON。',
          nextAction: '请确认登录导出文件已完整落盘，未被截断。',
          causeCode: 'import.invalid_base64',
        );
      }
      if (!jsonText.startsWith('{') && !jsonText.startsWith('[')) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'Base64 解码结果不是 JSON 对象，无法作为账号快照解析。',
          causeCode: 'import.invalid_base64',
        );
      }
    }

    if (decodedByteLength > limits.maxDecodedBytes) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '解码后数据超出允许的长度上限，已中止解析。',
        diagnosticDetail:
            'decodedBytes=$decodedByteLength, limit=${limits.maxDecodedBytes}',
        causeCode: 'import.oversized_decoded',
      );
    }

    _assertJsonNestingDepth(jsonText, limits.maxJsonDepth);

    final Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件 JSON 语法不完整或已截断。',
        nextAction: '请重新导出完整文件后再试。',
        causeCode: 'import.malformed_json',
      );
    }

    var envelopePrefix = '';
    Object? rootObj = decoded;
    if (rootObj is List<Object?>) {
      if (rootObj.length != 1 || rootObj.first is! Map<Object?, Object?>) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '不支持多元素或空数组根节点，请单次导入一份完整快照。',
          causeCode: 'import.ambiguous_root_array',
        );
      }
      envelopePrefix = 'singleElementArray+';
      rootObj = rootObj.first;
    }

    if (rootObj is! Map<Object?, Object?>) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件根节点必须是 JSON 对象。',
        causeCode: 'import.invalid_root',
      );
    }
    final root = _toStringMap(rootObj);

    // 1. Reject credentials payloads (`auth.json` / `auth_full.json`) immediately.
    if (_looksLikeCredentialsPayload(root)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '检测到账号凭据数据结构，已拒绝导入且未保存任何内容。',
        nextAction: '请选择完整的游戏登录数据文件，切勿导入凭据文件。',
        causeCode: 'import.credentials_rejected',
      );
    }

    // 2. Reject Chaldea personal user backups explicitly.
    if (_looksLikeChaldeaPersonalBackup(root)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '不支持导入 Chaldea 个人数据备份文件。',
        nextAction: '账号数据请使用游戏登录抓包导出；单份配队与 BB 脚本请走各自独立入口。',
        causeCode: 'import.chaldea_backup_rejected',
      );
    }

    // 3. Reject server error envelopes (e.g. failed login response with no data).
    _assertNotServerErrorEnvelope(root);

    // 4. Unwrap `cache.replaced` / `mstData` / direct body; reject delta-only.
    DateTime? serverAtUtc;
    final String envelopeKind;
    final Map<String, Object?> body;

    final rawCache = root['cache'];
    if (rawCache is Map<Object?, Object?>) {
      final cache = _toStringMap(rawCache);
      final rawServerTime = cache['serverTime'];
      final serverSeconds = _asPositiveInt(rawServerTime);
      if (serverSeconds != null) {
        serverAtUtc = DateTime.fromMillisecondsSinceEpoch(
          serverSeconds * 1000,
          isUtc: true,
        );
      }
      final rawReplaced = cache['replaced'];
      if (rawReplaced is Map<Object?, Object?>) {
        body = _toStringMap(rawReplaced);
        _includeMissingLogin(body, cache);
        envelopeKind = '${envelopePrefix}cache.replaced';
      } else if (cache.containsKey('updated') || cache.containsKey('deleted')) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '检测到增量响应（仅含 updated/deleted）而非完整登录快照，已拒绝导入。',
          nextAction: '请选择包含完整 cache.replaced 数据的登录响应文件。',
          causeCode: 'import.partial_delta_rejected',
        );
      } else {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '登录响应缺少 cache.replaced 数据主体。',
          causeCode: 'import.missing_snapshot_body',
        );
      }
    } else if (root['mstData'] is Map<Object?, Object?>) {
      body = _toStringMap(root['mstData']! as Map<Object?, Object?>);
      envelopeKind = '${envelopePrefix}mstData';
    } else {
      body = root;
      envelopeKind = '${envelopePrefix}direct';
    }

    // 5. Require at least one core FGO account table.
    final hasCoreTable = _coreSnapshotTables.any(body.containsKey);
    if (!hasCoreTable) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '未在文件中找到有效的账号数据表（缺少 userGame/userSvt/userSvtCollection/userItem）。',
        nextAction: '请确认导入的是完整的 FGO 登录导出文件。',
        causeCode: 'import.missing_core_tables',
      );
    }

    // 6. Enforce per-table record cap before normalization.
    for (final entry in body.entries) {
      final value = entry.value;
      if (value is List<Object?> && value.length > limits.maxRecordsPerTable) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '数据表「${entry.key}」记录数超出安全上限，已中止解析。',
          diagnosticDetail:
              'table=${entry.key}, rows=${value.length}, limit=${limits.maxRecordsPerTable}',
          causeCode: 'import.table_limit_exceeded',
        );
      }
    }

    final hint = _inferRegionAndChannel(root: root, body: body);

    return SourceDocument(
      wireFormat: wireFormat,
      hadBom: hadBom,
      wasCompressed: wasCompressed,
      envelopeKind: envelopeKind,
      rawByteLength: bytes.length,
      decodedByteLength: decodedByteLength,
      serverAtUtc: serverAtUtc,
      body: body,
      inferredRegion: hint.region,
      inferredChannel: hint.channel,
      unsupportedRegionCode: hint.unsupportedCode,
    );
  }

  static ({Uint8List bytes, bool wasCompressed}) _maybeDecompressBounded(
    Uint8List raw,
    int maxDecodedBytes,
  ) {
    final isGzip = raw.length >= 2 && raw[0] == 0x1f && raw[1] == 0x8b;
    final isZlib = raw.length >= 2 &&
        raw[0] == 0x78 &&
        (raw[1] == 0x01 || raw[1] == 0x5e || raw[1] == 0x9c || raw[1] == 0xda);
    if (!isGzip && !isZlib) {
      return (bytes: raw, wasCompressed: false);
    }

    try {
      final codec = isGzip ? gzip : ZLibCodec(raw: false);
      final out = BytesBuilder(copy: false);
      final sink = _BoundedByteSink(out, maxDecodedBytes);
      final decoderSink = codec.decoder.startChunkedConversion(sink);
      const chunkSize = 16 * 1024;
      for (var offset = 0; offset < raw.length; offset += chunkSize) {
        final end = offset + chunkSize < raw.length
            ? offset + chunkSize
            : raw.length;
        decoderSink.add(Uint8List.sublistView(raw, offset, end));
      }
      decoderSink.close();
      return (bytes: out.takeBytes(), wasCompressed: true);
    } on _DecodedSizeLimitExceeded {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '压缩导出文件解压后超出安全大小上限，已中止解析。',
        diagnosticDetail: 'limit=$maxDecodedBytes',
        causeCode: 'import.oversized_decoded',
      );
    } catch (_) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '压缩导出文件已损坏或截断，无法解压。',
        nextAction: '请重新导出完整的账号数据文件。',
        causeCode: 'import.corrupt_compressed_stream',
      );
    }
  }

  // Some CN exports have a snapshot plus a single per-user login update.
  // Never treat a delta as a snapshot or merge unrelated updated tables.
  static void _includeMissingLogin(
    Map<String, Object?> body,
    Map<String, Object?> cache,
  ) {
    if (body.containsKey('userLogin')) return;
    final deleted = cache['deleted'];
    if (deleted is Map && deleted.containsKey('userLogin')) return;
    final updated = cache['updated'];
    if (updated is! Map) return;
    final records = updated['userLogin'];
    if (records is! List || records.length != 1) return;
    final login = records.single;
    final games = body['userGame'];
    if (login is! Map || games is! List || games.length != 1) return;
    final game = games.single;
    if (game is! Map) return;
    final id = login['userId']?.toString().trim();
    if (id == null || id.isEmpty || id == '0') return;
    if (id != game['userId']?.toString().trim()) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '登录记录与快照账号不一致。',
        causeCode: 'import.mixed_accounts_rejected',
      );
    }
    body['userLogin'] = [
      <String, Object?>{
        for (final field in const [
          'userId', 'totalLoginCount', 'seqLoginCount', 'lastLoginAt',
        ])
          if (login.containsKey(field)) field: login[field],
      },
    ];
  }

  // Whole-string repeated matches exhaust the Dart regexp stack on large
  // snapshots. Check the alphabet and trailing padding with bounded state.
  static bool _hasBase64Alphabet(String text) {
    var end = text.length;
    while (end > 0 && text.codeUnitAt(end - 1) == 61) {
      end--;
      if (text.length - end > 2) return false;
    }
    if (end == 0) return false;
    for (var i = 0; i < end; i++) {
      final c = text.codeUnitAt(i);
      if ((c >= 65 && c <= 90) ||
          (c >= 97 && c <= 122) ||
          (c >= 48 && c <= 57) ||
          c == 43 ||
          c == 47) {
        continue;
      }
      return false;
    }
    return true;
  }

  static Uint8List _decodeBase64Payload(String trimmed, int maxDecodedBytes) {
    final String urlDecoded;
    try {
      urlDecoded =
          trimmed.contains('%') ? Uri.decodeComponent(trimmed) : trimmed;
    } on ArgumentError {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件的 URL 编码格式损坏，无法解码。',
        causeCode: 'import.invalid_base64',
      );
    }

    final compact = urlDecoded
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');

    if (compact.isEmpty ||
        compact.length % 4 == 1 ||
        !_hasBase64Alphabet(compact)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '无法识别的文件格式：既非明文 JSON，也非合法 Base64 编码内容。',
        nextAction: '请选择完整的 FGO 登录响应导出文件。',
        causeCode: 'import.invalid_base64',
      );
    }

    final padded = compact.length % 4 == 0
        ? compact
        : compact.padRight(compact.length + (4 - compact.length % 4), '=');

    final estimatedBytes = (padded.length * 3) ~/ 4;
    if (estimatedBytes > maxDecodedBytes + 4) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Base64 解码体积超出安全上限，已中止解析。',
        diagnosticDetail: 'estimatedBytes=$estimatedBytes, limit=$maxDecodedBytes',
        causeCode: 'import.oversized_decoded',
      );
    }

    try {
      return base64Decode(padded);
    } on FormatException {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Base64 载荷已损坏或截断，无法解码。',
        nextAction: '请确认导出文件已完整保存后重试。',
        causeCode: 'import.invalid_base64',
      );
    }
  }

  static void _assertJsonNestingDepth(String jsonText, int maxDepth) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = 0; i < jsonText.length; i++) {
      final code = jsonText.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (code == 0x5c) {
          escaped = true;
        } else if (code == 0x22) {
          inString = false;
        }
        continue;
      }
      if (code == 0x22) {
        inString = true;
      } else if (code == 0x7b || code == 0x5b) {
        depth++;
        if (depth > maxDepth) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: 'JSON 嵌套深度超出安全限制（最大 $maxDepth 层），已拒绝解析。',
            causeCode: 'import.nesting_depth_exceeded',
          );
        }
      } else if (code == 0x7d || code == 0x5d) {
        if (depth > 0) {
          depth--;
        }
      }
    }
  }

  static bool _looksLikeCredentialsPayload(Map<String, Object?> root) {
    for (final key in root.keys) {
      if (_credentialRootKeys.contains(key.toLowerCase())) {
        return true;
      }
    }
    final authObj = root['auth'];
    if (authObj is Map<Object?, Object?>) {
      if (root['request'] is Map<Object?, Object?>) {
        return true;
      }
      for (final key in authObj.keys) {
        if (_credentialRootKeys.contains('$key'.toLowerCase())) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _looksLikeChaldeaPersonalBackup(Map<String, Object?> root) {
    // Do not confuse genuine login captures that carry `cache.replaced` or `userGame`.
    if (root.containsKey('cache') || root.containsKey('userGame')) {
      return false;
    }
    // Chaldea `UserData` root format (`chaldea/lib/models/userdata/userdata.dart`).
    if (root['users'] is List<Object?> &&
        (root['version'] is num ||
            root.containsKey('curUserKey') ||
            root.containsKey('itemAbundantValue') ||
            root.containsKey('svtAscensionIcon') ||
            root.containsKey('customSvtIcon'))) {
      return true;
    }
    // Chaldea single-user exported object signature.
    final hasChaldeaUserMap = root['servants'] is Map<Object?, Object?> &&
        root['items'] is Map<Object?, Object?>;
    if (hasChaldeaUserMap &&
        (root.containsKey('dupServantMapping') ||
            root.containsKey('mysticCodes') ||
            root.containsKey('craftEssences') ||
            root.containsKey('sqPlans') ||
            root.containsKey('plannedEvents'))) {
      return true;
    }
    return false;
  }

  static void _assertNotServerErrorEnvelope(Map<String, Object?> root) {
    final responses = root['response'];
    if (responses is! List<Object?> || responses.isEmpty) {
      return;
    }
    var hasAnySuccess = false;
    var hasExplicitFail = false;
    for (final entry in responses) {
      if (entry is! Map<Object?, Object?>) {
        continue;
      }
      final resCode = entry['resCode']?.toString();
      if (resCode == '00' || resCode == '0') {
        hasAnySuccess = true;
      } else if (entry['fail'] != null || resCode != null) {
        hasExplicitFail = true;
      }
    }
    if (!hasAnySuccess && hasExplicitFail) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导入文件记录的是失败的服务器响应，不包含有效账号快照。',
        nextAction: '请登录成功进入主界面后再导出数据。',
        causeCode: 'import.server_error_response',
      );
    }
  }

  static ({Region? region, AccountChannel? channel, String? unsupportedCode})
      _inferRegionAndChannel({
    required Map<String, Object?> root,
    required Map<String, Object?> body,
  }) {
    if (body.containsKey('globalUser')) {
      return (region: null, channel: null, unsupportedCode: 'NA');
    }

    final userGames = body['userGame'];
    final firstUserGame =
        userGames is List<Object?> &&
                userGames.isNotEmpty &&
                userGames.first is Map<Object?, Object?>
            ? _toStringMap(userGames.first! as Map<Object?, Object?>)
            : null;

    final mstTotalLogins = <Object?>[
      if (body['mstTotalLogin'] is List<Object?>)
        ...(body['mstTotalLogin']! as List<Object?>),
      if (root['cache'] is Map<Object?, Object?> &&
          (root['cache']! as Map<Object?, Object?>)['updated']
              is Map<Object?, Object?> &&
          ((root['cache']! as Map<Object?, Object?>)['updated']!
                  as Map<Object?, Object?>)['mstTotalLogin']
              is List<Object?>)
        ...(((root['cache']! as Map<Object?, Object?>)['updated']!
            as Map<Object?, Object?>)['mstTotalLogin']! as List<Object?>),
    ];

    if (firstUserGame != null && firstUserGame.containsKey('appuid')) {
      for (final entry in mstTotalLogins) {
        if (entry is Map<Object?, Object?>) {
          final script = entry['script']?.toString() ?? '';
          if (script.contains('fate-go.com.tw')) {
            return (region: null, channel: null, unsupportedCode: 'TW');
          }
        }
      }
      final rkChannel = _asPositiveInt(firstUserGame['rkchannel']);
      final inferredChannel = switch (rkChannel) {
        996 => AccountChannel.bilibiliIos,
        24 => AccountChannel.bilibiliAndroid,
        _ => AccountChannel.unknown,
      };
      return (
        region: Region.cn,
        channel: inferredChannel,
        unsupportedCode: null,
      );
    }

    for (final entry in mstTotalLogins) {
      if (entry is Map<Object?, Object?>) {
        final script = entry['script']?.toString() ?? '';
        if (script.contains('netmarble.com')) {
          return (region: null, channel: null, unsupportedCode: 'KR');
        }
        if (script.contains('biligame.net')) {
          return (
            region: Region.cn,
            channel: AccountChannel.unknown,
            unsupportedCode: null,
          );
        }
      }
    }

    if (firstUserGame != null && !firstUserGame.containsKey('appuid')) {
      // Only treat as JP hint when `userGame` carries JP-only fields or no CN markers;
      // keep channel unconfirmed if caller did not confirm region/channel.
      final hasJpField = firstUserGame.containsKey('carryOverActPoint') ||
          firstUserGame.containsKey('pushUserSvtId') ||
          firstUserGame.containsKey('stoneVerifiAt');
      if (hasJpField) {
        return (
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          unsupportedCode: null,
        );
      }
    }

    return (region: null, channel: null, unsupportedCode: null);
  }

  static Map<String, Object?> _toStringMap(Map<Object?, Object?> raw) {
    return <String, Object?>{
      for (final entry in raw.entries) '${entry.key}': entry.value,
    };
  }

  static int? _asPositiveInt(Object? raw) {
    if (raw is int && raw > 0) {
      return raw;
    }
    if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && parsed > 0) {
        return parsed;
      }
    }
    return null;
  }
}

final class _DecodedSizeLimitExceeded implements Exception {
  const _DecodedSizeLimitExceeded();
}

final class _BoundedByteSink implements Sink<List<int>> {
  _BoundedByteSink(this._builder, this._maxBytes);

  final BytesBuilder _builder;
  final int _maxBytes;
  int _total = 0;

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > _maxBytes) {
      throw const _DecodedSizeLimitExceeded();
    }
    _builder.add(data);
  }

  @override
  void close() {}
}
