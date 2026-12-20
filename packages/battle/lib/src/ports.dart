// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'scenario.dart';

/// Pure-Dart per-action battle trace snapshot (`03-MODULES.md` § P5.01–P5.02).
final class BattleTraceStep {
  BattleTraceStep({
    required this.actionIndex,
    required this.wave,
    required this.turn,
    required this.actionId,
    required List<String?> onFieldAllies,
    required List<int> enemyHp,
    required List<int> allyNp,
    required List<int> damageByTarget,
    required this.waveChanged,
    required this.isBattleWin,
    List<String?> backupAllies = const <String?>[],
    this.enemyTargetIndex = 0,
    this.playerTargetIndex = 0,
    List<int> allyHp = const <int>[],
    List<int> npDelta = const <int>[],
    this.criticalStarsX100 = 0,
    List<int> buffCounts = const <int>[],
    List<String> decisionIds = const <String>[],
  })  : onFieldAllies = List<String?>.unmodifiable(onFieldAllies),
        backupAllies = List<String?>.unmodifiable(backupAllies),
        allyHp = List<int>.unmodifiable(allyHp),
        enemyHp = List<int>.unmodifiable(enemyHp),
        allyNp = List<int>.unmodifiable(allyNp),
        npDelta = List<int>.unmodifiable(npDelta),
        damageByTarget = List<int>.unmodifiable(damageByTarget),
        buffCounts = List<int>.unmodifiable(buffCounts),
        decisionIds = List<String>.unmodifiable(decisionIds);

  final int actionIndex;
  final int wave;
  final int turn;
  final String actionId;
  final List<String?> onFieldAllies;
  final List<String?> backupAllies;
  final int enemyTargetIndex;
  final int playerTargetIndex;
  final List<int> allyHp;
  final List<int> enemyHp;
  final List<int> allyNp;
  final List<int> npDelta;
  final List<int> damageByTarget;
  final int criticalStarsX100;
  final List<int> buffCounts;
  final bool waveChanged;
  final bool isBattleWin;
  final List<String> decisionIds;

  Map<String, Object?> toJson() => <String, Object?>{
        'actionIndex': actionIndex,
        'wave': wave,
        'turn': turn,
        'actionId': actionId,
        'onFieldAllies': onFieldAllies,
        'backupAllies': backupAllies,
        'enemyTargetIndex': enemyTargetIndex,
        'playerTargetIndex': playerTargetIndex,
        'allyHp': allyHp,
        'enemyHp': enemyHp,
        'allyNp': allyNp,
        'npDelta': npDelta,
        'damageByTarget': damageByTarget,
        'criticalStarsX100': criticalStarsX100,
        'buffCounts': buffCounts,
        'waveChanged': waveChanged,
        'isBattleWin': isBattleWin,
        'decisionIds': decisionIds,
      };
}

/// First field-level mismatch located between two battle traces.
final class BattleTraceMismatch {
  const BattleTraceMismatch({
    required this.wave,
    required this.turn,
    required this.actionIndex,
    required this.field,
    required this.expected,
    required this.actual,
  });

  final int wave;
  final int turn;
  final int actionIndex;
  final String field;
  final Object? expected;
  final Object? actual;

  @override
  String toString() =>
      'Wave $wave, Turn $turn, Action $actionIndex, field $field: '
      'expected=$expected, actual=$actual';
}

/// Compares two [BattleTraceStep] sequences and returns the first field-level
/// mismatch (`Wave W, Turn T, Action A, field <F>`), or `null` when identical.
BattleTraceMismatch? diffBattleTraces(
  List<BattleTraceStep> expected,
  List<BattleTraceStep> actual,
) {
  if (expected.length != actual.length) {
    return BattleTraceMismatch(
      wave: 0,
      turn: 0,
      actionIndex: expected.length < actual.length
          ? expected.length
          : actual.length,
      field: 'trace.length',
      expected: expected.length,
      actual: actual.length,
    );
  }
  for (int i = 0; i < expected.length; i++) {
    final BattleTraceStep e = expected[i];
    final BattleTraceStep a = actual[i];
    BattleTraceMismatch? check(String field, Object? ev, Object? av) {
      if (!_eq(ev, av)) {
        return BattleTraceMismatch(
          wave: e.wave,
          turn: e.turn,
          actionIndex: e.actionIndex,
          field: field,
          expected: ev,
          actual: av,
        );
      }
      return null;
    }

    final BattleTraceMismatch? m = check('actionIndex', e.actionIndex, a.actionIndex) ??
        check('wave', e.wave, a.wave) ??
        check('turn', e.turn, a.turn) ??
        check('actionId', e.actionId, a.actionId) ??
        check('onFieldAllies', e.onFieldAllies, a.onFieldAllies) ??
        check('backupAllies', e.backupAllies, a.backupAllies) ??
        check('enemyTargetIndex', e.enemyTargetIndex, a.enemyTargetIndex) ??
        check('playerTargetIndex', e.playerTargetIndex, a.playerTargetIndex) ??
        check('allyHp', e.allyHp, a.allyHp) ??
        check('enemyHp', e.enemyHp, a.enemyHp) ??
        check('allyNp', e.allyNp, a.allyNp) ??
        check('npDelta', e.npDelta, a.npDelta) ??
        check('damageByTarget', e.damageByTarget, a.damageByTarget) ??
        check('criticalStarsX100', e.criticalStarsX100, a.criticalStarsX100) ??
        check('buffCounts', e.buffCounts, a.buffCounts) ??
        check('waveChanged', e.waveChanged, a.waveChanged) ??
        check('isBattleWin', e.isBattleWin, a.isBattleWin);
    if (m != null) return m;
  }
  return null;
}

bool _eq(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_eq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Immutable request dispatched across [BattleEnginePort].
final class BattleSessionRequest {
  BattleSessionRequest({
    required this.sessionId,
    required this.context,
    required this.scenario,
    this.enforceMinimumRandomRoll = true,
    this.ignoreCustomDamageSelections = true,
    this.offlineOnly = true,
  }) {
    if (sessionId.trim().isEmpty) {
      throw const FormatException('sessionId must not be empty');
    }
  }

  final String sessionId;
  final RequestContext context;
  final BattleScenario scenario;
  final bool enforceMinimumRandomRoll;
  final bool ignoreCustomDamageSelections;
  final bool offlineOnly;
}

/// Verified outcome returned by [BattleEnginePort] (`03-MODULES.md` § P5.01 item 4).
final class BattleSessionResult {
  BattleSessionResult({
    required this.sessionId,
    required this.scenarioId,
    required this.region,
    required this.dataVersion,
    required this.templateRevision,
    required List<BattleTraceStep> trace,
    required this.isVictory,
    required this.isVerifiedMinimumRoll,
    Map<String, Object?>? exportedShareData,
  })  : trace = List<BattleTraceStep>.unmodifiable(trace),
        exportedShareData = exportedShareData == null
            ? null
            : Map<String, Object?>.unmodifiable(exportedShareData);

  final String sessionId;
  final String scenarioId;
  final Region region;
  final String dataVersion;
  final int templateRevision;
  final List<BattleTraceStep> trace;
  final bool isVictory;
  final bool isVerifiedMinimumRoll;

  /// Preserves the `BattleRuntime.getShareData` conversion entrypoint for P6.
  final Map<String, Object?>? exportedShareData;
}

/// Pure-Dart battle engine port implemented by `LaplaceBattleEngineAdapter`
/// inside `adapters/chaldea_laplace/` (zero Flutter or Chaldea imports here!).
abstract interface class BattleEnginePort {
  Future<BattleSessionResult> executeSession(BattleSessionRequest request);

  /// Verifies that a skill ID exists in the loaded offline catalog (fails with
  /// structured [ShebaError] instead of issuing a network request).
  Future<void> verifySkillAvailable(DecimalId skillId);
}
