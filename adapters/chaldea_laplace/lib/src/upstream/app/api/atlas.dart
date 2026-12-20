// SPDX-License-Identifier: AGPL-3.0-only
// Offline-strict port replacement for Chaldea's `app/api/atlas.dart`.
// ignore_for_file: type=lint

import 'package:sheba_contracts/sheba_contracts.dart' hide Region;

import '../../../contract.dart';
import '../../../ports/session_context.dart';
import '../../models/db.dart';
import '../../models/gamedata/gamedata.dart';

class AtlasApi {
  AtlasApi._();

  static Future<NiceSkill?> skill(int id, {Region? region, Duration? expireAfter}) async {
    if (id <= 0) return null;
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.skill,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : NiceSkill.fromJson(json);
  }

  static Future<BaseSkill?> baseSkill(int id, {Region? region, Duration? expireAfter}) async {
    if (id <= 0) return null;
    final local = db.gameData.baseSkills[id];
    if (local != null) return local;
    return skill(id, region: region, expireAfter: expireAfter);
  }

  static Future<NiceTd?> td(int id, {int? svtId, Region? region, Duration? expireAfter}) async {
    if (id <= 0) return null;
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.noblePhantasm,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : NiceTd.fromJson(json);
  }

  static Future<Servant?> svt(int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.servant,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : Servant.fromJson(json);
  }

  static Future<CraftEssence?> ce(int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.craftEssence,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : CraftEssence.fromJson(json);
  }

  static Future<BaseFunction?> func(int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.functionData,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : BaseFunction.fromJson(json);
  }

  static Future<Buff?> buff(int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.functionData,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : Buff.fromJson(json);
  }

  static Future<NiceAiCollection?> ai(AiType type, int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.ai,
      resourceId: DecimalId('$id'),
    );
    return json == null ? null : NiceAiCollection.fromJson(json);
  }

  static Future<List<CommonRelease>?> commonRelease(int id, {Region? region, Duration? expireAfter}) async {
    final json = await LaplaceSessionContext.current.resourcePort.resolveResource(
      kind: MissingBattleResourceKind.commonRelease,
      resourceId: DecimalId('$id'),
    );
    if (json == null) return null;
    final list = json['items'];
    if (list is List) {
      return list
          .whereType<Map<String, dynamic>>()
          .map(CommonRelease.fromJson)
          .toList();
    }
    return null;
  }
}
