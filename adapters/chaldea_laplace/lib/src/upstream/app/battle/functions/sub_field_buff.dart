// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/sub_field_buff.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'dart:math';

import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/generated/l10n.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/individuality.dart';

class SubFieldBuff {
  SubFieldBuff._();

  static Future<void> subFieldBuff(
    BattleData battleData,
    List<int> affectTraits,
    DataVals dataVals,
    BattleServantData? activator,
    List<BattleServantData> targets,
  ) async {
    final removeFromStart = dataVals.Value != null && dataVals.Value! > 0;
    final removeTargetCount = dataVals.Value != null && dataVals.Value2 != null
        ? max(dataVals.Value!, dataVals.Value2!)
        : null;
    int removeCount = 0;
    final List<BuffData> listToInspect = removeFromStart
        ? battleData.fieldBuffs.reversed.toList()
        : battleData.fieldBuffs.toList();
    final List<int> removedFamilyIndiv = [];
    final List<BuffData> removedBuffs = [];

    for (int index = listToInspect.length - 1; index >= 0; index -= 1) {
      final buff = listToInspect[index];

      if (buff.checkField() && await shouldSubFieldBuff(battleData, buff, affectTraits, dataVals)) {
        removedBuffs.add(listToInspect.removeAt(index));
        removeCount += 1;
        if (buff.vals.AddLinkageTargetIndividualty != null && buff.vals.isBehaveAsFamilyBuff) {
          removedFamilyIndiv.add(buff.vals.AddLinkageTargetIndividualty!);
        }
      }

      if (removeTargetCount != null && removeCount == removeTargetCount) {
        break;
      }
    }

    listToInspect.removeWhere((buff) {
      final shouldRemove =
          buff.vals.isBehaveAsFamilyBuff &&
          buff.vals.getAddIndividuality().any((indiv) => removedFamilyIndiv.contains(indiv));
      if (shouldRemove) {
        removedBuffs.add(buff);
      }
      return shouldRemove;
    });

    battleData.fieldBuffs.clear();
    battleData.fieldBuffs.addAll((removeFromStart ? listToInspect.reversed.toList() : listToInspect.toList()));
    for (final svt in battleData.nonnullAllActors) {
      svt.postSubStateProcessing(removedBuffs);
    }

    for (final target in targets) {
      if (removeCount > 0) {
        battleData.setFuncResult(target.uniqueId, true);
      }
    }
  }

  static Future<bool> shouldSubFieldBuff(
    BattleData battleData,
    BuffData buff,
    List<int> affectTraits,
    DataVals dataVals,
  ) async {
    if (!Individuality.checkSignedIndivPartialMatch(self: buff.getTraits(), signedTarget: affectTraits)) {
      return false;
    }

    if (buff.vals.isIgnoreIndividuality || buff.vals.isUnSubStateWhileLinkedToOthers) return false;
    if (buff.vals.isUnSubState && !dataVals.isForceSubState) return false;
    if (dataVals.isForceSubState) return true;

    final functionRate = dataVals.Rate ?? 1000;
    final success = await battleData.canActivateFunction(functionRate);
    final resultsString = success ? S.current.success : 'MISS';

    battleData.battleLogger.debug(
      '${S.current.effect_target}: field - ${buff.buff.lName.l}'
      '$resultsString'
      '${battleData.options.tailoredExecution ? '' : ' [($functionRate - 0) vs ${battleData.options.threshold}]'}',
    );

    return success;
  }
}
