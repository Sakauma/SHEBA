// SPDX-License-Identifier: AGPL-3.0-only
// Headless GameDataLoader temp-dedup cache matching Chaldea's `_GameLoadingTempData`.
// Zero network or file I/O.
// ignore_for_file: type=lint

import '../../models/gamedata/gamedata.dart';

class GameDataLoader {
  GameDataLoader._();

  static final GameDataLoader instance = GameDataLoader._();

  factory GameDataLoader() => instance;

  final GameLoadingTempData tmp = GameLoadingTempData();

  R withTempData<R>(Map<String, dynamic> rawGameJson, R Function() body) {
    tmp.enable(rawGameJson);
    try {
      return body();
    } finally {
      tmp.reset();
    }
  }
}

class GameLoadingTempData {
  bool _enabled = false;
  Map<String, dynamic>? gameJson;
  final Map<Type, Map<dynamic, dynamic>> _instances = {};

  bool get enabled => _enabled;

  void enable(Map<String, dynamic> rawGameJson) {
    reset();
    _enabled = true;
    gameJson = rawGameJson;
  }

  void reset() {
    _enabled = false;
    gameJson = null;
    _instances.clear();
  }

  V _get<K, V>(K key, V Function() ifAbsent) {
    if (_enabled) {
      final bucket = _instances.putIfAbsent(V, () => <K, V>{});
      return bucket.putIfAbsent(key, ifAbsent) as V;
    }
    return ifAbsent();
  }

  Item getItem(int id, Item Function() ifAbsent) => _get<int, Item>(id, ifAbsent);
  BgmEntity getBgm(int id, BgmEntity Function() ifAbsent) => _get<int, BgmEntity>(id, ifAbsent);
  BasicServant getBasicSvt(int id, BasicServant Function() ifAbsent) => _get<int, BasicServant>(id, ifAbsent);
  Buff getBuff(int id, Buff Function() ifAbsent) => _get<int, Buff>(id, ifAbsent);
  BaseFunction getFunc(int id, BaseFunction Function() ifAbsent) => _get<int, BaseFunction>(id, ifAbsent);
  BaseSkill getBaseSkill(int id, BaseSkill Function() ifAbsent) => _get<int, BaseSkill>(id, ifAbsent);
  BaseTd getBaseTd(int id, BaseTd Function() ifAbsent) => _get<int, BaseTd>(id, ifAbsent);
  SkillSvt getSkillSvt(String key, SkillSvt Function() ifAbsent) => _get<String, SkillSvt>(key, ifAbsent);
  TdSvt getTdSvt(String key, TdSvt Function() ifAbsent) => _get<String, TdSvt>(key, ifAbsent);
  EventMissionConditionDetail getMissionCondDetail(int id, EventMissionConditionDetail Function() ifAbsent) =>
      _get<int, EventMissionConditionDetail>(id, ifAbsent);
  List<Gift> getGifts(int id, List<Gift> Function() ifAbsent) => _get<int, List<Gift>>(id, ifAbsent);
}
