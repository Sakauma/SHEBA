// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/add_field_change_to_field.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

class AddFieldChangeToField {
  AddFieldChangeToField._();

  static void addFieldChangeToField(
    BattleData battleData,
    Buff buff,
    DataVals dataVals,
    BattleServantData? activator,
    List<BattleServantData> targets, {
    bool isShortBuff = false,
  }) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    final buffData = BuffData(
      buff: buff,
      vals: dataVals,
      addOrder: battleData.getNextAddOrder(),
      activatorUniqueId: activator?.uniqueId,
      activatorName: activator?.lBattleName,
    );

    if (isShortBuff) {
      buffData.logicTurn -= 1;
    }
    battleData.fieldBuffs.add(buffData);

    for (final target in targets) {
      battleData.setFuncResult(target.uniqueId, true);
    }
  }
}
