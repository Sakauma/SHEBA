// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

import '../event_drops.dart';
import 'reward_models.dart';

/// Pure, replayable event reward and resource-return state machine
/// (`docs/handoff/03-MODULES.md` § P2.04).
///
/// Design invariants:
/// - Never gifts whole-event reward totals up front; every reward requires
///   confirmed baseline state or explicit replayable run/claim transitions.
/// - Every reward source carries a canonical global [CanonicalRewardId] and is
///   credited at most once across snapshot baselines, predicted branches, and
///   P3 Saint Quartz ledger reconciliation.
/// - Mutually exclusive shop items sharing a currency emit explicit feasible
///   branches without double-spending the shared balance.
/// - Missing intra-box lottery distribution credits returns ONLY upon full box
///   completion (never treating fractional half-box draws as spendable apples).
/// - Strict cashflow order: spend ALREADY-AVAILABLE AP/apples -> run quest ->
///   accumulate drops -> claim eligible rewards -> credit returned apples ONLY
///   to subsequent runs (never borrowing future returns to start).
abstract final class EventRewardEngine {
  static const int defaultMaxShopBranches = 64;

  /// Constructs an initial [RewardState] strictly from confirmed snapshot or
  /// user-verified baseline progress, pre-seeding [RewardState.claimedRewardIds]
  /// for already-purchased shop ordinals, already-claimed point thresholds,
  /// already-completed lottery boxes (`1 .. currentBoxIndex - 1`), and
  /// already-completed one-time missions so re-runs never re-pay prior rewards.
  static RewardState initialState({
    required Region region,
    required CatalogEvent event,
    Map<DecimalId, int> currencyBalances = const {},
    Map<DecimalId, int> shopPurchasedCounts = const {},
    Map<DecimalId, int> pointTotals = const {},
    Map<DecimalId, Set<int>> claimedPointThresholds = const {},
    Map<DecimalId, LotteryProgressState> lotteryStates = const {},
    Set<DecimalId> completedMissionIds = const {},
    Set<String> preClaimedRewardIds = const {},
    String? baseSnapshotId,
  }) {
    for (final entry in currencyBalances.entries) {
      if (entry.value < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '活动货币初始余额不能为负（道具 #${entry.key.value}: ${entry.value}）。',
          causeCode: 'event_rewards.negative_currency_balance',
        );
      }
    }
    for (final entry in shopPurchasedCounts.entries) {
      if (entry.value < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '商店已兑换次数不能为负（#${entry.key.value}: ${entry.value}）。',
          causeCode: 'event_rewards.negative_shop_purchased',
        );
      }
    }
    for (final entry in pointTotals.entries) {
      if (entry.value < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '活动积分初始值不能为负（#${entry.key.value}: ${entry.value}）。',
          causeCode: 'event_rewards.negative_point_total',
        );
      }
    }

    final claimedIds = Set<String>.of(preClaimedRewardIds);
    final ledger = <RewardLedgerEntry>[];
    final multiPointTrack = _hasMultiplePointTracks(event);

    // 1. Seed already-purchased shop ordinals as confirmed snapshot claims.
    for (final entry in event.shopEntries) {
      final bought = shopPurchasedCounts[entry.shopId] ?? 0;
      for (var ord = 1; ord <= bought; ord++) {
        final id = CanonicalRewardId.shop(
          region: region,
          eventId: event.eventId,
          shopId: entry.shopId,
          ordinal: ord,
        );
        if (claimedIds.add(id)) {
          ledger.add(
            RewardLedgerEntry(
              rewardId: id,
              provenance: RewardProvenanceKind.confirmedSnapshot,
              sourceKind: 'shop',
              grantedItems: const {},
              grantedApples: const {},
            ),
          );
        }
      }
    }

    // 2. Seed already-claimed point thresholds (either explicitly listed or
    // already crossed in the confirmed snapshot baseline).
    final normalizedClaimedPoints = <DecimalId, Set<int>>{
      for (final e in claimedPointThresholds.entries)
        e.key: Set<int>.of(e.value),
    };
    for (final milestone in event.pointMilestones) {
      final trackSet = normalizedClaimedPoints.putIfAbsent(
        milestone.pointItemId,
        () => <int>{},
      );
      final confirmedPoints = pointTotals[milestone.pointItemId] ?? 0;
      if (trackSet.contains(milestone.threshold) ||
          confirmedPoints >= milestone.threshold) {
        trackSet.add(milestone.threshold);
        final id = CanonicalRewardId.point(
          region: region,
          eventId: event.eventId,
          threshold: milestone.threshold,
          pointItemId: multiPointTrack ? milestone.pointItemId : null,
        );
        if (claimedIds.add(id)) {
          ledger.add(
            RewardLedgerEntry(
              rewardId: id,
              provenance: RewardProvenanceKind.confirmedSnapshot,
              sourceKind: 'point',
              grantedItems: const {},
              grantedApples: const {},
            ),
          );
        }
      }
    }

    // 3. Seed lottery progress states and mark all boxes strictly prior to
    // `currentBoxIndex` as already completed/claimed so starting at Box 2 NEVER
    // re-pays Box 1.
    final normalizedLotteries = <DecimalId, LotteryProgressState>{};
    for (final lottery in event.lotteries) {
      final supplied = lotteryStates[lottery.lotteryId];
      final effective = supplied ??
          LotteryProgressState(
            lotteryId: lottery.lotteryId,
            currentBoxIndex: 1,
            remainingDrawsInCurrentBox: lottery.drawsPerBox,
          );
      if (effective.remainingDrawsInCurrentBox > lottery.drawsPerBox) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary:
              '当前箱剩余抽数（${effective.remainingDrawsInCurrentBox}）超过每箱总抽数（${lottery.drawsPerBox}）。',
          causeCode: 'event_rewards.remaining_draws_exceeds_box',
        );
      }
      normalizedLotteries[lottery.lotteryId] = effective;

      for (var boxIdx = 1; boxIdx < effective.currentBoxIndex; boxIdx++) {
        final table = lottery.rewardTableForBox(boxIdx);
        if (table == null) {
          continue;
        }
        for (final itemId in table.keys) {
          final id = CanonicalRewardId.box(
            region: region,
            eventId: event.eventId,
            boxIndex: boxIdx,
            rewardId: itemId,
            ordinal: 1,
          );
          if (claimedIds.add(id)) {
            ledger.add(
              RewardLedgerEntry(
                rewardId: id,
                provenance: RewardProvenanceKind.confirmedSnapshot,
                sourceKind: 'lottery',
                grantedItems: const {},
                grantedApples: const {},
              ),
            );
          }
        }
      }
    }

    // 4. Seed already-completed one-time missions/tower floors.
    for (final missionId in completedMissionIds) {
      final id = CanonicalRewardId.mission(
        region: region,
        eventId: event.eventId,
        missionId: missionId,
      );
      if (claimedIds.add(id)) {
        ledger.add(
          RewardLedgerEntry(
            rewardId: id,
            provenance: RewardProvenanceKind.confirmedSnapshot,
            sourceKind: 'mission',
            grantedItems: const {},
            grantedApples: const {},
          ),
        );
      }
    }

    return RewardState(
      region: region,
      eventId: event.eventId,
      currencyBalances: currencyBalances,
      shopPurchasedCounts: shopPurchasedCounts,
      pointTotals: pointTotals,
      claimedPointThresholds: normalizedClaimedPoints,
      lotteryStates: normalizedLotteries,
      completedMissionIds: completedMissionIds,
      claimedRewardIds: claimedIds,
      ledger: ledger,
      baseSnapshotId: baseSnapshotId,
    );
  }

  /// Purely applies [runs] completions of a verified [QuestProfile] onto
  /// [state], accumulating lossless rational drop expectations into integer
  /// balances + exact rational remainders without crediting any fractional
  /// whole-unit rewards prematurely.
  static RewardState applyRuns({
    required RewardState state,
    required CatalogEvent event,
    required QuestProfile profile,
    required int runs,
  }) {
    if (runs < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '刷本次数不能为负（$runs）。',
        causeCode: 'event_rewards.negative_runs',
      );
    }
    if (runs == 0) {
      return state;
    }

    final currencyItemIds = <DecimalId>{
      for (final s in event.shopEntries) s.currencyItemId,
      for (final l in event.lotteries) l.currencyItemId,
    };
    final pointItemIds = <DecimalId>{
      for (final p in event.pointMilestones) p.pointItemId,
    };

    final nextCurrencies = Map<DecimalId, int>.of(state.currencyBalances);
    final nextCurrencyCarry =
        Map<DecimalId, RationalQuantity>.of(state.fractionalCurrencyCarry);
    final nextPoints = Map<DecimalId, int>.of(state.pointTotals);
    final nextPointCarry =
        Map<DecimalId, RationalQuantity>.of(state.fractionalPointCarry);
    final nextDirect = Map<DecimalId, int>.of(state.predictedDirectDropItems);
    final nextDirectCarry =
        Map<DecimalId, RationalQuantity>.of(state.fractionalDirectDropCarry);

    for (final entry in profile.effectiveRatesByItem.entries) {
      final itemId = entry.key;
      final rate = entry.value;
      final delta = rate.effectivePerRun.multiplyInt(runs);
      if (delta.numerator <= 0) {
        continue;
      }

      final isCurrency =
          currencyItemIds.contains(itemId) || rate.itemCategory == 'event';
      final isPoint =
          pointItemIds.contains(itemId) || rate.itemCategory == 'eventPoint';

      if (isCurrency) {
        _accumulateRational(
          id: itemId,
          delta: delta,
          integers: nextCurrencies,
          carries: nextCurrencyCarry,
        );
      }
      if (isPoint) {
        _accumulateRational(
          id: itemId,
          delta: delta,
          integers: nextPoints,
          carries: nextPointCarry,
        );
      }
      if (!isCurrency && !isPoint) {
        _accumulateRational(
          id: itemId,
          delta: delta,
          integers: nextDirect,
          carries: nextDirectCarry,
        );
      }
    }

    return state.copyWith(
      currencyBalances: nextCurrencies,
      fractionalCurrencyCarry: nextCurrencyCarry,
      pointTotals: nextPoints,
      fractionalPointCarry: nextPointCarry,
      predictedDirectDropItems: nextDirect,
      fractionalDirectDropCarry: nextDirectCarry,
    );
  }

  /// Pure integer shop redemption for one [shopId] bounded by
  /// `min(requestedCount, remainingLimit, balance ~/ unitPrice)`.
  ///
  /// Every purchased unit generates a canonical [CanonicalRewardId.shop] so
  /// duplicate replays never double-credit items or returned apples.
  static RewardState claimShop({
    required RewardState state,
    required CatalogEvent event,
    required DecimalId shopId,
    int? requestedCount,
    Set<DecimalId>? enabledShopIds,
  }) {
    if (requestedCount != null && requestedCount < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '商店兑换次数不能为负（$requestedCount）。',
        causeCode: 'event_rewards.negative_shop_request',
      );
    }
    if (enabledShopIds != null && !enabledShopIds.contains(shopId)) {
      return state;
    }

    CatalogEventShopEntry? target;
    for (final entry in event.shopEntries) {
      if (entry.shopId == shopId) {
        target = entry;
        break;
      }
    }
    if (target == null || target.unitPrice <= 0 || target.limitNum <= 0) {
      return state;
    }

    final alreadyPurchased = state.shopPurchasedFor(shopId);
    final remainingLimit = math.max<int>(0, target.limitNum - alreadyPurchased);
    final balance = state.currencyBalanceFor(target.currencyItemId);
    final affordable = balance ~/ target.unitPrice;
    final desired = requestedCount == null
        ? remainingLimit
        : math.min<int>(requestedCount, remainingLimit);
    final buyCount = math.min<int>(desired, affordable);

    if (buyCount <= 0) {
      return state;
    }

    final nextCurrencies = Map<DecimalId, int>.of(state.currencyBalances);
    nextCurrencies[target.currencyItemId] =
        balance - (buyCount * target.unitPrice);

    final nextPurchased = Map<DecimalId, int>.of(state.shopPurchasedCounts);
    nextPurchased[shopId] = alreadyPurchased + buyCount;

    final nextRewards = Map<DecimalId, int>.of(state.predictedRewardItems);
    final nextReturnedApples =
        Map<AppleKind, int>.of(state.returnedApplesByKind);
    final nextClaimedIds = Set<String>.of(state.claimedRewardIds);
    final nextLedger = List<RewardLedgerEntry>.of(state.ledger);

    for (var i = 1; i <= buyCount; i++) {
      final ordinal = alreadyPurchased + i;
      final rewardId = CanonicalRewardId.shop(
        region: state.region,
        eventId: event.eventId,
        shopId: shopId,
        ordinal: ordinal,
      );
      if (!nextClaimedIds.add(rewardId)) {
        continue;
      }
      _creditRewardBundle(
        rewardId: rewardId,
        sourceKind: 'shop',
        bundle: target.rewardItems,
        predictedRewardItems: nextRewards,
        returnedApplesByKind: nextReturnedApples,
        ledger: nextLedger,
      );
    }

    return state.copyWith(
      currencyBalances: nextCurrencies,
      shopPurchasedCounts: nextPurchased,
      predictedRewardItems: nextRewards,
      returnedApplesByKind: nextReturnedApples,
      claimedRewardIds: nextClaimedIds,
      ledger: nextLedger,
    );
  }

  /// Enumerates mutually exclusive feasible integer shop exchange branches for
  /// every currency that has enabled shop entries with remaining stock.
  ///
  /// When 2+ items compete for the same currency (e.g. `10` coins vs two
  /// price-`8` items), every returned branch satisfies
  /// `sum(buy[i] * price[i]) <= balance` so competing items NEVER double-spend
  /// the same balance.
  static Map<DecimalId, List<ShopExchangeBranch>> enumerateShopBranches({
    required RewardState state,
    required CatalogEvent event,
    Set<DecimalId>? enabledShopIds,
    Map<DecimalId, int> desiredCountsByShopId = const {},
    int maxBranchesPerCurrency = defaultMaxShopBranches,
  }) {
    final byCurrency = <DecimalId, List<CatalogEventShopEntry>>{};
    for (final entry in event.shopEntries) {
      if (enabledShopIds != null && !enabledShopIds.contains(entry.shopId)) {
        continue;
      }
      final remLimit = math.max<int>(
        0,
        entry.limitNum - state.shopPurchasedFor(entry.shopId),
      );
      final desired = desiredCountsByShopId.containsKey(entry.shopId)
          ? math.min<int>(
              math.max<int>(0, desiredCountsByShopId[entry.shopId]!),
              remLimit,
            )
          : remLimit;
      if (desired <= 0 || entry.unitPrice <= 0) {
        continue;
      }
      byCurrency.putIfAbsent(entry.currencyItemId, () => []).add(entry);
    }

    final result = <DecimalId, List<ShopExchangeBranch>>{};
    for (final currencyEntry in byCurrency.entries) {
      final currencyId = currencyEntry.key;
      final items = List<CatalogEventShopEntry>.of(currencyEntry.value)
        ..sort((a, b) => a.shopId.value.compareTo(b.shopId.value));
      final balance = state.currencyBalanceFor(currencyId);

      final caps = [
        for (final entry in items)
          math.min<int>(
            desiredCountsByShopId.containsKey(entry.shopId)
                ? math.min<int>(
                    math.max<int>(0, desiredCountsByShopId[entry.shopId]!),
                    math.max<int>(
                      0,
                      entry.limitNum - state.shopPurchasedFor(entry.shopId),
                    ),
                  )
                : math.max<int>(
                    0,
                    entry.limitNum - state.shopPurchasedFor(entry.shopId),
                  ),
            balance ~/ entry.unitPrice,
          ),
      ];

      // Fast path: full demand fits within current balance -> unique branch.
      var totalNeeded = 0;
      for (var i = 0; i < items.length; i++) {
        totalNeeded += caps[i] * items[i].unitPrice;
      }
      if (totalNeeded <= balance) {
        result[currencyId] = [
          _buildShopBranch(
            baseState: state,
            event: event,
            currencyId: currencyId,
            items: items,
            counts: caps,
          ),
        ];
        continue;
      }

      // General mutually exclusive maximal branch search.
      final branches = <ShopExchangeBranch>[];
      final currentCounts = List<int>.filled(items.length, 0);

      void dfs(int index, int remainingBalance) {
        if (branches.length >= maxBranchesPerCurrency) {
          return;
        }
        if (index == items.length) {
          // Keep only maximal feasible allocations: no item with spare cap can
          // still be purchased using `remainingBalance`.
          for (var j = 0; j < items.length; j++) {
            if (currentCounts[j] < caps[j] &&
                items[j].unitPrice <= remainingBalance) {
              return;
            }
          }
          branches.add(
            _buildShopBranch(
              baseState: state,
              event: event,
              currencyId: currencyId,
              items: items,
              counts: List<int>.of(currentCounts),
            ),
          );
          return;
        }

        final price = items[index].unitPrice;
        final maxAffordableHere =
            math.min<int>(caps[index], remainingBalance ~/ price);
        for (var c = maxAffordableHere; c >= 0; c--) {
          currentCounts[index] = c;
          dfs(index + 1, remainingBalance - c * price);
          if (branches.length >= maxBranchesPerCurrency) {
            return;
          }
        }
        currentCounts[index] = 0;
      }

      dfs(0, balance);
      result[currencyId] = branches;
    }

    return result;
  }

  /// Purely claims all newly crossed indivisible point milestones and
  /// newly completed one-time missions/tower floors, strictly enforcing
  /// at-most-once [CanonicalRewardId] idempotency.
  static RewardState claimThresholds({
    required RewardState state,
    required CatalogEvent event,
    Set<int>? enabledPointThresholds,
    Map<DecimalId, int> confirmedMissionProgressById = const {},
  }) {
    final multiPointTrack = _hasMultiplePointTracks(event);
    final nextClaimedPoints = <DecimalId, Set<int>>{
      for (final e in state.claimedPointThresholds.entries)
        e.key: Set<int>.of(e.value),
    };
    final nextCompletedMissions = Set<DecimalId>.of(state.completedMissionIds);
    final nextRewards = Map<DecimalId, int>.of(state.predictedRewardItems);
    final nextReturnedApples =
        Map<AppleKind, int>.of(state.returnedApplesByKind);
    final nextClaimedIds = Set<String>.of(state.claimedRewardIds);
    final nextLedger = List<RewardLedgerEntry>.of(state.ledger);

    var changed = false;

    // 1. Indivisible point milestones (strictly `pointTotal >= threshold`).
    final sortedMilestones =
        List<CatalogEventPointMilestone>.of(event.pointMilestones)
          ..sort((a, b) => a.threshold.compareTo(b.threshold));

    for (final milestone in sortedMilestones) {
      if (enabledPointThresholds != null &&
          !enabledPointThresholds.contains(milestone.threshold)) {
        continue;
      }
      final currentPts = state.pointTotalFor(milestone.pointItemId);
      if (currentPts < milestone.threshold) {
        continue;
      }
      final claimedSet = nextClaimedPoints.putIfAbsent(
        milestone.pointItemId,
        () => <int>{},
      );
      if (claimedSet.contains(milestone.threshold)) {
        continue;
      }
      final rewardId = CanonicalRewardId.point(
        region: state.region,
        eventId: event.eventId,
        threshold: milestone.threshold,
        pointItemId: multiPointTrack ? milestone.pointItemId : null,
      );
      claimedSet.add(milestone.threshold);
      if (!nextClaimedIds.add(rewardId)) {
        continue;
      }
      changed = true;
      _creditRewardBundle(
        rewardId: rewardId,
        sourceKind: 'point',
        bundle: milestone.rewardItems,
        predictedRewardItems: nextRewards,
        returnedApplesByKind: nextReturnedApples,
        ledger: nextLedger,
      );
    }

    // 2. One-time missions and tower floors (strictly requiring confirmed
    // progress >= requiredProgress and never repeating).
    for (final mission in event.missions) {
      if (mission.isOneTime &&
          nextCompletedMissions.contains(mission.missionId)) {
        continue;
      }
      final progress = confirmedMissionProgressById[mission.missionId] ?? 0;
      if (progress < mission.requiredProgress) {
        continue;
      }
      final rewardId = CanonicalRewardId.mission(
        region: state.region,
        eventId: event.eventId,
        missionId: mission.missionId,
      );
      if (!nextClaimedIds.add(rewardId)) {
        continue;
      }
      nextCompletedMissions.add(mission.missionId);
      changed = true;
      _creditRewardBundle(
        rewardId: rewardId,
        sourceKind: 'mission',
        bundle: mission.rewardItems,
        predictedRewardItems: nextRewards,
        returnedApplesByKind: nextReturnedApples,
        ledger: nextLedger,
      );
    }

    if (!changed) {
      return state;
    }

    return state.copyWith(
      claimedPointThresholds: nextClaimedPoints,
      completedMissionIds: nextCompletedMissions,
      predictedRewardItems: nextRewards,
      returnedApplesByKind: nextReturnedApples,
      claimedRewardIds: nextClaimedIds,
      ledger: nextLedger,
    );
  }

  /// Purely opens lottery draws/boxes for [lotteryId] using available lottery
  /// currency in [state].
  ///
  /// Rules enforced:
  /// - Respects starting `currentBoxIndex` and `remainingDrawsInCurrentBox`
  ///   (starting at Box 2 NEVER re-pays Box 1).
  /// - Distinguishes finite boxes (`1..N`) from the optional unlimited
  ///   repeating box (`> N`).
  /// - When `lottery.hasKnownIntraBoxDistribution == false`, conservatively
  ///   credits box rewards/returned apples ONLY upon full box completion
  ///   (`remainingDrawsInCurrentBox == 0`), NEVER treating partial/half-box
  ///   draws as spendable apples!
  static RewardState openLotteryBoxes({
    required RewardState state,
    required CatalogEvent event,
    required DecimalId lotteryId,
    int? maxBoxesToComplete,
  }) {
    if (maxBoxesToComplete != null && maxBoxesToComplete < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '抽箱上限不能为负（$maxBoxesToComplete）。',
        causeCode: 'event_rewards.negative_box_limit',
      );
    }
    if (maxBoxesToComplete == 0) {
      return state;
    }

    CatalogEventLottery? lottery;
    for (final candidate in event.lotteries) {
      if (candidate.lotteryId == lotteryId) {
        lottery = candidate;
        break;
      }
    }
    if (lottery == null ||
        lottery.ticketCostPerDraw <= 0 ||
        lottery.drawsPerBox <= 0) {
      return state;
    }

    final existingProgress = state.lotteryStates[lotteryId] ??
        LotteryProgressState(
          lotteryId: lotteryId,
          currentBoxIndex: 1,
          remainingDrawsInCurrentBox: lottery.drawsPerBox,
        );

    var balance = state.currencyBalanceFor(lottery.currencyItemId);
    var boxIndex = existingProgress.currentBoxIndex;
    var remDraws = existingProgress.remainingDrawsInCurrentBox;
    var confirmedRemItems = existingProgress.confirmedRemainingItemsInCurrentBox;

    final nextRewards = Map<DecimalId, int>.of(state.predictedRewardItems);
    final nextReturnedApples =
        Map<AppleKind, int>.of(state.returnedApplesByKind);
    final nextClaimedIds = Set<String>.of(state.claimedRewardIds);
    final nextLedger = List<RewardLedgerEntry>.of(state.ledger);

    var completedBoxes = 0;
    var anyDrawSpent = false;

    while (balance >= lottery.ticketCostPerDraw) {
      if (maxBoxesToComplete != null && completedBoxes >= maxBoxesToComplete) {
        break;
      }
      final boxTable = lottery.rewardTableForBox(boxIndex);
      if (boxTable == null) {
        // Limited lottery has no further boxes.
        break;
      }

      if (remDraws == 0) {
        remDraws = lottery.drawsPerBox;
        confirmedRemItems = null;
      }

      final affordableDraws = balance ~/ lottery.ticketCostPerDraw;
      if (affordableDraws <= 0) {
        break;
      }

      if (affordableDraws >= remDraws) {
        // Full box clear!
        balance -= remDraws * lottery.ticketCostPerDraw;
        anyDrawSpent = true;

        final payoutTable = confirmedRemItems ?? boxTable;
        for (final entry in payoutTable.entries) {
          if (entry.value <= 0) {
            continue;
          }
          final rewardId = CanonicalRewardId.box(
            region: state.region,
            eventId: event.eventId,
            boxIndex: boxIndex,
            rewardId: entry.key,
            ordinal: 1,
          );
          if (!nextClaimedIds.add(rewardId)) {
            continue;
          }
          _creditRewardBundle(
            rewardId: rewardId,
            sourceKind: 'lottery',
            bundle: {entry.key: entry.value},
            predictedRewardItems: nextRewards,
            returnedApplesByKind: nextReturnedApples,
            ledger: nextLedger,
          );
        }

        completedBoxes++;
        boxIndex++;
        remDraws = lottery.drawsPerBox;
        confirmedRemItems = null;
      } else {
        // Partial / half-box draw: spend tickets to advance remaining draws,
        // but NEVER credit fractional/unconfirmed box rewards or apples!
        balance -= affordableDraws * lottery.ticketCostPerDraw;
        remDraws -= affordableDraws;
        anyDrawSpent = true;
        break;
      }
    }

    if (!anyDrawSpent) {
      return state;
    }

    final nextCurrencies = Map<DecimalId, int>.of(state.currencyBalances);
    nextCurrencies[lottery.currencyItemId] = balance;

    final nextLotteries =
        Map<DecimalId, LotteryProgressState>.of(state.lotteryStates);
    nextLotteries[lotteryId] = LotteryProgressState(
      lotteryId: lotteryId,
      currentBoxIndex: boxIndex,
      remainingDrawsInCurrentBox: remDraws,
      confirmedRemainingItemsInCurrentBox: confirmedRemItems,
    );

    return state.copyWith(
      currencyBalances: nextCurrencies,
      lotteryStates: nextLotteries,
      predictedRewardItems: nextRewards,
      returnedApplesByKind: nextReturnedApples,
      claimedRewardIds: nextClaimedIds,
      ledger: nextLedger,
    );
  }

  /// Explicitly advances a finite lottery box early ONLY when the grand prize
  /// has been confirmed obtained, leaving any unpulled items from the skipped
  /// half-box uncredited (never gifting remaining box contents on early reset).
  static RewardState resetLotteryBoxEarly({
    required RewardState state,
    required CatalogEvent event,
    required DecimalId lotteryId,
    required bool grandPrizeConfirmedObtained,
  }) {
    if (!grandPrizeConfirmedObtained) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '未确认抽出大奖前不允许提前重置当前箱池。',
        causeCode: 'event_rewards.early_reset_requires_grand_prize',
      );
    }
    CatalogEventLottery? lottery;
    for (final candidate in event.lotteries) {
      if (candidate.lotteryId == lotteryId) {
        lottery = candidate;
        break;
      }
    }
    if (lottery == null) {
      return state;
    }
    final existing = state.lotteryStates[lotteryId] ??
        LotteryProgressState(
          lotteryId: lotteryId,
          currentBoxIndex: 1,
          remainingDrawsInCurrentBox: lottery.drawsPerBox,
        );
    if (existing.currentBoxIndex > lottery.maxFiniteBoxIndex) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '无限重复箱不支持提前重置，必须完整清箱。',
        causeCode: 'event_rewards.repeat_box_cannot_early_reset',
      );
    }

    final nextLotteries =
        Map<DecimalId, LotteryProgressState>.of(state.lotteryStates);
    nextLotteries[lotteryId] = LotteryProgressState(
      lotteryId: lotteryId,
      currentBoxIndex: existing.currentBoxIndex + 1,
      remainingDrawsInCurrentBox: lottery.drawsPerBox,
    );
    return state.copyWith(lotteryStates: nextLotteries);
  }

  /// Strict cashflow simulator enforcing:
  /// 1. Pay AP strictly from ALREADY-AVAILABLE AP & spendable apples (NEVER
  ///    borrowing future returns to start a run!).
  /// 2. Execute quest run & accumulate drops/currencies/points.
  /// 3. Claim eligible points/missions, full-box lotteries, and shop items.
  /// 4. Credit newly returned apples strictly to SUBSEQUENT runs.
  ///
  /// Guarantees exact AP conservation and per-[AppleKind] conservation.
  static EventCashflowResult simulateCashflow(EventCashflowInput input) {
    var state = input.initialState;
    var currentAp = input.startingNaturalAp;
    var grossApFromApples = 0;
    var totalApSpent = 0;
    var totalRequestedRuns = 0;
    var totalCompletedRuns = 0;
    var anyStoppedInsufficientAp = false;

    final currentApples = <AppleKind, int>{
      for (final kind in AppleKind.values)
        kind: input.startingSpendableApples[kind] ?? 0,
    };
    final grossApplesSpent = <AppleKind, int>{
      for (final kind in AppleKind.values) kind: 0,
    };
    final totalReturnedApples = <AppleKind, int>{
      for (final kind in AppleKind.values) kind: 0,
    };

    final stepTraces = <CashflowStepTrace>[];

    for (var s = 0; s < input.steps.length; s++) {
      final step = input.steps[s];
      final quest = step.questProfile;
      final apCost = quest.apCost;
      totalRequestedRuns += step.requestedRuns;

      var stepCompletedRuns = 0;
      var stepApSpent = 0;
      var stepStopped = false;
      final stepApplesSpent = <AppleKind, int>{
        for (final kind in AppleKind.values) kind: 0,
      };
      final stepApplesReturned = <AppleKind, int>{
        for (final kind in AppleKind.values) kind: 0,
      };
      final stepNewRewardIds = <String>[];

      for (var r = 0; r < step.requestedRuns; r++) {
        // 1. Pay AP strictly from ALREADY-AVAILABLE AP + ALREADY-AVAILABLE apples.
        if (currentAp < apCost) {
          if (!step.allowAppleRefill) {
            stepStopped = true;
            anyStoppedInsufficientAp = true;
            break;
          }
          final funded = _refillApFromAvailableApples(
            currentAp: currentAp,
            neededAp: apCost,
            availableApples: currentApples,
            appleApValues: input.appleApValues,
            grossApplesSpent: grossApplesSpent,
            stepApplesSpent: stepApplesSpent,
          );
          if (funded == null) {
            // Cannot borrow future returns to start this run!
            stepStopped = true;
            anyStoppedInsufficientAp = true;
            break;
          }
          grossApFromApples += funded.apAdded;
          currentAp = funded.nextAp;
        }

        // 2. Spend AP & execute single run.
        currentAp -= apCost;
        totalApSpent += apCost;
        stepApSpent += apCost;
        stepCompletedRuns++;
        totalCompletedRuns++;

        final prevReturned = Map<AppleKind, int>.of(state.returnedApplesByKind);
        final prevClaimedCount = state.ledger.length;

        state = applyRuns(
          state: state,
          event: input.event,
          profile: quest,
          runs: 1,
        );

        // 3. Claim eligible rewards triggered by this run.
        if (step.claimPoints) {
          state = claimThresholds(
            state: state,
            event: input.event,
            enabledPointThresholds: step.enabledPointThresholds,
            confirmedMissionProgressById: step.missionProgressById,
          );
        }
        if (step.openLotteries) {
          for (final lottery in input.event.lotteries) {
            if (step.enabledLotteryIds != null &&
                !step.enabledLotteryIds!.contains(lottery.lotteryId)) {
              continue;
            }
            state = openLotteryBoxes(
              state: state,
              event: input.event,
              lotteryId: lottery.lotteryId,
            );
          }
        }
        for (final shopClaim in step.shopClaims) {
          state = claimShop(
            state: state,
            event: input.event,
            shopId: shopClaim.shopId,
            requestedCount: shopClaim.maxCount,
          );
        }

        // Record any newly claimed canonical reward IDs.
        if (state.ledger.length > prevClaimedCount) {
          for (var i = prevClaimedCount; i < state.ledger.length; i++) {
            stepNewRewardIds.add(state.ledger[i].rewardId);
          }
        }

        // 4. Credit returned apples strictly AFTER this run completes so they
        // can only finance SUBSEQUENT runs.
        for (final kind in AppleKind.values) {
          final before = prevReturned[kind] ?? 0;
          final after = state.returnedApplesFor(kind);
          final delta = after - before;
          if (delta > 0) {
            currentApples[kind] = (currentApples[kind] ?? 0) + delta;
            totalReturnedApples[kind] =
                (totalReturnedApples[kind] ?? 0) + delta;
            stepApplesReturned[kind] = (stepApplesReturned[kind] ?? 0) + delta;
          }
        }
      }

      stepTraces.add(
        CashflowStepTrace(
          stepIndex: s,
          questId: quest.questId,
          requestedRuns: step.requestedRuns,
          completedRuns: stepCompletedRuns,
          apSpent: stepApSpent,
          stoppedDueToInsufficientAp: stepStopped,
          applesSpent: stepApplesSpent,
          applesReturned: stepApplesReturned,
          newlyClaimedRewardIds: stepNewRewardIds,
        ),
      );
    }

    final netApplesConsumed = <AppleKind, int>{
      for (final kind in AppleKind.values)
        kind: (grossApplesSpent[kind] ?? 0) - (totalReturnedApples[kind] ?? 0),
    };

    final shopBranchesAtEnd = enumerateShopBranches(
      state: state,
      event: input.event,
    );

    return EventCashflowResult(
      finalState: state,
      requestedRuns: totalRequestedRuns,
      completedRuns: totalCompletedRuns,
      stoppedDueToInsufficientAp: anyStoppedInsufficientAp,
      startingNaturalAp: input.startingNaturalAp,
      grossApFromApples: grossApFromApples,
      totalApSpent: totalApSpent,
      endingAp: currentAp,
      startingApples: input.startingSpendableApples,
      grossApplesSpent: grossApplesSpent,
      returnedApples: totalReturnedApples,
      netApplesConsumed: netApplesConsumed,
      endingApples: currentApples,
      stepTraces: stepTraces,
      mutuallyExclusiveShopBranchesByCurrency: shopBranchesAtEnd,
    );
  }

  static bool _hasMultiplePointTracks(CatalogEvent event) {
    final ids = <DecimalId>{
      for (final m in event.pointMilestones) m.pointItemId,
    };
    return ids.length > 1;
  }

  static void _accumulateRational({
    required DecimalId id,
    required RationalQuantity delta,
    required Map<DecimalId, int> integers,
    required Map<DecimalId, RationalQuantity> carries,
  }) {
    final prevCarry = carries[id] ?? RationalQuantity(0, 1);
    final sum = prevCarry + delta;
    final whole = sum.numerator ~/ sum.denominator;
    final remNum = sum.numerator % sum.denominator;
    if (whole > 0) {
      integers[id] = (integers[id] ?? 0) + whole;
    }
    if (remNum == 0) {
      carries.remove(id);
    } else {
      carries[id] = RationalQuantity(remNum, sum.denominator);
    }
  }

  static void _creditRewardBundle({
    required String rewardId,
    required String sourceKind,
    required Map<DecimalId, int> bundle,
    required Map<DecimalId, int> predictedRewardItems,
    required Map<AppleKind, int> returnedApplesByKind,
    required List<RewardLedgerEntry> ledger,
  }) {
    final grantedItems = <DecimalId, int>{};
    final grantedApples = <AppleKind, int>{};

    for (final entry in bundle.entries) {
      if (entry.value <= 0) {
        continue;
      }
      grantedItems[entry.key] = entry.value;
      predictedRewardItems[entry.key] =
          (predictedRewardItems[entry.key] ?? 0) + entry.value;
      final appleKind = AppleKind.fromItemId(entry.key);
      if (appleKind != null) {
        grantedApples[appleKind] =
            (grantedApples[appleKind] ?? 0) + entry.value;
        returnedApplesByKind[appleKind] =
            (returnedApplesByKind[appleKind] ?? 0) + entry.value;
      }
    }

    ledger.add(
      RewardLedgerEntry(
        rewardId: rewardId,
        provenance: RewardProvenanceKind.predictedFromRuns,
        sourceKind: sourceKind,
        grantedItems: grantedItems,
        grantedApples: grantedApples,
      ),
    );
  }

  static ShopExchangeBranch _buildShopBranch({
    required RewardState baseState,
    required CatalogEvent event,
    required DecimalId currencyId,
    required List<CatalogEventShopEntry> items,
    required List<int> counts,
  }) {
    var nextState = baseState;
    var spent = 0;
    final map = <DecimalId, int>{};
    for (var i = 0; i < items.length; i++) {
      final c = counts[i];
      map[items[i].shopId] = c;
      if (c > 0) {
        spent += c * items[i].unitPrice;
        nextState = claimShop(
          state: nextState,
          event: event,
          shopId: items[i].shopId,
          requestedCount: c,
        );
      }
    }
    return ShopExchangeBranch(
      currencyItemId: currencyId,
      purchaseCountsByShopId: map,
      totalSpent: spent,
      remainingCurrency: nextState.currencyBalanceFor(currencyId),
      resultingState: nextState,
    );
  }

  /// Refills AP from ALREADY-AVAILABLE apples until `ap >= neededAp`.
  /// If total available AP across all apples is still `< neededAp`, performs
  /// ZERO mutation and returns `null`.
  static _ApRefillOutcome? _refillApFromAvailableApples({
    required int currentAp,
    required int neededAp,
    required Map<AppleKind, int> availableApples,
    required AppleApValues appleApValues,
    required Map<AppleKind, int> grossApplesSpent,
    required Map<AppleKind, int> stepApplesSpent,
  }) {
    // Check total reachable AP before mutating anything so a failed start
    // never wastes an apple!
    var maxReachable = currentAp;
    for (final kind in AppleKind.values) {
      maxReachable += (availableApples[kind] ?? 0) * appleApValues.apFor(kind);
    }
    if (maxReachable < neededAp) {
      return null;
    }

    // Deterministic minimal-overshoot refill: while `ap < neededAp`, pick the
    // smallest available apple whose AP covers the remaining deficit; if none
    // covers the full deficit, spend the largest available apple.
    final sortedAsc = List<AppleKind>.of(AppleKind.values)
      ..sort(
        (a, b) => appleApValues.apFor(a).compareTo(appleApValues.apFor(b)),
      );

    var ap = currentAp;
    var added = 0;
    while (ap < neededAp) {
      final deficit = neededAp - ap;
      AppleKind? chosen;
      for (final kind in sortedAsc) {
        if ((availableApples[kind] ?? 0) > 0 &&
            appleApValues.apFor(kind) >= deficit) {
          chosen = kind;
          break;
        }
      }
      if (chosen == null) {
        for (final kind in sortedAsc.reversed) {
          if ((availableApples[kind] ?? 0) > 0) {
            chosen = kind;
            break;
          }
        }
      }
      if (chosen == null) {
        return null;
      }
      final gain = appleApValues.apFor(chosen);
      availableApples[chosen] = (availableApples[chosen] ?? 0) - 1;
      grossApplesSpent[chosen] = (grossApplesSpent[chosen] ?? 0) + 1;
      stepApplesSpent[chosen] = (stepApplesSpent[chosen] ?? 0) + 1;
      ap += gain;
      added += gain;
    }

    return _ApRefillOutcome(nextAp: ap, apAdded: added);
  }
}

final class _ApRefillOutcome {
  const _ApRefillOutcome({
    required this.nextAp,
    required this.apAdded,
  });

  final int nextAp;
  final int apAdded;
}
