// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/gain_hp_from_targets.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'dart:math';

import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/functions/function_executor.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/utils/battle_utils.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

class GainHpFromTargets {
  GainHpFromTargets._();

  static Future<void> gainHpFromTargets(
    BattleData battleData,
    DataVals dataVals,
    BattleServantData receiver,
    BattleServantData? targetedAlly,
    BattleServantData? targetedEnemy,
  ) async {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    final dependFunction = await getDependFunc(battleData, dataVals);
    final dependVal = dataVals.DependFuncVals!;
    final checkValue = dependVal.Value!;

    final previousHp = receiver.hp;
    // denoting who should receive the absorbed hp
    int gainValue = 0;
    for (final absorbTarget in await FunctionExecutor.acquireFunctionTarget(
      battleData,
      dependFunction.funcTargetType,
      receiver,
      funcId: dependFunction.funcId,
      targetedAlly: receiver,
      targetedEnemy: battleData.targetedEnemy,
    )) {
      gainValue += min(absorbTarget.hp - 1, checkValue);
    }

    receiver.heal(gainValue);
    receiver.procAccumulationDamage(previousHp);
    battleData.setFuncResult(receiver.uniqueId, true);

    final NiceFunction niceFunction = NiceFunction(
      funcId: dependFunction.funcId,
      funcType: dependFunction.funcType,
      funcTargetType: dependFunction.funcTargetType,
      funcTargetTeam: dependFunction.funcTargetTeam,
      funcPopupText: dependFunction.funcPopupText,
      funcPopupIcon: dependFunction.funcPopupIcon,
      functvals: dependFunction.functvals,
      funcquestTvals: dependFunction.funcquestTvals,
      funcGroup: dependFunction.funcGroup,
      vals: dependFunction.vals,
      buffs: dependFunction.buffs,
      svals: [dependVal],
    );

    // we provisioned only one dataVal
    await FunctionExecutor.executeFunctions(
      battleData,
      [niceFunction],
      1,
      activator: receiver,
      targetedAlly: targetedAlly,
      targetedEnemy: targetedEnemy,
    );
  }
}
