// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/skill_charge_turn.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

class SkillChargeTurn {
  SkillChargeTurn._();

  static bool _ignoreSkill(DataVals dataVals, int skillIndex) {
    final targetIndex = (dataVals.Value2 ?? 0) - 1;
    return targetIndex >= 0 && targetIndex != skillIndex;
  }

  static void shortenSkill(BattleData battleData, DataVals dataVals, List<BattleServantData> targets) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    for (final target in targets) {
      for (final (index, skill) in target.skillInfoList.indexed) {
        if (_ignoreSkill(dataVals, index)) continue;
        skill.shortenSkill(dataVals.Value ?? 0);
      }
      battleData.setFuncResult(target.uniqueId, true);
    }
  }

  static void extendSkill(BattleData battleData, DataVals dataVals, List<BattleServantData> targets) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    for (final target in targets) {
      for (final (index, skill) in target.skillInfoList.indexed) {
        if (_ignoreSkill(dataVals, index)) continue;
        skill.extendSkill(dataVals.Value ?? 0);
      }
      battleData.setFuncResult(target.uniqueId, true);
    }
  }

  static void updateUserEquipSkillChargeTurn(BattleData battleData, DataVals dataVals, bool isProgress) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    final turns = dataVals.Value ?? 0;
    final onlyAvailableSkill = dataVals.isOnlyAvailableSkill;
    final maxTargetNum = dataVals.UserEquipSkillMaxTargetNum;
    int updatedSkillCount = 0;

    for (final (index, skill) in battleData.masterSkillInfo.indexed) {
      if (_ignoreSkill(dataVals, index)) continue;
      if (onlyAvailableSkill && skill.chargeTurn > 0) continue;
      if (maxTargetNum != null && updatedSkillCount >= maxTargetNum) break;
      if (isProgress) {
        skill.shortenSkill(turns);
      } else {
        skill.extendSkill(turns);
      }
      updatedSkillCount += 1;
    }
    battleData.setFuncResult(-8888, true);
  }
}
