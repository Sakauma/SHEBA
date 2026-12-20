// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/break_gauge_up.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/func.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/vals.dart';

class BreakGaugeUp {
  const BreakGaugeUp._();

  static Future<void> breakGaugeUp(
    BattleData battleData,
    FuncType funcType,
    DataVals dataVals,
    List<BattleServantData> targets,
  ) async {
    final isDown = funcType == FuncType.breakGaugeDown;
    int value = dataVals.Value ?? 0;
    final changeMaxGauge = dataVals.isChangeMaxBreakGauge;
    if (isDown) {
      value *= -1;
    }

    for (final target in targets) {
      if (value != 0) {
        target.shiftDeckIndex -= value;
        target.shiftDeckIndex = target.shiftDeckIndex.clamp(-1, target.shiftNpcIds.length - 1);
        if (changeMaxGauge) {
          target.shiftLowLimit -= value;
          target.shiftLowLimit = target.shiftLowLimit.clamp(0, target.shiftNpcIds.length - 1);
        }

        if (target.shiftLowLimit > target.shiftDeckIndex + 1) {
          // number of shifts exceed current limit, bump
          target.shiftLowLimit = target.shiftDeckIndex + 1;
        }

        target.shiftDeckIndex -= 1; // go to previous shift to shift to desired shift
        await target.shift(battleData);
      }

      battleData.setFuncResult(target.uniqueId, true);
    }
  }
}
