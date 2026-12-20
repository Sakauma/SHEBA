// SPDX-License-Identifier: AGPL-3.0-only
// Headless stub replacing `utils/atlas.dart` (URL/asset builders only, zero network).
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../models/gamedata/gamedata.dart';

class AssetURL {
  const AssetURL._();
  static const AssetURL i = AssetURL._();

  String items(int id) => '';
  String eventUi(String path) => '';
  static String item(int id) => '';
  static String servant(int id) => '';
  static String craftEssence(int id) => '';
  static String commandCode(int id) => '';
  static String mysticCode(int id) => '';
  static String skill(int id) => '';
  static String buff(int id) => '';
  static String event(int id) => '';
}

class _CommonAssets {
  const _CommonAssets();
  String get unknownEnemyIcon => '';
  String get unknownSkillIcon => '';
  String item(int id) => '';
  String skill(int id) => '';
  String buff(int id) => '';
  String face(int id) => '';
}

class Atlas {
  Atlas._();
  static const _CommonAssets common = _CommonAssets();
  static String get assetHost => '';
  static bool isAtlasAsset(String url) => false;
  static String asset(String path, [Region region = Region.jp, String? host]) => '';
  static String assetItem(int id, [Region region = Region.jp]) => '';
  static String classCard(int rarity, int imageId, {bool isGold = true}) => '';
  static Color classColor(int classId) => Colors.grey;
  static String dbUrl(String path, Object id, [Region region = Region.jp]) => '';
  static String dbServant(int id, [Region region = Region.jp]) => '';
  static String dbCraftEssence(int id, [Region region = Region.jp]) => '';
  static String dbCommandCode(int id, [Region region = Region.jp]) => '';
  static String dbSkill(int id, [Region region = Region.jp]) => '';
  static String dbTd(int id, [Region region = Region.jp]) => '';
  static String dbBuff(int id, [Region region = Region.jp]) => '';
  static String dbFunc(int id, [Region region = Region.jp]) => '';
  static String dbQuest(int id, [Region region = Region.jp]) => '';
  static String dbWar(int id, [Region region = Region.jp]) => '';
  static String dbEvent(int id, [Region region = Region.jp]) => '';
  static String dbItem(int id, [Region region = Region.jp]) => '';
  static String dbMysticCode(int id, [Region region = Region.jp]) => '';
  static String dbEnemy(int id, [Region region = Region.jp]) => '';
  static String dbAi(String type, int id, [Region region = Region.jp]) => '';
  static String dbScript(String id, [Region region = Region.jp]) => '';
  static String assetUrl(String path, [Region region = Region.jp]) => '';
}
