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
    final itemsById = _parseItems(merged['items']);
    final wikiEvents = _parseWikiEvents(merged['wiki']);
    final eventsById = _parseEvents(merged['events'], wikiEvents);
    final questsById = _parseQuests(
      warsRaw: merged['wars'],
      questsRaw: merged['quests'],
      eventsById: eventsById,
    );
    final eventFreeDropsByQuestId = _parseDropData(
      dropDataRaw: merged['dropData'],
      questsById: questsById,
      dataVersion: manifest.dataVersion,
    );

    return DataCatalog(
      metadata: metadata,
      servantsById: servantsById,
      itemsById: itemsById,
      eventsById: eventsById,
      questsById: questsById,
      eventFreeDropsByQuestId: eventFreeDropsByQuestId,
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
      } else {
        regions.add(Region.jp);
        if (map['releasedInCn'] == true) {
          regions.add(Region.cn);
        }
      }
      final bondRaw = (map['bondPoints'] as List<Object?>?) ?? const [];
      result[svtId] = CatalogServant(
        svtId: svtId,
        collectionNo: (map['collectionNo'] as int?) ?? 0,
        name: (map['name'] as String?) ?? svtId.value,
        rarity: (map['rarity'] as int?) ?? 0,
        cost: (map['cost'] as int?) ?? 0,
        releasedRegions: regions,
        bondThresholds: [for (final p in bondRaw) (p! as num).toInt()],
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
        category: (map['category'] as String?) ?? 'material',
      );
    }
    return result;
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
      );
    }
    return result;
  }

  Map<DecimalId, CatalogQuest> _parseQuests({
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

    final result = <DecimalId, CatalogQuest>{};

    void addQuestMap(Map<String, Object?> map, {DecimalId? fallbackWarId}) {
      final idRaw = map['id'];
      if (idRaw == null) {
        return;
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
      result[questId] = CatalogQuest(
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
      );
    }

    for (final warMap in _iterEntityMaps(warsRaw)) {
      final warId = warMap['id'] != null
          ? DecimalId(warMap['id'].toString())
          : DecimalId('0');
      final quests = warMap['quests'];
      for (final qMap in _iterEntityMaps(quests)) {
        addQuestMap(qMap, fallbackWarId: warId);
      }
    }
    for (final qMap in _iterEntityMaps(questsRaw)) {
      addQuestMap(qMap);
    }
    return result;
  }

  Map<DecimalId, CatalogQuestDropStat> _parseDropData({
    required Object? dropDataRaw,
    required Map<DecimalId, CatalogQuest> questsById,
    required String dataVersion,
  }) {
    if (dropDataRaw is! Map<Object?, Object?>) {
      return const {};
    }
    final freeDropsRaw = dropDataRaw['freeDrops'];
    if (freeDropsRaw is! Map<Object?, Object?>) {
      return const {};
    }

    final result = <DecimalId, CatalogQuestDropStat>{};
    for (final entry in freeDropsRaw.entries) {
      final rawKey = int.tryParse(entry.key.toString());
      if (rawKey == null || entry.value is! Map<Object?, Object?>) {
        continue;
      }
      // Chaldea freeDrops keys are either `questId * 100 + phase` or `questId`.
      final candidateDirect = DecimalId(rawKey.toString());
      final candidateDiv = DecimalId((rawKey ~/ 100).toString());
      final questId = questsById.containsKey(candidateDirect)
          ? candidateDirect
          : candidateDiv;

      final quest = questsById[questId];
      if (quest != null) {
        final warNum = int.tryParse(quest.warId.value) ?? 0;
        // Mirror Chaldea `eventFreeDrops`: exclude permanent story/daily free quests.
        if (quest.isRepeatableFree &&
            quest.eventId == null &&
            (warNum < 2000 || warNum == kDailyWarId)) {
          continue;
        }
      }

      final dropMap =
          Map<String, Object?>.from(entry.value! as Map<Object?, Object?>);
      final runs = (dropMap['runs'] as int?) ?? 0;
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

      result[questId] = CatalogQuestDropStat(
        questId: questId,
        runs: runs,
        items: items,
        groups: groups,
        source: (dropMap['source'] as String?) ?? 'chaldea',
        sampleRegion: sampleRegion,
        dataVersion: dataVersion,
        ruleVersion: kChaldeaDropRuleVersion,
      );
    }
    return result;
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
