// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';

/// Verified single-rank bond threshold payout definition.
final class BondThresholdPayout {
  const BondThresholdPayout({
    required this.rank,
    required this.rewardId,
    required this.freeStone,
    this.goldApples = 0,
    this.silverApples = 0,
    this.bronzeApples = 0,
    this.servantCoins = 0,
    this.isBondCeRank = false,
  });

  final int rank;
  final String rewardId;
  final int freeStone;
  final int goldApples;
  final int silverApples;
  final int bronzeApples;
  final int servantCoins;
  final bool isBondCeRank;

  bool get hasMaterializedPayout =>
      freeStone > 0 ||
      goldApples > 0 ||
      silverApples > 0 ||
      bronzeApples > 0 ||
      servantCoins > 0;
}

/// Verified FGO bond threshold reward rule table (`Lv6..15` SQ, apples, coins)
/// sharing canonical global deduplication keys (`bond/<bondGroupId>/<rank>`).
///
/// Aligns with upstream `engine.js` `quartzByRarity` (`0★..5★` for Lv6–9, `30`
/// SQ for Lv11–15, Mash `800100` treated as 4★ with cap `5 + exceed`, Angra
/// Mainyu `1100100` treated as 0★) while also tracking early-rarity apple
/// payouts (`1★`/`2★`) and verified/catalog-specified servant coin grants.
abstract final class BondRewardRuleTable {
  static const Map<int, List<int>> _earlyQuartzByRarity = <int, List<int>>{
    0: <int>[2, 2, 2, 2],
    1: <int>[0, 0, 0, 1],
    2: <int>[0, 0, 1, 1],
    3: <int>[1, 1, 1, 1],
    4: <int>[2, 2, 2, 2],
    5: <int>[3, 3, 3, 3],
  };

  /// Default baseline FGO servant coin payouts per bond rank (`Lv1..15`) used
  /// only when [BondServantCatalog.coinTableByRank] does not supply an explicit
  /// region/version override.
  static const Map<int, List<int>> _defaultCoinsByRarity = <int, List<int>>{
    0: <int>[5, 5, 5, 5, 5, 5, 10, 10, 10, 10, 15, 15, 15, 15, 15],
    1: <int>[5, 5, 5, 5, 5, 5, 10, 10, 10, 10, 15, 15, 15, 15, 15],
    2: <int>[5, 5, 5, 5, 5, 5, 10, 10, 10, 10, 15, 15, 15, 15, 15],
    3: <int>[5, 5, 5, 5, 5, 5, 10, 10, 10, 10, 15, 15, 15, 15, 15],
    4: <int>[5, 5, 5, 5, 5, 10, 10, 10, 10, 20, 20, 20, 20, 20, 20],
    5: <int>[5, 5, 5, 5, 5, 10, 10, 10, 10, 20, 20, 20, 20, 20, 20],
  };

  /// Canonical cross-module deduplication key shared with P3.03 quartz ledger
  /// and P4 optimizer: `bond/<bondGroupId>/<rank>`.
  static String rewardIdFor(DecimalId bondGroupId, int rank) =>
      'bond/${bondGroupId.value}/$rank';

  /// Returns verified threshold payout for reaching [rank] (`6..15`).
  static BondThresholdPayout payoutForRank({
    required BondServantCatalog servant,
    required int rank,
  }) {
    if (rank < 1 || rank > BondConstants.maxBondRank) {
      throw RangeError.range(rank, 1, BondConstants.maxBondRank, 'rank');
    }
    final int effRarity = servant.effectiveBondRarity;
    final String id = rewardIdFor(servant.bondGroupId, rank);

    int freeStone = 0;
    int goldApples = 0;
    int silverApples = 0;
    int bronzeApples = 0;
    final bool isBondCeRank = rank == 10;

    if (rank >= 6 && rank <= 9) {
      final List<int> table = _earlyQuartzByRarity[effRarity] ?? const <int>[];
      freeStone = table[rank - 6];
      if (effRarity == 1) {
        if (rank == 6) bronzeApples = 1;
        if (rank == 7) silverApples = 1;
        if (rank == 8) goldApples = 1;
      } else if (effRarity == 2) {
        if (rank == 6) silverApples = 1;
        if (rank == 7) goldApples = 1;
      }
    } else if (rank >= 11 && rank <= 15) {
      freeStone = 30;
    }

    final int coins = servant.coinTableByRank[rank] ??
        (_defaultCoinsByRarity[effRarity]?[rank - 1] ?? 0);

    return BondThresholdPayout(
      rank: rank,
      rewardId: id,
      freeStone: freeStone,
      goldApples: goldApples,
      silverApples: silverApples,
      bronzeApples: bronzeApples,
      servantCoins: coins,
      isBondCeRank: isBondCeRank,
    );
  }
}

/// Pure calculator emitting canonical [ProjectedBondRewardEvent]s strictly for
/// uncrossed thresholds while separating confirmed unlocked caps from locked
/// potential thresholds.
final class BondRewardCalculator {
  const BondRewardCalculator._();

  /// Computes all upcoming verified threshold rewards in `(currentRank + 1) ..
  /// capRank` whose exact point threshold strictly exceeds [currentPoints].
  ///
  /// Already-crossed thresholds (`r <= currentRank` or `threshold <= currentPoints`)
  /// are NEVER emitted (preventing double-counting after snapshot refresh).
  static List<ProjectedBondRewardEvent> computeRewardsInRange({
    required BondServantCatalog servant,
    required int currentRank,
    required int currentPoints,
    required int fromRankInclusive,
    required int toRankInclusive,
    required bool isConfirmedUnlocked,
    String? sourceSegmentId,
    DateTime? reliableUpperBoundUtc,
  }) {
    final int startRank =
        fromRankInclusive > currentRank + 1 ? fromRankInclusive : currentRank + 1;
    final int endRank = toRankInclusive.clamp(0, BondConstants.maxBondRank);
    if (startRank > endRank) {
      return const <ProjectedBondRewardEvent>[];
    }

    final List<ProjectedBondRewardEvent> events = <ProjectedBondRewardEvent>[];
    for (int rank = startRank; rank <= endRank; rank++) {
      if (rank < 6) {
        continue;
      }
      final int? requiredPoints = servant.thresholdForRank(rank);
      if (requiredPoints == null || requiredPoints <= currentPoints) {
        continue;
      }
      final BondThresholdPayout payout = BondRewardRuleTable.payoutForRank(
        servant: servant,
        rank: rank,
      );
      if (!payout.hasMaterializedPayout) {
        continue;
      }
      events.add(
        ProjectedBondRewardEvent(
          rewardId: payout.rewardId,
          bondGroupId: servant.bondGroupId,
          svtId: servant.svtId,
          targetRank: rank,
          requiredPoints: requiredPoints,
          remainingPoints: requiredPoints - currentPoints,
          freeStone: payout.freeStone,
          goldApples: payout.goldApples,
          silverApples: payout.silverApples,
          bronzeApples: payout.bronzeApples,
          servantCoins: payout.servantCoins,
          isConfirmedUnlocked: isConfirmedUnlocked,
          sourceSegmentId: sourceSegmentId,
          reliableUpperBoundUtc: reliableUpperBoundUtc,
        ),
      );
    }
    return List<ProjectedBondRewardEvent>.unmodifiable(events);
  }

  /// Computes the exact confirmed-unlocked rewards crossed when advancing a
  /// servant from `(startRank, startPoints)` to [endPoints], strictly truncated
  /// at [unlockedMaxRank] (and optional [personalTargetRank]).
  static List<ProjectedBondRewardEvent> computeCrossedUnlockedRewards({
    required BondServantCatalog servant,
    required int startRank,
    required int startPoints,
    required int endPoints,
    required int unlockedMaxRank,
    int? personalTargetRank,
    String? sourceSegmentId,
    DateTime? reliableUpperBoundUtc,
  }) {
    final int effectiveMaxRank = personalTargetRank != null &&
            personalTargetRank < unlockedMaxRank
        ? personalTargetRank
        : unlockedMaxRank;
    final int? capThreshold = servant.thresholdForRank(effectiveMaxRank);
    if (capThreshold == null) {
      return const <ProjectedBondRewardEvent>[];
    }
    final int clampedEnd = endPoints > capThreshold ? capThreshold : endPoints;
    if (clampedEnd <= startPoints) {
      return const <ProjectedBondRewardEvent>[];
    }

    final List<ProjectedBondRewardEvent> crossed = <ProjectedBondRewardEvent>[];
    for (int rank = startRank + 1; rank <= effectiveMaxRank; rank++) {
      if (rank < 6) {
        continue;
      }
      final int? mark = servant.thresholdForRank(rank);
      if (mark == null || mark <= startPoints || mark > clampedEnd) {
        continue;
      }
      final BondThresholdPayout payout = BondRewardRuleTable.payoutForRank(
        servant: servant,
        rank: rank,
      );
      if (!payout.hasMaterializedPayout) {
        continue;
      }
      crossed.add(
        ProjectedBondRewardEvent(
          rewardId: payout.rewardId,
          bondGroupId: servant.bondGroupId,
          svtId: servant.svtId,
          targetRank: rank,
          requiredPoints: mark,
          remainingPoints: 0,
          freeStone: payout.freeStone,
          goldApples: payout.goldApples,
          silverApples: payout.silverApples,
          bronzeApples: payout.bronzeApples,
          servantCoins: payout.servantCoins,
          isConfirmedUnlocked: true,
          sourceSegmentId: sourceSegmentId,
          reliableUpperBoundUtc: reliableUpperBoundUtc,
        ),
      );
    }
    return List<ProjectedBondRewardEvent>.unmodifiable(crossed);
  }
}
