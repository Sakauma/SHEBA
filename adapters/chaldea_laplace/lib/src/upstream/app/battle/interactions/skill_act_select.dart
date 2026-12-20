// SPDX-License-Identifier: AGPL-3.0-only
// Headless SkillActSelectDialog port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';
import '../../../models/gamedata/gamedata.dart';
import '../models/battle.dart';

class SkillActSelectDialog {
  SkillActSelectDialog._();

  static Future<int> show(
    BattleData battleData,
    BattleServantData? activator,
    BaseSkill skill,
    int skillLevel,
  ) async {
    final session = LaplaceSessionContext.current;
    return session.decisionPort.nextSelection(
      kind: BattleDecisionKind.skillActSelect,
      wave: battleData.waveCount,
      turn: battleData.turnCount,
      actionIndex: session.currentActionIndex,
    );
  }
}
