// SPDX-License-Identifier: AGPL-3.0-only
// Headless router/routes shim for unused gamedata navigation helpers.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../models/gamedata/gamedata.dart';

class _HeadlessRouter {
  const _HeadlessRouter();

  BuildContext? get context => null;

  void popDetailAndPush({
    String? url,
    Widget? child,
    bool popDetail = false,
    bool detail = false,
  }) {}

  Future<T?> push<T>({
    String? url,
    Widget? child,
    bool popDetail = false,
    bool detail = false,
  }) async =>
      null;
}

const _HeadlessRouter router = _HeadlessRouter();

mixin RouteInfo {
  String get route => '';

  void routeTo({Widget? child, bool popDetails = false}) {
    router.popDetailAndPush(url: route, child: child, popDetail: popDetails);
  }
}

class Routes {
  static const String home = '/';
  static const String bootstrap = '/welcome';

  static String servantI(int id) => '/servant/$id';
  static const String servant = '/servant';
  static const String servants = '/servants';

  static String enemyI(int id) => '/enemy/$id';
  static const String enemy = '/enemy';
  static const String enemies = '/enemies';

  static String craftEssenceI(int id) => '/craft-essence/$id';
  static const String craftEssence = '/craft-essence';
  static const String craftEssences = '/craft-essences';

  static String commandCodeI(int id) => '/command-code/$id';
  static const String commandCode = '/command-code';
  static const String commandCodes = '/command-codes';

  static String mysticCodeI(int id) => '/mystic-code/$id';
  static const String mysticCode = '/mystic-code';
  static const String mysticCodes = '/mystic-codes';

  static String eventI(int id) => '/event/$id';
  static const String event = '/event';
  static const String events = '/events';

  static String warI(int id) => '/war/$id';
  static const String war = '/war';
  static const String wars = '/wars';

  static String questI(int id, [int? phase]) =>
      phase == null || phase <= 0 ? '/quest/$id' : '/quest/$id/$phase';
  static const String quest = '/quest';

  static String itemI(int id) => '/item/$id';
  static const String item = '/item';
  static const String items = '/items';

  static String summonI(String id) => '/summon/$id';
  static const String summon = '/summon';
  static const String summons = '/summons';

  static String gachaI(int id) => '/gacha/$id';
  static const String gacha = '/gacha';
  static const String gachas = '/gachas';

  static String shopI(int id) => '/shop/$id';
  static const String shop = '/shop';
  static const String shops = '/shops';

  static String costumeI(int id) => '/costume/$id';
  static const String costume = '/costume';
  static const String costumes = '/costumes';

  static String bgmI(int id) => '/bgm/$id';
  static const String bgm = '/bgm';
  static const String bgms = '/bgms';

  static String enemyMasterI(int id) => '/enemy-master/$id';
  static const String enemyMaster = '/enemy-master';
  static const String enemyMasters = '/enemy-masters';

  static String traitI(int id) => '/trait/${id.abs()}';
  static const String trait = '/trait';
  static const String traits = '/traits';

  static String buffI(int id) => '/buff/$id';
  static const String buff = '/buff';
  static const String buffs = '/buffs';

  static String buffActionI(BuffAction action) => '/buffAction/${action.name}';
  static const String buffAction = '/buffAction';
  static const String buffActions = '/buffActions';

  static String funcI(int id) => '/func/$id';
  static const String func = '/func';
  static const String funcs = '/funcs';

  static String skillI(int id) => '/skill/$id';
  static const String skill = '/skill';
  static const String skills = '/skills';

  static String tdI(int id) => '/noble-phantasm/$id';
  static const String td = '/noble-phantasm';
  static const String tds = '/noble-phantasms';

  static String aiI(AiType type, int id) => '/ai/${type.name}/$id';
  static const String ai = '/ai';
  static const String svtAi = '/ai/svt';
  static const String fieldAi = '/ai/field';

  static String masterMissionI(int id) => '/master-mission/$id';
  static const String masterMission = '/master-mission';
  static const String masterMissions = '/master-missions';

  static String classBoardI(int id) => '/class-board/$id';
  static const String classBoard = '/class-board';
  static const String classBoards = '/class-boards';

  static String scriptI(String id) => '/script/$id';
  static const String script = '/script';
  static const String scriptHome = '/scripts';

  static String commonReleaseI(int id) => '/common-release/$id';
  static String giftI(int id) => '/gift/$id';
  static String svtClassI(int id) => '/svt-class/$id';
}
