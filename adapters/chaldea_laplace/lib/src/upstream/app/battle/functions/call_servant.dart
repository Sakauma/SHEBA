// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/call_servant.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/utils/extension.dart';

class CallServant {
  CallServant._();

  static Future<void> callServant(BattleData battleData, DataVals dataVals, BattleServantData? activator) async {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    if (activator != null && activator.isPlayer) {
      return;
    }

    final callIndex = dataVals.Value!;
    int? callSvtNpcId = activator?.niceEnemy!.enemyScript.call?.getOrNull(callIndex);
    callSvtNpcId ??= battleData.curStage?.call.getOrNull(callIndex);
    final callSvt = battleData.enemyDecks[DeckType.call]?.firstWhereOrNull((e) => e.npcId == callSvtNpcId);
    if (callSvt != null) {
      for (int index = 0; index < battleData.enemyOnFieldCount; index++) {
        if (battleData.onFieldEnemies[index] == null && battleData.enemyValidAppear[index]) {
          // init & entry enemy
          final actor = BattleServantData.fromEnemy(
            callSvt,
            battleData.getNextUniqueId(),
            battleData.niceQuest?.war?.eventId,
          );
          if (battleData.options.simulateEnemy) {
            await actor.loadEnemySvtData(battleData);
          }
          battleData.onFieldEnemies[index] = actor;
          await actor.initScript(battleData);
          await battleData.initActorSkills([actor]);
          await actor.enterField(battleData);
          break;
        }
      }
    }
  }
}
