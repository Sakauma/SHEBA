// SPDX-License-Identifier: AGPL-3.0-only
// Headless ReplaceMemberSelectionDialog port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import 'package:tuple/tuple.dart';

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';
import '../models/battle.dart';

class ReplaceMemberSelectionDialog {
  ReplaceMemberSelectionDialog._();

  static Future<Tuple2<BattleServantData, BattleServantData>?> show(
    BattleData battleData,
  ) async {
    final session = LaplaceSessionContext.current;
    final (int onFieldIdx, int backupIdx) =
        await session.decisionPort.nextReplaceMember(
      wave: battleData.waveCount,
      turn: battleData.turnCount,
      actionIndex: session.currentActionIndex,
    );
    if (onFieldIdx < 0 ||
        onFieldIdx >= battleData.onFieldAllyServants.length ||
        backupIdx < 0 ||
        backupIdx >= battleData.backupAllyServants.length) {
      throw LaplaceErrors.missingDecision(
        kind: BattleDecisionKind.replaceMember,
        wave: battleData.waveCount,
        turn: battleData.turnCount,
        actionIndex: session.currentActionIndex,
      );
    }
    final onField = battleData.onFieldAllyServants[onFieldIdx];
    final backup = battleData.backupAllyServants[backupIdx];
    if (onField == null || backup == null) {
      throw LaplaceErrors.missingDecision(
        kind: BattleDecisionKind.replaceMember,
        wave: battleData.waveCount,
        turn: battleData.turnCount,
        actionIndex: session.currentActionIndex,
      );
    }
    return Tuple2<BattleServantData, BattleServantData>(onField, backup);
  }
}
