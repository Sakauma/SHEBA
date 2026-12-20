// SPDX-License-Identifier: AGPL-3.0-only

import 'scenario.dart';

/// Result of clamping a [BattleScenario] into a minimum-roll (`random = 900`)
/// working copy while leaving the original input payload completely immutable.
final class MinimumRollSanitizationResult {
  const MinimumRollSanitizationResult({
    required this.workingCopy,
    required this.clampedActionCount,
    required this.strippedCustomDamageSelections,
    required this.preservedBranchDecisionCount,
  });

  final BattleScenario workingCopy;
  final int clampedActionCount;
  final bool strippedCustomDamageSelections;
  final int preservedBranchDecisionCount;
}

/// Enforces `attackRateRandomMin = 900` on EVERY action of a deep-copied
/// [BattleScenario] working copy and strips custom `damageSelections` overrides
/// while preserving valid non-damage branch decisions (`03-MODULES.md` § P5.02).
///
/// The original [BattleScenario] is never mutated.
abstract final class MinimumRollEnforcer {
  static const int kMinimumRandomRoll = 900;

  static const Set<String> _forbiddenDamageDelegateKeys = <String>{
    'damageSelections',
    'damageRandomSelections',
    'customDamageSelections',
  };

  static const Set<String> _preservedBranchKeys = <String>{
    'replaceMemberIndexes',
    'actWeightSelections',
    'skillActSelectSelections',
    'tdTypeChanges',
    'ptRandomIndexes',
    'canActivateDecisions',
  };

  static MinimumRollSanitizationResult enforce(BattleScenario original) {
    int clampedActions = 0;
    bool strippedDamage = false;
    int preservedBranches = 0;

    List<Map<String, Object?>> sanitizeActions(List<Object?> rawList) {
      final List<Map<String, Object?>> out = <Map<String, Object?>>[];
      for (final Object? item in rawList) {
        if (item is! Map<Object?, Object?>) continue;
        final Map<String, Object?> copy = _mutableCloneMap(item);
        final Object? rawOpts = copy['options'];
        final Map<String, Object?> opts = rawOpts is Map<Object?, Object?>
            ? _mutableCloneMap(rawOpts)
            : <String, Object?>{};
        final int? existingRandom = (opts['random'] as num?)?.toInt();
        final bool tailored = opts['tailoredExecution'] == true;
        if ((existingRandom != null && existingRandom != kMinimumRandomRoll) ||
            tailored) {
          clampedActions += 1;
        }
        opts['random'] = kMinimumRandomRoll;
        opts['tailoredExecution'] = false;
        copy['options'] = opts;
        out.add(copy);
      }
      return out;
    }

    Map<String, Object?>? sanitizeDelegate(Map<Object?, Object?>? rawDelegate) {
      if (rawDelegate == null) return null;
      final Map<String, Object?> copy = _mutableCloneMap(rawDelegate);
      for (final String key in _forbiddenDamageDelegateKeys) {
        final Object? val = copy.remove(key);
        if (val is List<Object?> && val.isNotEmpty) {
          strippedDamage = true;
        } else if (val != null && val is! List<Object?>) {
          strippedDamage = true;
        }
      }
      for (final String key in _preservedBranchKeys) {
        final Object? val = copy[key];
        if (val is List<Object?>) {
          preservedBranches += val.length;
        }
      }
      return copy;
    }

    final List<Map<String, Object?>> cleanActions =
        sanitizeActions(original.actions);
    final Map<String, Object?>? cleanDelegate =
        sanitizeDelegate(original.delegateData);

    Map<String, Object?>? cleanRawPayload;
    if (original.rawEnginePayload != null) {
      final Map<String, Object?> payloadCopy =
          _mutableCloneMap(original.rawEnginePayload!);
      if (payloadCopy['actions'] is List<Object?>) {
        payloadCopy['actions'] =
            sanitizeActions(payloadCopy['actions']! as List<Object?>);
      }
      if (payloadCopy['delegate'] is Map<Object?, Object?>) {
        payloadCopy['delegate'] = sanitizeDelegate(
          payloadCopy['delegate']! as Map<Object?, Object?>,
        );
      }
      cleanRawPayload = payloadCopy;
    }

    final BattleScenario workingCopy = BattleScenario(
      scenarioId: original.scenarioId,
      region: original.region,
      questId: original.questId,
      phase: original.phase,
      enemyHash: original.enemyHash,
      dataVersion: original.dataVersion,
      templateRevision: original.templateRevision,
      formation: <BattleFormationSlot>[
        for (final BattleFormationSlot s in original.formation) s.deepClone(),
      ],
      fieldEffects: List<String>.of(original.fieldEffects),
      mysticCodeId: original.mysticCodeId,
      mysticCodeLevel: original.mysticCodeLevel,
      support: original.support?.deepClone(),
      skillOverrides: Map<String, int>.of(original.skillOverrides),
      actions: cleanActions,
      actionIds: List<String>.of(original.actionIds),
      delegateData: cleanDelegate,
      rawEnginePayload: cleanRawPayload,
    );

    return MinimumRollSanitizationResult(
      workingCopy: workingCopy,
      clampedActionCount: clampedActions,
      strippedCustomDamageSelections: strippedDamage,
      preservedBranchDecisionCount: preservedBranches,
    );
  }

  static Map<String, Object?> _mutableCloneMap(Map<Object?, Object?> src) =>
      <String, Object?>{
        for (final MapEntry<Object?, Object?> e in src.entries)
          '${e.key}': _mutableCloneValue(e.value),
      };

  static Object? _mutableCloneValue(Object? v) {
    if (v is Map<Object?, Object?>) {
      return _mutableCloneMap(v);
    }
    if (v is List<Object?>) {
      return <Object?>[for (final Object? item in v) _mutableCloneValue(item)];
    }
    return v;
  }
}
