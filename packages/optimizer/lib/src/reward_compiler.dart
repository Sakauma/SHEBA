// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

import 'models.dart';
import 'worker.dart';

/// Compiled indirect-reward branch representing ONE mutually exclusive shop /
/// lottery-reset choice sequence ready for independent `sheba.js` solving.
final class CompiledRewardBranch {
  CompiledRewardBranch({
    required this.branchId,
    required this.description,
    required List<SolverTrack> tracks,
    required List<SolverReward> rewards,
    required Map<DecimalId, int> immediateShopItems,
    required Map<AppleKind, int> immediateShopApples,
    required Map<DecimalId, int> immediateShopPurchasesByShopId,
    required Map<DecimalId, String> trackIdByItemId,
  })  : tracks = List<SolverTrack>.unmodifiable(tracks),
        rewards = List<SolverReward>.unmodifiable(rewards),
        immediateShopItems =
            Map<DecimalId, int>.unmodifiable(immediateShopItems),
        immediateShopApples =
            Map<AppleKind, int>.unmodifiable(immediateShopApples),
        immediateShopPurchasesByShopId =
            Map<DecimalId, int>.unmodifiable(immediateShopPurchasesByShopId),
        trackIdByItemId = Map<DecimalId, String>.unmodifiable(trackIdByItemId);

  final String branchId;
  final String description;
  final List<SolverTrack> tracks;
  final List<SolverReward> rewards;

  /// Items immediately redeemed from confirmed starting currency balance inside
  /// this mutually exclusive shop branch (never double-counted across branches).
  final Map<DecimalId, int> immediateShopItems;
  final Map<AppleKind, int> immediateShopApples;
  final Map<DecimalId, int> immediateShopPurchasesByShopId;

  /// Maps event currency/point/ticket `DecimalId` -> namespaced solver track ID.
  final Map<DecimalId, String> trackIdByItemId;
}

/// Complete output of [RewardCompiler.compileEventBranches].
final class RewardBranchCompilation {
  RewardBranchCompilation({
    required this.region,
    required this.eventId,
    required List<CompiledRewardBranch> branches,
    required this.wasTruncated,
  }) : branches = List<CompiledRewardBranch>.unmodifiable(branches);

  final Region region;
  final DecimalId eventId;
  final List<CompiledRewardBranch> branches;

  /// True when the mutually exclusive shop/reset branch space exceeded
  /// `maxBranches`; any solved result MUST be downgraded from `optimal` to
  /// `candidate`!
  final bool wasTruncated;
}

/// Single solved branch paired with its branch metadata for unified ranking.
final class BranchSolveResult {
  const BranchSolveResult({
    required this.branch,
    required this.response,
  });

  final CompiledRewardBranch branch;
  final SolverSolveResponse response;
}

/// Unified ranking selection across mutually exclusive reward branches.
final class SelectedBranchOutcome {
  const SelectedBranchOutcome({
    required this.selected,
    required this.effectiveStatus,
    required this.wasDowngradedToCandidate,
    this.downgradeReason,
    required this.unifiedMaterialUtility,
  });

  final BranchSolveResult? selected;

  /// Effective honest status: downgraded `optimal -> candidate` whenever the
  /// branch space was truncated.
  final String effectiveStatus;
  final bool wasDowngradedToCandidate;
  final String? downgradeReason;
  final double unifiedMaterialUtility;
}

/// Compiles P2.04 event shops, indivisible point thresholds, and finite /
/// repeating lottery boxes into mutually exclusive `sheba.js` track/reward
/// branches (`docs/handoff/02-OPTIMIZER.md` § P4.03).
abstract final class RewardCompiler {
  static const int defaultMaxBranches = 32;
  static const int defaultMaxRepeatBoxes = 100;

  static String pointTrackId(Region region, DecimalId eventId, DecimalId itemId) =>
      '${region.code.toLowerCase()}/${eventId.value}/point/${itemId.value}';

  static String lotteryTrackId(
    Region region,
    DecimalId eventId,
    DecimalId lotteryId,
  ) =>
      '${region.code.toLowerCase()}/${eventId.value}/lottery/${lotteryId.value}';

  static String shopCurrencyTrackId(
    Region region,
    DecimalId eventId,
    DecimalId currencyId,
  ) =>
      '${region.code.toLowerCase()}/${eventId.value}/shop_cur/${currencyId.value}';

  /// Compiles one event's indirect rewards into one or more mutually exclusive
  /// [CompiledRewardBranch]es.
  ///
  /// - Never mixes currencies between distinct events (all track IDs are
  ///   namespaced by `<region>/<eventId>/...`).
  /// - Emits only uncrossed point thresholds (`threshold > confirmedPoints`) and
  ///   boxes `>= currentBoxIndex` (Box 2 start NEVER emits Box 1!).
  /// - For competing shop items sharing a currency (e.g. `10` coins vs two
  ///   price-`8` items), enumerates mutually exclusive purchase branches so
  ///   competing items NEVER double-spend the same balance!
  static RewardBranchCompilation compileEventBranches({
    required CatalogEvent event,
    required RewardState baselineState,
    Set<DecimalId>? enabledShopIds,
    int maxRepeatBoxes = defaultMaxRepeatBoxes,
    int maxBranches = defaultMaxBranches,
  }) {
    if (maxBranches <= 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分支枚举上限必须大于 0（$maxBranches）。',
        causeCode: 'optimizer.invalid_max_branches',
      );
    }

    final Region region = baselineState.region;
    final List<SolverTrack> baseTracks = <SolverTrack>[];
    final List<SolverReward> baseRewards = <SolverReward>[];
    final Map<DecimalId, String> baseTrackByItem = <DecimalId, String>{};
    final Set<String> addedTrackIds = <String>{};

    void ensureTrack(String trackId, DecimalId itemId) {
      if (addedTrackIds.add(trackId)) {
        baseTracks.add(SolverTrack(id: trackId));
      }
      baseTrackByItem[itemId] = trackId;
    }

    // 1. Indivisible point milestones strictly above confirmed snapshot baseline.
    final bool multiPoint = <DecimalId>{
      for (final CatalogEventPointMilestone m in event.pointMilestones)
        m.pointItemId,
    }.length >
        1;
    final List<CatalogEventPointMilestone> sortedPoints =
        List<CatalogEventPointMilestone>.of(event.pointMilestones)
          ..sort((a, b) => a.threshold.compareTo(b.threshold));

    for (final CatalogEventPointMilestone m in sortedPoints) {
      final int currentPts = baselineState.pointTotalFor(m.pointItemId);
      final int delta = m.threshold - currentPts;
      if (delta <= 0) {
        continue;
      }
      final String rewardId = CanonicalRewardId.point(
        region: region,
        eventId: event.eventId,
        threshold: m.threshold,
        pointItemId: multiPoint ? m.pointItemId : null,
      );
      if (baselineState.claimedRewardIds.contains(rewardId)) {
        continue;
      }
      final String tid = pointTrackId(region, event.eventId, m.pointItemId);
      ensureTrack(tid, m.pointItemId);
      final _SplitBundle split = _splitBundle(m.rewardItems);
      if (split.items.isEmpty && split.apples.isEmpty) {
        continue;
      }
      baseRewards.add(
        SolverReward(
          id: rewardId,
          track: tid,
          first: delta,
          every: 1,
          limit: 1,
          items: split.items,
          apples: split.apples,
        ),
      );
    }

    // 2. Finite & repeating lottery boxes starting strictly at `currentBoxIndex`
    // (missing intra-box distribution -> ONLY full box clear thresholds).
    for (final CatalogEventLottery lottery in event.lotteries) {
      final LotteryProgressState progress =
          baselineState.lotteryStates[lottery.lotteryId] ??
              LotteryProgressState(
                lotteryId: lottery.lotteryId,
                currentBoxIndex: 1,
                remainingDrawsInCurrentBox: lottery.drawsPerBox,
              );
      final String tid = lotteryTrackId(region, event.eventId, lottery.lotteryId);
      ensureTrack(tid, lottery.currencyItemId);

      final int curTickets =
          baselineState.currencyBalanceFor(lottery.currencyItemId);
      final int boxCost = lottery.boxCost;
      final int firstClearRaw =
          progress.remainingDrawsInCurrentBox * lottery.ticketCostPerDraw;
      int cumulativeTickets = math.max<int>(1, firstClearRaw - curTickets);

      final int maxFinite = lottery.maxFiniteBoxIndex;
      for (int boxIdx = progress.currentBoxIndex; boxIdx <= maxFinite; boxIdx++) {
        final Map<DecimalId, int>? table = boxIdx == progress.currentBoxIndex &&
                progress.confirmedRemainingItemsInCurrentBox != null
            ? progress.confirmedRemainingItemsInCurrentBox
            : lottery.rewardTableForBox(boxIdx);
        if (table != null && table.isNotEmpty) {
          final _SplitBundle split = _splitBundle(table);
          if (split.items.isNotEmpty || split.apples.isNotEmpty) {
            final String boxRewardId =
                '${region.code.toLowerCase()}/${event.eventId.value}/box/$boxIdx/bundle/1';
            if (!baselineState.claimedRewardIds.contains(boxRewardId)) {
              baseRewards.add(
                SolverReward(
                  id: boxRewardId,
                  track: tid,
                  first: cumulativeTickets,
                  every: 1,
                  limit: 1,
                  items: split.items,
                  apples: split.apples,
                ),
              );
            }
          }
        }
        cumulativeTickets += boxCost;
      }

      // Unlimited repeating boxes strictly after `maxFiniteBoxIndex`.
      if (!lottery.limited &&
          lottery.repeatBoxItems.isNotEmpty &&
          maxRepeatBoxes > 0) {
        final _SplitBundle split = _splitBundle(lottery.repeatBoxItems);
        if (split.items.isNotEmpty || split.apples.isNotEmpty) {
          final int firstRepeatBoxIdx =
              math.max<int>(progress.currentBoxIndex, maxFinite + 1);
          final int firstRepeatThreshold = progress.currentBoxIndex > maxFinite
              ? math.max<int>(1, firstClearRaw - curTickets)
              : cumulativeTickets;
          baseRewards.add(
            SolverReward(
              id: '${region.code.toLowerCase()}/${event.eventId.value}/box/repeat/$firstRepeatBoxIdx',
              track: tid,
              first: firstRepeatThreshold,
              every: boxCost,
              limit: maxRepeatBoxes,
              items: split.items,
              apples: split.apples,
            ),
          );
        }
      }
    }

    // 3. Mutually exclusive shop branches grouped by shared currency.
    final Map<DecimalId, List<CatalogEventShopEntry>> shopsByCurrency =
        <DecimalId, List<CatalogEventShopEntry>>{};
    for (final CatalogEventShopEntry entry in event.shopEntries) {
      if (enabledShopIds != null && !enabledShopIds.contains(entry.shopId)) {
        continue;
      }
      final int rem = math.max<int>(
        0,
        entry.limitNum - baselineState.shopPurchasedFor(entry.shopId),
      );
      if (rem <= 0 || entry.unitPrice <= 0) {
        continue;
      }
      shopsByCurrency
          .putIfAbsent(entry.currencyItemId, () => <CatalogEventShopEntry>[])
          .add(entry);
    }

    if (shopsByCurrency.isEmpty) {
      return RewardBranchCompilation(
        region: region,
        eventId: event.eventId,
        branches: <CompiledRewardBranch>[
          CompiledRewardBranch(
            branchId: 'default',
            description: '默认奖励分支',
            tracks: baseTracks,
            rewards: baseRewards,
            immediateShopItems: const <DecimalId, int>{},
            immediateShopApples: const <AppleKind, int>{},
            immediateShopPurchasesByShopId: const <DecimalId, int>{},
            trackIdByItemId: baseTrackByItem,
          ),
        ],
        wasTruncated: false,
      );
    }

    // Build per-currency candidate purchase vectors (mutually exclusive target
    // counts, including mixed, fewer-than-affordable and buy-nothing options).
    final List<DecimalId> sortedCurrencies = shopsByCurrency.keys.toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    bool truncated = false;
    final Map<DecimalId, List<_CurrencyShopBranch>> perCurrencyBranches =
        <DecimalId, List<_CurrencyShopBranch>>{};

    for (final DecimalId curId in sortedCurrencies) {
      final List<CatalogEventShopEntry> entries =
          List<CatalogEventShopEntry>.of(shopsByCurrency[curId]!)
            ..sort((a, b) => a.shopId.value.compareTo(b.shopId.value));
      final int balance = baselineState.currencyBalanceFor(curId);
      final String tid = shopCurrencyTrackId(region, event.eventId, curId);

      final List<_CurrencyShopBranch> curBranches = <_CurrencyShopBranch>[];
      final Set<String> seenSigs = <String>{};
      final List<_ShopPurchaseSlot> slots = <_ShopPurchaseSlot>[];
      for (final CatalogEventShopEntry entry in entries) {
        final int already = baselineState.shopPurchasedFor(entry.shopId);
        final List<int> eligibleOrdinals = <int>[];
        for (int u = 1; u <= math.max<int>(0, entry.limitNum - already); u++) {
          final int ordinal = already + u;
          final String rid = CanonicalRewardId.shop(
            region: region,
            eventId: event.eventId,
            shopId: entry.shopId,
            ordinal: ordinal,
          );
          if (!baselineState.claimedRewardIds.contains(rid)) {
            eligibleOrdinals.add(ordinal);
          }
        }
        if (eligibleOrdinals.isNotEmpty) {
          slots.add(_ShopPurchaseSlot(entry: entry, ordinals: eligibleOrdinals));
        }
      }

      void addTargetSequence(
        List<_ShopPurchaseSlot> ordered,
        List<int> targetCountsBySlot,
        String tag,
      ) {
        if (curBranches.length >= maxBranches) {
          truncated = true;
          return;
        }
        final _CurrencyShopBranch built = _compileTargetShopSequence(
          region: region,
          eventId: event.eventId,
          currencyId: curId,
          trackId: tid,
          startingBalance: balance,
          orderedSlots: ordered,
          targetCounts: targetCountsBySlot,
          tag: tag,
        );
        if (seenSigs.add(built.signature)) {
          curBranches.add(built);
        }
      }

      if (slots.isEmpty) {
        addTargetSequence(
          const <_ShopPurchaseSlot>[],
          const <int>[],
          'none',
        );
      } else {
        final List<int> targetCounts = List<int>.filled(slots.length, 0);

        void emitCountVector() {
          final List<int> active = <int>[
            for (int i = 0; i < slots.length; i++)
              if (targetCounts[i] > 0) i,
          ];
          final String vectorTag = <String>[
            for (int i = 0; i < slots.length; i++)
              if (targetCounts[i] > 0)
                '${slots[i].entry.shopId.value}x${targetCounts[i]}',
          ].join('+');
          if (active.isEmpty) {
            addTargetSequence(
              const <_ShopPurchaseSlot>[],
              const <int>[],
              'target_none',
            );
            return;
          }
          if (active.length == 1) {
            addTargetSequence(
              <_ShopPurchaseSlot>[slots[active.single]],
              <int>[targetCounts[active.single]],
              'target_$vectorTag',
            );
            return;
          }
          final List<List<int>> orders = <List<int>>[];
          _generatePermutations<int>(
            List<int>.of(active),
            0,
            orders,
            maxBranches + 1,
          );
          if (orders.length > maxBranches) {
            truncated = true;
          }
          for (final List<int> order in orders) {
            if (curBranches.length >= maxBranches) {
              truncated = true;
              return;
            }
            addTargetSequence(
              <_ShopPurchaseSlot>[for (final i in order) slots[i]],
              <int>[for (final i in order) targetCounts[i]],
              'target_$vectorTag|order_${order.map((i) => slots[i].entry.shopId.value).join('>')}',
            );
          }
        }

        void enumerateVectors(int index) {
          if (curBranches.length >= maxBranches) {
            truncated = true;
            return;
          }
          if (index == slots.length) {
            emitCountVector();
            return;
          }
          final int maxCount = slots[index].ordinals.length;
          for (int c = 0; c <= maxCount; c++) {
            targetCounts[index] = c;
            enumerateVectors(index + 1);
            if (curBranches.length >= maxBranches) {
              truncated = true;
              break;
            }
          }
          targetCounts[index] = 0;
        }

        enumerateVectors(0);
      }

      perCurrencyBranches[curId] = curBranches;
    }

    // Cartesian product across currencies, capped strictly at `maxBranches`.
    final List<CompiledRewardBranch> combined = <CompiledRewardBranch>[];
    void combineDfs(
      int idx,
      List<_CurrencyShopBranch> chosen,
    ) {
      if (combined.length >= maxBranches) {
        truncated = true;
        return;
      }
      if (idx == sortedCurrencies.length) {
        final List<SolverTrack> tracks = List<SolverTrack>.of(baseTracks);
        final Set<String> trackIds = <String>{for (final t in tracks) t.id};
        final List<SolverReward> rewards = List<SolverReward>.of(baseRewards);
        final Map<DecimalId, int> immItems = <DecimalId, int>{};
        final Map<AppleKind, int> immApples = <AppleKind, int>{};
        final Map<DecimalId, int> immBuys = <DecimalId, int>{};
        final Map<DecimalId, String> trackMap =
            Map<DecimalId, String>.of(baseTrackByItem);
        final List<String> descParts = <String>[];

        for (final _CurrencyShopBranch cb in chosen) {
          if (cb.rewards.isNotEmpty && trackIds.add(cb.trackId)) {
            tracks.add(SolverTrack(id: cb.trackId));
          }
          if (cb.rewards.isNotEmpty) {
            trackMap[cb.currencyId] = cb.trackId;
          }
          rewards.addAll(cb.rewards);
          for (final MapEntry<DecimalId, int> e in cb.immediateItems.entries) {
            immItems[e.key] = (immItems[e.key] ?? 0) + e.value;
          }
          for (final MapEntry<AppleKind, int> e in cb.immediateApples.entries) {
            immApples[e.key] = (immApples[e.key] ?? 0) + e.value;
          }
          immBuys.addAll(cb.immediateBuys);
          descParts.add(cb.tag);
        }

        combined.add(
          CompiledRewardBranch(
            branchId: 'branch_${combined.length + 1}',
            description: descParts.join(' | '),
            tracks: tracks,
            rewards: rewards,
            immediateShopItems: immItems,
            immediateShopApples: immApples,
            immediateShopPurchasesByShopId: immBuys,
            trackIdByItemId: trackMap,
          ),
        );
        return;
      }

      final List<_CurrencyShopBranch> options =
          perCurrencyBranches[sortedCurrencies[idx]]!;
      for (final _CurrencyShopBranch opt in options) {
        if (combined.length >= maxBranches) {
          truncated = true;
          return;
        }
        chosen.add(opt);
        combineDfs(idx + 1, chosen);
        chosen.removeLast();
      }
    }

    combineDfs(0, <_CurrencyShopBranch>[]);

    return RewardBranchCompilation(
      region: region,
      eventId: event.eventId,
      branches: combined,
      wasTruncated: truncated,
    );
  }

  /// Selects the best solved branch across mutually exclusive reward branches
  /// under ONE unified normalized utility scale, downgrading `optimal` to
  /// `candidate` whenever [wasTruncated] is true!
  static SelectedBranchOutcome selectBestBranch({
    required List<BranchSolveResult> results,
    required Map<DecimalId, int> originalTargetNeeds,
    required FixedScaleTable scaleTable,
    required bool wasTruncated,
    SolverMode mode = SolverMode.material,
    FixedScaleTable Function(BranchSolveResult result)? scaleTableResolver,
  }) {
    final List<BranchSolveResult> feasible = <BranchSolveResult>[
      for (final BranchSolveResult r in results)
        if (r.response.plan != null) r,
    ];
    if (feasible.isEmpty) {
      final bool anyUnknown =
          wasTruncated || results.any((r) => r.response.status == 'unknown');
      return SelectedBranchOutcome(
        selected: null,
        effectiveStatus: anyUnknown ? 'unknown' : 'infeasible',
        wasDowngradedToCandidate: false,
        unifiedMaterialUtility: 0.0,
      );
    }

    double unifiedUtility(BranchSolveResult r) {
      if (originalTargetNeeds.isEmpty) {
        return 1.0;
      }
      final Map<String, Object?> plan = r.response.plan!;
      final Map<Object?, Object?> rawMats =
          (plan['materials'] as Map<Object?, Object?>?) ??
              const <Object?, Object?>{};

      double sumRate = 0.0;
      double worstRate = 1.0;
      for (final MapEntry<DecimalId, int> needEntry
          in originalTargetNeeds.entries) {
        final int need = needEntry.value;
        if (need <= 0) {
          continue;
        }
        final int immediate = r.branch.immediateShopItems[needEntry.key] ?? 0;
        final FixedScaleTable branchScales =
            scaleTableResolver?.call(r) ?? scaleTable;
        final FixedScaleEntry? scaleEntry =
            branchScales[needEntry.key.value];
        final int scaledSolverGain =
            (rawMats[needEntry.key.value] as num?)?.toInt() ?? 0;
        final double solverGain = scaleEntry == null
            ? scaledSolverGain.toDouble()
            : scaledSolverGain / scaleEntry.scale;
        final double rate = math.min<double>(1.0, (immediate + solverGain) / need);
        sumRate += rate;
        if (rate < worstRate) {
          worstRate = rate;
        }
      }
      final double avgRate = sumRate / originalTargetNeeds.length;
      return (worstRate + avgRate) / 2.0;
    }

    int compareBranches(BranchSolveResult a, BranchSolveResult b) {
      final double uA = unifiedUtility(a);
      final double uB = unifiedUtility(b);
      final int grossA = (a.response.plan!['grossAppleAp'] as num?)?.toInt() ?? 0;
      final int grossB = (b.response.plan!['grossAppleAp'] as num?)?.toInt() ?? 0;
      final int bondA = (a.response.plan!['weightedBond'] as num?)?.toInt() ?? 0;
      final int bondB = (b.response.plan!['weightedBond'] as num?)?.toInt() ?? 0;
      final int stonesA = (a.response.plan!['stones'] as num?)?.toInt() ?? 0;
      final int stonesB = (b.response.plan!['stones'] as num?)?.toInt() ?? 0;

      if (mode == SolverMode.bond) {
        if (stonesA != stonesB) return stonesA.compareTo(stonesB);
        if (bondA != bondB) return bondA.compareTo(bondB);
        if ((uA - uB).abs() > 1e-12) return uA.compareTo(uB);
        return grossB.compareTo(grossA);
      }
      if ((uA - uB).abs() > 1e-12) return uA.compareTo(uB);
      if (grossA != grossB) return grossB.compareTo(grossA);
      if (stonesA != stonesB) return stonesA.compareTo(stonesB);
      return bondA.compareTo(bondB);
    }

    BranchSolveResult best = feasible.first;
    for (int i = 1; i < feasible.length; i++) {
      if (compareBranches(feasible[i], best) > 0) {
        best = feasible[i];
      }
    }

    final bool allExhaustive =
        !wasTruncated && results.every((r) => r.response.exhaustive);
    final bool downgraded =
        wasTruncated && best.response.status == 'optimal';
    final String effectiveStatus =
        allExhaustive ? 'optimal' : 'candidate';

    return SelectedBranchOutcome(
      selected: best,
      effectiveStatus: effectiveStatus,
      wasDowngradedToCandidate: downgraded,
      downgradeReason: downgraded ? 'branch_space_truncated' : null,
      unifiedMaterialUtility: unifiedUtility(best),
    );
  }

  static _CurrencyShopBranch _compileTargetShopSequence({
    required Region region,
    required DecimalId eventId,
    required DecimalId currencyId,
    required String trackId,
    required int startingBalance,
    required List<_ShopPurchaseSlot> orderedSlots,
    required List<int> targetCounts,
    required String tag,
  }) {
    int remainingBalance = startingBalance;
    int cumulativeAdditionalNeeded = 0;
    final Map<DecimalId, int> immediateItems = <DecimalId, int>{};
    final Map<AppleKind, int> immediateApples = <AppleKind, int>{};
    final Map<DecimalId, int> immediateBuys = <DecimalId, int>{};
    final List<SolverReward> rewards = <SolverReward>[];
    final List<String> sigParts = <String>[];

    for (int slotIndex = 0; slotIndex < orderedSlots.length; slotIndex++) {
      final _ShopPurchaseSlot slot = orderedSlots[slotIndex];
      final CatalogEventShopEntry entry = slot.entry;
      final int targetCount = math.min<int>(
        targetCounts[slotIndex],
        slot.ordinals.length,
      );
      final _SplitBundle split = _splitBundle(entry.rewardItems);

      int immCount = 0;
      for (int u = 1; u <= targetCount; u++) {
        final int ordinal = slot.ordinals[u - 1];
        final String rid = CanonicalRewardId.shop(
          region: region,
          eventId: eventId,
          shopId: entry.shopId,
          ordinal: ordinal,
        );
        if (remainingBalance >= entry.unitPrice &&
            cumulativeAdditionalNeeded == 0) {
          remainingBalance -= entry.unitPrice;
          immCount++;
          for (final MapEntry<DecimalId, int> item in entry.rewardItems.entries) {
            final AppleKind? apple = AppleKind.fromItemId(item.key);
            if (apple != null) {
              immediateApples[apple] = (immediateApples[apple] ?? 0) + item.value;
            } else {
              immediateItems[item.key] =
                  (immediateItems[item.key] ?? 0) + item.value;
            }
          }
          sigParts.add('I:${entry.shopId.value}#$ordinal');
        } else {
          final int costFromNew =
              math.max<int>(1, entry.unitPrice - remainingBalance);
          remainingBalance = 0;
          cumulativeAdditionalNeeded += costFromNew;
          if (split.items.isNotEmpty || split.apples.isNotEmpty) {
            rewards.add(
              SolverReward(
                id: rid,
                track: trackId,
                first: cumulativeAdditionalNeeded,
                every: 1,
                limit: 1,
                items: split.items,
                apples: split.apples,
              ),
            );
          }
          sigParts.add('T:${entry.shopId.value}#$ordinal@$cumulativeAdditionalNeeded');
        }
      }
      if (immCount > 0) {
        immediateBuys[entry.shopId] = immCount;
      }
    }

    sigParts.sort();
    return _CurrencyShopBranch(
      currencyId: currencyId,
      trackId: trackId,
      tag: tag,
      signature: sigParts.join(','),
      immediateItems: immediateItems,
      immediateApples: immediateApples,
      immediateBuys: immediateBuys,
      rewards: rewards,
    );
  }

  static _SplitBundle _splitBundle(Map<DecimalId, int> raw) {
    final Map<String, int> items = <String, int>{};
    final Map<String, int> apples = <String, int>{};
    for (final MapEntry<DecimalId, int> e in raw.entries) {
      if (e.value <= 0) {
        continue;
      }
      final AppleKind? kind = AppleKind.fromItemId(e.key);
      if (kind != null) {
        apples[kind.code] = (apples[kind.code] ?? 0) + e.value;
      } else {
        items[e.key.value] = (items[e.key.value] ?? 0) + e.value;
      }
    }
    return _SplitBundle(items: items, apples: apples);
  }

  static void _generatePermutations<T>(
    List<T> items,
    int start,
    List<List<T>> out,
    int maxCount,
  ) {
    if (out.length >= maxCount) {
      return;
    }
    if (start == items.length) {
      out.add(List<T>.of(items));
      return;
    }
    for (int i = start; i < items.length; i++) {
      final T tmp = items[start];
      items[start] = items[i];
      items[i] = tmp;
      _generatePermutations(items, start + 1, out, maxCount);
      items[i] = items[start];
      items[start] = tmp;
      if (out.length >= maxCount) {
        return;
      }
    }
  }
}

final class _ShopPurchaseSlot {
  const _ShopPurchaseSlot({
    required this.entry,
    required this.ordinals,
  });

  final CatalogEventShopEntry entry;
  final List<int> ordinals;
}

final class _SplitBundle {
  const _SplitBundle({
    required this.items,
    required this.apples,
  });

  final Map<String, int> items;
  final Map<String, int> apples;
}

final class _CurrencyShopBranch {
  const _CurrencyShopBranch({
    required this.currencyId,
    required this.trackId,
    required this.tag,
    required this.signature,
    required this.immediateItems,
    required this.immediateApples,
    required this.immediateBuys,
    required this.rewards,
  });

  final DecimalId currencyId;
  final String trackId;
  final String tag;
  final String signature;
  final Map<DecimalId, int> immediateItems;
  final Map<AppleKind, int> immediateApples;
  final Map<DecimalId, int> immediateBuys;
  final List<SolverReward> rewards;
}
