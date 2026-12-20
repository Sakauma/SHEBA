// SPDX-License-Identifier: AGPL-3.0-only
// Headless filter data stubs referenced by gamedata filter helper methods.
// ignore_for_file: type=lint

import '../gamedata/gamedata.dart';

class FilterGroupData<T> {
  Set<T> options = <T>{};
  bool match(bool Function(T) fn) => true;
}

enum EffectTarget {
  self,
  ally,
  enemy,
  other;

  static EffectTarget fromFunc(FuncTargetType? type) => EffectTarget.other;
}

class FuncFilterData {
  const FuncFilterData();
}

class SvtFilterData {
  final bool useGrid;
  const SvtFilterData({this.useGrid = false});
  factory SvtFilterData.fromJson(Map<String, dynamic> json) => const SvtFilterData();
  Map<String, dynamic> toJson() => const <String, dynamic>{};
}

class CraftFilterData {
  final bool useGrid;
  final FilterGroupData<dynamic> obtain = FilterGroupData<dynamic>();
  CraftFilterData({this.useGrid = false});
  factory CraftFilterData.fromJson(Map<String, dynamic> json) => CraftFilterData();
  Map<String, dynamic> toJson() => const <String, dynamic>{};
}

class BattleFilterData {
  const BattleFilterData();
}
