// SPDX-License-Identifier: AGPL-3.0-only
// Headless FuncActSetSelector port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';
import '../../../models/gamedata/gamedata.dart';
import '../models/battle.dart';

class FuncActSetSelector {
  FuncActSetSelector._();

  static Future<int?> show(
    BattleData battleData,
    Map<int, List<NiceFunction>> actSets,
  ) async {
    final session = LaplaceSessionContext.current;
    return session.decisionPort.nextSelection(
      kind: BattleDecisionKind.actWeight,
      wave: battleData.waveCount,
      turn: battleData.turnCount,
      actionIndex: session.currentActionIndex,
    );
  }
}
