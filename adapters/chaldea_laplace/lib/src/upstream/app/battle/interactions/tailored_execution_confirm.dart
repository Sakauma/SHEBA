// SPDX-License-Identifier: AGPL-3.0-only
// Headless TailoredExecutionConfirm port backed by BattleDecisionPort.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../../../../contract.dart';
import '../../../../ports/session_context.dart';

class TailoredExecutionConfirm {
  TailoredExecutionConfirm._();

  static Future<bool> show({
    required BuildContext context,
    required String description,
    required String details,
  }) async {
    final session = LaplaceSessionContext.current;
    final int picked = await session.decisionPort.nextSelection(
      kind: BattleDecisionKind.canActivate,
      wave: session.currentWave,
      turn: session.currentTurn,
      actionIndex: session.currentActionIndex,
    );
    return picked != 0;
  }
}
