// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/move_to_last_sub_member.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

class MoveToLastSubMember {
  MoveToLastSubMember._();

  static void moveToLastSubMember(BattleData battleData, DataVals dataVals, List<BattleServantData> targets) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    for (final target in targets) {
      final nonnullOnFieldList = target.isPlayer ? battleData.nonnullPlayers : battleData.nonnullEnemies;
      if (nonnullOnFieldList.length == 1) {
        continue;
      }
      if (!target.canAttack()) {
        continue;
      }

      for (final svt in battleData.nonnullPlayers) {
        svt.battleBuff.removeBuffOfType(BuffType.fixCommandcard);
      }

      final onFieldList = target.isPlayer ? battleData.onFieldAllyServants : battleData.onFieldEnemies;
      final backupList = target.isPlayer ? battleData.backupAllyServants : battleData.backupEnemies;

      final onFieldIndex = onFieldList.indexOf(target);
      final backupIndex = backupList.indexOf(target);
      if (onFieldIndex == -1 && backupIndex >= 0) {
        backupList[backupIndex] = null;
      } else if (onFieldIndex >= 0) {
        onFieldList[onFieldIndex] = null;
      }
      backupList.add(target);
      battleData.setFuncResult(target.uniqueId, true);
    }
  }
}
