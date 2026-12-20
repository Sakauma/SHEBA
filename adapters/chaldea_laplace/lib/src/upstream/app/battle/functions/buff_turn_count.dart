// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/buff_turn_count.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'dart:math';

import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/models.dart';

import '../models/battle.dart';

// FuncType.shortenBuffturn:
// FuncType.extendBuffturn:
// FuncType.shortenBuffcount:
// FuncType.extendBuffcount:
class BuffTurnCount {
  const BuffTurnCount._();

  static void changeBuffValue(
    BattleData battleData,
    FuncType funcType,
    DataVals dataVals,
    List<BattleServantData> targets,
  ) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    int value = dataVals.Value ?? 0;
    final bool isTurn = funcType == FuncType.shortenBuffturn || funcType == FuncType.extendBuffturn;
    final bool isShorten = funcType == FuncType.shortenBuffturn || funcType == FuncType.shortenBuffcount;
    if (isShorten) {
      value *= -1;
    }
    if (isTurn) {
      value *= 2;
    }
    for (final target in targets) {
      final success = _changeBuffValue(battleData, target, value, dataVals, isTurn);
      battleData.setFuncResult(target.uniqueId, success);
    }
  }

  static bool _changeBuffValue(
    BattleData battleData,
    BattleServantData svt,
    int changeValue,
    DataVals dataVals,
    bool isTurn,
  ) {
    final List<int> targetIndiv = dataVals.TargetList ?? [];
    if (targetIndiv.isEmpty) return false;

    bool changed = false;

    final ignoreIndivUnreleaseable = dataVals.isIgnoreIndivUnreleaseable;
    final buffs = svt.getBuffsWithTraits(targetIndiv, ignoreIndivUnreleaseable: ignoreIndivUnreleaseable);
    for (final buff in buffs) {
      final minValue = dataVals.isAllowRemoveBuff ? 0 : 1;
      if (isTurn && buff.logicTurn > 0) {
        buff.logicTurn = max(buff.logicTurn + changeValue, minValue);
        changed = true;
      } else if (!isTurn && buff.count > 0) {
        buff.count = max(buff.count + changeValue, minValue);
        changed = true;
      }
    }

    return changed;
  }
}
