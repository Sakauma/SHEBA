// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/hasten_npturn.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/utils/battle_utils.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/const_data.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/vals.dart';

class HastenNpturn {
  HastenNpturn._();

  static Future<void> hastenNpturn(
    BattleData battleData,
    DataVals dataVals,
    BattleServantData? activator,
    Iterable<BattleServantData> targets, {
    bool isNegative = false,
  }) async {
    final functionRate = dataVals.Rate ?? 1000;

    for (final target in targets) {
      if (!target.isEnemy) continue;

      bool shouldChange = true;
      if (isNegative) {
        final resistRate = await target.getBuffValue(battleData, BuffAction.resistanceDelayNpturn, opponent: activator);
        shouldChange = await battleData.canActivateFunction(functionRate - resistRate);
      }

      if (shouldChange) {
        target.changeNPLineCount(isNegative ? -dataVals.Value! : dataVals.Value!);
        battleData.setFuncResult(target.uniqueId, true);
      }
    }
  }

  static Future<void> hastenNpturnFromConsumed(
    BattleData battleData,
    DataVals dataVals,
    int consumed,
    BattleServantData? activator,
    Iterable<BattleServantData> targets, {
    bool isNegative = false,
  }) async {
    final functionRate = dataVals.Rate ?? 1000;

    for (final target in targets) {
      if (!target.isEnemy) continue;

      bool shouldChange = true;
      if (isNegative) {
        final resistRate = await target.getBuffValue(battleData, BuffAction.resistanceDelayNpturn, opponent: activator);
        shouldChange = await battleData.canActivateFunction(functionRate - resistRate);
      }

      if (shouldChange && consumed > 0) {
        final changePercent = toModifier(isNegative ? -dataVals.Value! : dataVals.Value!);
        final lineChange = (consumed * changePercent).toInt();
        target.changeNPLineCount(lineChange);
        battleData.setFuncResult(target.uniqueId, true);
      }
    }
  }
}
