// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/update_entry_positions.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';

class UpdateEntryPositions {
  UpdateEntryPositions._();

  static void updateEntryPositions(BattleData battleData, DataVals dataVals) {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    if (dataVals.OnPositions != null) {
      for (final onPosition in dataVals.OnPositions!) {
        if (onPosition > 0 && onPosition <= battleData.enemyValidAppear.length) {
          battleData.enemyValidAppear[onPosition - 1] = true;
        }
      }
    }

    if (dataVals.OffPositions != null) {
      for (final offPosition in dataVals.OffPositions!) {
        if (offPosition > 0 && offPosition <= battleData.enemyValidAppear.length) {
          battleData.enemyValidAppear[offPosition - 1] = false;
        }
      }
    }
  }
}
