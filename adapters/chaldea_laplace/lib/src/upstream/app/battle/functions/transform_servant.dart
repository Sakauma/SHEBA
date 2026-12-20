// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/functions/transform_servant.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/api/atlas.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/app/battle/models/battle.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/generated/l10n.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/models/gamedata/gamedata.dart';
import 'package:sheba_adapter_chaldea_laplace/src/upstream/utils/extension.dart';

import '../../../models/db.dart';

class TransformServant {
  TransformServant._();

  static Future<void> transformServant(
    BattleData battleData,
    DataVals dataVals,
    Iterable<BattleServantData> targets,
  ) async {
    final functionRate = dataVals.Rate ?? 1000;
    if (functionRate < battleData.options.threshold) {
      return;
    }

    for (final target in targets) {
      if (target.isPlayer) {
        await _transformAlly(battleData, dataVals, target);
      } else {
        await _transformEnemy(battleData, dataVals, target);
      }

      battleData.setFuncResult(target.uniqueId, true);
    }
  }

  static Future<void> _transformAlly(BattleData battleData, DataVals dataVals, BattleServantData target) async {
    final targetSvtId = dataVals.Value!;
    Servant? targetSvt =
        db.gameData.servantsById[targetSvtId] ??
        await battleData.fetchResource(S.current.servant, targetSvtId, () => AtlasApi.svt(targetSvtId));
    if (targetSvt == null) {
      battleData.battleLogger.error('${S.current.not_found}: $targetSvtId');
      return;
    }

    await target.transformAlly(battleData, targetSvt, dataVals);
  }

  static Future<void> _transformEnemy(BattleData battleData, DataVals dataVals, BattleServantData target) async {
    final targetSvtId = dataVals.Value!;
    final targetEnemy = battleData.enemyDecks[DeckType.transform]?.firstWhereOrNull((enemy) => enemy.id == targetSvtId);
    if (targetEnemy == null) {
      battleData.battleLogger.error('${S.current.not_found}: $targetSvtId');
      return;
    }

    await target.transformEnemy(battleData, targetEnemy);
  }
}
