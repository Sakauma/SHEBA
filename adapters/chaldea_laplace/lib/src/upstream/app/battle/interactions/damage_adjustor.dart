// SPDX-License-Identifier: AGPL-3.0-only
// Headless DamageAdjustor port: enforces honest minimum damage computation.
// ignore_for_file: type=lint

import '../../../../ports/session_context.dart';
import '../models/battle.dart';
import '../utils/battle_utils.dart';

class DamageAdjustor {
  DamageAdjustor._();

  static Future<int> show(
    BattleData battleData,
    BattleServantData activator,
    BattleServantData target,
    DamageParameters damageParameters,
    CommandCardData currentCard,
    int? multiAttack,
  ) async {
    int damage = 0;
    try {
      damage = calculateDamage(damageParameters);
    } catch (e) {
      battleData.battleLogger.error(e.toString());
    }

    final session = LaplaceSessionContext.current;
    if (battleData.options.tailoredExecution &&
        !session.ignoreCustomDamageSelections &&
        battleData.delegate?.damageRandom != null) {
      return await battleData.delegate!.damageRandom!.call(damage);
    }
    return damage;
  }
}
