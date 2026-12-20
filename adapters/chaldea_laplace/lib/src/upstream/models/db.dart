// SPDX-License-Identifier: AGPL-3.0-only
// Port-backed replacement for Chaldea's global `models/db.dart` singleton.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../../ports/session_context.dart';
import 'gamedata/gamedata.dart';
import 'share_data/battle.dart';
import 'share_data/player_models.dart';

class _HeadlessRuntimeData {
  bool showSkillOriginText = false;
}

class _HeadlessItemCenter {
  void updateEvents({List<Event>? events}) {}
  void updateSvts({List<Servant>? svts}) {}
}

class _HeadlessBattleSimSettings {
  PreferPlayerSvtDataSource playerDataSource = PreferPlayerSvtDataSource.none;
  DefaultLvs defaultLvs = DefaultLvs();
  bool manualAllySkillTarget = false;
}

class _HeadlessSettings {
  String? language = 'en';
  final _HeadlessBattleSimSettings battleSim = _HeadlessBattleSimSettings();
  List<Region> get resolvedPreferredRegions => const <Region>[Region.jp, Region.cn];
}

class _HeadlessUserData {
  Map<int, String> customSvtIcon = <int, String>{};
  bool preferAprilFoolIcon = false;
  int svtAscensionIcon = 0;
}

class _HeadlessDbProxy {
  _HeadlessDbProxy();

  GameData get gameData => LaplaceSessionContext.current.gameData;

  User get curUser => User(isGirl: LaplaceSessionContext.current.isMasterFemale);

  SvtPlanBundle get curPlan_ => SvtPlanBundle();

  final _HeadlessSettings settings = _HeadlessSettings();
  final _HeadlessUserData userData = _HeadlessUserData();
  final _HeadlessRuntimeData runtimeData = _HeadlessRuntimeData();
  final _HeadlessItemCenter itemCenter = _HeadlessItemCenter();

  Widget getIconImage(
    String? path, {
    double? width,
    double? height,
    double? aspectRatio,
    BoxFit? fit,
    EdgeInsetsGeometry? padding,
    VoidCallback? onTap,
    WidgetBuilder? placeholder,
    Object? errorWidget,
    ImageProvider? errorImage,
  }) =>
      const SizedBox.shrink();
}

final _HeadlessDbProxy db = _HeadlessDbProxy();

// ignore: non_constant_identifier_names
ConstGameData get ConstData => db.gameData.constData;
