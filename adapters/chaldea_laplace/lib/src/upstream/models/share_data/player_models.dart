// SPDX-License-Identifier: AGPL-3.0-only
// Headless stubs for player-box models referenced by Chaldea gamedata/db helpers.
// ignore_for_file: type=lint

import '../gamedata/gamedata.dart';

enum CraftATKType { none, all, hp, atk, mix }

enum LockPlan {
  none(0),
  planned(1),
  full(2);

  const LockPlan(this.value);
  final int value;

  factory LockPlan.from(bool cur, bool plan) {
    if (cur) return LockPlan.full;
    if (plan) return LockPlan.planned;
    return LockPlan.none;
  }

  String get dispPlan => switch (this) {
        LockPlan.none => '0',
        LockPlan.planned => '0→1',
        LockPlan.full => '1',
      };
}

class DefaultLvs {
  bool useMaxLv = true;
  int lv = 90;
  bool useDefaultTdLv = true;
  int tdLv = 1;
  int np = 1;
  int limitCount = 4;
  int activeSkillLv = 10;
  int fou = 1000;
  int atkFou = 100;
  int hpFou = 100;
  List<int> skills = [10, 10, 10];
  List<int> appendLvs = [0, 10, 0, 0, 0];
  int bond = 10;
  bool ceMaxLimitBreak = true;
  bool ceMaxLv = true;
  int ceLv = 100;
  bool ceMlb = true;
  int mysticCodeLv = 10;
}

class SvtPlan {
  bool favorite = false;
  int ascension = 4;
  int lv = 90;
  int npLv = 1;
  List<int> skills = [10, 10, 10];
  List<int> appendSkills = [0, 0, 0, 0, 0];
  int fouHp = 1000;
  int fouAtk = 1000;
  int grail = 0;

  int getFouAtk() => fouAtk;
  int getFouHp() => fouHp;
}

class SvtStatus {
  bool favorite = false;
  bool grandSvt = false;
  int curVal = 0;
  int npLv = 1;
  int bond = 5;
  int fouHp = 1000;
  int fouAtk = 1000;
  List<int> skills = [10, 10, 10];
  List<int> appendSkills = [0, 0, 0, 0, 0];
  List<int> cmdCardStrengthen = [0, 0, 0, 0, 0];
  Map<int, int> equipCommandCodes = {};
  int? curAscension;
  SvtPlan cur = SvtPlan();

  int? getCmdCode(int index) => equipCommandCodes[index];
}

class CraftStatus {
  static const int notMet = 0;
  static const int met = 1;
  static const int owned = 2;
  static const List<int> values = [notMet, met, owned];

  int status = notMet;
  int lv = 1;
  int limitCount = 0;
  int? limitBreak;
}

class CmdCodeStatus {
  int count = 0;
}

class ClassBoardPlan {
  Set<int> unlockedSquares;
  Set<int> enhancedSquares;

  ClassBoardPlan({Set<int>? unlockedSquares, Set<int>? enhancedSquares})
      : unlockedSquares = unlockedSquares ?? <int>{},
        enhancedSquares = enhancedSquares ?? <int>{};

  ClassBoardPlan.full(ClassBoard board)
      : unlockedSquares = {
          for (final square in board.squares)
            if (square.lock != null) square.id,
        },
        enhancedSquares = {
          for (final square in board.squares)
            if (square.targetSkill != null || square.targetCommandSpell != null) square.id,
        };

  Set<int> getUnlockedIds(int classBoardId) => unlockedSquares;
  List<ClassBoardSquare> getUnlockedSquares(ClassBoard board) => const [];
  List<int> getUnlockedSkillIds(int classBoardId) => const [];
  bool isUnlocked(int classBoardId, int squareId) => unlockedSquares.contains(squareId);
}

class SvtPlanBundle {
  Map<int, SvtPlan> svts = {};
  Map<int, ClassBoardPlan> classBoards = {};

  SvtPlan svtPlanOf(int no) => svts[no] ?? SvtPlan();
  ClassBoardPlan classBoardPlan(int id) => classBoards[id] ?? ClassBoardPlan();
}

class User {
  User({this.isGirl = false, this.region = Region.jp});
  bool isGirl;
  Region region;
  Map<int, SvtStatus> svts = {};
  Map<int, SvtPlan> svtPlans = {};
  Map<int, CraftStatus> crafts = {};
  Map<int, CmdCodeStatus> cmdCodes = {};
  Map<int, int> mysticCodes = {};
  Map<int, ClassBoardPlan> classBoards = {};
  ClassBoardPlan classBoard = ClassBoardPlan();

  SvtStatus svtStatusOf(int no) => svts[no] ?? SvtStatus();
  SvtPlan svtPlanOf(int no) => svtPlans[no] ?? SvtPlan();
  CraftStatus ceStatusOf(int no) => crafts[no] ?? CraftStatus();
  CraftStatus craftStatusOf(int no) => ceStatusOf(no);
  CmdCodeStatus ccStatusOf(int no) => cmdCodes[no] ?? CmdCodeStatus();
  ClassBoardPlan classBoardStatusOf(int id) => classBoards[id] ?? ClassBoardPlan();
  int mysticCodeLvOf(int id) => mysticCodes[id] ?? 10;
}
