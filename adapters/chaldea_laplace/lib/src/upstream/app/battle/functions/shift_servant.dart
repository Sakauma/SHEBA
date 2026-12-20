// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/shift_servant.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/models.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/utils/utils.dart';

import '../models/battle.dart';

class ShiftServant {
  const ShiftServant._();

  static Future<void> skillShift(BattleData battleData, DataVals dataVals, Iterable<BattleServantData> targets) async {
    for (final target in targets) {
      if (target.isPlayer) {
        continue;
      }
      final shiftNpcId = dataVals.ShiftNpcId ?? 0;
      final skillShiftSvt = battleData.enemyDecks[DeckType.shift]?.firstWhereOrNull((e) => e.npcId == shiftNpcId);
      if (skillShiftSvt == null) {
        battleData.battleLogger.error('SkillShift NpcId=$shiftNpcId not found');
      } else {
        await target.skillShift(battleData, skillShiftSvt);
        await battleData.initActorSkills([target]);
        battleData.setFuncResult(target.uniqueId, true);
      }
    }
  }

  static Future<void> changeServant(BattleData battleData, DataVals dataVals, BattleServantData? actor) async {
    if (actor == null || actor.isPlayer) return;
    final changeIndex = dataVals.Value!;
    if (changeIndex == 0) {
      // if changeIndex == 0: reset to original enemy. Same for shift.
      return;
    }
    final changeNpcId = actor.changeNpcIds.getOrNull(actor.shiftDeckIndex + 1); // use shiftIndex here!
    final changeSvt = battleData.enemyDecks[DeckType.shift]?.firstWhereOrNull((e) => e.npcId == changeNpcId);
    if (changeSvt == null) {
      battleData.battleLogger.error('ChangeServant NpcId=$changeNpcId not found');
      return;
    }
    battleData.battleLogger.function('ChangeServant to NpcId=$changeNpcId');

    if (changeSvt.enemyScript.shift?.isNotEmpty == true) {
      actor.shiftNpcIds = changeSvt.enemyScript.shift!.toList();
    }

    await actor.changeServant(battleData, changeSvt);
  }
}
