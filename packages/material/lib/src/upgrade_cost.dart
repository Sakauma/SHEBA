// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Canonical FGO item IDs aligned with pinned Chaldea `980ee5c` `Items`.
abstract final class MaterialItemIds {
  static final DecimalId qp = DecimalId('1');
  static final DecimalId grail = DecimalId('7999');
  static final DecimalId lantern = DecimalId('1000');
  static final DecimalId greatLantern = DecimalId('1001');
  static final DecimalId hpFou3 = DecimalId('9570300');
  static final DecimalId hpFou4 = DecimalId('9570400');
  static final DecimalId hpFou5 = DecimalId('9570600');
  static final DecimalId atkFou3 = DecimalId('9670300');
  static final DecimalId atkFou4 = DecimalId('9670400');
  static final DecimalId atkFou5 = DecimalId('9670600');
}

/// Exact FGO per-rarity grail level caps, QP costs, and bond-limit QP costs.
abstract final class GrailCostRules {
  static const int kMashCollectionNo = 1;
  static const int kNormalBondLanternMax = 15;
  static const int kAppendUnlockCoinCost = 120;
  static const int kGrailAbove100CoinCostPer2Lv = 30;

  static int defaultBaseMaxLevel(int rarity) {
    return switch (rarity) {
      5 => 90,
      4 => 80,
      3 => 70,
      2 || 0 => 65,
      1 => 60,
      _ => 80,
    };
  }

  /// Additional max-level increments per cumulative grail index (1-based) up to
  /// Lv.100; every subsequent grail up to Lv.120 adds +2 levels.
  static const Map<int, List<int>> _lvAdditionsTo100 = <int, List<int>>{
    5: [2, 4, 6, 8, 10], // 90 -> 92,94,96,98,100 (5 grails)
    4: [5, 10, 12, 14, 16, 18, 20], // 80 -> 85,90,92..100 (7 grails)
    3: [5, 10, 15, 20, 22, 24, 26, 28, 30], // 70 -> 75..100 (9 grails)
    2: [5, 10, 15, 20, 25, 27, 29, 31, 33, 35], // 65 -> 70..100 (10 grails)
    0: [5, 10, 15, 20, 25, 27, 29, 31, 33, 35], // Angra: 65 -> 70..100
    1: [10, 15, 20, 25, 30, 32, 34, 36, 38, 40], // 60 -> 70,75..100 (10 grails)
  };

  /// QP cost for each individual grail step (1-based index) up to Lv.100;
  /// each grail above Lv.100 costs 15,000,000 QP.
  static const Map<int, List<int>> _grailQpTo100 = <int, List<int>>{
    5: [9000000, 10000000, 11000000, 12000000, 13000000],
    4: [6000000, 7000000, 8000000, 9000000, 10000000, 11000000, 12000000],
    3: [
      3000000,
      4000000,
      5000000,
      6000000,
      7000000,
      8000000,
      9000000,
      10000000,
      11000000,
    ],
    2: [
      2000000,
      3000000,
      4000000,
      5000000,
      6000000,
      7000000,
      8000000,
      9000000,
      10000000,
      11000000,
    ],
    0: [
      2000000,
      3000000,
      4000000,
      5000000,
      6000000,
      7000000,
      8000000,
      9000000,
      10000000,
      11000000,
    ],
    1: [
      1000000,
      2000000,
      3000000,
      4000000,
      5000000,
      6000000,
      7000000,
      8000000,
      9000000,
      10000000,
    ],
  };

  static const int _grailAbove100Qp = 15000000;

  static const Map<int, int> bondLimitQpByCurrentRank = <int, int>{
    10: 10000000,
    11: 12000000,
    12: 14000000,
    13: 16000000,
    14: 18000000,
    15: 50000000,
  };

  /// Computes the max level cap after [grailCount] grails for a servant of
  /// [rarity] (and [collectionNo] for Mash's special 80->90 baseline).
  static int grailedLevel({
    required int rarity,
    required int grailCount,
    int? baseMaxLevel,
    int collectionNo = 0,
  }) {
    final effectiveBase = collectionNo == kMashCollectionNo
        ? 80
        : ((baseMaxLevel != null && baseMaxLevel > 0)
            ? baseMaxLevel
            : defaultBaseMaxLevel(rarity));
    if (grailCount <= 0) {
      return effectiveBase;
    }
    final table = _lvAdditionsTo100[rarity] ?? _lvAdditionsTo100[4]!;
    if (grailCount <= table.length) {
      return effectiveBase + table[grailCount - 1];
    }
    final extra = grailCount - table.length;
    return math.min(120, effectiveBase + table.last + extra * 2);
  }

  /// Total QP required for grail steps `(fromGrailExclusive, toGrailInclusive]`.
  static int grailQp({
    required int rarity,
    required int fromGrailExclusive,
    required int toGrailInclusive,
  }) {
    if (toGrailInclusive <= fromGrailExclusive) {
      return 0;
    }
    final table = _grailQpTo100[rarity] ?? _grailQpTo100[4]!;
    var total = 0;
    for (var step = fromGrailExclusive + 1; step <= toGrailInclusive; step++) {
      if (step <= table.length) {
        total += table[step - 1];
      } else {
        total += _grailAbove100Qp;
      }
    }
    return total;
  }

  /// Total QP required to raise bond cap from [fromBondLimit] to [toBondLimit].
  static int bondLimitQp({
    required int fromBondLimit,
    required int toBondLimit,
  }) {
    var total = 0;
    for (var lv = fromBondLimit; lv < toBondLimit; lv++) {
      total += bondLimitQpByCurrentRank[lv] ?? 0;
    }
    return total;
  }
}

/// Origin category for each itemized cost contribution.
enum UpgradeSourceKind {
  ascension('ascension', '灵基再临'),
  activeSkill('active_skill', '主动技能'),
  appendSkill('append_skill', '追加技能'),
  costume('costume', '灵衣开放'),
  grail('grail', '圣杯转临'),
  fou('fou', '芙芙强化'),
  servantCoin('servant_coin', '从者硬币'),
  bondLimit('bond_limit', '梦火解锁'),
  classScoreLock('class_score_lock', '职阶星盘解锁'),
  classScoreEnhance('class_score_enhance', '职阶星盘强化');

  const UpgradeSourceKind(this.code, this.label);

  final String code;
  final String label;
}

/// Immutable progression state for a servant instance (used for both current
/// and target states).
final class ServantUpgradeState {
  ServantUpgradeState({
    this.ascension = 0,
    List<int> activeSkills = const [1, 1, 1],
    List<int> appendSkills = const [0, 0, 0, 0, 0],
    Set<DecimalId> costumeIds = const {},
    this.grailCount = 0,
    this.fouHp3 = 0,
    this.fouAtk3 = 0,
    this.fouHp4 = 0,
    this.fouAtk4 = 0,
    this.fouHp5 = 0,
    this.fouAtk5 = 0,
    this.bondLimit = 10,
    this.isDuplicateInstance = false,
  })  : activeSkills = _padIntList(activeSkills, 3, fallback: 1),
        appendSkills = _padIntList(appendSkills, 5, fallback: 0),
        costumeIds = Set<DecimalId>.unmodifiable(costumeIds);

  final int ascension;
  final List<int> activeSkills;
  final List<int> appendSkills;
  final Set<DecimalId> costumeIds;
  final int grailCount;
  final int fouHp3;
  final int fouAtk3;
  final int fouHp4;
  final int fouAtk4;
  final int fouHp5;
  final int fouAtk5;
  final int bondLimit;
  final bool isDuplicateInstance;

  static List<int> _padIntList(
    List<int> input,
    int length, {
    required int fallback,
  }) {
    final result = List<int>.filled(length, fallback);
    for (var i = 0; i < math.min(input.length, length); i++) {
      result[i] = input[i];
    }
    return List<int>.unmodifiable(result);
  }

  ServantUpgradeState copyWith({
    int? ascension,
    List<int>? activeSkills,
    List<int>? appendSkills,
    Set<DecimalId>? costumeIds,
    int? grailCount,
    int? fouHp3,
    int? fouAtk3,
    int? fouHp4,
    int? fouAtk4,
    int? fouHp5,
    int? fouAtk5,
    int? bondLimit,
    bool? isDuplicateInstance,
  }) {
    return ServantUpgradeState(
      ascension: ascension ?? this.ascension,
      activeSkills: activeSkills ?? this.activeSkills,
      appendSkills: appendSkills ?? this.appendSkills,
      costumeIds: costumeIds ?? this.costumeIds,
      grailCount: grailCount ?? this.grailCount,
      fouHp3: fouHp3 ?? this.fouHp3,
      fouAtk3: fouAtk3 ?? this.fouAtk3,
      fouHp4: fouHp4 ?? this.fouHp4,
      fouAtk4: fouAtk4 ?? this.fouAtk4,
      fouHp5: fouHp5 ?? this.fouHp5,
      fouAtk5: fouAtk5 ?? this.fouAtk5,
      bondLimit: bondLimit ?? this.bondLimit,
      isDuplicateInstance: isDuplicateInstance ?? this.isDuplicateInstance,
    );
  }

  Map<String, Object?> toJson() => {
        'ascension': ascension,
        'activeSkills': activeSkills,
        'appendSkills': appendSkills,
        'costumeIds': [for (final id in costumeIds) id.value],
        'grailCount': grailCount,
        'fouHp3': fouHp3,
        'fouAtk3': fouAtk3,
        'fouHp4': fouHp4,
        'fouAtk4': fouAtk4,
        'fouHp5': fouHp5,
        'fouAtk5': fouAtk5,
        'bondLimit': bondLimit,
        'isDuplicateInstance': isDuplicateInstance,
      };

  factory ServantUpgradeState.fromJson(Map<String, Object?> json) {
    final rawSkills = (json['activeSkills'] as List<Object?>?) ?? const [];
    final rawAppends = (json['appendSkills'] as List<Object?>?) ?? const [];
    final rawCostumes = (json['costumeIds'] as List<Object?>?) ?? const [];
    return ServantUpgradeState(
      ascension: (json['ascension'] as num?)?.toInt() ?? 0,
      activeSkills: [for (final v in rawSkills) (v! as num).toInt()],
      appendSkills: [for (final v in rawAppends) (v! as num).toInt()],
      costumeIds: {for (final v in rawCostumes) DecimalId(v.toString())},
      grailCount: (json['grailCount'] as num?)?.toInt() ?? 0,
      fouHp3: (json['fouHp3'] as num?)?.toInt() ?? 0,
      fouAtk3: (json['fouAtk3'] as num?)?.toInt() ?? 0,
      fouHp4: (json['fouHp4'] as num?)?.toInt() ?? 0,
      fouAtk4: (json['fouAtk4'] as num?)?.toInt() ?? 0,
      fouHp5: (json['fouHp5'] as num?)?.toInt() ?? 0,
      fouAtk5: (json['fouAtk5'] as num?)?.toInt() ?? 0,
      bondLimit: (json['bondLimit'] as num?)?.toInt() ?? 10,
      isDuplicateInstance: (json['isDuplicateInstance'] as bool?) ?? false,
    );
  }
}

/// Persisted Layer-3 development target for one servant (or specific instance).
final class ServantDevelopmentTarget {
  const ServantDevelopmentTarget({
    required this.targetId,
    required this.svtId,
    required this.current,
    required this.target,
    this.instanceId,
    this.enabled = true,
    this.priority = 1,
    this.label,
  });

  final String targetId;
  final DecimalId svtId;
  final DecimalId? instanceId;
  final ServantUpgradeState current;
  final ServantUpgradeState target;
  final bool enabled;
  final int priority;
  final String? label;

  ServantDevelopmentTarget copyWith({
    ServantUpgradeState? current,
    ServantUpgradeState? target,
    bool? enabled,
    int? priority,
    String? label,
  }) {
    return ServantDevelopmentTarget(
      targetId: targetId,
      svtId: svtId,
      instanceId: instanceId,
      current: current ?? this.current,
      target: target ?? this.target,
      enabled: enabled ?? this.enabled,
      priority: priority ?? this.priority,
      label: label ?? this.label,
    );
  }

  Map<String, Object?> toJson() => {
        'targetId': targetId,
        'svtId': svtId.value,
        'instanceId': instanceId?.value,
        'current': current.toJson(),
        'target': target.toJson(),
        'enabled': enabled,
        'priority': priority,
        'label': label,
      };

  factory ServantDevelopmentTarget.fromJson(Map<String, Object?> json) {
    final rawInst = json['instanceId'] as String?;
    return ServantDevelopmentTarget(
      targetId: json['targetId']! as String,
      svtId: DecimalId(json['svtId']! as String),
      instanceId: rawInst == null ? null : DecimalId(rawInst),
      current: ServantUpgradeState.fromJson(
        Map<String, Object?>.from(json['current']! as Map<Object?, Object?>),
      ),
      target: ServantUpgradeState.fromJson(
        Map<String, Object?>.from(json['target']! as Map<Object?, Object?>),
      ),
      enabled: (json['enabled'] as bool?) ?? true,
      priority: (json['priority'] as num?)?.toInt() ?? 1,
      label: json['label'] as String?,
    );
  }
}

/// Persisted Layer-3 development target for a Class Score board.
final class ClassBoardTarget {
  ClassBoardTarget({
    required this.targetId,
    required this.boardId,
    Set<int> currentUnlockedSquareIds = const {},
    Set<int> targetUnlockedSquareIds = const {},
    Set<int> currentEnhancedSquareIds = const {},
    Set<int> targetEnhancedSquareIds = const {},
    this.enabled = true,
  })  : currentUnlockedSquareIds = Set<int>.unmodifiable(
          currentUnlockedSquareIds,
        ),
        targetUnlockedSquareIds = Set<int>.unmodifiable(
          targetUnlockedSquareIds,
        ),
        currentEnhancedSquareIds = Set<int>.unmodifiable(
          currentEnhancedSquareIds,
        ),
        targetEnhancedSquareIds = Set<int>.unmodifiable(
          targetEnhancedSquareIds,
        );

  final String targetId;
  final DecimalId boardId;
  final Set<int> currentUnlockedSquareIds;
  final Set<int> targetUnlockedSquareIds;
  final Set<int> currentEnhancedSquareIds;
  final Set<int> targetEnhancedSquareIds;
  final bool enabled;

  Map<String, Object?> toJson() => {
        'targetId': targetId,
        'boardId': boardId.value,
        'currentUnlockedSquareIds': currentUnlockedSquareIds.toList(),
        'targetUnlockedSquareIds': targetUnlockedSquareIds.toList(),
        'currentEnhancedSquareIds': currentEnhancedSquareIds.toList(),
        'targetEnhancedSquareIds': targetEnhancedSquareIds.toList(),
        'enabled': enabled,
      };

  factory ClassBoardTarget.fromJson(Map<String, Object?> json) {
    Set<int> readInts(Object? raw) => {
          if (raw is List<Object?>)
            for (final v in raw) (v! as num).toInt(),
        };
    return ClassBoardTarget(
      targetId: json['targetId']! as String,
      boardId: DecimalId(json['boardId']! as String),
      currentUnlockedSquareIds: readInts(json['currentUnlockedSquareIds']),
      targetUnlockedSquareIds: readInts(json['targetUnlockedSquareIds']),
      currentEnhancedSquareIds: readInts(json['currentEnhancedSquareIds']),
      targetEnhancedSquareIds: readInts(json['targetEnhancedSquareIds']),
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }
}

/// Single itemized provenance line recording why an item is consumed.
final class CostProvenanceLine {
  const CostProvenanceLine({
    required this.sourceKind,
    required this.entityId,
    required this.targetId,
    required this.itemId,
    required this.amount,
    required this.stageDetail,
  });

  final UpgradeSourceKind sourceKind;
  final DecimalId entityId;
  final String targetId;
  final DecimalId itemId;
  final int amount;
  final String stageDetail;
}

/// Explicit missing-data marker whenever a requested upgrade stage has no
/// catalog cost table (NEVER silently treated as free/0).
final class MissingCostEntry {
  const MissingCostEntry({
    required this.sourceKind,
    required this.entityId,
    required this.targetId,
    required this.stageKey,
    required this.reason,
  });

  final UpgradeSourceKind sourceKind;
  final DecimalId entityId;
  final String targetId;
  final String stageKey;
  final String reason;
}

/// Complete itemized upgrade cost result cleanly separating general materials,
/// servant coins, QP, per-source provenance, and any missing cost tables.
final class UpgradeCostBreakdown {
  UpgradeCostBreakdown({
    required Map<DecimalId, int> generalMaterials,
    required Map<DecimalId, int> servantCoins,
    required this.qp,
    required this.knownQp,
    required List<CostProvenanceLine> provenance,
    required List<MissingCostEntry> missingCosts,
  })  : generalMaterials = Map<DecimalId, int>.unmodifiable(generalMaterials),
        servantCoins = Map<DecimalId, int>.unmodifiable(servantCoins),
        provenance = List<CostProvenanceLine>.unmodifiable(provenance),
        missingCosts = List<MissingCostEntry>.unmodifiable(missingCosts);

  factory UpgradeCostBreakdown.empty() => UpgradeCostBreakdown(
        generalMaterials: const {},
        servantCoins: const {},
        qp: const DataPresence<int>.present(0),
        knownQp: 0,
        provenance: const [],
        missingCosts: const [],
      );

  /// General & special materials (excludes QP and Servant Coins).
  final Map<DecimalId, int> generalMaterials;

  /// Servant coins keyed by canonical `coinItemId` (separated from materials).
  final Map<DecimalId, int> servantCoins;

  /// Total QP cost: [DataMissing] whenever any requested stage lacks cost data
  /// so unknown upgrade costs are NEVER silently treated as free.
  final DataPresence<int> qp;

  /// Partial sum of known QP stages (for transparent diagnostics).
  final int knownQp;

  /// Every itemized consumption contribution `(sourceKind, entityId, itemId, amount)`.
  final List<CostProvenanceLine> provenance;

  /// Requested stages whose catalog cost tables were absent.
  final List<MissingCostEntry> missingCosts;

  bool get hasMissingCostData => missingCosts.isNotEmpty;

  /// Returns exact total for [itemId] when cost tables are complete, or
  /// [DataMissing] when unresolved cost tables exist (preventing unknown
  /// tables from masquerading as zero cost).
  DataPresence<int> totalForMaterial(DecimalId itemId) {
    if (hasMissingCostData) {
      return const DataPresence<int>.missing(
        reason: 'missing_upgrade_cost_table',
      );
    }
    return DataPresence<int>.present(generalMaterials[itemId] ?? 0);
  }

  /// Returns provenance entries contributing to [itemId].
  List<CostProvenanceLine> provenanceForItem(DecimalId itemId) => [
        for (final line in provenance)
          if (line.itemId == itemId) line,
      ];
}

/// Pure, stateless calculator translating explicit catalog tables + current
/// state + target state into an itemized [UpgradeCostBreakdown].
abstract final class UpgradeCostCalculator {
  /// Validates `target >= current` across every progression dimension and
  /// calculates exact itemized costs for a single [ServantDevelopmentTarget].
  static UpgradeCostBreakdown calculateServant({
    required DataCatalog catalog,
    required Region region,
    required ServantDevelopmentTarget target,
  }) {
    if (!target.enabled) {
      return UpgradeCostBreakdown.empty();
    }
    _validateServantProgression(target);

    final generalMaterials = <DecimalId, int>{};
    final servantCoins = <DecimalId, int>{};
    final provenance = <CostProvenanceLine>[];
    final missingCosts = <MissingCostEntry>[];
    var knownQp = 0;

    final svt = catalog.findServant(target.svtId);
    if (svt == null) {
      missingCosts.add(
        MissingCostEntry(
          sourceKind: UpgradeSourceKind.ascension,
          entityId: target.svtId,
          targetId: target.targetId,
          stageKey: 'servant:${target.svtId.value}',
          reason: 'servant_not_in_catalog',
        ),
      );
      return UpgradeCostBreakdown(
        generalMaterials: generalMaterials,
        servantCoins: servantCoins,
        qp: const DataPresence<int>.missing(reason: 'servant_not_in_catalog'),
        knownQp: 0,
        provenance: provenance,
        missingCosts: missingCosts,
      );
    }

    final cur = target.current;
    final goal = target.target;
    final isDup = cur.isDuplicateInstance || goal.isDuplicateInstance;

    void addMaterial(
      UpgradeSourceKind kind,
      DecimalId itemId,
      int amount,
      String detail,
    ) {
      if (amount <= 0) {
        return;
      }
      if (itemId == MaterialItemIds.qp) {
        knownQp += amount;
      } else {
        generalMaterials[itemId] = (generalMaterials[itemId] ?? 0) + amount;
      }
      provenance.add(
        CostProvenanceLine(
          sourceKind: kind,
          entityId: svt.svtId,
          targetId: target.targetId,
          itemId: itemId,
          amount: amount,
          stageDetail: detail,
        ),
      );
    }

    void addCoin(UpgradeSourceKind kind, int amount, String detail) {
      if (amount <= 0) {
        return;
      }
      final coinId = svt.coinItemId;
      if (coinId == null) {
        missingCosts.add(
          MissingCostEntry(
            sourceKind: kind,
            entityId: svt.svtId,
            targetId: target.targetId,
            stageKey: 'coin:$detail',
            reason: 'missing_servant_coin_id',
          ),
        );
        return;
      }
      servantCoins[coinId] = (servantCoins[coinId] ?? 0) + amount;
      provenance.add(
        CostProvenanceLine(
          sourceKind: kind,
          entityId: svt.svtId,
          targetId: target.targetId,
          itemId: coinId,
          amount: amount,
          stageDetail: detail,
        ),
      );
    }

    void applyStage({
      required UpgradeSourceKind kind,
      required CatalogUpgradeStage? stage,
      required String stageKey,
      required String detail,
    }) {
      if (stage == null) {
        missingCosts.add(
          MissingCostEntry(
            sourceKind: kind,
            entityId: svt.svtId,
            targetId: target.targetId,
            stageKey: stageKey,
            reason: 'missing_stage_cost_table',
          ),
        );
        return;
      }
      if (stage.qp > 0) {
        addMaterial(kind, MaterialItemIds.qp, stage.qp, detail);
      }
      for (final entry in stage.items.entries) {
        addMaterial(kind, entry.key, entry.value, detail);
      }
    }

    // 1. Ascension [cur.ascension .. goal.ascension).
    for (var lv = cur.ascension; lv < goal.ascension; lv++) {
      applyStage(
        kind: UpgradeSourceKind.ascension,
        stage: svt.ascensionMaterials[lv],
        stageKey: 'ascension:$lv',
        detail: '再临 $lv -> ${lv + 1}',
      );
    }

    // 2. Active Skills 1..3.
    for (var s = 0; s < 3; s++) {
      for (var lv = cur.activeSkills[s]; lv < goal.activeSkills[s]; lv++) {
        applyStage(
          kind: UpgradeSourceKind.activeSkill,
          stage: svt.skillMaterials[lv],
          stageKey: 'skill${s + 1}:$lv',
          detail: '技能${s + 1} Lv.$lv -> ${lv + 1}',
        );
      }
    }

    // 3. Append Skills 1..5 (unlock 0->1+ costs 120 coins on non-dup; upgrades
    //    1->10 use appendSkillMaterials).
    for (var s = 0; s < 5; s++) {
      final curLv = cur.appendSkills[s];
      final goalLv = goal.appendSkills[s];
      if (curLv == 0 && goalLv > 0 && !isDup) {
        addCoin(
          UpgradeSourceKind.servantCoin,
          GrailCostRules.kAppendUnlockCoinCost,
          '解锁追加技能${s + 1}',
        );
      }
      final upgradeStart = math.max(1, curLv);
      for (var lv = upgradeStart; lv < goalLv; lv++) {
        applyStage(
          kind: UpgradeSourceKind.appendSkill,
          stage: svt.appendSkillMaterials[lv],
          stageKey: 'append${s + 1}:$lv',
          detail: '追加技能${s + 1} Lv.$lv -> ${lv + 1}',
        );
      }
    }

    // 4. Costumes (non-dup only).
    if (!isDup) {
      for (final costumeId in goal.costumeIds) {
        if (!cur.costumeIds.contains(costumeId)) {
          applyStage(
            kind: UpgradeSourceKind.costume,
            stage: svt.costumeMaterials[costumeId],
            stageKey: 'costume:${costumeId.value}',
            detail: '灵衣 #${costumeId.value}',
          );
        }
      }
    }

    // 5. Grail & Lv 100+ Servant Coins (Mash collectionNo == 1 starts grail
    //    at max(2, cur.grailCount) so 80->90 requires 0 grails & 0 QP).
    final grailStart = svt.collectionNo == GrailCostRules.kMashCollectionNo
        ? math.max(2, cur.grailCount)
        : cur.grailCount;
    final grailDelta = math.max(0, goal.grailCount - grailStart);
    if (grailDelta > 0) {
      addMaterial(
        UpgradeSourceKind.grail,
        MaterialItemIds.grail,
        grailDelta,
        '圣杯 $grailStart -> ${goal.grailCount}',
      );
      final grailQp = GrailCostRules.grailQp(
        rarity: svt.rarity,
        fromGrailExclusive: grailStart,
        toGrailInclusive: goal.grailCount,
      );
      if (grailQp > 0) {
        addMaterial(
          UpgradeSourceKind.grail,
          MaterialItemIds.qp,
          grailQp,
          '圣杯 QP ($grailStart -> ${goal.grailCount})',
        );
      }
    }

    if (goal.grailCount > cur.grailCount) {
      final curLv = GrailCostRules.grailedLevel(
        rarity: svt.rarity,
        grailCount: cur.grailCount,
        baseMaxLevel: svt.maxLevel,
        collectionNo: svt.collectionNo,
      );
      final targetLv = GrailCostRules.grailedLevel(
        rarity: svt.rarity,
        grailCount: goal.grailCount,
        baseMaxLevel: svt.maxLevel,
        collectionNo: svt.collectionNo,
      );
      final above100Delta = math.max(0, targetLv - math.max(curLv, 100));
      final grailCoins =
          (above100Delta ~/ 2) * GrailCostRules.kGrailAbove100CoinCostPer2Lv;
      if (grailCoins > 0) {
        addCoin(
          UpgradeSourceKind.servantCoin,
          grailCoins,
          '圣杯 Lv.${math.max(curLv, 100)} -> $targetLv',
        );
      }
    }

    // 6. Fou 3★ / 4★ / 5★ HP & ATK.
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.hpFou3,
      goal.fouHp3 - cur.fouHp3,
      '3★ HP 芙芙',
    );
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.atkFou3,
      goal.fouAtk3 - cur.fouAtk3,
      '3★ ATK 芙芙',
    );
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.hpFou4,
      goal.fouHp4 - cur.fouHp4,
      '4★ HP 芙芙',
    );
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.atkFou4,
      goal.fouAtk4 - cur.fouAtk4,
      '4★ ATK 芙芙',
    );
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.hpFou5,
      goal.fouHp5 - cur.fouHp5,
      '5★ HP 芙芙',
    );
    addMaterial(
      UpgradeSourceKind.fou,
      MaterialItemIds.atkFou5,
      goal.fouAtk5 - cur.fouAtk5,
      '5★ ATK 芙芙',
    );

    // 7. Bond limit lanterns & QP (non-dup only).
    if (!isDup && goal.bondLimit > cur.bondLimit) {
      final normalLanterns = math.max<int>(
        0,
        math.min<int>(GrailCostRules.kNormalBondLanternMax, goal.bondLimit) -
            cur.bondLimit,
      );
      final greatLanterns = math.max<int>(
        0,
        goal.bondLimit -
            math.max<int>(GrailCostRules.kNormalBondLanternMax, cur.bondLimit),
      );
      addMaterial(
        UpgradeSourceKind.bondLimit,
        MaterialItemIds.lantern,
        normalLanterns,
        '迦勒底梦火 Lv.${cur.bondLimit} -> ${goal.bondLimit}',
      );
      addMaterial(
        UpgradeSourceKind.bondLimit,
        MaterialItemIds.greatLantern,
        greatLanterns,
        '大梦火 Lv.${cur.bondLimit} -> ${goal.bondLimit}',
      );
      final bondQp = GrailCostRules.bondLimitQp(
        fromBondLimit: cur.bondLimit,
        toBondLimit: goal.bondLimit,
      );
      if (bondQp > 0) {
        addMaterial(
          UpgradeSourceKind.bondLimit,
          MaterialItemIds.qp,
          bondQp,
          '梦火解锁 QP',
        );
      }
    }

    // Region release guard: if servant is unreleased in target region and
    // catalog omitted its upgrade tables, missingCosts already surfaced it.
    final _ = region;

    return UpgradeCostBreakdown(
      generalMaterials: generalMaterials,
      servantCoins: servantCoins,
      qp: missingCosts.isEmpty
          ? DataPresence<int>.present(knownQp)
          : const DataPresence<int>.missing(
              reason: 'missing_upgrade_cost_table',
            ),
      knownQp: knownQp,
      provenance: provenance,
      missingCosts: missingCosts,
    );
  }

  /// Calculates itemized Class Score costs (`lockItems` + `enhanceItems`).
  static UpgradeCostBreakdown calculateClassBoard({
    required DataCatalog catalog,
    required ClassBoardTarget target,
  }) {
    if (!target.enabled) {
      return UpgradeCostBreakdown.empty();
    }
    if (!target.targetUnlockedSquareIds
            .containsAll(target.currentUnlockedSquareIds) ||
        !target.targetEnhancedSquareIds
            .containsAll(target.currentEnhancedSquareIds)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '职阶星盘目标不能低于当前已解锁或已强化进度。',
        causeCode: 'material.target_below_current',
      );
    }

    final generalMaterials = <DecimalId, int>{};
    final provenance = <CostProvenanceLine>[];
    final missingCosts = <MissingCostEntry>[];
    var knownQp = 0;

    final board = catalog.findClassBoard(target.boardId);
    if (board == null) {
      missingCosts.add(
        MissingCostEntry(
          sourceKind: UpgradeSourceKind.classScoreEnhance,
          entityId: target.boardId,
          targetId: target.targetId,
          stageKey: 'classBoard:${target.boardId.value}',
          reason: 'class_board_not_in_catalog',
        ),
      );
      return UpgradeCostBreakdown(
        generalMaterials: generalMaterials,
        servantCoins: const {},
        qp: const DataPresence<int>.missing(
          reason: 'class_board_not_in_catalog',
        ),
        knownQp: 0,
        provenance: provenance,
        missingCosts: missingCosts,
      );
    }

    final squaresById = {for (final sq in board.squares) sq.squareId: sq};

    void addItem(
      UpgradeSourceKind kind,
      DecimalId itemId,
      int amount,
      String detail,
    ) {
      if (amount <= 0) {
        return;
      }
      if (itemId == MaterialItemIds.qp) {
        knownQp += amount;
      } else {
        generalMaterials[itemId] = (generalMaterials[itemId] ?? 0) + amount;
      }
      provenance.add(
        CostProvenanceLine(
          sourceKind: kind,
          entityId: board.boardId,
          targetId: target.targetId,
          itemId: itemId,
          amount: amount,
          stageDetail: detail,
        ),
      );
    }

    for (final sqId in target.targetUnlockedSquareIds) {
      if (target.currentUnlockedSquareIds.contains(sqId)) {
        continue;
      }
      final sq = squaresById[sqId];
      if (sq == null) {
        missingCosts.add(
          MissingCostEntry(
            sourceKind: UpgradeSourceKind.classScoreLock,
            entityId: board.boardId,
            targetId: target.targetId,
            stageKey: 'lock:$sqId',
            reason: 'missing_class_board_square',
          ),
        );
        continue;
      }
      for (final entry in sq.lockItems.entries) {
        addItem(
          UpgradeSourceKind.classScoreLock,
          entry.key,
          entry.value,
          '星盘 #${board.boardId.value} 解锁格 $sqId',
        );
      }
    }

    for (final sqId in target.targetEnhancedSquareIds) {
      if (target.currentEnhancedSquareIds.contains(sqId)) {
        continue;
      }
      final sq = squaresById[sqId];
      if (sq == null) {
        missingCosts.add(
          MissingCostEntry(
            sourceKind: UpgradeSourceKind.classScoreEnhance,
            entityId: board.boardId,
            targetId: target.targetId,
            stageKey: 'enhance:$sqId',
            reason: 'missing_class_board_square',
          ),
        );
        continue;
      }
      for (final entry in sq.enhanceItems.entries) {
        addItem(
          UpgradeSourceKind.classScoreEnhance,
          entry.key,
          entry.value,
          '星盘 #${board.boardId.value} 强化格 $sqId',
        );
      }
    }

    return UpgradeCostBreakdown(
      generalMaterials: generalMaterials,
      servantCoins: const {},
      qp: missingCosts.isEmpty
          ? DataPresence<int>.present(knownQp)
          : const DataPresence<int>.missing(
              reason: 'missing_class_board_square',
            ),
      knownQp: knownQp,
      provenance: provenance,
      missingCosts: missingCosts,
    );
  }

  /// Aggregates all **enabled** servant and class-board targets into a single
  /// breakdown. Disabled or deleted targets are strictly ignored and never
  /// resurrect.
  static UpgradeCostBreakdown aggregateAll({
    required DataCatalog catalog,
    required Region region,
    required List<ServantDevelopmentTarget> servantTargets,
    List<ClassBoardTarget> classBoardTargets = const [],
  }) {
    final generalMaterials = <DecimalId, int>{};
    final servantCoins = <DecimalId, int>{};
    final provenance = <CostProvenanceLine>[];
    final missingCosts = <MissingCostEntry>[];
    var knownQp = 0;

    void merge(UpgradeCostBreakdown part) {
      for (final entry in part.generalMaterials.entries) {
        generalMaterials[entry.key] =
            (generalMaterials[entry.key] ?? 0) + entry.value;
      }
      for (final entry in part.servantCoins.entries) {
        servantCoins[entry.key] = (servantCoins[entry.key] ?? 0) + entry.value;
      }
      knownQp += part.knownQp;
      provenance.addAll(part.provenance);
      missingCosts.addAll(part.missingCosts);
    }

    for (final target in servantTargets) {
      if (!target.enabled) {
        continue;
      }
      merge(calculateServant(catalog: catalog, region: region, target: target));
    }
    for (final boardTarget in classBoardTargets) {
      if (!boardTarget.enabled) {
        continue;
      }
      merge(calculateClassBoard(catalog: catalog, target: boardTarget));
    }

    return UpgradeCostBreakdown(
      generalMaterials: generalMaterials,
      servantCoins: servantCoins,
      qp: missingCosts.isEmpty
          ? DataPresence<int>.present(knownQp)
          : const DataPresence<int>.missing(
              reason: 'missing_upgrade_cost_table',
            ),
      knownQp: knownQp,
      provenance: provenance,
      missingCosts: missingCosts,
    );
  }

  static void _validateServantProgression(ServantDevelopmentTarget target) {
    final cur = target.current;
    final goal = target.target;

    void checkMin(String field, int currentVal, int targetVal) {
      if (currentVal < 0 || targetVal < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '养成参数 $field 不允许为负数。',
          causeCode: 'material.negative_progression',
        );
      }
      if (targetVal < currentVal) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '目标 $field（$targetVal）不能低于当前值（$currentVal）。',
          causeCode: 'material.target_below_current',
        );
      }
    }

    checkMin('灵基再临', cur.ascension, goal.ascension);
    if (goal.ascension > 4) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '灵基再临阶段不能超过 4。',
        causeCode: 'material.progression_out_of_range',
      );
    }
    for (var i = 0; i < 3; i++) {
      checkMin('技能${i + 1}', cur.activeSkills[i], goal.activeSkills[i]);
      if (cur.activeSkills[i] < 1 || goal.activeSkills[i] > 10) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '主动技能等级必须在 1 到 10 之间。',
          causeCode: 'material.progression_out_of_range',
        );
      }
    }
    for (var i = 0; i < 5; i++) {
      checkMin('追加技能${i + 1}', cur.appendSkills[i], goal.appendSkills[i]);
      if (goal.appendSkills[i] > 10) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '追加技能等级不能超过 10。',
          causeCode: 'material.progression_out_of_range',
        );
      }
    }
    if (!goal.costumeIds.containsAll(cur.costumeIds)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '目标灵衣集合不能取消已开放灵衣。',
        causeCode: 'material.target_below_current',
      );
    }
    checkMin('圣杯数', cur.grailCount, goal.grailCount);
    checkMin('3★ HP 芙芙', cur.fouHp3, goal.fouHp3);
    checkMin('3★ ATK 芙芙', cur.fouAtk3, goal.fouAtk3);
    checkMin('4★ HP 芙芙', cur.fouHp4, goal.fouHp4);
    checkMin('4★ ATK 芙芙', cur.fouAtk4, goal.fouAtk4);
    checkMin('5★ HP 芙芙', cur.fouHp5, goal.fouHp5);
    checkMin('5★ ATK 芙芙', cur.fouAtk5, goal.fouAtk5);
    checkMin('羁绊上限', cur.bondLimit, goal.bondLimit);
  }
}
