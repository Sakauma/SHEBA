// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/replace_member.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:tuple/tuple.dart';

import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

import '../interactions/replace_member.dart';

class ReplaceMember {
  ReplaceMember._();

  static Future<void> replaceMember(BattleData battleData, DataVals dataVals) async {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    if (battleData.nonnullPlayers.where((svt) => svt.canOrderChange()).isEmpty ||
        battleData.nonnullBackupPlayers.where((svt) => svt.canOrderChange()).isEmpty) {
      return;
    }

    for (final svt in battleData.nonnullPlayers) {
      svt.battleBuff.removeBuffOfType(BuffType.fixCommandcard);
    }

    final List<BattleServantData?> onFieldList = battleData.onFieldAllyServants;
    final List<BattleServantData?> backupList = battleData.backupAllyServants;

    final Tuple2<BattleServantData, BattleServantData>? selections;
    if (battleData.delegate?.replaceMember != null) {
      selections = await battleData.delegate!.replaceMember!.call(onFieldList, backupList);
    } else {
      selections = await ReplaceMemberSelectionDialog.show(battleData);
    }
    if (selections == null) return;

    // cannot use fieldIndex since order may have already changed
    // fieldIndex is maintained at the end of skill activations
    final onFieldIndex = onFieldList.indexOf(selections.item1);
    final backupIndex = backupList.indexOf(selections.item2);
    battleData.replayDataRecord.replaceMemberIndexes.add([onFieldIndex, backupIndex]);

    battleData.recorder.orderChange(onField: selections.item1, backup: selections.item2);

    onFieldList[onFieldIndex] = selections.item2;
    backupList[backupIndex] = selections.item1;
    battleData.setFuncResult(selections.item1.uniqueId, true);
    battleData.setFuncResult(selections.item2.uniqueId, true);

    await selections.item2.enterField(battleData);
  }
}
