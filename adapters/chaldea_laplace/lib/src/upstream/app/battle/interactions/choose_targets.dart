// SPDX-License-Identifier: AGPL-3.0-only
// Headless ChooseTargetsDialog port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';
import '../../../models/gamedata/gamedata.dart';
import '../models/battle.dart';

class ChooseTargetsDialog {
  ChooseTargetsDialog._();

  static Future<List<BattleServantData>?> show(
    BattleData battleData, {
    required FuncTargetType targetType,
    required List<BattleServantData> targets,
    int maxCount = 1,
    int minCount = 1,
    bool autoConfirmOneTarget = false,
  }) async {
    if (autoConfirmOneTarget && targets.length == 1 && minCount == 1 && maxCount == 1) {
      return <BattleServantData>[targets.single];
    }
    final session = LaplaceSessionContext.current;
    final int idx = await session.decisionPort.nextSelection(
      kind: BattleDecisionKind.ptRandom,
      wave: battleData.waveCount,
      turn: battleData.turnCount,
      actionIndex: session.currentActionIndex,
    );
    if (idx < 0 || idx >= targets.length) {
      throw LaplaceErrors.missingDecision(
        kind: BattleDecisionKind.ptRandom,
        wave: battleData.waveCount,
        turn: battleData.turnCount,
        actionIndex: session.currentActionIndex,
      );
    }
    return <BattleServantData>[targets[idx]];
  }
}
