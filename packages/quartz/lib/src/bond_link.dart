// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'banner_plan.dart';
import 'calendar.dart';
import 'ledger.dart';

/// Eligibility classification of one [ProjectedBondRewardEvent] for a banner.
enum BondLinkClassification {
  eligibleBeforeDeadline('eligible', '可靠上界在池前，计入条件收入'),
  straddlingPotentialOnly('straddling', '横跨开池时刻，仅列潜力不预先入账'),
  missingUpperBoundPotentialOnly('missing_bound', '缺少可靠完成时间上界，仅列潜力'),
  invalidatedAlreadyCrossed('invalidated', '最新快照已跨过该门槛，作废不重计'),
  excludedUnconfirmedUnlock('unconfirmed_unlock', '未确认梦火解锁，禁止入账');

  const BondLinkClassification(this.code, this.label);

  final String code;
  final String label;
}

/// Per-event forward bond linkage assessment.
final class BondLinkAssessment {
  const BondLinkAssessment({
    required this.event,
    required this.classification,
    this.entry,
  });

  final ProjectedBondRewardEvent event;
  final BondLinkClassification classification;
  final LedgerEntry? entry;
}

/// Immutable Layer-3 plan revision created ONLY after explicit user adoption of
/// a reverse bond-quartz candidate plan (`03-MODULES.md` § P3.03 item 5).
final class AdoptedBondPlanRevision {
  AdoptedBondPlanRevision({
    required this.revision,
    required this.accountKey,
    required this.bannerId,
    required this.requestRevision,
    required this.adoptedAtUtc,
    required List<ProjectedBondRewardEvent> adoptedEvents,
    this.note,
  }) : adoptedEvents = List<ProjectedBondRewardEvent>.unmodifiable(adoptedEvents) {
    if (revision <= 0) {
      throw RangeError.value(revision, 'revision', 'must be >= 1');
    }
    if (!adoptedAtUtc.isUtc) {
      throw const FormatException('adoptedAtUtc must be UTC');
    }
  }

  final int revision;
  final AccountKey accountKey;
  final String bannerId;
  final int requestRevision;
  final DateTime adoptedAtUtc;
  final List<ProjectedBondRewardEvent> adoptedEvents;
  final String? note;

  int get totalAdoptedFreeStone => adoptedEvents.fold<int>(
        0,
        (int sum, ProjectedBondRewardEvent e) => sum + e.freeStone,
      );
}

/// Bidirectional, cycle-free bridge between `packages/quartz` and
/// [ProjectedBondRewardEvent] / [BondQuartzTargetRequest] (`sheba_contracts`).
///
/// Enforces:
/// 1. Forward linkage ONLY admits `isConfirmedUnlocked == true` events whose
///    `reliableUpperBoundUtc <= bannerSpendAtUtc`. Straddling or unbounded
///    segments stay `potentialOnly` (never pre-credited!).
/// 2. Snapshot re-sync crossing a threshold (`rank >= targetRank`,
///    `points >= requiredPoints`, or `alreadyClaimedRewardIds.contains(rewardId)`)
///    immediately invalidates the conditional entry (zero double-counting!).
/// 3. Reverse query emits [BondQuartzTargetRequest] bounded by `banner.spendAtUtc`
///    without ever creating material deadlines.
/// 4. Adopting a returned bond plan requires explicit `userConfirmed == true`,
///    creates a new Layer-3 revision, and NEVER compounds into snapshot balance!
final class BondQuartzLinker {
  const BondQuartzLinker();

  /// Assesses a single [ProjectedBondRewardEvent] against a target banner deadline.
  BondLinkClassification classifyForBanner({
    required ProjectedBondRewardEvent event,
    required DateTime bannerSpendAtUtc,
    DateTime? segmentStartUtc,
    Set<String> alreadyClaimedRewardIds = const <String>{},
    Map<DecimalId, int> currentRankByGroup = const <DecimalId, int>{},
    Map<DecimalId, int> currentPointsByGroup = const <DecimalId, int>{},
  }) {
    if (!bannerSpendAtUtc.isUtc) {
      throw const FormatException('bannerSpendAtUtc must be UTC');
    }
    if (segmentStartUtc != null && !segmentStartUtc.isUtc) {
      throw const FormatException('segmentStartUtc must be UTC');
    }

    if (!event.isConfirmedUnlocked) {
      return BondLinkClassification.excludedUnconfirmedUnlock;
    }

    final int? curRank = currentRankByGroup[event.bondGroupId];
    final int? curPoints = currentPointsByGroup[event.bondGroupId];
    final bool crossedInSnapshot = alreadyClaimedRewardIds.contains(event.rewardId) ||
        (curRank != null && curRank >= event.targetRank) ||
        (curPoints != null && curPoints >= event.requiredPoints);
    if (crossedInSnapshot) {
      return BondLinkClassification.invalidatedAlreadyCrossed;
    }

    final DateTime? upper = event.reliableUpperBoundUtc;
    if (upper == null) {
      return BondLinkClassification.missingUpperBoundPotentialOnly;
    }

    if (upper.isAfter(bannerSpendAtUtc)) {
      // Straddles or finishes after the banner spend deadline -> potentialOnly!
      return BondLinkClassification.straddlingPotentialOnly;
    }

    return BondLinkClassification.eligibleBeforeDeadline;
  }

  /// Projects verified [ProjectedBondRewardEvent]s into [LedgerEntry] records
  /// scoped to [accountKey] & [scenarioId], preserving canonical
  /// `bond/<bondGroupId>/<rank>` `sourceKey` for global deduplication.
  ///
  /// When [targetBannerSpendAtUtc] is provided, events whose upper bound
  /// straddles past [targetBannerSpendAtUtc] are explicitly tagged
  /// `potentialOnly` so they are never pre-credited to that banner.
  List<BondLinkAssessment> projectBondEventsToLedger({
    required AccountKey accountKey,
    required String scenarioId,
    required DateTime fallbackAnchorUtc,
    required List<ProjectedBondRewardEvent> events,
    DateTime? targetBannerSpendAtUtc,
    Set<String> alreadyClaimedRewardIds = const <String>{},
    Map<DecimalId, int> currentRankByGroup = const <DecimalId, int>{},
    Map<DecimalId, int> currentPointsByGroup = const <DecimalId, int>{},
  }) {
    if (!fallbackAnchorUtc.isUtc) {
      throw const FormatException('fallbackAnchorUtc must be UTC');
    }
    if (targetBannerSpendAtUtc != null && !targetBannerSpendAtUtc.isUtc) {
      throw const FormatException('targetBannerSpendAtUtc must be UTC');
    }

    final List<BondLinkAssessment> results = <BondLinkAssessment>[];
    for (final ProjectedBondRewardEvent ev in events) {
      if (ev.freeStone <= 0) {
        continue;
      }

      if (!ev.isConfirmedUnlocked) {
        results.add(
          BondLinkAssessment(
            event: ev,
            classification: BondLinkClassification.excludedUnconfirmedUnlock,
          ),
        );
        continue;
      }

      final int? curRank = currentRankByGroup[ev.bondGroupId];
      final int? curPoints = currentPointsByGroup[ev.bondGroupId];
      final bool alreadyCrossed = alreadyClaimedRewardIds.contains(ev.rewardId) ||
          (curRank != null && curRank >= ev.targetRank) ||
          (curPoints != null && curPoints >= ev.requiredPoints);

      if (alreadyCrossed) {
        results.add(
          BondLinkAssessment(
            event: ev,
            classification: BondLinkClassification.invalidatedAlreadyCrossed,
            entry: LedgerEntry(
              sourceKey: ev.rewardId,
              availableAtUtc: ev.reliableUpperBoundUtc ?? fallbackAnchorUtc,
              currency: QuartzCurrency.freeStone,
              quantity: ev.freeStone,
              evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
              status: LedgerEntryStatus.invalidatedBySnapshot,
              accountKey: accountKey,
              scenarioId: scenarioId,
              label: '羁绊 Lv.${ev.targetRank} 奖励 (${ev.svtId.value})',
              dateSource: ScheduleDateSource.confirmedOfficial,
              note: '快照已跨过该羁绊门槛，旧条件奖励作废',
            ),
          ),
        );
        continue;
      }

      final DateTime? upper = ev.reliableUpperBoundUtc;
      if (upper == null) {
        results.add(
          BondLinkAssessment(
            event: ev,
            classification:
                BondLinkClassification.missingUpperBoundPotentialOnly,
            entry: LedgerEntry(
              sourceKey: ev.rewardId,
              availableAtUtc: fallbackAnchorUtc,
              currency: QuartzCurrency.freeStone,
              quantity: ev.freeStone,
              evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
              status: LedgerEntryStatus.potentialOnly,
              accountKey: accountKey,
              scenarioId: scenarioId,
              label: '羁绊 Lv.${ev.targetRank} 潜力 (${ev.svtId.value})',
              dateSource: ScheduleDateSource.manualUserPlan,
              note: '缺少可靠完成时间上界，仅列潜力不计入预算',
            ),
          ),
        );
        continue;
      }

      if (targetBannerSpendAtUtc != null &&
          upper.isAfter(targetBannerSpendAtUtc)) {
        results.add(
          BondLinkAssessment(
            event: ev,
            classification: BondLinkClassification.straddlingPotentialOnly,
            entry: LedgerEntry(
              sourceKey: ev.rewardId,
              availableAtUtc: upper,
              currency: QuartzCurrency.freeStone,
              quantity: ev.freeStone,
              evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
              status: LedgerEntryStatus.potentialOnly,
              accountKey: accountKey,
              scenarioId: scenarioId,
              label: '羁绊 Lv.${ev.targetRank} 跨池潜力 (${ev.svtId.value})',
              dateSource: ScheduleDateSource.confirmedOfficial,
              note: '可靠完成上界晚于本池消费时刻，仅列潜力不预先给本池',
            ),
          ),
        );
        continue;
      }

      results.add(
        BondLinkAssessment(
          event: ev,
          classification: BondLinkClassification.eligibleBeforeDeadline,
          entry: LedgerEntry(
            sourceKey: ev.rewardId,
            availableAtUtc: upper,
            currency: QuartzCurrency.freeStone,
            quantity: ev.freeStone,
            evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
            status: LedgerEntryStatus.active,
            accountKey: accountKey,
            scenarioId: scenarioId,
            label: '羁绊 Lv.${ev.targetRank} 条件石 (${ev.svtId.value})',
            dateSource: ScheduleDateSource.confirmedOfficial,
          ),
        ),
      );
    }

    return List<BondLinkAssessment>.unmodifiable(results);
  }

  /// Builds a cycle-free [BondQuartzTargetRequest] for a banner shortfall up to
  /// `settlement.banner.spendAtUtc` (never introducing per-material deadlines).
  BondQuartzTargetRequest buildTargetRequest({
    required AccountKey accountKey,
    required Region region,
    required BannerSettlement settlement,
    required DateTime windowStartUtc,
    required int requestRevision,
    int? overrideShortfall,
    Set<String> alreadyClaimedRewardIds = const <String>{},
  }) {
    final int shortfall = overrideShortfall ?? settlement.freeStone.shortfall;
    final Set<String> excluded = <String>{
      ...alreadyClaimedRewardIds,
      for (final LedgerEntry e in settlement.includedEntries) e.sourceKey,
      for (final LedgerEntry e in settlement.invalidatedEntries) e.sourceKey,
    };
    return BondQuartzTargetRequest(
      accountKey: accountKey,
      region: region,
      bannerId: settlement.banner.bannerId,
      targetQuartzShortfall: shortfall < 0 ? 0 : shortfall,
      windowStartUtc: windowStartUtc,
      deadlineUtc: settlement.banner.spendAtUtc,
      excludedRewardIds: excluded,
      requestRevision: requestRevision,
    );
  }

  /// Creates a new Layer-3 [AdoptedBondPlanRevision] ONLY when the user
  /// explicitly confirms adoption (`userConfirmed == true`).
  ///
  /// Strictly verifies every adopted event is confirmed-unlocked, completes on
  /// or before `request.deadlineUtc`, and is not already excluded/claimed, and
  /// NEVER mutates or compounds the snapshot starting balance!
  AdoptedBondPlanRevision adoptBondPlanRevision({
    required BondQuartzTargetRequest request,
    required List<ProjectedBondRewardEvent> returnedEvents,
    required int currentRevision,
    required bool userConfirmed,
    required DateTime adoptedAtUtc,
    String? note,
  }) {
    if (!userConfirmed) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '采纳反向羁绊攒石方案前必须经用户显式确认，不可静默覆盖原计划。',
        causeCode: 'quartz.adoption_requires_confirmation',
      );
    }
    if (!adoptedAtUtc.isUtc) {
      throw const FormatException('adoptedAtUtc must be UTC');
    }

    final Set<String> seen = <String>{};
    final List<ProjectedBondRewardEvent> verified = <ProjectedBondRewardEvent>[];

    for (final ProjectedBondRewardEvent ev in returnedEvents) {
      if (!ev.isConfirmedUnlocked) {
        throw ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '候选羁绊奖励 ${ev.rewardId} 属于未确认解锁，禁止采纳入正式攒石计划。',
          causeCode: 'quartz.unconfirmed_bond_unlock_rejected',
        );
      }
      if (request.excludedRewardIds.contains(ev.rewardId)) {
        throw ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '候选羁绊奖励 ${ev.rewardId} 已计入或已领取，禁止重复采纳。',
          causeCode: 'quartz.duplicate_reward_adoption_rejected',
        );
      }
      if (ev.reliableUpperBoundUtc == null ||
          ev.reliableUpperBoundUtc!.isAfter(request.deadlineUtc)) {
        throw ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '候选羁绊奖励 ${ev.rewardId} 缺少截止该池前的可靠时间上界，不可采纳。',
          causeCode: 'quartz.bond_upper_bound_after_deadline',
        );
      }
      if (seen.add(ev.rewardId)) {
        verified.add(ev);
      }
    }

    return AdoptedBondPlanRevision(
      revision: currentRevision + 1,
      accountKey: request.accountKey,
      bannerId: request.bannerId,
      requestRevision: request.requestRevision,
      adoptedAtUtc: adoptedAtUtc,
      adoptedEvents: verified,
      note: note,
    );
  }
}
