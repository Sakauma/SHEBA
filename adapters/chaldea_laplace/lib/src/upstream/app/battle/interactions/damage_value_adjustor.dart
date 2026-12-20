// SPDX-License-Identifier: AGPL-3.0-only
// Headless DamageValueAdjustor port: preserves computed minimum damage.
// ignore_for_file: type=lint

import '../../../../ports/session_context.dart';
import '../../../models/gamedata/func.dart';
import '../models/battle.dart';

class DamageValueAdjustor {
  DamageValueAdjustor._();

  static Future<int> show(
    BattleData battleData,
    BattleServantData? activator,
    BattleServantData target,
    FuncType funcType,
    int minDamage,
    int maxDamage,
  ) async {
    final int damage = minDamage;
    final session = LaplaceSessionContext.current;
    if (battleData.options.tailoredExecution &&
        !session.ignoreCustomDamageSelections &&
        battleData.delegate?.damageRandom != null) {
      return await battleData.delegate!.damageRandom!.call(damage);
    }
    return damage;
  }
}
