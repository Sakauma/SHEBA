// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/damage_np_counter.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/utils/battle_logger.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/utils/battle_utils.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/generated/l10n.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/utils/basic.dart';

class DamageNpCounter {
  DamageNpCounter._();

  static void damageNpCounter(
    BattleData battleData,
    DataVals dataVals,
    BattleServantData? activator,
    Iterable<BattleServantData> targets,
  ) {
    if (activator == null) {
      // cannot find accumulation damage
      return;
    }

    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    final rate = toModifier(dataVals.Value ?? 0);
    final damage = (activator.accumulationDamage * rate).toInt();
    final List<AttackResultDetail> targetResults = [];

    for (final target in targets) {
      final targetBefore = target.copy();
      final previousHp = target.hp;
      target.receiveDamage(damage);
      if (target != activator) {
        target.procAccumulationDamage(previousHp);
      }
      target.actionHistory.add(
        BattleServantActionHistory(
          actType: BattleServantActionHistoryType.damageCommand,
          targetUniqueId: activator.uniqueId,
          isOpponent: activator.isPlayer != target.isPlayer,
        ),
      );
      targetResults.add(
        AttackResultDetail(
          target: target,
          targetBefore: targetBefore,
          damageParams: DamageParameters(),
          attackNpParams: AttackNpGainParameters(),
          defenseNpParams: DefendNpGainParameters(),
          starParams: StarParameters(),
          result: DamageResult()
            ..damages = [damage]
            ..cardHits = [100]
            ..npGains = [0]
            ..npMaxLimited = [false]
            ..overkillStates = [false],
          minResult: null,
          maxResult: null,
        ),
      );

      battleData.battleLogger.action(
        '${activator.lBattleName} - '
        '${Transl.buffType(BuffType.reflectionFunction).l}: $damage -'
        '${S.current.effect_target}: ${target.lBattleName}',
      );
      battleData.setFuncResult(target.uniqueId, true);
    }
    battleData.recorder.attack(
      activator,
      BattleAttackRecord(
        activator: activator,
        card: null,
        targets: targetResults,
        damage: Maths.sum(targetResults.map((e) => Maths.sum(e.result.damages))),
        attackNp: Maths.sum(targetResults.map((e) => Maths.sum(e.result.npGains))),
        defenseNp: Maths.sum(targetResults.map((e) => Maths.sum(e.result.defNpGains))),
        star: Maths.sum(targetResults.map((e) => Maths.sum(e.result.stars))),
      ),
    );
  }
}
