// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'contract.dart';
import 'laplace_runner.dart';
import 'ports/session_context.dart';

/// Bridges pure-Dart [BattleEnginePort] (`packages/battle`) directly onto
/// P0.04's verified 113-file [LaplaceBattleEngine] (`adapters/chaldea_laplace`)
/// under strict offline isolation (`OfflineStrictResourcePort`).
final class LaplaceBattleEngineAdapter implements BattleEnginePort {
  LaplaceBattleEngineAdapter({
    this.defaultScenario,
    BattleResourcePort? resourcePort,
    this.decisionPort,
    this.loggerPort,
  }) : _resourcePort = resourcePort ?? const OfflineStrictResourcePort();

  final LaplaceReplayScenario? defaultScenario;
  final BattleResourcePort _resourcePort;
  final BattleDecisionPort? decisionPort;
  final BattleLoggerPort? loggerPort;

  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    if (_resourcePort.allowNetworkFallback) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Laplace 离线适配层禁止启用网络回退端口。',
        causeCode: 'laplace.network_fallback_forbidden',
      );
    }

    final LaplaceReplayScenario replayScenario = _resolveReplayScenario(request);
    final LaplaceBattleEngine engine = LaplaceBattleEngine(
      scenario: replayScenario,
      resourcePort: _resourcePort,
      decisionPort: decisionPort,
      loggerPort: loggerPort ?? MemoryBattleLoggerPort(),
    );

    final LaplaceSimulationRequest simReq = LaplaceSimulationRequest(
      context: request.context,
      region: request.scenario.region,
      questId: request.scenario.questId,
      phase: request.scenario.phase,
      dataVersion: request.scenario.dataVersion,
      actionIds: request.scenario.actionIds.isNotEmpty
          ? request.scenario.actionIds
          : replayScenario.actionIds,
      randomRoll: LaplaceUpstreamPin.attackRateRandomMin,
      ignoreCustomDamageSelections: request.ignoreCustomDamageSelections,
    );

    final List<LaplaceTraceStep> rawTrace = await engine.simulate(simReq);
    final List<BattleTraceStep> trace = <BattleTraceStep>[
      for (final LaplaceTraceStep step in rawTrace)
        BattleTraceStep(
          actionIndex: step.actionIndex,
          wave: step.wave,
          turn: step.turn,
          actionId: step.actionId,
          onFieldAllies: step.onFieldAllies,
          backupAllies: step.backupAllies,
          enemyTargetIndex: step.enemyTargetIndex,
          playerTargetIndex: step.playerTargetIndex,
          allyHp: step.allyHp,
          enemyHp: step.enemyHp,
          allyNp: step.allyNp,
          npDelta: step.npDelta,
          damageByTarget: step.damageByTarget,
          criticalStarsX100: step.criticalStarsX100,
          buffCounts: step.buffCounts,
          waveChanged: step.waveChanged,
          isBattleWin: step.isBattleWin,
        ),
    ];

    return BattleSessionResult(
      sessionId: request.sessionId,
      scenarioId: request.scenario.scenarioId,
      region: request.scenario.region,
      dataVersion: request.scenario.dataVersion,
      templateRevision: request.scenario.templateRevision,
      trace: trace,
      isVictory: trace.isNotEmpty && trace.last.isBattleWin,
      isVerifiedMinimumRoll: request.enforceMinimumRandomRoll &&
          request.ignoreCustomDamageSelections,
      exportedShareData: <String, Object?>{
        'scenarioId': replayScenario.scenarioId,
        'dataVersion': replayScenario.dataVersion,
        'questId': replayScenario.questId,
        'phase': replayScenario.phase,
        'formation': replayScenario.formationJson,
        'actions': replayScenario.actionsJson,
        if (replayScenario.delegateJson != null)
          'delegate': replayScenario.delegateJson,
      },
    );
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {
    final LaplaceReplayScenario? sc = defaultScenario;
    if (sc == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '未加载离线 Laplace 目录，无法核验技能可用性。',
        causeCode: 'laplace.missing_scenario_catalog',
      );
    }
    final int? numericId = int.tryParse(skillId.value);
    if (numericId == null) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '非法技能 ID：${skillId.value}',
        causeCode: 'laplace.invalid_skill_id',
      );
    }
    final LaplaceBattleEngine engine = LaplaceBattleEngine(
      scenario: sc,
      resourcePort: _resourcePort,
      decisionPort: decisionPort,
      loggerPort: loggerPort ?? MemoryBattleLoggerPort(),
    );
    await engine.probeLoadSkill(numericId);
  }

  LaplaceReplayScenario _resolveReplayScenario(BattleSessionRequest request) {
    final Map<String, Object?>? payload = request.scenario.rawEnginePayload;
    if (payload != null) {
      return LaplaceReplayScenario.fromJson(payload);
    }
    if (defaultScenario != null) {
      return defaultScenario!;
    }
    throw const ShebaError(
      kind: ShebaFailureKind.missingData,
      summary: '缺少 Laplace 离线关卡数据包（rawEnginePayload）。',
      causeCode: 'laplace.missing_engine_payload',
    );
  }
}
