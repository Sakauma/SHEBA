// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';
import 'reward.dart';

/// Eligibility classification of a servant for exact formal bond optimization.
enum BondEligibilityStatus {
  eligible,
  cappedAtUnlockedMax,
  excludedMissingPoints,
  excludedMissingRank,
  excludedMissingCap,
  excludedMissingGrowthCurve,
  excludedRankExceedsCap,
  excludedInStorage,
  excludedUnknownCatalog,
}

/// Resolved shared-bond state for one `bondGroupId` / `svtId` combining a
/// Layer-2 snapshot fact with read-only catalog growth thresholds.
final class ResolvedServantBond {
  ResolvedServantBond({
    required this.bondGroupId,
    required this.svtId,
    required this.name,
    required this.rarity,
    required this.cost,
    required this.points,
    required this.rank,
    required this.exceedCount,
    required this.unlockedMaxRank,
    required this.unlockedRankSource,
    required this.status,
    this.exclusionReason,
    this.personalTargetRank,
    this.effectiveCapRank,
    this.remainingPointsToUnlockedCap,
    this.remainingPointsToEffectiveCap,
    this.inStorage = false,
    this.isGrand = false,
    this.ascension = 4,
    this.instanceCount = 1,
    List<int> costumeIds = const <int>[],
    List<ProjectedBondRewardEvent> unlockedRewards =
        const <ProjectedBondRewardEvent>[],
    List<ProjectedBondRewardEvent> lockedPotentialRewards =
        const <ProjectedBondRewardEvent>[],
  })  : costumeIds = List<int>.unmodifiable(costumeIds),
        unlockedRewards =
            List<ProjectedBondRewardEvent>.unmodifiable(unlockedRewards),
        lockedPotentialRewards =
            List<ProjectedBondRewardEvent>.unmodifiable(lockedPotentialRewards);

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final String name;
  final int rarity;
  final int cost;
  final DataPresence<int> points;
  final DataPresence<int> rank;
  final DataPresence<int> exceedCount;
  final DataPresence<int> unlockedMaxRank;
  final String unlockedRankSource;
  final BondEligibilityStatus status;
  final String? exclusionReason;
  final int? personalTargetRank;
  final int? effectiveCapRank;
  final int? remainingPointsToUnlockedCap;
  final int? remainingPointsToEffectiveCap;
  final bool inStorage;
  final bool isGrand;
  final int ascension;
  final int instanceCount;
  final List<int> costumeIds;

  /// Verified rewards strictly within `unlockedMaxRank` (`isConfirmedUnlocked == true`).
  final List<ProjectedBondRewardEvent> unlockedRewards;

  /// Potential rewards strictly above `unlockedMaxRank` (`isConfirmedUnlocked == false`).
  /// Shown for transparency only — NEVER counted in formal budgets!
  final List<ProjectedBondRewardEvent> lockedPotentialRewards;

  bool get isEligibleForFormalPlanning =>
      status == BondEligibilityStatus.eligible;

  bool get isCapped => status == BondEligibilityStatus.cappedAtUnlockedMax;

  bool get hasMissingData =>
      status == BondEligibilityStatus.excludedMissingPoints ||
      status == BondEligibilityStatus.excludedMissingRank ||
      status == BondEligibilityStatus.excludedMissingCap ||
      status == BondEligibilityStatus.excludedMissingGrowthCurve;

  /// Next uncrossed reward strictly within confirmed unlocked cap.
  ProjectedBondRewardEvent? get nextUnlockedReward =>
      unlockedRewards.isEmpty ? null : unlockedRewards.first;

  /// Next uncrossed SQ-granting reward strictly within confirmed unlocked cap.
  ProjectedBondRewardEvent? get nextUnlockedQuartzReward {
    for (final ProjectedBondRewardEvent e in unlockedRewards) {
      if (e.freeStone > 0) {
        return e;
      }
    }
    return null;
  }

  /// Total remaining confirmed-unlocked SQ across all uncrossed ranks up to
  /// `unlockedMaxRank`.
  int get remainingUnlockedQuartz =>
      unlockedRewards.fold<int>(0, (sum, e) => sum + e.freeStone);
}

/// Read-only account bond overview separating confirmed unlocked capacity from
/// capped servants, missing-data exclusions, and locked potential rewards.
final class BondAccountOverview {
  BondAccountOverview({
    required this.accountKey,
    required this.region,
    required this.snapshotId,
    required this.dataVersion,
    required this.dreamfireStock,
    required List<ResolvedServantBond> servants,
  }) : servants = List<ResolvedServantBond>.unmodifiable(servants);

  final AccountKey accountKey;
  final Region region;
  final String snapshotId;
  final String dataVersion;
  final DataPresence<int> dreamfireStock;
  final List<ResolvedServantBond> servants;

  List<ResolvedServantBond> get eligibleServants => servants
      .where((s) => s.isEligibleForFormalPlanning)
      .toList(growable: false);

  List<ResolvedServantBond> get cappedServants =>
      servants.where((s) => s.isCapped).toList(growable: false);

  List<ResolvedServantBond> get excludedServants => servants
      .where((s) => !s.isEligibleForFormalPlanning && !s.isCapped)
      .toList(growable: false);

  /// Sum of confirmed-unlocked remaining SQ across all eligible servants.
  /// Strictly excludes locked (`> unlockedMaxRank`) and `DataMissing` servants.
  int get totalConfirmedUnlockedRemainingQuartz =>
      servants.fold<int>(0, (sum, s) => sum + s.remainingUnlockedQuartz);

  /// All confirmed-unlocked upcoming reward events keyed by canonical
  /// `bond/<bondGroupId>/<rank>`.
  List<ProjectedBondRewardEvent> get confirmedUnlockedRewards =>
      List<ProjectedBondRewardEvent>.unmodifiable(
        <ProjectedBondRewardEvent>[
          for (final ResolvedServantBond s in servants) ...s.unlockedRewards,
        ],
      );

  /// Projects only eligible deployable servants into the sanitized `engine.js`
  /// `account` JSON object (never sending raw capture files or missing-data
  /// servants into JS!).
  Map<String, Object?> toEngineAccountJson({
    required List<BondCraftEssenceStockInput> craftEssences,
    bool clampToPersonalTarget = false,
  }) {
    final List<Map<String, Object?>> engineServants = <Map<String, Object?>>[];
    for (final ResolvedServantBond s in servants) {
      if (!s.isEligibleForFormalPlanning && !s.isCapped) {
        continue;
      }
      if (s.inStorage) {
        continue;
      }
      final int? pts = s.points.valueOrNull;
      final int? rnk = s.rank.valueOrNull;
      final int? unlocked = s.unlockedMaxRank.valueOrNull;
      if (pts == null || rnk == null || unlocked == null) {
        continue;
      }
      final int effectiveMax = clampToPersonalTarget && s.effectiveCapRank != null
          ? s.effectiveCapRank!
          : unlocked;
      engineServants.add(<String, Object?>{
        'id': int.parse(s.svtId.value),
        'points': pts,
        'rank': rnk,
        'maxRank': effectiveMax,
        'grand': s.isGrand,
        'ascension': s.ascension,
      });
    }
    engineServants.sort((a, b) => (a['id']! as int).compareTo(b['id']! as int));

    final List<Map<String, Object?>> inventory = <Map<String, Object?>>[
      for (final BondCraftEssenceStockInput ce in craftEssences)
        if (ce.engineLevels.isNotEmpty)
          <String, Object?>{
            'id': int.parse(ce.ceId.value),
            'levels': ce.engineLevels,
          },
    ]..sort((a, b) => (a['id']! as int).compareTo(b['id']! as int));

    return <String, Object?>{
      'servants': engineServants,
      'inventory': inventory,
    };
  }
}

/// One executed step returned by formal bond planning (`fillOnly` 0-run rows
/// are stripped from executed steps and exposed separately as reference only).
final class BondPlannedStep {
  BondPlannedStep({
    required this.runs,
    required this.cost,
    required List<DecimalId> memberIds,
    required Map<DecimalId, int> bondGainByServant,
    this.isFillOnly = false,
  })  : memberIds = List<DecimalId>.unmodifiable(memberIds),
        bondGainByServant =
            Map<DecimalId, int>.unmodifiable(bondGainByServant);

  final int runs;
  final int cost;
  final List<DecimalId> memberIds;
  final Map<DecimalId, int> bondGainByServant;
  final bool isFillOnly;
}

/// Formal single-quest bond plan output (strictly zero unconfirmed dreamfires).
final class BondFormalPlanOutput {
  BondFormalPlanOutput({
    required this.context,
    required this.runs,
    required this.totalEffectiveBond,
    required this.totalCrossedQuartz,
    required this.switches,
    required this.apCost,
    required this.proven,
    required this.evidenceDegraded,
    required this.wasConstrainedReSolve,
    required List<BondPlannedStep> executedSteps,
    required List<BondPlannedStep> referenceOnlySteps,
    required Map<DecimalId, int> gainedBondByGroup,
    required List<ProjectedBondRewardEvent> crossedRewards,
    required List<String> unsupported,
    required List<String> missingThresholds,
  })  : executedSteps = List<BondPlannedStep>.unmodifiable(executedSteps),
        referenceOnlySteps =
            List<BondPlannedStep>.unmodifiable(referenceOnlySteps),
        gainedBondByGroup =
            Map<DecimalId, int>.unmodifiable(gainedBondByGroup),
        crossedRewards =
            List<ProjectedBondRewardEvent>.unmodifiable(crossedRewards),
        unsupported = List<String>.unmodifiable(unsupported),
        missingThresholds = List<String>.unmodifiable(missingThresholds);

  final RequestContext context;
  final int runs;
  final int totalEffectiveBond;
  final int totalCrossedQuartz;
  final int switches;
  final int apCost;
  final bool proven;
  final bool evidenceDegraded;
  final bool wasConstrainedReSolve;
  final List<BondPlannedStep> executedSteps;
  final List<BondPlannedStep> referenceOnlySteps;
  final Map<DecimalId, int> gainedBondByGroup;

  /// Verified rewards crossed strictly within confirmed unlocked caps.
  final List<ProjectedBondRewardEvent> crossedRewards;
  final List<String> unsupported;
  final List<String> missingThresholds;
}

/// Suggested hypothetical dreamfire allocation returned ONLY in advisory mode.
final class DreamfireSuggestionEntry {
  const DreamfireSuggestionEntry({
    required this.svtId,
    required this.name,
    required this.fromUnlockedRank,
    required this.toSuggestedRank,
    required this.dreamfiresNeeded,
    required this.potentialQuartzIfUnlocked,
  });

  final DecimalId svtId;
  final String name;
  final int fromUnlockedRank;
  final int toSuggestedRank;
  final int dreamfiresNeeded;
  final int potentialQuartzIfUnlocked;
}

/// Strictly read-only advisory dreamfire recommendation (`isAdvisoryOnly == true`).
///
/// NEVER writes into formal candidates, formal budgets, [ProjectedBondRewardEvent]s,
/// or real account snapshots until a future real snapshot confirms higher
/// `exceedCount`.
final class BondDreamfireRecommendation {
  BondDreamfireRecommendation({
    required this.recommendationId,
    required this.accountKey,
    required this.snapshotId,
    required this.dreamfireBudgetConsidered,
    required this.incrementalQuartz,
    required this.incrementalBond,
    required List<DreamfireSuggestionEntry> suggestions,
  }) : suggestions = List<DreamfireSuggestionEntry>.unmodifiable(suggestions) {
    if (recommendationId.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Dreamfire recommendation requires a non-empty recommendationId.',
        causeCode: 'bond.missing_recommendation_id',
      );
    }
  }

  final String recommendationId;
  final AccountKey accountKey;
  final String snapshotId;
  final int dreamfireBudgetConsidered;
  final int incrementalQuartz;
  final int incrementalBond;
  final List<DreamfireSuggestionEntry> suggestions;

  /// Marker proving this output is strictly advisory and excluded from formal plans.
  bool get isAdvisoryOnly => true;
}

/// Pure-Dart transport port executing pinned `fgo-bond-planner` (`engine.js`).
///
/// Implemented in production by `JsBondClient` (`adapters/js_host`) and in pure
/// Dart unit tests by a deterministic fake or Node bridge.
abstract interface class BondEngineTransportPort {
  Future<Map<String, Object?>> executePlan({
    required Map<String, Object?> catalogJson,
    required Map<String, Object?> accountJson,
    required Map<String, Object?> configJson,
    required bool formalNoDreamfire,
    Duration? timeout,
  });
}

/// Pure-Dart domain service implementing P3.01:
/// - Shared bond resolution & verified unlocked cap enforcement (`exceedCount`,
///   Mash `5 + exceed`, `rank <= unlockedMaxRank`, `DataMissing` exclusion)
/// - Canonical `bond/<bondGroupId>/<rank>` threshold reward calculation
/// - Formal-mode `engine.js` invocation (zero speculative dreamfires, `fillOnly`
///   exclusion, post-truncation & constrained re-solve, cancel/supersede guard)
/// - Isolated read-only dreamfire recommendation (strictly outside formal plan)
final class BondSessionService {
  const BondSessionService();

  /// Resolves shared bond, verified unlocked caps, exclusions, and upcoming
  /// reward thresholds from decoupled [BondAccountInput] and [BondCatalog].
  BondAccountOverview resolveAccountBonds({
    required BondAccountInput account,
    required BondCatalog catalog,
  }) {
    // Merge by `bondGroupId` so multiple instances of the same servant NEVER
    // create duplicate shared bond entries or double-count bond rewards.
    final Map<DecimalId, BondAccountServantInput> grouped =
        <DecimalId, BondAccountServantInput>{};
    for (final BondAccountServantInput input in account.servants) {
      final BondAccountServantInput? existing = grouped[input.bondGroupId];
      if (existing == null) {
        grouped[input.bondGroupId] = input;
      } else {
        // Deployable if ANY instance is outside Second Archive.
        final bool deployableInStorage = existing.inStorage && input.inStorage;
        final int mergedAscension = existing.ascension >= input.ascension
            ? existing.ascension
            : input.ascension;
        grouped[input.bondGroupId] = BondAccountServantInput(
          bondGroupId: existing.bondGroupId,
          svtId: existing.svtId,
          points: existing.points.isPresent ? existing.points : input.points,
          rank: existing.rank.isPresent ? existing.rank : input.rank,
          exceedCount: existing.exceedCount.isPresent
              ? existing.exceedCount
              : input.exceedCount,
          unlockedMaxRank: existing.unlockedMaxRank.isPresent
              ? existing.unlockedMaxRank
              : input.unlockedMaxRank,
          unlockedRankSource:
              existing.unlockedRankSource ?? input.unlockedRankSource,
          inStorage: deployableInStorage,
          isGrand: existing.isGrand || input.isGrand,
          ascension: mergedAscension,
          personalTargetRank:
              existing.personalTargetRank ?? input.personalTargetRank,
          instanceCount: existing.instanceCount + input.instanceCount,
          costumeIds: <int>{...existing.costumeIds, ...input.costumeIds}
              .toList(growable: false),
        );
      }
    }

    final List<ResolvedServantBond> resolved = <ResolvedServantBond>[];
    for (final BondAccountServantInput entry in grouped.values) {
      resolved.add(_resolveSingleServant(entry: entry, catalog: catalog));
    }

    resolved.sort((a, b) {
      // Eligible servants first, then capped, then excluded; tie-break by svtId.
      final int tierA = a.isEligibleForFormalPlanning
          ? 0
          : a.isCapped
              ? 1
              : 2;
      final int tierB = b.isEligibleForFormalPlanning
          ? 0
          : b.isCapped
              ? 1
              : 2;
      if (tierA != tierB) {
        return tierA.compareTo(tierB);
      }
      return a.svtId.compareTo(b.svtId);
    });

    return BondAccountOverview(
      accountKey: account.accountKey,
      region: account.region,
      snapshotId: account.snapshotId,
      dataVersion: catalog.dataVersion,
      dreamfireStock: account.dreamfireStock,
      servants: resolved,
    );
  }

  ResolvedServantBond _resolveSingleServant({
    required BondAccountServantInput entry,
    required BondCatalog catalog,
  }) {
    final BondServantCatalog? meta = catalog.servantsById[entry.svtId];
    if (meta == null) {
      return ResolvedServantBond(
        bondGroupId: entry.bondGroupId,
        svtId: entry.svtId,
        name: '从者 ${entry.svtId.value}',
        rarity: 0,
        cost: 0,
        points: entry.points,
        rank: entry.rank,
        exceedCount: entry.exceedCount,
        unlockedMaxRank: entry.unlockedMaxRank,
        unlockedRankSource: entry.unlockedRankSource ?? 'unknown_catalog',
        status: BondEligibilityStatus.excludedUnknownCatalog,
        exclusionReason: '当前游戏资料版本缺少该从者成长曲线（待图鉴映射）',
        inStorage: entry.inStorage,
        isGrand: entry.isGrand,
        ascension: entry.ascension,
        instanceCount: entry.instanceCount,
        costumeIds: entry.costumeIds,
      );
    }

    final int? rankVal = entry.rank.valueOrNull;
    final int? pointsVal = entry.points.valueOrNull;
    final int? exceedVal = entry.exceedCount.valueOrNull;
    final int? explicitCapVal = entry.unlockedMaxRank.valueOrNull;

    // Derive verified unlocked cap strictly from snapshot facts.
    DataPresence<int> resolvedCap;
    String capSource;
    if (exceedVal != null && rankVal != null) {
      final int baseCap = meta.baseUnlockedCap;
      final int derived = (baseCap + exceedVal).clamp(0, BondConstants.maxBondRank);
      final int finalCap = rankVal > derived ? rankVal : derived;
      resolvedCap = DataPresence<int>.present(finalCap);
      capSource = meta.svtId == BondConstants.mashSvtId
          ? 'mash5+exceed'
          : 'default10+exceed';
    } else if (explicitCapVal != null &&
        entry.unlockedRankSource != 'speculative_dreamfire') {
      resolvedCap = DataPresence<int>.present(
        explicitCapVal.clamp(0, BondConstants.maxBondRank),
      );
      capSource = entry.unlockedRankSource ?? 'snapshot_unlocked_cap';
    } else {
      resolvedCap = const DataPresence<int>.missing(
        reason: 'missing_exceed_count',
      );
      capSource = 'missing';
    }

    // Strict missing-data exclusions (NEVER guess points from rank floor!).
    if (rankVal == null) {
      return _excluded(
        entry: entry,
        meta: meta,
        unlockedMaxRank: resolvedCap,
        capSource: capSource,
        status: BondEligibilityStatus.excludedMissingRank,
        reason: '缺少当前羁绊等级（待补充）',
      );
    }
    if (pointsVal == null) {
      return _excluded(
        entry: entry,
        meta: meta,
        unlockedMaxRank: resolvedCap,
        capSource: capSource,
        status: BondEligibilityStatus.excludedMissingPoints,
        reason: '缺少精确羁绊点数（不以等级下限推算，已退出精确羁绊计算）',
      );
    }
    final int? capVal = resolvedCap.valueOrNull;
    if (capVal == null) {
      return _excluded(
        entry: entry,
        meta: meta,
        unlockedMaxRank: resolvedCap,
        capSource: capSource,
        status: BondEligibilityStatus.excludedMissingCap,
        reason: '缺少已解锁羁绊上限事实（待补充）',
      );
    }
    if (rankVal > capVal) {
      return _excluded(
        entry: entry,
        meta: meta,
        unlockedMaxRank: resolvedCap,
        capSource: capSource,
        status: BondEligibilityStatus.excludedRankExceedsCap,
        reason: '当前羁绊等级 Lv.$rankVal 超过已确认上限 Lv.$capVal',
      );
    }

    final int? unlockedThreshold = meta.thresholdForRank(capVal);
    if (unlockedThreshold == null) {
      return _excluded(
        entry: entry,
        meta: meta,
        unlockedMaxRank: resolvedCap,
        capSource: capSource,
        status: BondEligibilityStatus.excludedMissingGrowthCurve,
        reason: '缺少 Lv.$capVal 羁绊成长阈值',
      );
    }

    final int effectiveCap = entry.personalTargetRank != null &&
            entry.personalTargetRank! < capVal
        ? entry.personalTargetRank!
        : capVal;
    final int effectiveThreshold =
        meta.thresholdForRank(effectiveCap) ?? unlockedThreshold;

    final int remUnlocked =
        unlockedThreshold > pointsVal ? unlockedThreshold - pointsVal : 0;
    final int remEffective =
        effectiveThreshold > pointsVal ? effectiveThreshold - pointsVal : 0;

    final List<ProjectedBondRewardEvent> unlockedRewards =
        BondRewardCalculator.computeRewardsInRange(
      servant: meta,
      currentRank: rankVal,
      currentPoints: pointsVal,
      fromRankInclusive: rankVal + 1,
      toRankInclusive: capVal,
      isConfirmedUnlocked: true,
    );

    final List<ProjectedBondRewardEvent> lockedPotentialRewards =
        BondRewardCalculator.computeRewardsInRange(
      servant: meta,
      currentRank: rankVal,
      currentPoints: pointsVal,
      fromRankInclusive: capVal + 1,
      toRankInclusive: BondConstants.maxBondRank,
      isConfirmedUnlocked: false,
    );

    if (entry.inStorage && entry.svtId != BondConstants.mashSvtId) {
      return ResolvedServantBond(
        bondGroupId: entry.bondGroupId,
        svtId: entry.svtId,
        name: meta.name,
        rarity: meta.effectiveBondRarity,
        cost: meta.cost,
        points: entry.points,
        rank: entry.rank,
        exceedCount: entry.exceedCount,
        unlockedMaxRank: resolvedCap,
        unlockedRankSource: capSource,
        status: BondEligibilityStatus.excludedInStorage,
        exclusionReason: '位于灵基保管室（默认不进入可部署羁绊候选）',
        personalTargetRank: entry.personalTargetRank,
        effectiveCapRank: effectiveCap,
        remainingPointsToUnlockedCap: remUnlocked,
        remainingPointsToEffectiveCap: remEffective,
        inStorage: true,
        isGrand: entry.isGrand,
        ascension: entry.ascension,
        instanceCount: entry.instanceCount,
        costumeIds: entry.costumeIds,
        unlockedRewards: unlockedRewards,
        lockedPotentialRewards: lockedPotentialRewards,
      );
    }

    final bool capped = remEffective == 0;
    return ResolvedServantBond(
      bondGroupId: entry.bondGroupId,
      svtId: entry.svtId,
      name: meta.name,
      rarity: meta.effectiveBondRarity,
      cost: meta.cost,
      points: entry.points,
      rank: entry.rank,
      exceedCount: entry.exceedCount,
      unlockedMaxRank: resolvedCap,
      unlockedRankSource: capSource,
      status: capped
          ? BondEligibilityStatus.cappedAtUnlockedMax
          : BondEligibilityStatus.eligible,
      exclusionReason: capped ? '已达到当前已解锁上限 Lv.$effectiveCap' : null,
      personalTargetRank: entry.personalTargetRank,
      effectiveCapRank: effectiveCap,
      remainingPointsToUnlockedCap: remUnlocked,
      remainingPointsToEffectiveCap: remEffective,
      inStorage: false,
      isGrand: entry.isGrand,
      ascension: entry.ascension,
      instanceCount: entry.instanceCount,
      costumeIds: entry.costumeIds,
      unlockedRewards: unlockedRewards,
      lockedPotentialRewards: lockedPotentialRewards,
    );
  }

  ResolvedServantBond _excluded({
    required BondAccountServantInput entry,
    required BondServantCatalog meta,
    required DataPresence<int> unlockedMaxRank,
    required String capSource,
    required BondEligibilityStatus status,
    required String reason,
  }) =>
      ResolvedServantBond(
        bondGroupId: entry.bondGroupId,
        svtId: entry.svtId,
        name: meta.name,
        rarity: meta.effectiveBondRarity,
        cost: meta.cost,
        points: entry.points,
        rank: entry.rank,
        exceedCount: entry.exceedCount,
        unlockedMaxRank: unlockedMaxRank,
        unlockedRankSource: capSource,
        status: status,
        exclusionReason: reason,
        personalTargetRank: entry.personalTargetRank,
        inStorage: entry.inStorage,
        isGrand: entry.isGrand,
        ascension: entry.ascension,
        instanceCount: entry.instanceCount,
        costumeIds: entry.costumeIds,
      );

  /// Runs a formal read-only single-quest bond plan via [transport] (`engine.js`).
  ///
  /// Enforces:
  /// - Fresh whitelisted config (`mode: 'runs'`, `autoLanterns: 0`,
  ///   `manualLanterns: []`, `lanternCatchUpIds: []`, `finishLanterns: true`,
  ///   `allowFixed15: false` on every slot).
  /// - Zero unconfirmed dreamfire feeds (`result['feeds']` MUST be empty).
  /// - Zero-run `fillOnly` rows excluded from executed runs.
  /// - Per-servant truncation at `min(unlockedCap, personalTargetRank)` with
  ///   automatic constrained re-solve if upstream overshoots a custom target.
  Future<BondFormalPlanOutput> runFormalPlan({
    required RequestContext context,
    required BondCatalog catalog,
    required BondAccountInput accountInput,
    required BondQuestContext quest,
    required List<List<BondFormationSlotSpec>> formations,
    required BondEngineTransportPort transport,
    required bool optimizeQuartz,
    int? runLimit,
    int? apBudget,
    int targetLevel = BondConstants.standardBaseCap,
    int teaCount = 0,
    int multiplier = 2,
    bool exact = true,
    bool frontBonus = false,
    bool eventBonus = false,
    bool onlyCnSupport = true,
    List<DecimalId> excludedServants = const <DecimalId>[],
    bool Function()? isCanceledOrSuperseded,
    Duration? timeout,
  }) async {
    if (formations.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '正式羁绊规划至少需要一套候选编队。',
        causeCode: 'bond.empty_formations',
      );
    }

    final BondAccountOverview overview = resolveAccountBonds(
      account: accountInput,
      catalog: catalog,
    );

    if (isCanceledOrSuperseded?.call() == true) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '羁绊计算请求已取消或被新请求替代。',
        causeCode: 'bond.request_canceled',
      );
    }

    final Set<DecimalId> projectedIds = <DecimalId>{
      for (final ResolvedServantBond s in overview.servants)
        if ((s.isEligibleForFormalPlanning || s.isCapped) && !s.inStorage)
          s.svtId,
    };

    final Map<String, Object?> catalogJson =
        catalog.toEngineJson(onlyServantIds: projectedIds);
    final bool hasCustomPersonalCaps = overview.servants.any(
      (s) =>
          s.personalTargetRank != null &&
          s.unlockedMaxRank.isPresent &&
          s.personalTargetRank! < s.unlockedMaxRank.valueOrNull!,
    );

    Map<String, Object?> accountJson = overview.toEngineAccountJson(
      craftEssences: accountInput.craftEssences,
      clampToPersonalTarget: false,
    );
    Map<String, Object?> configJson = _buildFormalEngineConfig(
      quest: quest,
      level: targetLevel,
      formations: formations,
      optimizeQuartz: optimizeQuartz,
      runLimit: runLimit,
      apBudget: apBudget,
      teaCount: teaCount,
      multiplier: multiplier,
      exact: exact,
      frontBonus: frontBonus,
      eventBonus: eventBonus,
      onlyCnSupport: onlyCnSupport,
      excludedServants: excludedServants,
    );

    Map<String, Object?> raw = await transport.executePlan(
      catalogJson: catalogJson,
      accountJson: accountJson,
      configJson: configJson,
      formalNoDreamfire: true,
      timeout: timeout,
    );

    if (isCanceledOrSuperseded?.call() == true) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '羁绊计算请求已取消或被新请求替代。',
        causeCode: 'bond.request_canceled',
      );
    }

    _assertNoFormalFeeds(raw);

    bool wasConstrainedReSolve = false;
    bool evidenceDegraded = false;

    var parsed = _parseAndVerifyFormalOutput(
      context: context,
      raw: raw,
      overview: overview,
      catalog: catalog,
      wasConstrainedReSolve: false,
      evidenceDegraded: false,
    );

    // If a per-servant personal target cap was exceeded by upstream's single
    // global `level`, re-solve with each servant tightly capped at its
    // `effectiveCapRank` so candidate selection & ordering reflect the cap!
    if (hasCustomPersonalCaps && parsed.exceededPersonalTarget) {
      wasConstrainedReSolve = true;
      evidenceDegraded = true;
      accountJson = overview.toEngineAccountJson(
        craftEssences: accountInput.craftEssences,
        clampToPersonalTarget: true,
      );
      final int maxEffectiveCap = overview.servants.fold<int>(
        1,
        (m, s) =>
            s.effectiveCapRank != null && s.effectiveCapRank! > m
                ? s.effectiveCapRank!
                : m,
      );
      configJson = _buildFormalEngineConfig(
        quest: quest,
        level: targetLevel > maxEffectiveCap ? maxEffectiveCap : targetLevel,
        formations: formations,
        optimizeQuartz: optimizeQuartz,
        runLimit: runLimit,
        apBudget: apBudget,
        teaCount: teaCount,
        multiplier: multiplier,
        exact: exact,
        frontBonus: frontBonus,
        eventBonus: eventBonus,
        onlyCnSupport: onlyCnSupport,
        excludedServants: excludedServants,
      );

      raw = await transport.executePlan(
        catalogJson: catalogJson,
        accountJson: accountJson,
        configJson: configJson,
        formalNoDreamfire: true,
        timeout: timeout,
      );
      if (isCanceledOrSuperseded?.call() == true) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: '羁绊计算请求已取消或被新请求替代。',
          causeCode: 'bond.request_canceled',
        );
      }
      _assertNoFormalFeeds(raw);
      parsed = _parseAndVerifyFormalOutput(
        context: context,
        raw: raw,
        overview: overview,
        catalog: catalog,
        wasConstrainedReSolve: wasConstrainedReSolve,
        evidenceDegraded: evidenceDegraded,
      );
    }

    return parsed.output;
  }

  /// Runs a strictly isolated, read-only dreamfire recommendation simulation
  /// on a deep copy of the account under an explicit [recommendationId].
  ///
  /// NEVER modifies real snapshots, formal candidates, or formal budgets.
  Future<BondDreamfireRecommendation> runDreamfireRecommendation({
    required String recommendationId,
    required BondCatalog catalog,
    required BondAccountInput accountInput,
    required BondQuestContext quest,
    required List<List<BondFormationSlotSpec>> formations,
    required BondEngineTransportPort transport,
    required int dreamfireBudget,
    int? runLimit,
    int? apBudget,
    int targetLevel = BondConstants.maxBondRank,
    bool optimizeQuartz = true,
    int teaCount = 0,
    int multiplier = 2,
    Duration? timeout,
  }) async {
    if (recommendationId.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '梦火建议模拟必须提供 recommendationId。',
        causeCode: 'bond.missing_recommendation_id',
      );
    }
    if (dreamfireBudget <= 0) {
      throw RangeError.value(
        dreamfireBudget,
        'dreamfireBudget',
        'dreamfireBudget must be > 0',
      );
    }

    final BondAccountOverview overview = resolveAccountBonds(
      account: accountInput,
      catalog: catalog,
    );
    final Set<DecimalId> projectedIds = <DecimalId>{
      for (final ResolvedServantBond s in overview.servants)
        if ((s.isEligibleForFormalPlanning || s.isCapped) && !s.inStorage)
          s.svtId,
    };

    // Deep-clone inputs so advisory runs can never alias formal buffers.
    final Map<String, Object?> catalogCopy = jsonDecode(
      jsonEncode(catalog.toEngineJson(onlyServantIds: projectedIds)),
    ) as Map<String, Object?>;
    final Map<String, Object?> accountCopy = jsonDecode(
      jsonEncode(
        overview.toEngineAccountJson(craftEssences: accountInput.craftEssences),
      ),
    ) as Map<String, Object?>;

    final Map<String, Object?> baselineConfig = _buildFormalEngineConfig(
      quest: quest,
      level: targetLevel,
      formations: formations,
      optimizeQuartz: optimizeQuartz,
      runLimit: runLimit,
      apBudget: apBudget,
      teaCount: teaCount,
      multiplier: multiplier,
    );
    final Map<String, Object?> baselineRaw = await transport.executePlan(
      catalogJson: catalogCopy,
      accountJson: accountCopy,
      configJson: baselineConfig,
      formalNoDreamfire: true,
      timeout: timeout,
    );

    final Map<String, Object?> advisoryConfig = Map<String, Object?>.from(
      jsonDecode(jsonEncode(baselineConfig)) as Map<String, Object?>,
    )..['autoLanterns'] = dreamfireBudget;

    final Map<String, Object?> advisoryRaw = await transport.executePlan(
      catalogJson: catalogCopy,
      accountJson: accountCopy,
      configJson: advisoryConfig,
      formalNoDreamfire: false,
      timeout: timeout,
    );

    final int baseQuartz = (baselineRaw['quartz'] as num?)?.toInt() ?? 0;
    final int advQuartz = (advisoryRaw['quartz'] as num?)?.toInt() ?? 0;
    final int baseBond = (baselineRaw['total'] as num?)?.toInt() ?? 0;
    final int advBond = (advisoryRaw['total'] as num?)?.toInt() ?? 0;

    final Map<DecimalId, ResolvedServantBond> byId =
        <DecimalId, ResolvedServantBond>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s,
    };
    final List<Object?> rawFeeds =
        (advisoryRaw['feeds'] as List<Object?>?) ?? const <Object?>[];
    final Map<DecimalId, int> feedCounts = <DecimalId, int>{};
    for (final Object? item in rawFeeds) {
      if (item is Map<Object?, Object?>) {
        final int? idNum = (item['id'] as num?)?.toInt();
        if (idNum != null) {
          final DecimalId id = DecimalId('$idNum');
          feedCounts[id] = (feedCounts[id] ?? 0) + 1;
        }
      }
    }

    final List<DreamfireSuggestionEntry> suggestions =
        <DreamfireSuggestionEntry>[];
    for (final MapEntry<DecimalId, int> e in feedCounts.entries) {
      final ResolvedServantBond? svt = byId[e.key];
      final BondServantCatalog? meta = catalog.servantsById[e.key];
      final int fromCap = svt?.unlockedMaxRank.valueOrNull ?? 10;
      final int toCap =
          (fromCap + e.value).clamp(fromCap, BondConstants.maxBondRank);
      int potentialSq = 0;
      if (meta != null) {
        for (int r = fromCap + 1; r <= toCap; r++) {
          potentialSq +=
              BondRewardRuleTable.payoutForRank(servant: meta, rank: r)
                  .freeStone;
        }
      }
      suggestions.add(
        DreamfireSuggestionEntry(
          svtId: e.key,
          name: svt?.name ?? '从者 ${e.key.value}',
          fromUnlockedRank: fromCap,
          toSuggestedRank: toCap,
          dreamfiresNeeded: e.value,
          potentialQuartzIfUnlocked: potentialSq,
        ),
      );
    }

    return BondDreamfireRecommendation(
      recommendationId: recommendationId,
      accountKey: accountInput.accountKey,
      snapshotId: accountInput.snapshotId,
      dreamfireBudgetConsidered: dreamfireBudget,
      incrementalQuartz: advQuartz > baseQuartz ? advQuartz - baseQuartz : 0,
      incrementalBond: advBond > baseBond ? advBond - baseBond : 0,
      suggestions: suggestions,
    );
  }

  /// Pure offline heuristic preview of capped servants who could unlock Lv11+
  /// (30 SQ per rank) if the user chose to feed a dreamfire in-game.
  ///
  /// Strictly advisory (`isAdvisoryOnly == true`); NEVER modifies formal state.
  BondDreamfireRecommendation buildStaticDreamfireAdvisory({
    required String recommendationId,
    required BondAccountOverview overview,
    int maxSuggestions = 5,
  }) {
    final int stock = overview.dreamfireStock.valueOrNull ?? 0;
    final List<DreamfireSuggestionEntry> suggestions =
        <DreamfireSuggestionEntry>[];
    for (final ResolvedServantBond s in overview.servants) {
      if (s.inStorage || s.hasMissingData) {
        continue;
      }
      final int? cap = s.unlockedMaxRank.valueOrNull;
      final int? rem = s.remainingPointsToUnlockedCap;
      if (cap == null || cap >= BondConstants.maxBondRank || rem == null) {
        continue;
      }
      // Prioritize servants already capped at Lv10..14 (or within 20k of cap).
      if (cap >= 10 && rem <= 20000) {
        suggestions.add(
          DreamfireSuggestionEntry(
            svtId: s.svtId,
            name: s.name,
            fromUnlockedRank: cap,
            toSuggestedRank: cap + 1,
            dreamfiresNeeded: 1,
            potentialQuartzIfUnlocked: 30,
          ),
        );
      }
    }
    suggestions.sort((a, b) => a.svtId.compareTo(b.svtId));
    final List<DreamfireSuggestionEntry> cappedList =
        suggestions.take(maxSuggestions).toList(growable: false);
    final int totalPotential = cappedList.fold<int>(
      0,
      (sum, e) => sum + e.potentialQuartzIfUnlocked,
    );
    return BondDreamfireRecommendation(
      recommendationId: recommendationId,
      accountKey: overview.accountKey,
      snapshotId: overview.snapshotId,
      dreamfireBudgetConsidered: stock,
      incrementalQuartz: totalPotential,
      incrementalBond: 0,
      suggestions: cappedList,
    );
  }

  static Map<String, Object?> _buildFormalEngineConfig({
    required BondQuestContext quest,
    required int level,
    required List<List<BondFormationSlotSpec>> formations,
    required bool optimizeQuartz,
    int? runLimit,
    int? apBudget,
    int teaCount = 0,
    int multiplier = 2,
    bool exact = true,
    bool frontBonus = false,
    bool eventBonus = false,
    bool onlyCnSupport = true,
    List<DecimalId> excludedServants = const <DecimalId>[],
  }) =>
      <String, Object?>{
        'mode': 'runs',
        'level': level,
        'quest': quest.toEngineJson(),
        'maxCost': quest.maxCost,
        'apBudget': apBudget,
        'runLimit': runLimit,
        'teaCount': teaCount,
        'multiplier': multiplier,
        'optimizeQuartz': optimizeQuartz,
        'autoLanterns': 0,
        'manualLanterns': const <Object?>[],
        'lanternCatchUpIds': const <Object?>[],
        'finishLanterns': true,
        'frontBonus': frontBonus,
        'eventBonus': eventBonus,
        'exact': exact,
        'onlyCnSupport': onlyCnSupport,
        'grandMax': quest.grandMax,
        'supplementedCEs': const <String>[],
        'excludedServants': <int>[
          for (final DecimalId id in excludedServants) int.parse(id.value),
        ],
        'formations': <Object?>[
          for (final List<BondFormationSlotSpec> team in formations)
            <Object?>[
              for (final BondFormationSlotSpec slot in team)
                slot.toFormalEngineJson(),
            ],
        ],
      };

  static void _assertNoFormalFeeds(Map<String, Object?> raw) {
    final List<Object?> feeds =
        (raw['feeds'] as List<Object?>?) ?? const <Object?>[];
    if (feeds.isNotEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '羁绊引擎返回了未经确认的梦火解锁步骤，已阻止进入正式规划。',
        causeCode: 'bond.unconfirmed_unlock',
      );
    }
  }

  static ({BondFormalPlanOutput output, bool exceededPersonalTarget})
      _parseAndVerifyFormalOutput({
    required RequestContext context,
    required Map<String, Object?> raw,
    required BondAccountOverview overview,
    required BondCatalog catalog,
    required bool wasConstrainedReSolve,
    required bool evidenceDegraded,
  }) {
    final Map<DecimalId, ResolvedServantBond> bySvtId =
        <DecimalId, ResolvedServantBond>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s,
    };

    final List<Object?> rawSteps =
        (raw['steps'] as List<Object?>?) ?? const <Object?>[];
    final List<BondPlannedStep> executedSteps = <BondPlannedStep>[];
    final List<BondPlannedStep> referenceOnlySteps = <BondPlannedStep>[];
    final Map<DecimalId, int> rawGainBySvt = <DecimalId, int>{};

    int executedRuns = 0;
    for (final Object? rawStep in rawSteps) {
      if (rawStep is! Map<Object?, Object?>) continue;
      final bool fillOnly = rawStep['fillOnly'] == true;
      final int stepRuns = (rawStep['runs'] as num?)?.toInt() ?? 0;
      final int stepCost = (rawStep['cost'] as num?)?.toInt() ?? 0;
      final List<Object?> rawMembers =
          (rawStep['members'] as List<Object?>?) ?? const <Object?>[];
      final List<DecimalId> memberIds = <DecimalId>[
        for (final Object? m in rawMembers)
          if (m is num) DecimalId('${m.toInt()}'),
      ];

      final Map<DecimalId, int> stepGains = <DecimalId, int>{};
      final Object? rawGains = rawStep['gains'];
      if (rawGains is List<Object?>) {
        for (final Object? g in rawGains) {
          int? idNum;
          int gain = 0;
          if (g is List<Object?> && g.length >= 2) {
            idNum = (g[0] as num?)?.toInt();
            gain = (g[1] as num?)?.toInt() ?? 0;
          } else if (g is Map<Object?, Object?>) {
            idNum = (g['id'] as num?)?.toInt();
            gain = (g['gain'] as num?)?.toInt() ??
                ((g['perRun'] as num?)?.toInt() ?? 0) * stepRuns;
          }
          if (idNum != null && gain > 0) {
            final DecimalId id = DecimalId('$idNum');
            stepGains[id] = (stepGains[id] ?? 0) + gain;
            if (!fillOnly && stepRuns > 0) {
              rawGainBySvt[id] = (rawGainBySvt[id] ?? 0) + gain;
            }
          }
        }
      }

      final BondPlannedStep parsedStep = BondPlannedStep(
        runs: fillOnly ? 0 : stepRuns,
        cost: stepCost,
        memberIds: memberIds,
        bondGainByServant: stepGains,
        isFillOnly: fillOnly,
      );

      if (fillOnly || stepRuns <= 0) {
        referenceOnlySteps.add(parsedStep);
      } else {
        executedSteps.add(parsedStep);
        executedRuns += stepRuns;
      }
    }

    // Fallback when engine omits per-step `gains` detail: distribute total
    // strictly bounded by verified remaining room.
    final int engineRuns = (raw['runs'] as num?)?.toInt() ?? executedRuns;
    final int finalRuns = executedSteps.isEmpty ? 0 : engineRuns;

    // Post-verify truncation against BOTH unlocked cap AND personal target cap.
    bool exceededPersonalTarget = false;
    bool truncatedAny = false;
    final Map<DecimalId, int> verifiedGainByGroup = <DecimalId, int>{};
    final List<ProjectedBondRewardEvent> crossedRewards =
        <ProjectedBondRewardEvent>[];
    final Set<String> seenRewardIds = <String>{};

    int totalEffectiveBond = 0;
    if (rawGainBySvt.isNotEmpty) {
      for (final MapEntry<DecimalId, int> e in rawGainBySvt.entries) {
        final ResolvedServantBond? svt = bySvtId[e.key];
        final BondServantCatalog? meta = catalog.servantsById[e.key];
        if (svt == null || meta == null) continue;
        final int? startPts = svt.points.valueOrNull;
        final int? startRank = svt.rank.valueOrNull;
        final int? unlockedCap = svt.unlockedMaxRank.valueOrNull;
        final int? roomEffective = svt.remainingPointsToEffectiveCap;
        if (startPts == null ||
            startRank == null ||
            unlockedCap == null ||
            roomEffective == null) {
          continue;
        }
        int clampedGain = e.value;
        if (clampedGain > roomEffective) {
          clampedGain = roomEffective;
          truncatedAny = true;
          if (svt.personalTargetRank != null &&
              svt.personalTargetRank! < unlockedCap) {
            exceededPersonalTarget = true;
          }
        }
        if (clampedGain > 0) {
          verifiedGainByGroup[svt.bondGroupId] =
              (verifiedGainByGroup[svt.bondGroupId] ?? 0) + clampedGain;
          totalEffectiveBond += clampedGain;
          final List<ProjectedBondRewardEvent> crossed =
              BondRewardCalculator.computeCrossedUnlockedRewards(
            servant: meta,
            startRank: startRank,
            startPoints: startPts,
            endPoints: startPts + clampedGain,
            unlockedMaxRank: unlockedCap,
            personalTargetRank: svt.personalTargetRank,
          );
          for (final ProjectedBondRewardEvent ev in crossed) {
            if (seenRewardIds.add(ev.rewardId)) {
              crossedRewards.add(ev);
            }
          }
        }
      }
    } else if (finalRuns > 0) {
      // Engine summary mode without detailed step gains.
      totalEffectiveBond = (raw['total'] as num?)?.toInt() ?? 0;
    }

    final int totalCrossedQuartz = rawGainBySvt.isNotEmpty
        ? crossedRewards.fold<int>(0, (sum, ev) => sum + ev.freeStone)
        : (finalRuns == 0 ? 0 : ((raw['quartz'] as num?)?.toInt() ?? 0));

    final List<String> unsupported =
        ((raw['unsupported'] as List<Object?>?) ?? const <Object?>[])
            .map((e) => '$e')
            .toList(growable: false);
    final List<String> missingThresholds =
        ((raw['missingThresholds'] as List<Object?>?) ?? const <Object?>[])
            .map((e) => '$e')
            .toList(growable: false);

    final bool degraded = evidenceDegraded ||
        truncatedAny ||
        unsupported.isNotEmpty ||
        missingThresholds.isNotEmpty;
    final bool rawProven = raw['proven'] == true;

    return (
      output: BondFormalPlanOutput(
        context: context,
        runs: finalRuns,
        totalEffectiveBond: totalEffectiveBond,
        totalCrossedQuartz: totalCrossedQuartz,
        switches: finalRuns == 0 ? 0 : ((raw['switches'] as num?)?.toInt() ?? 0),
        apCost: finalRuns == 0 ? 0 : ((raw['ap'] as num?)?.toInt() ?? 0),
        proven: rawProven && !degraded,
        evidenceDegraded: degraded,
        wasConstrainedReSolve: wasConstrainedReSolve,
        executedSteps: executedSteps,
        referenceOnlySteps: referenceOnlySteps,
        gainedBondByGroup: verifiedGainByGroup,
        crossedRewards: crossedRewards,
        unsupported: unsupported,
        missingThresholds: missingThresholds,
      ),
      exceededPersonalTarget: exceededPersonalTarget,
    );
  }
}
