// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/gain_star.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/vals.dart';

class GainStar {
  static void gainStar(
    BattleData battleData,
    DataVals dataVals,
    BattleServantData? activator, {
    List<BattleServantData>? targets,
    bool isNegative = false,
  }) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }
    final times = targets?.length ?? 0;
    final gainTimes = activator == null && times == 0 ? 1 : times;

    for (int i = 0; i < gainTimes; i += 1) {
      battleData.changeStar(isNegative ? -dataVals.Value! : dataVals.Value!);
    }

    if (targets != null) {
      for (final target in targets) {
        battleData.setFuncResult(target.uniqueId, true);
      }
    }
  }
}
