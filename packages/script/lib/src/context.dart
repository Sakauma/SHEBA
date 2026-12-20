// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Specific missing mapping entry located to an exact servant, skill, or
/// mystic code (`03-MODULES.md` § P6.02 #1).
final class MappingValidationIssue {
  const MappingValidationIssue({
    required this.entityKind,
    required this.entityId,
    required this.summary,
  });

  final String entityKind;
  final String entityId;
  final String summary;
}

/// Read-only, region-scoped converter mapping context (`03-MODULES.md` § P6.02).
///
/// Strictly bound to a single [region] (`Region.cn` <-> `CH`, `Region.jp` <->
/// `JP`) and [mappingVersion]; never infers one server's tables from another.
final class ConverterMappingContext {
  ConverterMappingContext({
    required this.region,
    required this.mappingVersion,
    required Map<String, Object?> mappingData,
  }) : mappingData = _freezeMap(mappingData) {
    if (mappingVersion.trim().isEmpty) {
      throw const FormatException('mappingVersion must not be empty');
    }
    _indexTables();
  }

  final Region region;
  final String mappingVersion;
  final Map<String, Object?> mappingData;

  late final Set<int> _servantSns;
  late final Set<int> _skillIds;
  late final Set<int> _mysticCodeIds;

  ScriptServerCode get expectedServer =>
      region == Region.cn ? ScriptServerCode.ch : ScriptServerCode.jp;

  /// Enforces that [targetServer] strictly matches this context's [region].
  void assertMatchesServer(ScriptServerCode targetServer) {
    if (targetServer != expectedServer) {
      throw ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary:
            '映射表区服（${region.displayName}/${expectedServer.code}）与目标脚本区服（${targetServer.code}）不匹配',
        nextAction: '请切换或加载对应区服的本地兼容映射表，禁止跨区服推断',
        causeCode: 'script.cross_region_context',
      );
    }
  }

  /// Validates that all servants, skills, and mystic code referenced by a
  /// share/scenario payload exist in this local read-only mapping table.
  List<MappingValidationIssue> validateTeamPayload(
    Map<String, Object?> sharePayload,
  ) {
    final List<MappingValidationIssue> issues = <MappingValidationIssue>[];
    final Object? rawTeam = sharePayload['team'] ?? sharePayload['formation'];
    if (rawTeam is! Map<Object?, Object?>) return issues;

    final Map<String, Object?> team = Map<String, Object?>.from(rawTeam);
    final Object? rawMc = team['mysticCode'];
    if (rawMc is Map<Object?, Object?>) {
      final int? mcId = (rawMc['mysticCodeId'] as num?)?.toInt() ??
          (rawMc['id'] as num?)?.toInt();
      if (mcId != null && mcId > 0 && !_mysticCodeIds.contains(mcId)) {
        issues.add(
          MappingValidationIssue(
            entityKind: 'mystic_code',
            entityId: '$mcId',
            summary: '御主礼装 #$mcId 在本地 ${expectedServer.code} 映射表中缺失',
          ),
        );
      }
    }

    void checkList(Object? rawList) {
      if (rawList is! List<Object?>) return;
      for (final Object? item in rawList) {
        if (item is! Map<Object?, Object?>) continue;
        final int? svtId = (item['svtId'] as num?)?.toInt();
        if (svtId != null && svtId > 0 && !_servantSns.contains(svtId)) {
          issues.add(
            MappingValidationIssue(
              entityKind: 'servant',
              entityId: '$svtId',
              summary: '从者 SN=$svtId 在本地 ${expectedServer.code} 映射表中缺失',
            ),
          );
        }
        final Object? sIds = item['skillIds'];
        if (sIds is List<Object?>) {
          for (final Object? sid in sIds) {
            final int? idVal = (sid as num?)?.toInt();
            if (idVal != null && idVal > 0 && !_skillIds.contains(idVal)) {
              issues.add(
                MappingValidationIssue(
                  entityKind: 'skill',
                  entityId: '$idVal',
                  summary: '技能 ID=$idVal 在本地 baseSkills 映射表中缺失',
                ),
              );
            }
          }
        }
      }
    }

    checkList(team['onFieldSvts']);
    checkList(team['backupSvts']);
    return List<MappingValidationIssue>.unmodifiable(issues);
  }

  /// Validates a [BattleScenario]'s servants and mystic code against this
  /// context's local read-only tables.
  List<MappingValidationIssue> validateScenario(BattleScenario scenario) {
    final List<MappingValidationIssue> issues = <MappingValidationIssue>[];
    if (scenario.mysticCodeId != null) {
      final int? mcId = int.tryParse(scenario.mysticCodeId!.value);
      if (mcId != null && !_mysticCodeIds.contains(mcId)) {
        issues.add(
          MappingValidationIssue(
            entityKind: 'mystic_code',
            entityId: '$mcId',
            summary: '御主礼装 #$mcId 在本地 ${expectedServer.code} 映射表中缺失',
          ),
        );
      }
    }
    for (final BattleFormationSlot slot in scenario.formation) {
      if (slot.servantId == null) continue;
      final int? sn = int.tryParse(slot.servantId!.value);
      if (sn != null && !_servantSns.contains(sn)) {
        issues.add(
          MappingValidationIssue(
            entityKind: 'servant',
            entityId: '$sn',
            summary: '从者 SN=$sn 在本地 ${expectedServer.code} 映射表中缺失',
          ),
        );
      }
    }
    return List<MappingValidationIssue>.unmodifiable(issues);
  }

  void _indexTables() {
    final Set<int> svts = <int>{};
    final Object? rawSvtInfo = mappingData['servantInfo'];
    if (rawSvtInfo is Map<Object?, Object?>) {
      for (final Object? entry in rawSvtInfo.values) {
        if (entry is Map<Object?, Object?>) {
          final int? sn = (entry['SN'] as num?)?.toInt();
          if (sn != null) svts.add(sn);
        }
      }
    }
    _servantSns = Set<int>.unmodifiable(svts);

    final Set<int> skills = <int>{};
    final Object? rawSkills = mappingData['baseSkills'];
    if (rawSkills is List<Object?>) {
      for (final Object? s in rawSkills) {
        if (s is Map<Object?, Object?>) {
          final int? id = (s['id'] as num?)?.toInt();
          if (id != null) skills.add(id);
        }
      }
    }
    _skillIds = Set<int>.unmodifiable(skills);

    final Set<int> mcs = <int>{};
    final Object? rawMcs = mappingData['mysticCodes'];
    if (rawMcs is List<Object?>) {
      for (final Object? mc in rawMcs) {
        if (mc is Map<Object?, Object?>) {
          final int? id = (mc['id'] as num?)?.toInt();
          if (id != null) mcs.add(id);
        }
      }
    }
    _mysticCodeIds = Set<int>.unmodifiable(mcs);
  }
}

/// Read-only local cache of [ConverterMappingContext]s keyed by
/// `(region, mappingVersion)`.
final class ConverterContextCache {
  final Map<String, ConverterMappingContext> _entries =
      <String, ConverterMappingContext>{};

  ConverterMappingContext getOrCreate({
    required Region region,
    required String mappingVersion,
    required Map<String, Object?> mappingData,
  }) {
    final String key = '${region.code}|$mappingVersion';
    return _entries.putIfAbsent(
      key,
      () => ConverterMappingContext(
        region: region,
        mappingVersion: mappingVersion,
        mappingData: mappingData,
      ),
    );
  }

  ConverterMappingContext? lookup(Region region, String mappingVersion) =>
      _entries['${region.code}|$mappingVersion'];
}

Map<String, Object?> _freezeMap(Map<String, Object?> src) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<String, Object?> e in src.entries)
        e.key: _freezeVal(e.value),
    });

Object? _freezeVal(Object? v) {
  if (v is Map<Object?, Object?>) {
    return Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<Object?, Object?> e in v.entries)
        '${e.key}': _freezeVal(e.value),
    });
  }
  if (v is List<Object?>) {
    return List<Object?>.unmodifiable(
      <Object?>[for (final Object? item in v) _freezeVal(item)],
    );
  }
  return v;
}
