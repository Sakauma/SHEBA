// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable upstream pin metadata verified against `upstream/versions.json`.
final class LaplaceUpstreamPin {
  const LaplaceUpstreamPin._();

  static const String sourceId = 'chaldea';
  static const String repo = 'chaldea-center/chaldea';
  static const String commit = '980ee5c7664f8707dce58c3dc35e417f298eb74d';
  static const String license = 'AGPL-3.0';
  static const String anchor = 'pubspec.yaml';

  /// Minimum random damage roll constant (`ConstData.constants.attackRateRandomMin`).
  static const int attackRateRandomMin = 900;
}

/// Kinds of missing battle data that must fail offline instead of calling AtlasApi.
enum MissingBattleResourceKind {
  skill,
  noblePhantasm,
  servant,
  craftEssence,
  functionData,
  ai,
  commonRelease,
}

/// Kinds of interactive battle decisions required from an explicit decision queue.
enum BattleDecisionKind {
  replaceMember,
  actWeight,
  skillActSelect,
  tdTypeChange,
  ptRandom,
  canActivate,
  allyTarget,
}

/// Read-only catalog port decoupling Laplace from Chaldea's global `db` singleton.
abstract interface class BattleCatalogPort {
  DataVersion get dataVersion;

  bool hasSkill(DecimalId skillId);
  bool hasServant(DecimalId servantId);
  bool hasQuestPhase(DecimalId questId, int phase);
}

/// Offline-safe resource loader port replacing Chaldea's direct `AtlasApi` calls.
abstract interface class BattleResourcePort {
  bool get allowNetworkFallback;

  Future<Map<String, Object?>?> resolveResource({
    required MissingBattleResourceKind kind,
    required DecimalId resourceId,
  });
}

/// Headless decision provider port replacing Chaldea's Flutter modal dialogs.
abstract interface class BattleDecisionPort {
  /// Returns `(onFieldIndex, backupIndex)` (zero-based) or throws [ShebaError].
  Future<(int, int)> nextReplaceMember({
    required int wave,
    required int turn,
    required int actionIndex,
  });

  /// Returns the selected branch index or throws [ShebaError].
  Future<int> nextSelection({
    required BattleDecisionKind kind,
    required int wave,
    required int turn,
    required int actionIndex,
  });
}

/// Structured battle trace log sink replacing `EasyLoading` and global `logger`.
abstract interface class BattleLoggerPort {
  void recordEvent({
    required int wave,
    required int turn,
    required String category,
    required String message,
  });
}

/// Immutable simulation request passed across the Laplace adapter boundary.
final class LaplaceSimulationRequest {
  LaplaceSimulationRequest({
    required this.context,
    required this.region,
    required this.questId,
    required this.phase,
    required this.dataVersion,
    required List<String> actionIds,
    this.randomRoll = LaplaceUpstreamPin.attackRateRandomMin,
    this.ignoreCustomDamageSelections = true,
  }) : actionIds = List<String>.unmodifiable(actionIds) {
    if (phase <= 0) {
      throw RangeError.value(phase, 'phase', 'phase must be > 0');
    }
    if (randomRoll != LaplaceUpstreamPin.attackRateRandomMin) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Minimum-damage replay requires randomRoll=900.',
        causeCode: 'laplace.non_minimum_random_roll',
      );
    }
    if (!ignoreCustomDamageSelections) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Minimum-damage replay cannot inject custom recorded damage selections.',
        causeCode: 'laplace.custom_damage_forbidden',
      );
    }
  }

  final RequestContext context;
  final Region region;
  final DecimalId questId;
  final int phase;
  final String dataVersion;
  final List<String> actionIds;
  final int randomRoll;
  final bool ignoreCustomDamageSelections;
}

/// Per-action trace snapshot compared by P0.04 differential tests.
final class LaplaceTraceStep {
  LaplaceTraceStep({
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
  })  : onFieldAllies = List<String?>.unmodifiable(onFieldAllies),
        backupAllies = List<String?>.unmodifiable(backupAllies),
        allyHp = List<int>.unmodifiable(allyHp),
        enemyHp = List<int>.unmodifiable(enemyHp),
        allyNp = List<int>.unmodifiable(allyNp),
        npDelta = List<int>.unmodifiable(npDelta),
        damageByTarget = List<int>.unmodifiable(damageByTarget),
        buffCounts = List<int>.unmodifiable(buffCounts);

  factory LaplaceTraceStep.fromJson(Map<String, Object?> json) {
    List<int> readIntList(String key) {
      final Object? raw = json[key];
      if (raw is! List<Object?>) return const <int>[];
      return raw.map((Object? e) => (e! as num).toInt()).toList(growable: false);
    }

    List<String?> readNullableStringList(String key) {
      final Object? raw = json[key];
      if (raw is! List<Object?>) return const <String?>[];
      return raw.map((Object? e) => e as String?).toList(growable: false);
    }

    return LaplaceTraceStep(
      actionIndex: (json['actionIndex']! as num).toInt(),
      wave: (json['wave']! as num).toInt(),
      turn: (json['turn']! as num).toInt(),
      actionId: json['actionId']! as String,
      onFieldAllies: readNullableStringList('onFieldAllies'),
      backupAllies: readNullableStringList('backupAllies'),
      enemyTargetIndex: (json['enemyTargetIndex'] as num?)?.toInt() ?? 0,
      playerTargetIndex: (json['playerTargetIndex'] as num?)?.toInt() ?? 0,
      allyHp: readIntList('allyHp'),
      enemyHp: readIntList('enemyHp'),
      allyNp: readIntList('allyNp'),
      npDelta: readIntList('npDelta'),
      damageByTarget: readIntList('damageByTarget'),
      criticalStarsX100: (json['criticalStarsX100'] as num?)?.toInt() ?? 0,
      buffCounts: readIntList('buffCounts'),
      waveChanged: json['waveChanged']! as bool,
      isBattleWin: json['isBattleWin']! as bool,
    );
  }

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
      };
}

/// First field-level mismatch located by the Laplace differential comparator.
final class LaplaceTraceMismatch {
  const LaplaceTraceMismatch({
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

/// Compares two per-action Laplace traces and returns the first field-level
/// mismatch (`Wave W, Turn T, Action A, field <F>`), or `null` if identical.
LaplaceTraceMismatch? diffLaplaceTraces(
  List<LaplaceTraceStep> expected,
  List<LaplaceTraceStep> actual,
) {
  final int minLen =
      expected.length < actual.length ? expected.length : actual.length;
  for (int i = 0; i < minLen; i++) {
    final LaplaceTraceStep exp = expected[i];
    final LaplaceTraceStep act = actual[i];
    final List<(String, Object?, Object?)> checks = <(String, Object?, Object?)>[
      ('actionIndex', exp.actionIndex, act.actionIndex),
      ('wave', exp.wave, act.wave),
      ('turn', exp.turn, act.turn),
      ('actionId', exp.actionId, act.actionId),
      ('onFieldAllies', exp.onFieldAllies, act.onFieldAllies),
      ('backupAllies', exp.backupAllies, act.backupAllies),
      ('enemyTargetIndex', exp.enemyTargetIndex, act.enemyTargetIndex),
      ('playerTargetIndex', exp.playerTargetIndex, act.playerTargetIndex),
      ('allyHp', exp.allyHp, act.allyHp),
      ('enemyHp', exp.enemyHp, act.enemyHp),
      ('allyNp', exp.allyNp, act.allyNp),
      ('npDelta', exp.npDelta, act.npDelta),
      ('damageByTarget', exp.damageByTarget, act.damageByTarget),
      ('criticalStarsX100', exp.criticalStarsX100, act.criticalStarsX100),
      ('buffCounts', exp.buffCounts, act.buffCounts),
      ('waveChanged', exp.waveChanged, act.waveChanged),
      ('isBattleWin', exp.isBattleWin, act.isBattleWin),
    ];
    for (final (String field, Object? expVal, Object? actVal) in checks) {
      if (!_deepEquals(expVal, actVal)) {
        return LaplaceTraceMismatch(
          wave: exp.wave,
          turn: exp.turn,
          actionIndex: exp.actionIndex,
          field: field,
          expected: expVal,
          actual: actVal,
        );
      }
    }
  }
  if (expected.length != actual.length) {
    final int wave = expected.isNotEmpty
        ? expected.last.wave
        : (actual.isNotEmpty ? actual.last.wave : 1);
    final int turn = expected.isNotEmpty
        ? expected.last.turn
        : (actual.isNotEmpty ? actual.last.turn : 1);
    return LaplaceTraceMismatch(
      wave: wave,
      turn: turn,
      actionIndex: minLen,
      field: 'traceLength',
      expected: expected.length,
      actual: actual.length,
    );
  }
  return null;
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Structured error factories shared by headless Laplace execution.
final class LaplaceErrors {
  const LaplaceErrors._();

  static ShebaError missingResource({
    required MissingBattleResourceKind kind,
    required DecimalId resourceId,
  }) {
    return ShebaError(
      kind: ShebaFailureKind.missingData,
      summary: 'Missing local battle resource ${kind.name}#$resourceId.',
      nextAction: 'Refresh game data catalog before replaying.',
      causeCode: 'laplace.missing_${kind.name}',
    );
  }

  static ShebaError missingDecision({
    required BattleDecisionKind kind,
    required int wave,
    required int turn,
    required int actionIndex,
  }) {
    return ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: 'Missing battle decision ${kind.name} at wave $wave turn $turn.',
      nextAction: 'Provide the required branch selection in the timeline.',
      diagnosticDetail: 'actionIndex=$actionIndex',
      causeCode: 'laplace.missing_decision.${kind.name}',
    );
  }
}

/// Top-level public port implemented in P0.04 / P5.01.
abstract interface class LaplaceBattlePort {
  Future<List<LaplaceTraceStep>> simulate(LaplaceSimulationRequest request);
}
