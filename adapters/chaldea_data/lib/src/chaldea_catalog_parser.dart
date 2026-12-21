// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Pinned Chaldea source commit from `upstream/versions.json`.
const String kChaldeaDataSourceCommit =
    '980ee5c7664f8707dce58c3dc35e417f298eb74d';

const String kChaldeaDropRuleVersion = 'chaldea-drop-v1';
const int kSupportedCatalogSchemaVersion = 1;
const int kDailyWarId = 1000;

/// Offline parser converting Chaldea `version.json` and dynamic shards into
/// normalized [DataCatalog] instances without any live `AtlasApi` side-calls.
final class ChaldeaCatalogParser implements CatalogParserPort {
  const ChaldeaCatalogParser({
    this.maxSupportedSchemaVersion = kSupportedCatalogSchemaVersion,
  });

  final int maxSupportedSchemaVersion;

  @override
  CatalogManifest parseManifest({
    required Region expectedRegion,
    required Uint8List rawBytes,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(rawBytes));
    } catch (error) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '资料清单 JSON 格式损坏，无法解析',
        nextAction: '检查数据源或保留当前版本',
        diagnosticDetail: 'manifest_decode_failed: ${error.runtimeType}',
        causeCode: 'chaldea_manifest_decode_failed',
      );
    }
    if (decoded is! Map<Object?, Object?>) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '资料清单顶层结构无效',
        nextAction: '检查数据源或保留当前版本',
        causeCode: 'chaldea_manifest_not_object',
      );
    }
    final map = Map<String, Object?>.from(decoded);
    final schemaVersion = (map['schemaVersion'] as int?) ?? 1;
    if (schemaVersion <= 0 || schemaVersion > maxSupportedSchemaVersion) {
      throw ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary: '资料清单结构版本不受当前程序支持',
        nextAction: '升级程序后再更新该资料版本',
        diagnosticDetail:
            'schema=$schemaVersion max=$maxSupportedSchemaVersion',
        causeCode: 'chaldea_schema_mismatch',
      );
    }

    // Region validation: if manifest explicitly declares a single region or
    // supported regions list, enforce exact membership against expectedRegion.
    final declaredRegionRaw = map['region'] as String?;
    final declaredRegionsRaw = map['regions'] as List<Object?>?;
    var resolvedRegion = expectedRegion;
    if (declaredRegionRaw != null && declaredRegionRaw.trim().isNotEmpty) {
      try {
        resolvedRegion = Region.fromCode(declaredRegionRaw);
      } on FormatException {
        throw ShebaError(
          kind: ShebaFailureKind.versionMismatch,
          summary: '资料清单声明了不支持的区服',
          nextAction: '检查区服设置后重试',
          diagnosticDetail: 'declared_region=$declaredRegionRaw',
          causeCode: 'chaldea_unsupported_region',
        );
      }
      if (resolvedRegion != expectedRegion) {
        throw ShebaError(
          kind: ShebaFailureKind.versionMismatch,
          summary:
              '资料清单区服（${resolvedRegion.displayName}）与当前所选区服（${expectedRegion.displayName}）不匹配',
          nextAction: '确认目标区服后重新获取资料',
          diagnosticDetail:
              'expected=${expectedRegion.code} actual=${resolvedRegion.code}',
          causeCode: 'chaldea_region_mismatch',
        );
      }
    } else if (declaredRegionsRaw != null) {
      final supported = {
        for (final item in declaredRegionsRaw)
          if (item is String) item.toUpperCase(),
      };
      if (!supported.contains(expectedRegion.code)) {
        throw ShebaError(
          kind: ShebaFailureKind.versionMismatch,
          summary: '资料清单不包含所选区服（${expectedRegion.displayName}）',
          nextAction: '切换支持的数据源或保留当前版本',
          diagnosticDetail:
              'expected=${expectedRegion.code} supported=${supported.join(',')}',
          causeCode: 'chaldea_region_not_included',
        );
      }
    }

    final timestamp = map['timestamp'] as int?;
    final utcString = (map['utc'] as String?)?.trim() ?? '';
    final explicitVersion = (map['dataVersion'] as String?)?.trim();
    if ((timestamp == null || timestamp <= 0) &&
        (explicitVersion == null || explicitVersion.isEmpty)) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '资料清单缺少有效版本标识或时间戳',
        nextAction: '保留当前版本并等待上游清单恢复',
        causeCode: 'chaldea_manifest_missing_version',
      );
    }

    final rawFiles = map['files'];
    if (rawFiles is! Map<Object?, Object?> || rawFiles.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '资料清单缺少分片文件列表',
        nextAction: '保留当前版本并稍后重试',
        causeCode: 'chaldea_manifest_missing_files',
      );
    }

    final shards = <CatalogShardSpec>[];
    var anyUpstreamDigest = false;
    for (final entry in rawFiles.entries) {
      final value = entry.value;
      if (value is! Map<Object?, Object?>) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '资料清单中的分片描述格式无效',
          nextAction: '保留当前版本',
          causeCode: 'chaldea_manifest_invalid_file_entry',
        );
      }
      final fileMap = Map<String, Object?>.from(value);
      final key = (fileMap['key'] as String?)?.trim();
      final filename = (fileMap['filename'] as String?)?.trim();
      final size = fileMap['size'] as int?;
      if (key == null ||
          key.isEmpty ||
          filename == null ||
          filename.isEmpty ||
          size == null ||
          size < 0) {
        throw const ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '资料清单分片缺少 key、filename 或 size 字段',
          nextAction: '保留当前版本',
          causeCode: 'chaldea_manifest_incomplete_shard',
        );
      }
      final hash = (fileMap['hash'] as String?)?.trim();
      final minHash = (fileMap['minHash'] as String?)?.trim();
      if ((hash != null && hash.isNotEmpty) ||
          (minHash != null && minHash.isNotEmpty)) {
        anyUpstreamDigest = true;
      }
      shards.add(
        CatalogShardSpec(
          key: key,
          filename: filename,
          size: size,
          timestamp: (fileMap['timestamp'] as int?) ?? (timestamp ?? 0),
          upstreamMd5: hash,
          minSize: fileMap['minSize'] as int?,
          minMd5: minHash,
        ),
      );
    }

    final versionString = explicitVersion != null && explicitVersion.isNotEmpty
        ? explicitVersion
        : (utcString.isNotEmpty ? utcString : timestamp.toString());
    final fetchedAt = timestamp != null && timestamp > 0
        ? DateTime.fromMillisecondsSinceEpoch(timestamp * 1000, isUtc: true)
        : DateTime.now().toUtc();

    return CatalogManifest(
      region: resolvedRegion,
      dataVersion: versionString,
      schemaVersion: schemaVersion,
      source: (map['source'] as String?)?.trim().isNotEmpty == true
          ? (map['source']! as String).trim()
          : 'chaldea',
      sourceCommit:
          (map['sourceCommit'] as String?) ?? kChaldeaDataSourceCommit,
      minimalApp: map['minimalApp'] as String?,
      fetchedAtUtc: fetchedAt,
      manifestSha256: crypto.sha256.convert(rawBytes).toString(),
      upstreamProvidesDigest: anyUpstreamDigest,
      files: shards,
    );
  }

  @override
  DataCatalog parseStagedCatalog({
    required CatalogManifest manifest,
    required DataCatalogMetadata metadata,
    required Map<String, Uint8List> shardBytesByFilename,
  }) {
    final merged = <String, Object?>{};

    for (final shard in manifest.files) {
      final bytes = shardBytesByFilename[shard.filename];
      if (bytes == null) {
        throw ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '缺少资料分片：${shard.filename}',
          nextAction: '重新下载完整资料包',
          causeCode: 'chaldea_missing_staged_shard',
        );
      }
      final Object? parsed;
      try {
        parsed = jsonDecode(utf8.decode(bytes));
      } catch (error) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '资料分片 ${shard.filename} JSON 解析失败',
          nextAction: '保留当前版本并重新检查更新',
          diagnosticDetail: 'shard_json_error: ${error.runtimeType}',
          causeCode: 'chaldea_shard_json_invalid',
        );
      }
      _mergeShardIntoTarget(merged, shard.key, parsed);
    }

    // Apply recursive mappingPatch into mappingData if both exist.
    final mappingData = merged['mappingData'];
    final mappingPatch = merged['mappingPatch'];
    if (mappingData is Map<Object?, Object?> &&
        mappingPatch is Map<Object?, Object?>) {
      _deepMergeMaps(mappingData, mappingPatch);
    }

    final servantsById = _parseServants(merged['servants']);
    final craftEssencesById = _parseCraftEssences(merged['craftEssences']);
    final commandCodesById = _parseCommandCodes(merged['commandCodes']);
    final mysticCodesById = _parseMysticCodes(merged['mysticCodes']);
    final classBoardsById = _parseClassBoards(merged['classBoards']);
    final itemsById = _parseItems(merged['items']);
    final wikiEvents = _parseWikiEvents(merged['wiki']);
    final eventsById = _parseEvents(merged['events'], wikiEvents);
    final warAndQuest = _parseWarsAndQuests(
      warsRaw: merged['wars'],
      questsRaw: merged['quests'],
      eventsById: eventsById,
    );
    final dropData = _parseDropData(
      dropDataRaw: merged['dropData'],
      questVariants: warAndQuest.questVariants,
      dataVersion: manifest.dataVersion,
      resolutionNotes: warAndQuest.resolutionNotes,
    );

    return DataCatalog(
      metadata: metadata,
      servantsById: servantsById,
      craftEssencesById: craftEssencesById,
      commandCodesById: commandCodesById,
      mysticCodesById: mysticCodesById,
      classBoardsById: classBoardsById,
      itemsById: itemsById,
      warsById: warAndQuest.warsById,
      eventsById: eventsById,
      questsById: warAndQuest.questsById,
      questVariants: warAndQuest.questVariants,
      eventFreeDropsByQuestId: dropData.byQuestId,
      eventFreeDropsByQuestVariant: dropData.byVariant,
      eventFreeDropsByQuestPhase: dropData.byPhase,
      questResolutionNotes: warAndQuest.resolutionNotes,
    );
  }

  void _mergeShardIntoTarget(
    Map<String, Object?> root,
    String dottedKey,
    Object? value,
  ) {
    final parts = dottedKey.split('.');
    Map<String, Object?> target = root;
    for (var i = 0; i < parts.length - 1; i++) {
      final existing = target[parts[i]];
      if (existing is Map<String, Object?>) {
        target = existing;
      } else {
        final next = <String, Object?>{};
        target[parts[i]] = next;
        target = next;
      }
    }
    final leafKey = parts.last;
    final current = target[leafKey];
    if (current == null) {
      if (value is List<Object?>) {
        target[leafKey] = List<Object?>.of(value);
      } else if (value is Map<Object?, Object?>) {
        target[leafKey] = Map<String, Object?>.from(value);
      } else {
        target[leafKey] = value;
      }
      return;
    }

    if (current is List<Object?> && value is List<Object?>) {
      current.addAll(value);
      return;
    }
    if (current is Map<String, Object?> && value is Map<Object?, Object?>) {
      for (final entry in value.entries) {
        current[entry.key.toString()] = entry.value;
      }
      return;
    }
    throw ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: '资料分片合并类型冲突：$dottedKey',
      nextAction: '保留当前版本',
      causeCode: 'chaldea_shard_merge_type_mismatch',
    );
  }

  void _deepMergeMaps(
    Map<Object?, Object?> target,
    Map<Object?, Object?> patch,
  ) {
    for (final entry in patch.entries) {
      final oldVal = target[entry.key];
      final newVal = entry.value;
      if (oldVal is Map<Object?, Object?> && newVal is Map<Object?, Object?>) {
        _deepMergeMaps(oldVal, newVal);
      } else {
        target[entry.key] = newVal;
      }
    }
  }

  Map<DecimalId, CatalogServant> _parseServants(Object? raw) {
    final result = <DecimalId, CatalogServant>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final svtId = DecimalId(idRaw.toString());
      final regions = _parseReleasedRegions(map);
      final bondRaw = (map['bondGrowth'] as List<Object?>?) ??
          (map['bondPoints'] as List<Object?>?) ??
          const [];
      final traits = _parseIntIdList(map['traits']);
      final coinItemId = _parseCoinItemId(map);
      final iconUrl = _extractCardIcon(map, extraBucket: 'ascension');

      result[svtId] = CatalogServant(
        svtId: svtId,
        collectionNo: (map['collectionNo'] as num?)?.toInt() ?? 0,
        name: (map['name'] as String?) ?? svtId.value,
        classId: (map['classId'] as num?)?.toInt() ?? 0,
        rarity: (map['rarity'] as num?)?.toInt() ?? 0,
        cost: (map['cost'] as num?)?.toInt() ?? 0,
        maxLevel: (map['lvMax'] as num?)?.toInt() ??
            (map['maxLevel'] as num?)?.toInt() ??
            0,
        releasedRegions: regions,
        traits: traits,
        bondThresholds: [for (final p in bondRaw) (p! as num).toInt()],
        ascensionMaterials: _parseIntStageMap(map['ascensionMaterials']),
        skillMaterials: _parseIntStageMap(map['skillMaterials']),
        appendSkillMaterials: _parseIntStageMap(map['appendSkillMaterials']),
        costumeMaterials: _parseDecimalStageMap(map['costumeMaterials']),
        coinItemId: coinItemId,
        iconUrl: iconUrl,
      );
    }
    return result;
  }

  Map<DecimalId, CatalogCraftEssence> _parseCraftEssences(Object? raw) {
    final result = <DecimalId, CatalogCraftEssence>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final ceId = DecimalId(idRaw.toString());
      result[ceId] = CatalogCraftEssence(
        ceId: ceId,
        collectionNo: (map['collectionNo'] as num?)?.toInt() ?? 0,
        name: (map['name'] as String?) ?? ceId.value,
        rarity: (map['rarity'] as num?)?.toInt() ?? 0,
        cost: (map['cost'] as num?)?.toInt() ?? 0,
        maxLevel: (map['lvMax'] as num?)?.toInt() ??
            (map['maxLevel'] as num?)?.toInt() ??
            100,
        releasedRegions: _parseReleasedRegions(map),
        iconUrl: _extractCardIcon(map, extraBucket: 'equip'),
      );
    }
    return result;
  }

  Map<DecimalId, CatalogCommandCode> _parseCommandCodes(Object? raw) {
    final result = <DecimalId, CatalogCommandCode>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final ccId = DecimalId(idRaw.toString());
      result[ccId] = CatalogCommandCode(
        ccId: ccId,
        collectionNo: (map['collectionNo'] as num?)?.toInt() ?? 0,
        name: (map['name'] as String?) ?? ccId.value,
        rarity: (map['rarity'] as num?)?.toInt() ?? 0,
        releasedRegions: _parseReleasedRegions(map),
        iconUrl: _extractCardIcon(map, extraBucket: 'cc'),
      );
    }
    return result;
  }

  Map<DecimalId, CatalogMysticCode> _parseMysticCodes(Object? raw) {
    final result = <DecimalId, CatalogMysticCode>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final mcId = DecimalId(idRaw.toString());
      final expRequired = map['expRequired'] as List<Object?>?;
      final maxLevel = (map['maxLevel'] as num?)?.toInt() ??
          (expRequired != null && expRequired.isNotEmpty
              ? expRequired.length + 1
              : 10);
      String? iconUrl = (map['icon'] as String?)?.trim();
      if (iconUrl == null || iconUrl.isEmpty) {
        final extraAssets = map['extraAssets'];
        if (extraAssets is Map<Object?, Object?>) {
          final item = extraAssets['item'];
          if (item is Map<Object?, Object?>) {
            iconUrl = (item['male'] as String?) ?? (item['female'] as String?);
          }
        }
      }
      result[mcId] = CatalogMysticCode(
        mcId: mcId,
        name: (map['name'] as String?) ?? mcId.value,
        maxLevel: maxLevel,
        releasedRegions: _parseReleasedRegions(map),
        iconUrl: iconUrl,
      );
    }
    return result;
  }

  Map<DecimalId, CatalogClassBoard> _parseClassBoards(Object? raw) {
    final result = <DecimalId, CatalogClassBoard>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final boardId = DecimalId(idRaw.toString());
      final classIds = <int>[];
      final rawClasses = map['classes'] as List<Object?>?;
      if (rawClasses != null) {
        for (final entry in rawClasses) {
          if (entry is num) {
            classIds.add(entry.toInt());
          } else if (entry is Map<Object?, Object?> &&
              entry['classId'] is num) {
            classIds.add((entry['classId']! as num).toInt());
          }
        }
      }
      final squares = <CatalogClassBoardSquare>[];
      final rawSquares = map['squares'] as List<Object?>?;
      if (rawSquares != null) {
        for (final sq in rawSquares) {
          if (sq is! Map<Object?, Object?>) {
            continue;
          }
          final sqId = (sq['id'] as num?)?.toInt();
          if (sqId == null) {
            continue;
          }
          final enhanceItems = _parseItemAmountCollection(sq['items']);
          final lockObj = sq['lock'];
          final lockItems = lockObj is Map<Object?, Object?>
              ? _parseItemAmountCollection(lockObj['items'])
              : const <DecimalId, int>{};
          squares.add(
            CatalogClassBoardSquare(
              squareId: sqId,
              lockItems: lockItems,
              enhanceItems: enhanceItems,
              priority: (sq['priority'] as num?)?.toInt() ?? 0,
            ),
          );
        }
      }
      final parentId = (map['parentClassBoardBaseId'] as num?)?.toInt() ?? 0;
      final numericBoardId = int.tryParse(boardId.value) ?? 0;
      final isGrand = (map['isGrand'] as bool?) ??
          (parentId > 0 || numericBoardId > 10000);
      result[boardId] = CatalogClassBoard(
        boardId: boardId,
        name: (map['name'] as String?) ?? boardId.value,
        classIds: classIds,
        squares: squares,
        isGrand: isGrand,
      );
    }
    return result;
  }

  Map<DecimalId, CatalogItem> _parseItems(Object? raw) {
    final result = <DecimalId, CatalogItem>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final itemId = DecimalId(idRaw.toString());
      result[itemId] = CatalogItem(
        itemId: itemId,
        name: (map['name'] as String?) ?? itemId.value,
        category: _resolveItemCategory(itemId, map),
        priority: (map['priority'] as num?)?.toInt() ?? 0,
        iconUrl: (map['icon'] as String?)?.trim(),
      );
    }
    return result;
  }

  String _resolveItemCategory(DecimalId itemId, Map<String, Object?> map) {
    final explicit = (map['category'] as String?)?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final type = (map['type'] as String?)?.toLowerCase() ?? '';
    if (type == 'svtcoin') {
      return 'coin';
    }
    if (type == 'eventpoint') {
      return 'eventPoint';
    }
    if (type == 'eventitem') {
      return 'event';
    }
    final numeric = int.tryParse(itemId.value) ?? 0;
    if (numeric >= 6000 && numeric < 6300) {
      return 'skill';
    }
    if (numeric >= 7000 && numeric < 7200) {
      return 'ascension';
    }
    return 'material';
  }

  Set<Region> _parseReleasedRegions(Map<String, Object?> map) {
    final regions = <Region>{};
    final rawRegions = map['regions'] as List<Object?>?;
    if (rawRegions != null && rawRegions.isNotEmpty) {
      for (final r in rawRegions) {
        if (r is String) {
          try {
            regions.add(Region.fromCode(r));
          } on FormatException {
            // Ignore non-CN/JP regions cleanly.
          }
        }
      }
      return regions;
    }
    regions.add(Region.jp);
    if (map['releasedInCn'] == true) {
      regions.add(Region.cn);
    }
    return regions;
  }

  List<int> _parseIntIdList(Object? raw) {
    if (raw is! List<Object?>) {
      return const [];
    }
    final out = <int>[];
    for (final item in raw) {
      if (item is num) {
        out.add(item.toInt());
      } else if (item is Map<Object?, Object?> && item['id'] is num) {
        out.add((item['id']! as num).toInt());
      }
    }
    return out;
  }

  DecimalId? _parseCoinItemId(Map<String, Object?> map) {
    final direct = map['coinItemId'];
    if (direct != null) {
      return DecimalId(direct.toString());
    }
    final coin = map['coin'];
    if (coin is Map<Object?, Object?>) {
      final item = coin['item'];
      if (item is Map<Object?, Object?> && item['id'] != null) {
        return DecimalId(item['id'].toString());
      }
      if (coin['itemId'] != null) {
        return DecimalId(coin['itemId'].toString());
      }
    }
    return null;
  }

  String? _extractCardIcon(
    Map<String, Object?> map, {
    required String extraBucket,
  }) {
    final direct = (map['icon'] as String?)?.trim() ??
        (map['face'] as String?)?.trim();
    if (direct != null && direct.isNotEmpty) {
      return direct;
    }
    final extraAssets = map['extraAssets'];
    if (extraAssets is Map<Object?, Object?>) {
      final faces = extraAssets['faces'];
      if (faces is Map<Object?, Object?>) {
        final bucket = faces[extraBucket];
        if (bucket is Map<Object?, Object?> && bucket.isNotEmpty) {
          for (final value in bucket.values) {
            if (value is String && value.trim().isNotEmpty) {
              return value.trim();
            }
          }
        }
      }
    }
    return null;
  }

  Map<int, CatalogUpgradeStage> _parseIntStageMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return const {};
    }
    final result = <int, CatalogUpgradeStage>{};
    for (final entry in raw.entries) {
      final stageKey = int.tryParse(entry.key.toString());
      if (stageKey == null) {
        continue;
      }
      final stage = _parseUpgradeStage(entry.value);
      if (stage != null) {
        result[stageKey] = stage;
      }
    }
    return result;
  }

  Map<DecimalId, CatalogUpgradeStage> _parseDecimalStageMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return const {};
    }
    final result = <DecimalId, CatalogUpgradeStage>{};
    for (final entry in raw.entries) {
      final rawKey = entry.key.toString().trim();
      if (rawKey.isEmpty || !RegExp(r'^\d+$').hasMatch(rawKey)) {
        continue;
      }
      final stage = _parseUpgradeStage(entry.value);
      if (stage != null) {
        result[DecimalId(rawKey)] = stage;
      }
    }
    return result;
  }

  CatalogUpgradeStage? _parseUpgradeStage(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return null;
    }
    if (raw.containsKey('items') || raw.containsKey('qp')) {
      final qp = (raw['qp'] as num?)?.toInt() ?? 0;
      final items = _parseItemAmountCollection(raw['items']);
      return CatalogUpgradeStage(items: items, qp: qp);
    }
    // Also support compact fixture maps `{ "6501": 10, "6502": 5 }`.
    final items = <DecimalId, int>{};
    for (final entry in raw.entries) {
      final key = entry.key.toString().trim();
      if (RegExp(r'^\d+$').hasMatch(key) && entry.value is num) {
        items[DecimalId(key)] = (entry.value! as num).toInt();
      }
    }
    return CatalogUpgradeStage(items: items);
  }

  Map<DecimalId, int> _parseItemAmountCollection(Object? raw) {
    final out = <DecimalId, int>{};
    if (raw is List<Object?>) {
      for (final entry in raw) {
        if (entry is! Map<Object?, Object?>) {
          continue;
        }
        final amount = (entry['amount'] as num?)?.toInt() ??
            (entry['num'] as num?)?.toInt() ??
            0;
        Object? idRaw = entry['itemId'];
        if (idRaw == null && entry['item'] is Map<Object?, Object?>) {
          idRaw = (entry['item']! as Map<Object?, Object?>)['id'];
        }
        if (idRaw != null && amount > 0) {
          final id = DecimalId(idRaw.toString());
          out[id] = (out[id] ?? 0) + amount;
        }
      }
    } else if (raw is Map<Object?, Object?>) {
      for (final entry in raw.entries) {
        final key = entry.key.toString().trim();
        if (RegExp(r'^\d+$').hasMatch(key) && entry.value is num) {
          final amount = (entry.value! as num).toInt();
          if (amount > 0) {
            final id = DecimalId(key);
            out[id] = (out[id] ?? 0) + amount;
          }
        }
      }
    }
    return out;
  }

  Map<String, Map<String, Object?>> _parseWikiEvents(Object? wikiRaw) {
    if (wikiRaw is! Map<Object?, Object?>) {
      return const {};
    }
    final eventsRaw = wikiRaw['events'];
    final out = <String, Map<String, Object?>>{};
    if (eventsRaw is Map<Object?, Object?>) {
      for (final entry in eventsRaw.entries) {
        if (entry.value is Map<Object?, Object?>) {
          out[entry.key.toString()] =
              Map<String, Object?>.from(entry.value! as Map<Object?, Object?>);
        }
      }
    } else if (eventsRaw is List<Object?>) {
      for (final item in eventsRaw) {
        if (item is Map<Object?, Object?> && item['id'] != null) {
          out[item['id'].toString()] = Map<String, Object?>.from(item);
        }
      }
    }
    return out;
  }

  Map<DecimalId, CatalogEvent> _parseEvents(
    Object? raw,
    Map<String, Map<String, Object?>> wikiEvents,
  ) {
    final result = <DecimalId, CatalogEvent>{};
    for (final map in _iterEntityMaps(raw)) {
      final idRaw = map['id'];
      if (idRaw == null) {
        continue;
      }
      final eventId = DecimalId(idRaw.toString());
      final warIdsRaw = (map['warIds'] as List<Object?>?) ?? const [];
      final warIds = [for (final w in warIdsRaw) DecimalId(w.toString())];

      final windows = <Region, CatalogEventWindow>{};
      final jpStart = _epochToUtc(map['startedAt'] as int?);
      final jpEnd = _epochToUtc(map['endedAt'] as int?);
      final jpShopClose = _epochToUtc(
        (map['shopClosedAt'] as int?) ?? (map['finishedAt'] as int?),
      );
      if (jpStart != null || jpEnd != null) {
        windows[Region.jp] = CatalogEventWindow(
          region: Region.jp,
          evidenceKind: TimeEvidenceKind.confirmed,
          farmingStartUtc: jpStart,
          farmingEndUtc: jpEnd,
          shopCloseUtc: jpShopClose ?? jpEnd,
        );
      }

      final extra = wikiEvents[eventId.value];
      final cnStartEpoch = _extractRegionTime(extra?['startTime'], 'cn');
      final cnEndEpoch = _extractRegionTime(extra?['endTime'], 'cn');
      final cnShopEpoch = _extractRegionTime(extra?['shopClosedAt'], 'cn');
      if (cnStartEpoch != null || cnEndEpoch != null) {
        windows[Region.cn] = CatalogEventWindow(
          region: Region.cn,
          evidenceKind: TimeEvidenceKind.confirmed,
          farmingStartUtc: _epochToUtc(cnStartEpoch),
          farmingEndUtc: _epochToUtc(cnEndEpoch),
          shopCloseUtc: _epochToUtc(cnShopEpoch ?? cnEndEpoch),
        );
      } else if (jpStart != null && jpEnd != null) {
        // CN Future Sight projection: explicitly tagged estimatedFromJp so
        // EventScopeFilter never fabricates farming stages without Chaldea stats.
        const cnFutureOffset = Duration(days: 365);
        windows[Region.cn] = CatalogEventWindow(
          region: Region.cn,
          evidenceKind: TimeEvidenceKind.estimatedFromJp,
          farmingStartUtc: jpStart.add(cnFutureOffset),
          farmingEndUtc: jpEnd.add(cnFutureOffset),
          shopCloseUtc: (jpShopClose ?? jpEnd).add(cnFutureOffset),
        );
      }

      result[eventId] = CatalogEvent(
        eventId: eventId,
        name: (map['name'] as String?) ?? eventId.value,
        warIds: warIds,
        windowsByRegion: windows,
        shopEntries: _parseEventShopEntries(map),
        pointMilestones: _parseEventPointMilestones(map),
        lotteries: _parseEventLotteries(map),
        missions: _parseEventMissions(map),
      );
    }
    return result;
  }

  List<CatalogEventShopEntry> _parseEventShopEntries(Map<String, Object?> map) {
    final rawShops = map['shopEntries'] ?? map['shop'];
    if (rawShops == null) {
      return const [];
    }
    final itemShopMap = map['itemShop'];
    final out = <CatalogEventShopEntry>[];
    for (final entry in _iterEntityMaps(rawShops)) {
      final idRaw = entry['shopId'] ?? entry['id'];
      if (idRaw == null) {
        continue;
      }
      final shopId = DecimalId(idRaw.toString());
      final currencyRaw = entry['currencyItemId'] ??
          entry['costItemId'] ??
          (entry['cost'] is Map<Object?, Object?>
              ? (entry['cost']! as Map<Object?, Object?>)['itemId']
              : null);
      if (currencyRaw == null) {
        continue;
      }
      final unitPrice = (entry['unitPrice'] as num?)?.toInt() ??
          (entry['price'] as num?)?.toInt() ??
          (entry['cost'] is Map<Object?, Object?>
              ? ((entry['cost']! as Map<Object?, Object?>)['amount'] as num?)
                  ?.toInt()
              : null) ??
          0;
      final limitNum = (entry['limitNum'] as num?)?.toInt() ??
          (entry['limit'] as num?)?.toInt() ??
          0;
      if (unitPrice <= 0 || limitNum <= 0) {
        continue;
      }
      var rewards = _parseItemAmountCollection(
        entry['rewardItems'] ?? entry['items'],
      );
      if (rewards.isEmpty &&
          itemShopMap is Map<Object?, Object?> &&
          itemShopMap[shopId.value] != null) {
        rewards = _parseItemAmountCollection(itemShopMap[shopId.value]);
      }
      out.add(
        CatalogEventShopEntry(
          shopId: shopId,
          name: (entry['name'] as String?) ?? '商店项 #${shopId.value}',
          currencyItemId: DecimalId(currencyRaw.toString()),
          unitPrice: unitPrice,
          limitNum: limitNum,
          rewardItems: rewards,
        ),
      );
    }
    return out;
  }

  List<CatalogEventPointMilestone> _parseEventPointMilestones(
    Map<String, Object?> map,
  ) {
    final raw = map['pointMilestones'] ?? map['pointRewards'];
    if (raw == null) {
      return const [];
    }
    final out = <CatalogEventPointMilestone>[];
    for (final entry in _iterEntityMaps(raw)) {
      final pointIdRaw = entry['pointItemId'] ?? entry['itemId'];
      final threshold = (entry['threshold'] as num?)?.toInt() ??
          (entry['point'] as num?)?.toInt() ??
          0;
      if (pointIdRaw == null || threshold <= 0) {
        continue;
      }
      final rewards = _parseItemAmountCollection(
        entry['rewardItems'] ?? entry['items'] ?? entry['rewards'],
      );
      out.add(
        CatalogEventPointMilestone(
          pointItemId: DecimalId(pointIdRaw.toString()),
          threshold: threshold,
          rewardItems: rewards,
          label: entry['label'] as String?,
        ),
      );
    }
    out.sort((a, b) {
      final cmp = a.pointItemId.value.compareTo(b.pointItemId.value);
      return cmp != 0 ? cmp : a.threshold.compareTo(b.threshold);
    });
    return out;
  }

  List<CatalogEventLottery> _parseEventLotteries(Map<String, Object?> map) {
    final rawLotteries = map['lotteries'];
    if (rawLotteries == null) {
      return const [];
    }
    final itemLotteryMap = map['itemLottery'];
    final out = <CatalogEventLottery>[];
    for (final entry in _iterEntityMaps(rawLotteries)) {
      final idRaw = entry['lotteryId'] ?? entry['id'];
      final currencyRaw = entry['currencyItemId'] ?? entry['costItemId'];
      if (idRaw == null || currencyRaw == null) {
        continue;
      }
      final lotteryId = DecimalId(idRaw.toString());
      final ticketCostPerDraw = (entry['ticketCostPerDraw'] as num?)?.toInt() ??
          (entry['costAmount'] as num?)?.toInt() ??
          2;
      final drawsPerBox = (entry['drawsPerBox'] as num?)?.toInt() ?? 300;
      if (ticketCostPerDraw <= 0 || drawsPerBox <= 0) {
        continue;
      }
      final limited = (entry['limited'] as bool?) ?? false;
      final hasDist = (entry['hasKnownIntraBoxDistribution'] as bool?) ?? false;

      final finiteBoxes = <int, Map<DecimalId, int>>{};
      var repeatBoxItems = _parseItemAmountCollection(entry['repeatBoxItems']);

      final rawFinite = entry['finiteBoxes'];
      if (rawFinite is Map<Object?, Object?>) {
        for (final fe in rawFinite.entries) {
          final idx = int.tryParse(fe.key.toString());
          if (idx != null && idx >= 1) {
            finiteBoxes[idx] = _parseItemAmountCollection(fe.value);
          }
        }
      } else if (itemLotteryMap is Map<Object?, Object?> &&
          itemLotteryMap[lotteryId.value] is Map<Object?, Object?>) {
        // Normalize Chaldea 0-based `itemLottery[id]` (`0..N-1`, `N` repeat)
        // into unambiguous 1-based finite box indices (`1..N`) + repeatBoxItems.
        final rawBoxes =
            itemLotteryMap[lotteryId.value]! as Map<Object?, Object?>;
        final numericKeys = <int>[];
        for (final k in rawBoxes.keys) {
          final parsed = int.tryParse(k.toString());
          if (parsed != null) {
            numericKeys.add(parsed);
          }
        }
        numericKeys.sort();
        final zeroBased = numericKeys.contains(0);
        final maxKey = numericKeys.isEmpty ? -1 : numericKeys.last;
        for (final k in numericKeys) {
          final items = _parseItemAmountCollection(rawBoxes[k.toString()] ?? rawBoxes[k]);
          if (!limited && k == maxKey && repeatBoxItems.isEmpty) {
            repeatBoxItems = items;
          } else {
            final boxNum = zeroBased ? k + 1 : k;
            if (boxNum >= 1) {
              finiteBoxes[boxNum] = items;
            }
          }
        }
      }

      out.add(
        CatalogEventLottery(
          lotteryId: lotteryId,
          name: (entry['name'] as String?) ?? '无限池 #${lotteryId.value}',
          currencyItemId: DecimalId(currencyRaw.toString()),
          ticketCostPerDraw: ticketCostPerDraw,
          drawsPerBox: drawsPerBox,
          finiteBoxes: finiteBoxes,
          repeatBoxItems: repeatBoxItems,
          limited: limited,
          hasKnownIntraBoxDistribution: hasDist,
        ),
      );
    }
    return out;
  }

  List<CatalogEventMission> _parseEventMissions(Map<String, Object?> map) {
    final rawMissions = map['missions'];
    final rawTowers = map['towerRewards'];
    final out = <CatalogEventMission>[];

    void addAll(Object? raw, {required bool isTower}) {
      for (final entry in _iterEntityMaps(raw)) {
        final idRaw = entry['missionId'] ?? entry['id'];
        if (idRaw == null) {
          continue;
        }
        final missionId = DecimalId(idRaw.toString());
        final req = (entry['requiredProgress'] as num?)?.toInt() ?? 1;
        out.add(
          CatalogEventMission(
            missionId: missionId,
            name: (entry['name'] as String?) ??
                (isTower ? '爬塔层 #${missionId.value}' : '任务 #${missionId.value}'),
            requiredProgress: req > 0 ? req : 1,
            rewardItems: _parseItemAmountCollection(
              entry['rewardItems'] ?? entry['items'],
            ),
            isOneTime: (entry['isOneTime'] as bool?) ?? true,
            isTowerFloor: (entry['isTowerFloor'] as bool?) ?? isTower,
          ),
        );
      }
    }

    addAll(rawMissions, isTower: false);
    addAll(rawTowers, isTower: true);
    return out;
  }

  _WarsAndQuests _parseWarsAndQuests({
    required Object? warsRaw,
    required Object? questsRaw,
    required Map<DecimalId, CatalogEvent> eventsById,
  }) {
    final warToEvent = <DecimalId, DecimalId>{};
    for (final event in eventsById.values) {
      for (final warId in event.warIds) {
        warToEvent[warId] = event.eventId;
      }
    }

    final warsById = <DecimalId, CatalogWar>{};
    final variantsByKey = <String, CatalogQuest>{};
    final prioritiesByKey = <String, int>{};
    final originsByKey = <String, String>{};
    final resolutionNotes = <String>[];

    CatalogQuest? buildQuestMap(
      Map<String, Object?> map, {
      DecimalId? fallbackWarId,
    }) {
      final idRaw = map['id'];
      if (idRaw == null) {
        return null;
      }
      final questId = DecimalId(idRaw.toString());
      final warId = map['warId'] != null
          ? DecimalId(map['warId'].toString())
          : (fallbackWarId ?? DecimalId('0'));
      final explicitEventId =
          map['eventId'] != null ? DecimalId(map['eventId'].toString()) : null;
      final type = (map['type'] as String?)?.toLowerCase() ?? 'free';
      final isFree =
          (map['isRepeatableFree'] as bool?) ?? (type == 'free');
      final isRaid =
          (map['isRepeatRaid'] as bool?) ?? (type == 'repeatraid');
      return CatalogQuest(
        questId: questId,
        warId: warId,
        eventId: explicitEventId ?? warToEvent[warId],
        name: (map['name'] as String?) ?? questId.value,
        apCost: (map['consume'] as int?) ?? (map['apCost'] as int?) ?? 0,
        isRepeatableFree: isFree,
        isRepeatRaid: isRaid,
        hasNonApEntryCost: (map['hasNonApEntryCost'] as bool?) ?? false,
        hasSharedRunCap: (map['hasSharedRunCap'] as bool?) ?? false,
        openedAtUtc: _epochToUtc(map['openedAt'] as int?),
        closedAtUtc: _epochToUtc(map['closedAt'] as int?),
        phase: (map['phase'] as num?)?.toInt() ?? 1,
        enemyVersion: (map['enemyVersion'] as String?) ?? 'default',
        baseBond: (map['bond'] as num?)?.toInt() ??
            (map['baseBond'] as num?)?.toInt() ??
            0,
        runLimit: (map['runLimit'] as num?)?.toInt(),
      );
    }

    bool sameQuestBusiness(CatalogQuest a, CatalogQuest b) =>
        a.questId == b.questId &&
        a.warId == b.warId &&
        a.eventId == b.eventId &&
        a.name == b.name &&
        a.apCost == b.apCost &&
        a.isRepeatableFree == b.isRepeatableFree &&
        a.isRepeatRaid == b.isRepeatRaid &&
        a.hasNonApEntryCost == b.hasNonApEntryCost &&
        a.hasSharedRunCap == b.hasSharedRunCap &&
        a.openedAtUtc == b.openedAtUtc &&
        a.closedAtUtc == b.closedAtUtc &&
        a.phase == b.phase &&
        a.enemyVersion == b.enemyVersion &&
        a.baseBond == b.baseBond &&
        a.runLimit == b.runLimit;

    void addVariant(
      CatalogQuest quest, {
      required int priority,
      required String origin,
    }) {
      final key = quest.variantKey;
      final existing = variantsByKey[key];
      if (existing == null) {
        variantsByKey[key] = quest;
        prioritiesByKey[key] = priority;
        originsByKey[key] = origin;
        return;
      }
      if (sameQuestBusiness(existing, quest)) {
        return;
      }
      final existingPriority = prioritiesByKey[key]!;
      if (priority > existingPriority) {
        resolutionNotes.add(
          'quest_variant_conflict $key: kept $origin over ${originsByKey[key]}',
        );
        variantsByKey[key] = quest;
        prioritiesByKey[key] = priority;
        originsByKey[key] = origin;
      } else {
        resolutionNotes.add(
          'quest_variant_conflict $key: kept ${originsByKey[key]} over $origin',
        );
      }
    }

    for (final warMap in _iterEntityMaps(warsRaw)) {
      final warId = warMap['id'] != null
          ? DecimalId(warMap['id'].toString())
          : DecimalId('0');
      final warQuestIds = <DecimalId>[];
      final seenWarQuestIds = <String>{};
      void recordWarQuest(DecimalId questId) {
        if (seenWarQuestIds.add(questId.value)) {
          warQuestIds.add(questId);
        }
      }

      final quests = warMap['quests'];
      for (final qMap in _iterEntityMaps(quests)) {
        final quest = buildQuestMap(qMap, fallbackWarId: warId);
        if (quest != null) {
          addVariant(quest, priority: 2, origin: 'war.quests');
          recordWarQuest(quest.questId);
        }
      }
      for (final spotMap in _iterEntityMaps(warMap['spots'])) {
        for (final qMap in _iterEntityMaps(spotMap['quests'])) {
          final quest = buildQuestMap(qMap, fallbackWarId: warId);
          if (quest != null) {
            addVariant(quest, priority: 1, origin: 'war.spots.quests');
            recordWarQuest(quest.questId);
          }
        }
      }
      final explicitEventId = warMap['eventId'] != null
          ? DecimalId(warMap['eventId'].toString())
          : null;
      warsById[warId] = CatalogWar(
        warId: warId,
        name: (warMap['name'] as String?) ??
            (warMap['longName'] as String?) ??
            warId.value,
        eventId: explicitEventId ?? warToEvent[warId],
        questIds: warQuestIds,
      );
    }
    for (final qMap in _iterEntityMaps(questsRaw)) {
      final quest = buildQuestMap(qMap);
      if (quest != null) {
        addVariant(quest, priority: 3, origin: 'quests');
      }
    }

    final variants = variantsByKey.values.toList()
      ..sort((a, b) {
        final byId = a.questId.compareTo(b.questId);
        if (byId != 0) return byId;
        final byPhase = a.phase.compareTo(b.phase);
        if (byPhase != 0) return byPhase;
        return a.enemyVersion.compareTo(b.enemyVersion);
      });
    final variantsByQuestId = <DecimalId, List<CatalogQuest>>{};
    for (final variant in variants) {
      variantsByQuestId
          .putIfAbsent(variant.questId, () => <CatalogQuest>[])
          .add(variant);
    }
    final questsById = <DecimalId, CatalogQuest>{};
    for (final entry in variantsByQuestId.entries) {
      questsById[entry.key] = entry.value.first;
      if (entry.value.length > 1) {
        resolutionNotes.add(
          'quest_variants_preserved ${entry.key.value}: '
          '${entry.value.map((q) => q.variantKey).join(',')} '
          '(canonical=${entry.value.first.variantKey})',
        );
      }
    }
    return _WarsAndQuests(
      warsById: warsById,
      questsById: questsById,
      questVariants: variants,
      resolutionNotes: resolutionNotes,
    );
  }

  ({
    Map<DecimalId, CatalogQuestDropStat> byQuestId,
    Map<String, CatalogQuestDropStat> byVariant,
    Map<String, CatalogQuestDropStat> byPhase,
  }) _parseDropData({
    required Object? dropDataRaw,
    required List<CatalogQuest> questVariants,
    required String dataVersion,
    required List<String> resolutionNotes,
  }) {
    final emptyResult = (
      byQuestId: <DecimalId, CatalogQuestDropStat>{},
      byVariant: <String, CatalogQuestDropStat>{},
      byPhase: <String, CatalogQuestDropStat>{},
    );
    if (dropDataRaw is! Map<Object?, Object?>) {
      return emptyResult;
    }
    final freeDropsRaw = dropDataRaw['freeDrops'];
    if (freeDropsRaw is! Map<Object?, Object?>) {
      return emptyResult;
    }

    final variantsByQuestId = <DecimalId, List<CatalogQuest>>{};
    for (final quest in questVariants) {
      variantsByQuestId
          .putIfAbsent(quest.questId, () => <CatalogQuest>[])
          .add(quest);
    }

    final byQuestId = <DecimalId, CatalogQuestDropStat>{};
    final byVariant = <String, CatalogQuestDropStat>{};
    final byPhase = <String, CatalogQuestDropStat>{};
    for (final entry in freeDropsRaw.entries) {
      final rawKey = int.tryParse(entry.key.toString());
      if (rawKey == null || entry.value is! Map<Object?, Object?>) {
        continue;
      }
      // Chaldea freeDrops keys are either `questId * 100 + phase` or `questId`.
      final candidateDirect = DecimalId(rawKey.toString());
      final candidateDiv = DecimalId((rawKey ~/ 100).toString());
      final directVariants = variantsByQuestId[candidateDirect];
      final List<CatalogQuest> matchedVariants;
      final int matchedPhase;
      if (directVariants != null) {
        if (directVariants.length != 1) {
          resolutionNotes.add(
            'drop_data_ambiguous_direct_key $rawKey: '
            '${directVariants.map((q) => q.variantKey).join(',')}',
          );
          continue;
        }
        matchedVariants = <CatalogQuest>[directVariants.single];
        matchedPhase = directVariants.single.phase;
      } else {
        final phaseVariants = variantsByQuestId[candidateDiv];
        if (phaseVariants == null) {
          continue;
        }
        matchedPhase = rawKey % 100;
        matchedVariants = <CatalogQuest>[
          for (final q in phaseVariants)
            if (q.phase == matchedPhase) q,
        ];
        if (matchedVariants.isEmpty) {
          resolutionNotes.add(
            'drop_data_phase_unmatched $rawKey: '
            'quest=${candidateDiv.value} phase=$matchedPhase',
          );
          continue;
        }
      }

      final questId = matchedVariants.first.questId;
      final quest = matchedVariants.first;
      final warNum = int.tryParse(quest.warId.value) ?? 0;
      if (matchedVariants.any(
        (candidate) =>
            candidate.isRepeatableFree &&
            candidate.eventId == null &&
            (warNum < 2000 || warNum == kDailyWarId),
      )) {
        // Mirror Chaldea `eventFreeDrops`: exclude permanent story/daily free quests.
        continue;
      }

      final dropMap =
          Map<String, Object?>.from(entry.value! as Map<Object?, Object?>);
      final runs = (dropMap['runs'] as num?)?.toInt() ?? 0;
      final itemsRaw = dropMap['items'];
      final groupsRaw = dropMap['groups'];

      final items = <DecimalId, int>{};
      if (itemsRaw is Map<Object?, Object?>) {
        for (final itemEntry in itemsRaw.entries) {
          items[DecimalId(itemEntry.key.toString())] =
              (itemEntry.value! as num).toInt();
        }
      }

      // Preserve explicit stack counts; missing stack counts stay DataMissing
      // rather than silently defaulting to `runs` (1.0 stack/run).
      final groups = <DecimalId, DataPresence<int>>{};
      final parsedGroupMap = groupsRaw is Map<Object?, Object?>
          ? {
              for (final ge in groupsRaw.entries)
                DecimalId(ge.key.toString()): (ge.value! as num).toInt(),
            }
          : const <DecimalId, int>{};

      for (final itemId in items.keys) {
        final groupCount = parsedGroupMap[itemId];
        groups[itemId] = groupCount == null
            ? const DataPresence<int>.missing(
                reason: 'missing_group_stack_count',
              )
            : DataPresence<int>.present(groupCount);
      }

      final sampleRegionRaw = dropMap['sampleRegion'] as String?;
      Region? sampleRegion;
      if (sampleRegionRaw != null && sampleRegionRaw.isNotEmpty) {
        try {
          sampleRegion = Region.fromCode(sampleRegionRaw);
        } on FormatException {
          sampleRegion = null;
        }
      }

      final stat = CatalogQuestDropStat(
        questId: questId,
        runs: runs,
        items: items,
        groups: groups,
        source: (dropMap['source'] as String?) ?? 'chaldea',
        sampleRegion: sampleRegion,
        dataVersion: dataVersion,
        ruleVersion: kChaldeaDropRuleVersion,
        phase: matchedPhase,
      );
      for (final variant in matchedVariants) {
        byVariant[variant.variantKey] = stat;
      }
      byPhase['${questId.value}#p$matchedPhase'] = stat;
    }

    final statsByQuestId = <DecimalId, List<CatalogQuestDropStat>>{};
    for (final quest in questVariants) {
      final stat = byVariant[quest.variantKey];
      if (stat == null) {
        continue;
      }
      final list =
          statsByQuestId.putIfAbsent(quest.questId, () => <CatalogQuestDropStat>[]);
      if (!list.contains(stat)) {
        list.add(stat);
      }
    }
    for (final entry in statsByQuestId.entries) {
      final distinctPhases = entry.value.map((s) => s.phase).toSet();
      if (distinctPhases.length == 1) {
        byQuestId[entry.key] = entry.value.first;
      }
    }
    return (
      byQuestId: byQuestId,
      byVariant: byVariant,
      byPhase: byPhase,
    );
  }

  Iterable<Map<String, Object?>> _iterEntityMaps(Object? raw) sync* {
    if (raw is List<Object?>) {
      for (final item in raw) {
        if (item is Map<Object?, Object?>) {
          yield Map<String, Object?>.from(item);
        }
      }
    } else if (raw is Map<Object?, Object?>) {
      for (final entry in raw.entries) {
        if (entry.value is Map<Object?, Object?>) {
          final map = Map<String, Object?>.from(
            entry.value! as Map<Object?, Object?>,
          );
          map.putIfAbsent('id', () => entry.key.toString());
          yield map;
        }
      }
    }
  }

  int? _extractRegionTime(Object? raw, String regionKey) {
    if (raw is! Map<Object?, Object?>) {
      return null;
    }
    final val = raw[regionKey] ?? raw[regionKey.toUpperCase()];
    return val is num ? val.toInt() : null;
  }

  DateTime? _epochToUtc(int? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      epochSeconds * 1000,
      isUtc: true,
    );
  }
}

final class _WarsAndQuests {
  const _WarsAndQuests({
    required this.warsById,
    required this.questsById,
    required this.questVariants,
    required this.resolutionNotes,
  });

  final Map<DecimalId, CatalogWar> warsById;
  final Map<DecimalId, CatalogQuest> questsById;
  final List<CatalogQuest> questVariants;
  final List<String> resolutionNotes;
}
