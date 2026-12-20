// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/gain_np_target_sum.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/individuality.dart';

import 'gain_np.dart';

class GainNpTargetSum {
  GainNpTargetSum._();

  static void gainNpTargetSum(
    BattleData battleData,
    DataVals dataVals,
    Iterable<BattleServantData> targets,
    List<int>? targetTraits,
  ) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    for (final target in targets) {
      int change = dataVals.Value!;
      if (targetTraits != null) {
        final targetType = dataVals.Value2 ?? 0;
        final List<BattleServantData> countTargets = GainNp.getCountTargets(battleData, target, targetType);

        final count = countTargets
            .where(
              (svt) => Individuality.checkSignedIndivPartialMatch(
                self: svt.getTraits(
                  addTraits: svt.getBuffTraits(
                    activeOnly: !dataVals.isGainNpTargetPassiveIndividuality,
                    ignoreIndivUnreleaseable: false,
                    includeIgnoreIndiv: false,
                  ),
                ),
                signedTarget: targetTraits,
              ),
            )
            .length;

        if (count > 0) {
          target.changeNP(change * count);
          battleData.setFuncResult(target.uniqueId, true);
        }
      }
    }
  }
}
