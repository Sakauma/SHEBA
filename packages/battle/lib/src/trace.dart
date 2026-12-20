// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'minimum_damage.dart';
import 'ports.dart';

/// Outcome status of a minimum-roll turn-by-turn battle verification.
enum BattleVerificationStatus {
  verifiedWin('verified_win', '最低乱数验证通过'),
  verifiedNotCleared('verified_not_cleared', '最低乱数未击杀/未通关'),
  pausedMissingDecision('paused_missing_decision', '缺少分歧选择，已暂停待补选'),
  failedMissingData('failed_missing_data', '缺少离线战斗资料');

  const BattleVerificationStatus(this.code, this.label);

  final String code;
  final String label;
}

/// Per-(wave, turn) aggregated trace summary built strictly from real engine
/// [BattleTraceStep] outputs (never approximated or double-scaled).
final class TurnTraceSummary {
  TurnTraceSummary({
    required this.wave,
    required this.turn,
    required List<BattleTraceStep> steps,
    required List<int> damageByTarget,
    required List<int> npDelta,
    required List<int> remainingEnemyHp,
    required this.endingCriticalStarsX100,
    required this.waveCleared,
    required this.isBattleWin,
  })  : steps = List<BattleTraceStep>.unmodifiable(steps),
        damageByTarget = List<int>.unmodifiable(damageByTarget),
        npDelta = List<int>.unmodifiable(npDelta),
        remainingEnemyHp = List<int>.unmodifiable(remainingEnemyHp);

  final int wave;
  final int turn;
  final List<BattleTraceStep> steps;
  final List<int> damageByTarget;
  final List<int> npDelta;
  final List<int> remainingEnemyHp;
  final int endingCriticalStarsX100;
  final bool waveCleared;
  final bool isBattleWin;

  int get totalDamage =>
      damageByTarget.fold<int>(0, (int s, int d) => s + d);

  /// Aggregates ordered [BattleTraceStep]s into per-(wave, turn) summaries.
  static List<TurnTraceSummary> fromSteps(List<BattleTraceStep> trace) {
    if (trace.isEmpty) return const <TurnTraceSummary>[];

    final List<TurnTraceSummary> turns = <TurnTraceSummary>[];
    final List<BattleTraceStep> bucket = <BattleTraceStep>[];

    void flush() {
      if (bucket.isEmpty) return;
      final BattleTraceStep first = bucket.first;
      final BattleTraceStep last = bucket.last;

      int maxEnemySlots = 0;
      int maxAllySlots = 0;
      for (final BattleTraceStep s in bucket) {
        if (s.damageByTarget.length > maxEnemySlots) {
          maxEnemySlots = s.damageByTarget.length;
        }
        if (s.npDelta.length > maxAllySlots) {
          maxAllySlots = s.npDelta.length;
        }
      }

      final List<int> dmg = List<int>.filled(maxEnemySlots, 0);
      final List<int> np = List<int>.filled(maxAllySlots, 0);
      bool waveCleared = false;
      for (final BattleTraceStep s in bucket) {
        for (int i = 0; i < s.damageByTarget.length; i++) {
          dmg[i] += s.damageByTarget[i];
        }
        for (int i = 0; i < s.npDelta.length; i++) {
          np[i] += s.npDelta[i];
        }
        if (s.waveChanged || s.isBattleWin) {
          waveCleared = true;
        }
      }

      turns.add(
        TurnTraceSummary(
          wave: first.wave,
          turn: first.turn,
          steps: List<BattleTraceStep>.of(bucket),
          damageByTarget: dmg,
          npDelta: np,
          remainingEnemyHp: last.enemyHp,
          endingCriticalStarsX100: last.criticalStarsX100,
          waveCleared: waveCleared,
          isBattleWin: last.isBattleWin,
        ),
      );
      bucket.clear();
    }

    for (final BattleTraceStep step in trace) {
      if (bucket.isNotEmpty &&
          (bucket.last.wave != step.wave || bucket.last.turn != step.turn)) {
        flush();
      }
      bucket.add(step);
      if (step.waveChanged) {
        flush();
      }
    }
    flush();

    return List<TurnTraceSummary>.unmodifiable(turns);
  }
}

/// Machine-readable minimum-roll verification report (`03-MODULES.md` § P5.02).
final class BattleVerificationReport {
  BattleVerificationReport({
    required this.sessionId,
    required this.scenarioId,
    required this.region,
    required this.dataVersion,
    required this.templateRevision,
    required this.status,
    required this.isBattleWin,
    required this.clampedHighRollActionCount,
    required this.strippedCustomDamageSelections,
    required List<BattleTraceStep> steps,
    required List<TurnTraceSummary> turns,
    required List<int> survivingEnemyHp,
    this.randomRollUsed = MinimumRollEnforcer.kMinimumRandomRoll,
    this.pausedReason,
    this.missingDecisionActionIndex,
    Map<String, Object?>? exportedShareData,
  })  : steps = List<BattleTraceStep>.unmodifiable(steps),
        turns = List<TurnTraceSummary>.unmodifiable(turns),
        survivingEnemyHp = List<int>.unmodifiable(survivingEnemyHp),
        exportedShareData = exportedShareData == null
            ? null
            : Map<String, Object?>.unmodifiable(exportedShareData);

  final String sessionId;
  final String scenarioId;
  final Region region;
  final String dataVersion;
  final int templateRevision;
  final BattleVerificationStatus status;
  final bool isBattleWin;
  final int randomRollUsed;
  final int clampedHighRollActionCount;
  final bool strippedCustomDamageSelections;
  final List<BattleTraceStep> steps;
  final List<TurnTraceSummary> turns;
  final List<int> survivingEnemyHp;
  final String? pausedReason;
  final int? missingDecisionActionIndex;
  final Map<String, Object?>? exportedShareData;

  bool get minRollEnforced =>
      randomRollUsed == MinimumRollEnforcer.kMinimumRandomRoll;
}
