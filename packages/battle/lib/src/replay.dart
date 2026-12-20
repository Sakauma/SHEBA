// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'minimum_damage.dart';
import 'ports.dart';
import 'scenario.dart';
import 'session.dart';
import 'trace.dart';

/// Turn-by-turn minimum-roll (`random = 900`) battle verifier built strictly
/// atop [BattleSessionCoordinator] + [BattleEnginePort] (`03-MODULES.md` § P5.02).
///
/// Never writes approximate damage formulas or applies an extra 0.9x multiplier;
/// all damage, overkill, NP refund, stars, and enemy HP come verbatim from the
/// real engine running on a sanitized working copy of the scenario.
final class BattleTurnVerifier {
  BattleTurnVerifier({required this.coordinator});

  final BattleSessionCoordinator coordinator;

  /// Runs a full minimum-roll replay on a sanitized working copy of [scenario]
  /// (leaving [scenario] 100% immutable).
  ///
  /// Missing interactive branch decisions return a structured
  /// [BattleVerificationStatus.pausedMissingDecision] report with exact action
  /// index instead of guessing or crashing silently.
  Future<BattleVerificationReport> verifyMinimumRoll({
    required String sessionId,
    required RequestContext context,
    required BattleScenario scenario,
  }) async {
    final MinimumRollSanitizationResult sanitized =
        MinimumRollEnforcer.enforce(scenario);

    try {
      final BattleSessionResult result = await coordinator.runSession(
        BattleSessionRequest(
          sessionId: sessionId,
          context: context,
          scenario: sanitized.workingCopy,
          enforceMinimumRandomRoll: true,
          ignoreCustomDamageSelections: true,
          offlineOnly: true,
        ),
      );

      final List<TurnTraceSummary> turns =
          TurnTraceSummary.fromSteps(result.trace);
      final List<int> survivingHp = result.trace.isEmpty
          ? const <int>[]
          : result.trace.last.enemyHp;

      return BattleVerificationReport(
        sessionId: sessionId,
        scenarioId: scenario.scenarioId,
        region: scenario.region,
        dataVersion: scenario.dataVersion,
        templateRevision: scenario.templateRevision,
        status: result.isVictory
            ? BattleVerificationStatus.verifiedWin
            : BattleVerificationStatus.verifiedNotCleared,
        isBattleWin: result.isVictory,
        clampedHighRollActionCount: sanitized.clampedActionCount,
        strippedCustomDamageSelections:
            sanitized.strippedCustomDamageSelections,
        steps: result.trace,
        turns: turns,
        survivingEnemyHp: survivingHp,
        exportedShareData: result.exportedShareData,
      );
    } on ShebaError catch (error) {
      final String code = error.causeCode ?? '';
      if (code.contains('missing_decision')) {
        return BattleVerificationReport(
          sessionId: sessionId,
          scenarioId: scenario.scenarioId,
          region: scenario.region,
          dataVersion: scenario.dataVersion,
          templateRevision: scenario.templateRevision,
          status: BattleVerificationStatus.pausedMissingDecision,
          isBattleWin: false,
          clampedHighRollActionCount: sanitized.clampedActionCount,
          strippedCustomDamageSelections:
              sanitized.strippedCustomDamageSelections,
          steps: const <BattleTraceStep>[],
          turns: const <TurnTraceSummary>[],
          survivingEnemyHp: const <int>[],
          pausedReason: error.summary,
          missingDecisionActionIndex: _extractActionIndex(error),
        );
      }
      if (error.kind == ShebaFailureKind.missingData) {
        return BattleVerificationReport(
          sessionId: sessionId,
          scenarioId: scenario.scenarioId,
          region: scenario.region,
          dataVersion: scenario.dataVersion,
          templateRevision: scenario.templateRevision,
          status: BattleVerificationStatus.failedMissingData,
          isBattleWin: false,
          clampedHighRollActionCount: sanitized.clampedActionCount,
          strippedCustomDamageSelections:
              sanitized.strippedCustomDamageSelections,
          steps: const <BattleTraceStep>[],
          turns: const <TurnTraceSummary>[],
          survivingEnemyHp: const <int>[],
          pausedReason: error.summary,
        );
      }
      rethrow;
    }
  }

  /// Cross-checks a standalone single-NP minimum-roll calculation against the
  /// exact corresponding first NP attack action inside a full battle replay
  /// under identical preconditions (`03-MODULES.md` § P5.02 acceptance).
  Future<({
    int standaloneDamage,
    int fullBattleDamage,
    bool exactMatch,
  })> verifyStandaloneNpAgainstFullBattle({
    required String standaloneSessionId,
    required String fullBattleSessionId,
    required RequestContext context,
    required BattleScenario standaloneNpScenario,
    required BattleScenario fullBattleScenario,
    required int standaloneAttackActionIndex,
    required int fullBattleAttackActionIndex,
    int targetSlot = 0,
  }) async {
    final BattleVerificationReport standalone = await verifyMinimumRoll(
      sessionId: standaloneSessionId,
      context: context,
      scenario: standaloneNpScenario,
    );
    final BattleVerificationReport full = await verifyMinimumRoll(
      sessionId: fullBattleSessionId,
      context: context.nextRequest(requestId: context.requestId + 1),
      scenario: fullBattleScenario,
    );

    final int standaloneDmg = _damageAt(
      standalone.steps,
      actionIndex: standaloneAttackActionIndex,
      targetSlot: targetSlot,
    );
    final int fullDmg = _damageAt(
      full.steps,
      actionIndex: fullBattleAttackActionIndex,
      targetSlot: targetSlot,
    );

    return (
      standaloneDamage: standaloneDmg,
      fullBattleDamage: fullDmg,
      exactMatch: standaloneDmg == fullDmg && standaloneDmg > 0,
    );
  }

  static int _damageAt(
    List<BattleTraceStep> steps, {
    required int actionIndex,
    required int targetSlot,
  }) {
    if (actionIndex < 0 || actionIndex >= steps.length) return 0;
    final List<int> dmg = steps[actionIndex].damageByTarget;
    if (targetSlot < 0 || targetSlot >= dmg.length) return 0;
    return dmg[targetSlot];
  }

  static int? _extractActionIndex(ShebaError error) {
    final String haystack =
        '${error.summary} ${error.diagnosticDetail ?? ''}';
    final RegExpMatch? m =
        RegExp(r'action(?:Index)?[=:\s]+(\d+)', caseSensitive: false)
            .firstMatch(haystack);
    return m == null ? null : int.tryParse(m.group(1)!);
  }
}
