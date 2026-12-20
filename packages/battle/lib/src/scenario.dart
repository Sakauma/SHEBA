// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable per-slot combat unit inside a [BattleScenario].
final class BattleFormationSlot {
  BattleFormationSlot({
    required this.slotIndex,
    this.servantId,
    this.level = 90,
    this.npLevel = 1,
    List<int> skillLevels = const <int>[10, 10, 10],
    List<int> appendSkillLevels = const <int>[0, 0, 0],
    this.ceId,
    this.ceLevel = 100,
    this.isSupport = false,
    this.isGrand = false,
  })  : skillLevels = List<int>.unmodifiable(skillLevels),
        appendSkillLevels = List<int>.unmodifiable(appendSkillLevels) {
    if (slotIndex < 0 || slotIndex > 5) {
      throw RangeError.range(slotIndex, 0, 5, 'slotIndex');
    }
    if (level < 1 || npLevel < 1) {
      throw const FormatException('Servant level and npLevel must be >= 1');
    }
  }

  final int slotIndex;
  final DecimalId? servantId;
  final int level;
  final int npLevel;
  final List<int> skillLevels;
  final List<int> appendSkillLevels;
  final DecimalId? ceId;
  final int ceLevel;
  final bool isSupport;
  final bool isGrand;

  BattleFormationSlot deepClone() => BattleFormationSlot(
        slotIndex: slotIndex,
        servantId: servantId,
        level: level,
        npLevel: npLevel,
        skillLevels: List<int>.of(skillLevels),
        appendSkillLevels: List<int>.of(appendSkillLevels),
        ceId: ceId,
        ceLevel: ceLevel,
        isSupport: isSupport,
        isGrand: isGrand,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'slotIndex': slotIndex,
        if (servantId != null) 'servantId': servantId!.value,
        'level': level,
        'npLevel': npLevel,
        'skillLevels': skillLevels,
        'appendSkillLevels': appendSkillLevels,
        if (ceId != null) 'ceId': ceId!.value,
        'ceLevel': ceLevel,
        'isSupport': isSupport,
        'isGrand': isGrand,
      };

  factory BattleFormationSlot.fromJson(Map<String, Object?> json) =>
      BattleFormationSlot(
        slotIndex: (json['slotIndex']! as num).toInt(),
        servantId: json['servantId'] is String
            ? DecimalId(json['servantId']! as String)
            : null,
        level: (json['level'] as num?)?.toInt() ?? 90,
        npLevel: (json['npLevel'] as num?)?.toInt() ?? 1,
        skillLevels: <int>[
          for (final Object? v
              in (json['skillLevels'] as List<Object?>?) ?? const <int>[10, 10, 10])
            (v! as num).toInt(),
        ],
        appendSkillLevels: <int>[
          for (final Object? v in (json['appendSkillLevels'] as List<Object?>?) ??
              const <int>[0, 0, 0])
            (v! as num).toInt(),
        ],
        ceId: json['ceId'] is String ? DecimalId(json['ceId']! as String) : null,
        ceLevel: (json['ceLevel'] as num?)?.toInt() ?? 100,
        isSupport: json['isSupport'] as bool? ?? false,
        isGrand: json['isGrand'] as bool? ?? false,
      );
}

/// Immutable support-slot configuration preserved alongside [BattleScenario].
final class BattleSupportSpec {
  BattleSupportSpec({
    this.servantId,
    this.npLevel = 1,
    List<int> skillLevels = const <int>[10, 10, 10],
    this.ceId,
    this.ceMlb = true,
  }) : skillLevels = List<int>.unmodifiable(skillLevels);

  final DecimalId? servantId;
  final int npLevel;
  final List<int> skillLevels;
  final DecimalId? ceId;
  final bool ceMlb;

  BattleSupportSpec deepClone() => BattleSupportSpec(
        servantId: servantId,
        npLevel: npLevel,
        skillLevels: List<int>.of(skillLevels),
        ceId: ceId,
        ceMlb: ceMlb,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (servantId != null) 'servantId': servantId!.value,
        'npLevel': npLevel,
        'skillLevels': skillLevels,
        if (ceId != null) 'ceId': ceId!.value,
        'ceMlb': ceMlb,
      };

  factory BattleSupportSpec.fromJson(Map<String, Object?> json) =>
      BattleSupportSpec(
        servantId: json['servantId'] is String
            ? DecimalId(json['servantId']! as String)
            : null,
        npLevel: (json['npLevel'] as num?)?.toInt() ?? 1,
        skillLevels: <int>[
          for (final Object? v
              in (json['skillLevels'] as List<Object?>?) ?? const <int>[10, 10, 10])
            (v! as num).toInt(),
        ],
        ceId: json['ceId'] is String ? DecimalId(json['ceId']! as String) : null,
        ceMlb: json['ceMlb'] as bool? ?? true,
      );
}

/// Immutable battle simulation scenario (`03-MODULES.md` § P5.01 item 2).
///
/// Always constructed from a user-selected formation & fixed [dataVersion]
/// (never lets the solver invent teams on the fly, and deep-copied per session
/// so HP/NP/cooldowns never mutate Layer-2 account snapshots).
final class BattleScenario {
  BattleScenario({
    required this.scenarioId,
    required this.region,
    required this.questId,
    required this.phase,
    required this.enemyHash,
    required this.dataVersion,
    required this.templateRevision,
    required List<BattleFormationSlot> formation,
    List<String> fieldEffects = const <String>[],
    this.mysticCodeId,
    this.mysticCodeLevel = 10,
    this.support,
    Map<String, int> skillOverrides = const <String, int>{},
    List<Map<String, Object?>> actions = const <Map<String, Object?>>[],
    List<String> actionIds = const <String>[],
    Map<String, Object?>? delegateData,
    Map<String, Object?>? rawEnginePayload,
  })  : formation = List<BattleFormationSlot>.unmodifiable(
          <BattleFormationSlot>[for (final BattleFormationSlot s in formation) s.deepClone()],
        ),
        fieldEffects = List<String>.unmodifiable(fieldEffects),
        skillOverrides = Map<String, int>.unmodifiable(skillOverrides),
        actions = List<Map<String, Object?>>.unmodifiable(
          <Map<String, Object?>>[
            for (final Map<String, Object?> a in actions) _deepCloneMap(a),
          ],
        ),
        actionIds = List<String>.unmodifiable(actionIds),
        delegateData =
            delegateData == null ? null : _deepCloneMap(delegateData),
        rawEnginePayload =
            rawEnginePayload == null ? null : _deepCloneMap(rawEnginePayload) {
    if (scenarioId.trim().isEmpty) {
      throw const FormatException('scenarioId must not be empty');
    }
    if (phase <= 0) {
      throw RangeError.value(phase, 'phase', 'must be >= 1');
    }
    if (templateRevision <= 0) {
      throw RangeError.value(
        templateRevision,
        'templateRevision',
        'must be >= 1',
      );
    }
  }

  final String scenarioId;
  final Region region;
  final DecimalId questId;
  final int phase;
  final String enemyHash;
  final String dataVersion;
  final int templateRevision;
  final List<BattleFormationSlot> formation;
  final List<String> fieldEffects;
  final DecimalId? mysticCodeId;
  final int mysticCodeLevel;
  final BattleSupportSpec? support;
  final Map<String, int> skillOverrides;
  final List<Map<String, Object?>> actions;
  final List<String> actionIds;
  final Map<String, Object?>? delegateData;

  /// Opaque deep-cloned payload passed through to a concrete [BattleEnginePort]
  /// adapter (e.g. `LaplaceBattleEngineAdapter`) without coupling `sheba_battle`
  /// to Chaldea's internal JSON schema.
  final Map<String, Object?>? rawEnginePayload;

  /// Returns a completely independent deep copy for isolated session execution.
  BattleScenario deepClone() => BattleScenario(
        scenarioId: scenarioId,
        region: region,
        questId: questId,
        phase: phase,
        enemyHash: enemyHash,
        dataVersion: dataVersion,
        templateRevision: templateRevision,
        formation: <BattleFormationSlot>[
          for (final BattleFormationSlot s in formation) s.deepClone(),
        ],
        fieldEffects: List<String>.of(fieldEffects),
        mysticCodeId: mysticCodeId,
        mysticCodeLevel: mysticCodeLevel,
        support: support?.deepClone(),
        skillOverrides: Map<String, int>.of(skillOverrides),
        actions: <Map<String, Object?>>[
          for (final Map<String, Object?> a in actions) _deepCloneMap(a),
        ],
        actionIds: List<String>.of(actionIds),
        delegateData: delegateData == null ? null : _deepCloneMap(delegateData!),
        rawEnginePayload:
            rawEnginePayload == null ? null : _deepCloneMap(rawEnginePayload!),
      );

  static Map<String, Object?> _deepCloneMap(Map<String, Object?> src) =>
      Map<String, Object?>.unmodifiable(<String, Object?>{
        for (final MapEntry<String, Object?> e in src.entries)
          e.key: _deepCloneValue(e.value),
      });

  static Object? _deepCloneValue(Object? v) {
    if (v is Map<Object?, Object?>) {
      return Map<String, Object?>.unmodifiable(<String, Object?>{
        for (final MapEntry<Object?, Object?> e in v.entries)
          '${e.key}': _deepCloneValue(e.value),
      });
    }
    if (v is List<Object?>) {
      return List<Object?>.unmodifiable(
        <Object?>[for (final Object? item in v) _deepCloneValue(item)],
      );
    }
    return v;
  }
}
