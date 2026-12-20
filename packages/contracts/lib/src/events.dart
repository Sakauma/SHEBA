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

/// Cycle-free reverse query DTO sent from `packages/quartz` (P3.03) toward
/// `packages/bond` / `packages/optimizer` (P4) requesting a bond-quartz-first
/// candidate plan to cover a banner shortfall within `[windowStartUtc, deadlineUtc]`.
///
/// Strictly avoids creating circular dependencies between `packages/quartz` and
/// `packages/bond`, and never introduces per-material deadlines.
final class BondQuartzTargetRequest {
  BondQuartzTargetRequest({
    required this.accountKey,
    required this.region,
    required this.bannerId,
    required this.targetQuartzShortfall,
    required this.deadlineUtc,
    this.windowStartUtc,
    Set<String> excludedRewardIds = const <String>{},
    required this.requestRevision,
  }) : excludedRewardIds = Set<String>.unmodifiable(excludedRewardIds) {
    if (bannerId.trim().isEmpty) {
      throw const FormatException('bannerId must not be empty');
    }
    if (targetQuartzShortfall < 0) {
      throw RangeError.value(
        targetQuartzShortfall,
        'targetQuartzShortfall',
        'must be >= 0',
      );
    }
    if (!deadlineUtc.isUtc) {
      throw const FormatException('deadlineUtc must be UTC');
    }
    if (windowStartUtc != null && !windowStartUtc!.isUtc) {
      throw const FormatException('windowStartUtc must be UTC');
    }
    if (windowStartUtc != null && windowStartUtc!.isAfter(deadlineUtc)) {
      throw const FormatException(
        'windowStartUtc must not be after deadlineUtc',
      );
    }
    if (requestRevision <= 0) {
      throw RangeError.value(
        requestRevision,
        'requestRevision',
        'must be >= 1',
      );
    }
  }

  final AccountKey accountKey;
  final Region region;
  final String bannerId;
  final int targetQuartzShortfall;
  final DateTime deadlineUtc;
  final DateTime? windowStartUtc;

  /// Canonical reward IDs (`bond/<bondGroupId>/<rank>`, etc.) already claimed
  /// or excluded so reverse bond queries never double-count them.
  final Set<String> excludedRewardIds;
  final int requestRevision;

  Map<String, Object?> toJson() => <String, Object?>{
        'accountKey': accountKey.value,
        'region': region.code,
        'bannerId': bannerId,
        'targetQuartzShortfall': targetQuartzShortfall,
        'deadlineUtc': deadlineUtc.toIso8601String(),
        if (windowStartUtc != null)
          'windowStartUtc': windowStartUtc!.toIso8601String(),
        'excludedRewardIds': excludedRewardIds.toList()..sort(),
        'requestRevision': requestRevision,
      };

  factory BondQuartzTargetRequest.fromJson(Map<String, Object?> json) {
    final Object? rawExcluded = json['excludedRewardIds'];
    return BondQuartzTargetRequest(
      accountKey: AccountKey(json['accountKey']! as String),
      region: Region.fromCode(json['region']! as String),
      bannerId: json['bannerId']! as String,
      targetQuartzShortfall: (json['targetQuartzShortfall']! as num).toInt(),
      deadlineUtc: DateTime.parse(json['deadlineUtc']! as String).toUtc(),
      windowStartUtc: json['windowStartUtc'] is String
          ? DateTime.parse(json['windowStartUtc']! as String).toUtc()
          : null,
      excludedRewardIds: rawExcluded is List<Object?>
          ? <String>{for (final Object? v in rawExcluded) '$v'}
          : const <String>{},
      requestRevision: (json['requestRevision']! as num).toInt(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! BondQuartzTargetRequest) return false;
    if (other.accountKey != accountKey ||
        other.region != region ||
        other.bannerId != bannerId ||
        other.targetQuartzShortfall != targetQuartzShortfall ||
        other.deadlineUtc != deadlineUtc ||
        other.windowStartUtc != windowStartUtc ||
        other.requestRevision != requestRevision ||
        other.excludedRewardIds.length != excludedRewardIds.length) {
      return false;
    }
    return excludedRewardIds.containsAll(other.excludedRewardIds);
  }

  @override
  int get hashCode => Object.hash(
        accountKey,
        region,
        bannerId,
        targetQuartzShortfall,
        deadlineUtc,
        windowStartUtc,
        requestRevision,
        Object.hashAllUnordered(excludedRewardIds),
      );
}
