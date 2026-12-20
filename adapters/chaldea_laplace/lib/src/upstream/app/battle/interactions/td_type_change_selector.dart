// SPDX-License-Identifier: AGPL-3.0-only
// Headless TdTypeChangeSelector port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';
import '../../../models/gamedata/gamedata.dart';
import '../models/battle.dart';

class TdTypeChangeSelector {
  TdTypeChangeSelector._();

  static Future<int?> show(
    BattleData battleData,
    List<int> tdTypeChangeIds,
    List<int> tdIndexes,
    SelectTreasureDeviceInfo? selectTdInfo,
  ) async {
    final session = LaplaceSessionContext.current;
    return session.decisionPort.nextSelection(
      kind: BattleDecisionKind.tdTypeChange,
      wave: battleData.waveCount,
      turn: battleData.turnCount,
      actionIndex: session.currentActionIndex,
    );
  }
}
