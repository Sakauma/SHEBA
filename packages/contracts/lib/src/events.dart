// SPDX-License-Identifier: AGPL-3.0-only

import 'identifiers.dart';

/// Cycle-free domain event DTO representing a verified bond rank reward
/// threshold (`rewardId = bond/<bondGroupId>/<rank>`).
///
/// Produced by `packages/bond` and consumed by `packages/quartz` (P3.03) and
/// `packages/optimizer` (P4) without creating cross-package circular imports.
///
/// Only verified unlocked thresholds (`isConfirmedUnlocked == true`) may enter
/// formal budgets or quartz timelines; advisory dreamfire simulations never
/// emit formal [ProjectedBondRewardEvent]s.
final class ProjectedBondRewardEvent {
  ProjectedBondRewardEvent({
    required this.rewardId,
    required this.bondGroupId,
    required this.svtId,
    required this.targetRank,
    required this.requiredPoints,
    required this.remainingPoints,
    required this.freeStone,
    this.goldApples = 0,
    this.silverApples = 0,
    this.bronzeApples = 0,
    this.servantCoins = 0,
    required this.isConfirmedUnlocked,
    this.sourceSegmentId,
    this.reliableUpperBoundUtc,
  }) {
    final expectedPrefix = 'bond/${bondGroupId.value}/$targetRank';
    if (rewardId != expectedPrefix) {
      throw FormatException(
        'rewardId "$rewardId" must match canonical "$expectedPrefix"',
      );
    }
    if (targetRank < 1 || targetRank > 15) {
      throw RangeError.range(targetRank, 1, 15, 'targetRank');
    }
    if (requiredPoints < 0) {
      throw RangeError.value(requiredPoints, 'requiredPoints', 'must be >= 0');
    }
    if (remainingPoints < 0) {
      throw RangeError.value(
        remainingPoints,
        'remainingPoints',
        'must be >= 0',
      );
    }
    if (freeStone < 0 ||
        goldApples < 0 ||
        silverApples < 0 ||
        bronzeApples < 0 ||
        servantCoins < 0) {
      throw const FormatException('Bond reward payouts must be non-negative');
    }
    if (reliableUpperBoundUtc != null && !reliableUpperBoundUtc!.isUtc) {
      throw const FormatException('reliableUpperBoundUtc must be UTC');
    }
  }

  /// Canonical cross-module deduplication key: `bond/<bondGroupId>/<targetRank>`.
  final String rewardId;
  final DecimalId bondGroupId;
  final DecimalId svtId;
  final int targetRank;
  final int requiredPoints;
  final int remainingPoints;
  final int freeStone;
  final int goldApples;
  final int silverApples;
  final int bronzeApples;
  final int servantCoins;
  final bool isConfirmedUnlocked;
  final String? sourceSegmentId;
  final DateTime? reliableUpperBoundUtc;

  bool get hasAnyPayout =>
      freeStone > 0 ||
      goldApples > 0 ||
      silverApples > 0 ||
      bronzeApples > 0 ||
      servantCoins > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProjectedBondRewardEvent &&
          other.rewardId == rewardId &&
          other.bondGroupId == bondGroupId &&
          other.svtId == svtId &&
          other.targetRank == targetRank &&
          other.requiredPoints == requiredPoints &&
          other.remainingPoints == remainingPoints &&
          other.freeStone == freeStone &&
          other.goldApples == goldApples &&
          other.silverApples == silverApples &&
          other.bronzeApples == bronzeApples &&
          other.servantCoins == servantCoins &&
          other.isConfirmedUnlocked == isConfirmedUnlocked &&
          other.sourceSegmentId == sourceSegmentId &&
          other.reliableUpperBoundUtc == reliableUpperBoundUtc;

  @override
  int get hashCode => Object.hash(
        rewardId,
        bondGroupId,
        svtId,
        targetRank,
        requiredPoints,
        remainingPoints,
        freeStone,
        goldApples,
        silverApples,
        bronzeApples,
        servantCoins,
        isConfirmedUnlocked,
        sourceSegmentId,
        reliableUpperBoundUtc,
      );
}
