// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';

import '../scenario.dart';
import '../timeline/timeline_models.dart';

/// Input encoding recognized by [BattleShareParser].
enum SharedTeamFormat {
  rawJson('raw_json', '本地 JSON'),
  longUrl('long_url', '分享长链接'),
  gPrefix('g_prefix', 'G 前缀压缩文本'),
  legacyH4s('legacy_h4s', '旧版 H4s 分享');

  const SharedTeamFormat(this.code, this.label);

  final String code;
  final String label;
}

/// Compatibility classification for imported shared teams (`03-MODULES.md` P6.01).
enum SharedTeamCompatibility {
  supported('supported', '已兼容'),
  unknownVersion('unknown_version', '未知版本（保留原件待复核）');

  const SharedTeamCompatibility(this.code, this.label);

  final String code;
  final String label;
}

/// Immutable imported shared-team record preserving raw JSON, extra keys,
/// schema version, and raw SHA-256 content fingerprint.
final class SharedTeamRecord {
  SharedTeamRecord({
    required this.recordId,
    required this.sourceFormat,
    required this.contentFingerprint,
    required this.compatibility,
    required this.name,
    required List<BattleFormationSlot> formation,
    required List<Map<String, Object?>> actions,
    required List<String> actionIds,
    required Map<String, Object?> rawPayload,
    this.schemaVersion,
    this.appBuild,
    this.region,
    this.questId,
    this.phase = 1,
    this.mysticCodeId,
    this.mysticCodeLevel = 10,
    this.hasOrderChange = false,
    this.turnCount = 0,
    Map<String, Object?>? delegateData,
    List<String> unknownKeys = const <String>[],
    List<String> tags = const <String>[],
  })  : formation = List<BattleFormationSlot>.unmodifiable(
          <BattleFormationSlot>[
            for (final BattleFormationSlot s in formation) s.deepClone(),
          ],
        ),
        actions = List<Map<String, Object?>>.unmodifiable(
          <Map<String, Object?>>[
            for (final Map<String, Object?> a in actions) _freezeJsonMap(a),
          ],
        ),
        actionIds = List<String>.unmodifiable(actionIds),
        delegateData =
            delegateData == null ? null : _freezeJsonMap(delegateData),
        rawPayload = _freezeJsonMap(rawPayload),
        unknownKeys = List<String>.unmodifiable(unknownKeys),
        tags = List<String>.unmodifiable(tags);

  final String recordId;
  final SharedTeamFormat sourceFormat;
  final String contentFingerprint;
  final SharedTeamCompatibility compatibility;
  final String name;
  final int? schemaVersion;
  final int? appBuild;
  final Region? region;
  final DecimalId? questId;
  final int phase;
  final DecimalId? mysticCodeId;
  final int mysticCodeLevel;
  final bool hasOrderChange;
  final int turnCount;
  final List<BattleFormationSlot> formation;
  final List<Map<String, Object?>> actions;
  final List<String> actionIds;
  final Map<String, Object?>? delegateData;
  final Map<String, Object?> rawPayload;
  final List<String> unknownKeys;
  final List<String> tags;

  bool get hasActions => actions.isNotEmpty;
  bool get hasSupport => formation.any((BattleFormationSlot s) => s.isSupport);

  /// Projects this immutable original share into a brand-new local editable
  /// [BattleScenario] + [BattleTimeline] copy without ever mutating this record.
  ({BattleScenario scenario, BattleTimeline timeline}) copyToEditableDraft({
    required String newTimelineId,
    required Region fallbackRegion,
    String dataVersion = 'shared-import',
    Map<int, String> servantNamesBySlot = const <int, String>{},
  }) {
    final Region resolvedRegion = region ?? fallbackRegion;
    final BattleScenario scenario = BattleScenario(
      scenarioId: 'draft_$newTimelineId',
      region: resolvedRegion,
      questId: questId ?? DecimalId('0'),
      phase: phase > 0 ? phase : 1,
      enemyHash: 'share_${contentFingerprint.substring(0, 12)}',
      dataVersion: dataVersion,
      templateRevision: 1,
      formation: formation,
      mysticCodeId: mysticCodeId,
      mysticCodeLevel: mysticCodeLevel,
      actions: actions,
      actionIds: actionIds,
      delegateData: delegateData,
      rawEnginePayload: rawPayload,
    );
    final BattleTimeline timeline = BattleTimeline.fromScenario(
      scenario,
      timelineId: newTimelineId,
      servantNamesBySlot: servantNamesBySlot,
    );
    return (scenario: scenario, timeline: timeline);
  }
}

/// Bounded, strictly offline BattleShare parser (`03-MODULES.md` § P6.01 #1).
///
/// Supports:
/// - Local JSON (`{...}`)
/// - Long URLs with `?data=...` or `#...?data=...` (no network/redirects)
/// - `G`-prefixed gzip+base64 payloads
/// - Legacy `H4s` gzip+base64 payloads
///
/// Enforces byte, decompressed size, JSON nesting depth, and action count caps.
final class BattleShareParser {
  const BattleShareParser({
    this.maxInputBytes = 512 * 1024,
    this.maxDecodedBytes = 2 * 1024 * 1024,
    this.maxJsonDepth = 32,
    this.maxActions = 256,
  });

  static const int kMaxSupportedSchemaVersion = 1;

  static const Set<String> _knownTopLevelKeys = <String>{
    'schemaVersion',
    'version',
    'appBuild',
    'name',
    'title',
    'region',
    'server',
    'questId',
    'phase',
    'team',
    'formation',
    'actions',
    'actionIds',
    'delegate',
    'mysticCodeId',
    'mysticCodeLevel',
    'tags',
    'scenarioId',
    'dataVersion',
    'synthetic',
    'isMasterFemale',
    'gameData',
  };

  final int maxInputBytes;
  final int maxDecodedBytes;
  final int maxJsonDepth;
  final int maxActions;

  /// Parses raw share input into an immutable [SharedTeamRecord].
  SharedTeamRecord parse(
    String rawInput, {
    String? recordId,
  }) {
    final String trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享内容为空',
        nextAction: '请粘贴本地 JSON、长链接、G 前缀或 H4s 分享文本',
        causeCode: 'share_empty_input',
      );
    }

    final List<int> rawInputBytes = utf8.encode(trimmed);
    if (rawInputBytes.length > maxInputBytes) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享输入超出安全体积上限（${rawInputBytes.length} > $maxInputBytes 字节）',
        nextAction: '请确认输入为单条合法配队分享，而非完整备份或异常大文件',
        causeCode: 'share_input_too_large',
      );
    }

    final ({SharedTeamFormat format, String jsonText}) decoded =
        _extractAndDecode(trimmed);
    final Uint8List canonicalBytes = Uint8List.fromList(
      utf8.encode(decoded.jsonText),
    );
    final String fingerprint = _sha256Hex(canonicalBytes);

    final Object? parsed;
    try {
      parsed = jsonDecode(decoded.jsonText);
    } on FormatException catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享内容不是合法 JSON',
        nextAction: '请检查链接或文本是否截断后重试',
        diagnosticDetail: e.message,
        causeCode: 'share_invalid_json',
      );
    }

    if (parsed is! Map<Object?, Object?>) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享根节点必须为 JSON 对象',
        nextAction: '请确认输入为 BattleShare 配队记录',
        causeCode: 'share_root_not_object',
      );
    }

    _enforceJsonDepth(parsed, 1);

    final Map<String, Object?> root = Map<String, Object?>.from(parsed);
    final List<String> unknownKeys = <String>[
      for (final String k in root.keys)
        if (!_knownTopLevelKeys.contains(k)) k,
    ]..sort();

    final int? schemaVersion =
        (root['schemaVersion'] as num?)?.toInt() ??
            (root['version'] as num?)?.toInt();
    final int? appBuild = (root['appBuild'] as num?)?.toInt();
    final SharedTeamCompatibility compatibility =
        (schemaVersion != null && schemaVersion > kMaxSupportedSchemaVersion)
            ? SharedTeamCompatibility.unknownVersion
            : SharedTeamCompatibility.supported;

    // Upstream JSON uses `team` while Dart uses `formation`. Accept both!
    final Object? formationNode = root['formation'] ?? root['team'];
    final ({
      List<BattleFormationSlot> slots,
      DecimalId? mysticCodeId,
      int mysticCodeLevel,
      String? teamName,
    }) formationParsed = _parseFormation(formationNode);

    final List<Map<String, Object?>> actions = _parseActions(root['actions']);
    if (actions.length > maxActions) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享动作数量超过安全上限（${actions.length} > $maxActions）',
        nextAction: '请精简异常冗长的回放记录后再导入',
        causeCode: 'share_too_many_actions',
      );
    }

    final List<String> actionIds = <String>[
      if (root['actionIds'] is List<Object?>)
        for (final Object? id in root['actionIds']! as List<Object?>) '$id'
      else
        for (int i = 0; i < actions.length; i++) 'sh_act_$i',
    ];

    final Map<String, Object?>? delegateData =
        root['delegate'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                root['delegate']! as Map<Object?, Object?>,
              )
            : null;

    final int turnCount = actions
        .where((Map<String, Object?> a) => a['type'] == 'attack')
        .length;
    final bool hasOrderChange = _detectOrderChange(actions, delegateData);

    final String name = (root['name'] as String?) ??
        (root['title'] as String?) ??
        formationParsed.teamName ??
        '未命名共享配队';

    final Region? region = _parseRegion(root['region'] ?? root['server']);
    final DecimalId? questId = _parseDecimalId(root['questId']);
    final int phase = (root['phase'] as num?)?.toInt() ?? 1;
    final DecimalId? mcId =
        _parseDecimalId(root['mysticCodeId']) ?? formationParsed.mysticCodeId;
    final int mcLevel = (root['mysticCodeLevel'] as num?)?.toInt() ??
        formationParsed.mysticCodeLevel;
    final List<String> tags = <String>[
      if (root['tags'] is List<Object?>)
        for (final Object? t in root['tags']! as List<Object?>) '$t',
    ];

    return SharedTeamRecord(
      recordId: recordId ?? 'share_${fingerprint.substring(0, 12)}',
      sourceFormat: decoded.format,
      contentFingerprint: fingerprint,
      compatibility: compatibility,
      name: name,
      schemaVersion: schemaVersion,
      appBuild: appBuild,
      region: region,
      questId: questId,
      phase: phase > 0 ? phase : 1,
      mysticCodeId: mcId,
      mysticCodeLevel: mcLevel,
      hasOrderChange: hasOrderChange,
      turnCount: turnCount,
      formation: formationParsed.slots,
      actions: actions,
      actionIds: actionIds,
      delegateData: delegateData,
      rawPayload: root,
      unknownKeys: unknownKeys,
      tags: tags,
    );
  }

  /// Helper for tests and share export: encodes a JSON string as `G`-prefixed
  /// gzip+url-safe-base64 or legacy `H4s` gzip+base64.
  static String encodeCompressedShare(
    String jsonText, {
    required bool gPrefix,
  }) {
    final List<int> gz = gzip.encode(utf8.encode(jsonText));
    if (gPrefix) {
      return 'G${base64Url.encode(gz)}';
    }
    return base64.encode(gz);
  }

  ({SharedTeamFormat format, String jsonText}) _extractAndDecode(String input) {
    if (input.startsWith('{')) {
      return (format: SharedTeamFormat.rawJson, jsonText: input);
    }

    // Check for long URL containing `data=` parameter (query or fragment).
    final RegExpMatch? dataParam =
        RegExp(r'(?:[?&#])data=([^&#\s]+)').firstMatch(input);
    if (dataParam != null) {
      final String encodedParam = Uri.decodeComponent(dataParam.group(1)!);
      final String jsonText = _decodeEncodedToken(encodedParam);
      return (format: SharedTeamFormat.longUrl, jsonText: jsonText);
    }

    // Check for standalone or embedded `G...` or `H4s...` token.
    final RegExpMatch? gMatch =
        RegExp(r'(?:^|\s)(G[A-Za-z0-9\-_=+]{12,})(?:\s|$)').firstMatch(input);
    if (gMatch != null) {
      final String jsonText = _decodeGzipBase64(gMatch.group(1)!.substring(1));
      return (format: SharedTeamFormat.gPrefix, jsonText: jsonText);
    }

    final RegExpMatch? h4sMatch =
        RegExp(r'(?:^|\s)(H4s[A-Za-z0-9\-_=+/]{8,})(?:\s|$)').firstMatch(input);
    if (h4sMatch != null) {
      final String jsonText = _decodeGzipBase64(h4sMatch.group(1)!);
      return (format: SharedTeamFormat.legacyH4s, jsonText: jsonText);
    }

    throw const ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: '无法识别分享格式',
      nextAction: '请提供本地 JSON、含 data 参数的长链接、G 前缀文本或旧版 H4s 编码',
      causeCode: 'share_unrecognized_format',
    );
  }

  String _decodeEncodedToken(String token) {
    if (token.startsWith('{')) return token;
    if (token.startsWith('G')) return _decodeGzipBase64(token.substring(1));
    if (token.startsWith('H4s')) return _decodeGzipBase64(token);
    return _decodeGzipBase64(token);
  }

  String _decodeGzipBase64(String b64) {
    final String normalized = base64.normalize(
      b64.replaceAll('-', '+').replaceAll('_', '/'),
    );
    final Uint8List compressed;
    try {
      compressed = base64.decode(normalized);
    } on FormatException catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享 Base64 编码损坏',
        nextAction: '请确认复制了完整的分享文本后重试',
        diagnosticDetail: e.message,
        causeCode: 'share_invalid_base64',
      );
    }

    final List<int> decompressed = _boundedGunzip(compressed);
    try {
      return utf8.decode(decompressed, allowMalformed: false);
    } on FormatException catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '解压后内容不是合法 UTF-8 文本',
        nextAction: '请确认分享文本未受损',
        diagnosticDetail: e.message,
        causeCode: 'share_invalid_utf8',
      );
    }
  }

  List<int> _boundedGunzip(Uint8List compressed) {
    final BytesBuilder out = BytesBuilder(copy: false);
    final Sink<List<int>> sink = _BoundedBytesSink(
      builder: out,
      maxBytes: maxDecodedBytes,
    );
    try {
      final ByteConversionSink gzipSink = gzip.decoder.startChunkedConversion(
        sink,
      );
      const int chunkSize = 4096;
      for (int offset = 0; offset < compressed.length; offset += chunkSize) {
        final int end = math.min(offset + chunkSize, compressed.length);
        gzipSink.add(compressed.sublist(offset, end));
      }
      gzipSink.close();
    } on ShebaError {
      rethrow;
    } catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享 gzip 解压失败',
        nextAction: '请确认分享内容未被截断或篡改',
        diagnosticDetail: '$e',
        causeCode: 'share_invalid_gzip',
      );
    }
    return out.takeBytes();
  }

  void _enforceJsonDepth(Object? node, int depth) {
    if (depth > maxJsonDepth) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享 JSON 嵌套深度超过安全上限（>$maxJsonDepth）',
        nextAction: '已拒绝畸形嵌套数据',
        causeCode: 'share_json_too_deep',
      );
    }
    if (node is Map<Object?, Object?>) {
      for (final Object? v in node.values) {
        _enforceJsonDepth(v, depth + 1);
      }
    } else if (node is List<Object?>) {
      for (final Object? v in node) {
        _enforceJsonDepth(v, depth + 1);
      }
    }
  }

  ({
    List<BattleFormationSlot> slots,
    DecimalId? mysticCodeId,
    int mysticCodeLevel,
    String? teamName,
  }) _parseFormation(Object? node) {
    if (node is! Map<Object?, Object?>) {
      return (
        slots: const <BattleFormationSlot>[],
        mysticCodeId: null,
        mysticCodeLevel: 10,
        teamName: null,
      );
    }
    final Map<String, Object?> f = Map<String, Object?>.from(node);
    final List<BattleFormationSlot> slots = <BattleFormationSlot>[];

    void addSlotList(Object? rawList, int baseIndex) {
      if (rawList is! List<Object?>) return;
      for (int i = 0; i < rawList.length && baseIndex + i <= 5; i++) {
        final Object? item = rawList[i];
        if (item is! Map<Object?, Object?>) continue;
        final Map<String, Object?> s = Map<String, Object?>.from(item);
        final DecimalId? svtId = _parseDecimalId(s['svtId'] ?? s['servantId']);
        final int lv = (s['lv'] as num?)?.toInt() ??
            (s['level'] as num?)?.toInt() ??
            90;
        final int npLv = (s['tdLv'] as num?)?.toInt() ??
            (s['npLevel'] as num?)?.toInt() ??
            1;
        final List<int> skillLvs = _parseIntList(
          s['skillLvs'] ?? s['skillLevels'],
          fallback: const <int>[10, 10, 10],
        );
        final List<int> appendLvs = _parseIntList(
          s['appendLvs'] ?? s['appendSkillLevels'],
          fallback: const <int>[0, 0, 0],
        );
        DecimalId? ceId = _parseDecimalId(s['ceId']);
        int ceLv = (s['ceLevel'] as num?)?.toInt() ?? 100;
        if (ceId == null && s['equip1'] is Map<Object?, Object?>) {
          final Map<String, Object?> eq =
              Map<String, Object?>.from(s['equip1']! as Map<Object?, Object?>);
          ceId = _parseDecimalId(eq['id']);
          ceLv = (eq['lv'] as num?)?.toInt() ?? 100;
        }
        final bool isSupport = (s['isSupport'] as bool?) ??
            ((s['supportType'] is String) &&
                (s['supportType']! as String) != 'none');
        slots.add(
          BattleFormationSlot(
            slotIndex: baseIndex + i,
            servantId: svtId,
            level: lv > 0 ? lv : 90,
            npLevel: npLv > 0 ? npLv : 1,
            skillLevels: skillLvs,
            appendSkillLevels: appendLvs,
            ceId: ceId,
            ceLevel: ceLv,
            isSupport: isSupport,
          ),
        );
      }
    }

    if (f['slots'] is List<Object?>) {
      addSlotList(f['slots'], 0);
    } else {
      addSlotList(f['onFieldSvts'], 0);
      addSlotList(f['backupSvts'], 3);
    }

    DecimalId? mcId;
    int mcLv = 10;
    if (f['mysticCode'] is Map<Object?, Object?>) {
      final Map<String, Object?> mc =
          Map<String, Object?>.from(f['mysticCode']! as Map<Object?, Object?>);
      mcId = _parseDecimalId(mc['mysticCodeId'] ?? mc['id']);
      mcLv = (mc['level'] as num?)?.toInt() ?? 10;
    }

    return (
      slots: slots,
      mysticCodeId: mcId,
      mysticCodeLevel: mcLv,
      teamName: f['name'] as String?,
    );
  }

  List<Map<String, Object?>> _parseActions(Object? raw) {
    if (raw is! List<Object?>) return const <Map<String, Object?>>[];
    final List<Map<String, Object?>> out = <Map<String, Object?>>[];
    for (final Object? item in raw) {
      if (item is Map<Object?, Object?>) {
        out.add(Map<String, Object?>.from(item));
      }
    }
    return out;
  }

  bool _detectOrderChange(
    List<Map<String, Object?>> actions,
    Map<String, Object?>? delegateData,
  ) {
    final Object? rep = delegateData?['replaceMemberIndexes'];
    if (rep is List<Object?> && rep.isNotEmpty) return true;
    for (final Map<String, Object?> a in actions) {
      if (a['type'] == 'skill' && a['svt'] == null && a['skill'] == 2) {
        return true;
      }
    }
    return false;
  }

  Region? _parseRegion(Object? raw) {
    if (raw is! String) return null;
    final String lower = raw.trim().toLowerCase();
    if (lower == 'cn' || lower == 'ch' || lower == 'zh') return Region.cn;
    if (lower == 'jp') return Region.jp;
    return null;
  }

  DecimalId? _parseDecimalId(Object? raw) {
    if (raw is int && raw > 0) return DecimalId('$raw');
    if (raw is num && raw.toInt() > 0) return DecimalId('${raw.toInt()}');
    if (raw is String && RegExp(r'^\d+$').hasMatch(raw.trim())) {
      return DecimalId(raw.trim());
    }
    return null;
  }

  List<int> _parseIntList(Object? raw, {required List<int> fallback}) {
    if (raw is! List<Object?> || raw.isEmpty) return fallback;
    return <int>[
      for (final Object? v in raw) v is num ? v.toInt() : 0,
    ];
  }
}

final class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink({required this.builder, required this.maxBytes});

  final BytesBuilder builder;
  final int maxBytes;
  int _total = 0;

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > maxBytes) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分享解压后体积超出安全上限（>$maxBytes 字节）',
        nextAction: '已拦截异常压缩包或解压炸弹',
        causeCode: 'share_zip_bomb_rejected',
      );
    }
    builder.add(data);
  }

  @override
  void close() {}
}

Map<String, Object?> _freezeJsonMap(Map<String, Object?> src) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<String, Object?> e in src.entries)
        e.key: _freezeJsonVal(e.value),
    });

Object? _freezeJsonVal(Object? v) {
  if (v is Map<Object?, Object?>) {
    return Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<Object?, Object?> e in v.entries)
        '${e.key}': _freezeJsonVal(e.value),
    });
  }
  if (v is List<Object?>) {
    return List<Object?>.unmodifiable(
      <Object?>[for (final Object? item in v) _freezeJsonVal(item)],
    );
  }
  return v;
}

/// Pure-Dart FIPS 180-4 SHA-256 computing round constants dynamically from
/// primes via `dart:math` (zero external pub deps).
String _sha256Hex(Uint8List data) {
  final List<int> primes = _firstPrimes(64);
  final Uint32List k = Uint32List(64);
  for (int i = 0; i < 64; i++) {
    final double cbrt = math.pow(primes[i], 1.0 / 3.0).toDouble();
    k[i] = ((cbrt - cbrt.floor()) * 4294967296.0).floor() & 0xFFFFFFFF;
  }
  final Uint32List h = Uint32List(8);
  for (int i = 0; i < 8; i++) {
    final double rt = math.sqrt(primes[i]);
    h[i] = ((rt - rt.floor()) * 4294967296.0).floor() & 0xFFFFFFFF;
  }

  final int bitLen = data.length * 8;
  final int padLen = ((56 - (data.length + 1) % 64) + 64) % 64;
  final Uint8List msg = Uint8List(data.length + 1 + padLen + 8);
  msg.setAll(0, data);
  msg[data.length] = 0x80;
  final ByteData bd = ByteData.view(msg.buffer);
  bd.setUint32(msg.length - 8, (bitLen ~/ 4294967296) & 0xFFFFFFFF);
  bd.setUint32(msg.length - 4, bitLen & 0xFFFFFFFF);

  int rotr(int x, int n) => ((x >>> n) | ((x << (32 - n)) & 0xFFFFFFFF)) & 0xFFFFFFFF;

  final Uint32List w = Uint32List(64);
  for (int chunk = 0; chunk < msg.length; chunk += 64) {
    for (int i = 0; i < 16; i++) {
      w[i] = bd.getUint32(chunk + i * 4);
    }
    for (int i = 16; i < 64; i++) {
      final int s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final int s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }
    int a = h[0], b = h[1], c = h[2], d = h[3];
    int e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; i++) {
      final int s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final int ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final int t1 = (hh + s1 + ch + k[i] + w[i]) & 0xFFFFFFFF;
      final int s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final int maj = (a & b) ^ (a & c) ^ (b & c);
      final int t2 = (s0 + maj) & 0xFFFFFFFF;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xFFFFFFFF;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xFFFFFFFF;
    }
    h[0] = (h[0] + a) & 0xFFFFFFFF;
    h[1] = (h[1] + b) & 0xFFFFFFFF;
    h[2] = (h[2] + c) & 0xFFFFFFFF;
    h[3] = (h[3] + d) & 0xFFFFFFFF;
    h[4] = (h[4] + e) & 0xFFFFFFFF;
    h[5] = (h[5] + f) & 0xFFFFFFFF;
    h[6] = (h[6] + g) & 0xFFFFFFFF;
    h[7] = (h[7] + hh) & 0xFFFFFFFF;
  }

  final StringBuffer sb = StringBuffer();
  for (final int word in h) {
    sb.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return sb.toString();
}

List<int> _firstPrimes(int count) {
  final List<int> out = <int>[];
  int candidate = 2;
  while (out.length < count) {
    bool prime = true;
    for (int p = 2; p * p <= candidate; p++) {
      if (candidate % p == 0) {
        prime = false;
        break;
      }
    }
    if (prime) out.add(candidate);
    candidate++;
  }
  return out;
}
