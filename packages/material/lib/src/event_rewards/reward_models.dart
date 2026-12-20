// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

import '../event_drops.dart';

/// Canonical FGO AP recovery apples aligned with pinned Chaldea `980ee5c`
/// `Items` (`100` Golden, `101` Silver, `102` Bronze, `104` Cobalt/Blue).
enum AppleKind {
  golden('golden', '黄金果实', '100'),
  silver('silver', '白银果实', '101'),
  cobalt('cobalt', '青铜果实', '104'),
  bronze('bronze', '赤铜果实', '102');

  const AppleKind(this.code, this.label, this.canonicalItemIdValue);

  final String code;
  final String label;
  final String canonicalItemIdValue;

  DecimalId get itemId => DecimalId(canonicalItemIdValue);

  static AppleKind? fromItemId(DecimalId itemId) {
    for (final kind in values) {
      if (kind.canonicalItemIdValue == itemId.value) {
        return kind;
      }
    }
    return null;
  }

  static AppleKind? fromCode(String code) {
    for (final kind in values) {
      if (kind.code == code) {
        return kind;
      }
    }
    return null;
  }
}

/// Exact integer AP restoration values per [AppleKind] for a master's max AP.
final class AppleApValues {
  factory AppleApValues({
    int maxAp = 140,
    Map<AppleKind, int>? overrides,
  }) {
    if (maxAp <= 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '最大 AP 上限必须大于 0（$maxAp）。',
        causeCode: 'event_rewards.invalid_max_ap',
      );
    }
    final defaults = <AppleKind, int>{
      AppleKind.golden: maxAp,
      AppleKind.silver: maxAp ~/ 2 > 0 ? maxAp ~/ 2 : 1,
      AppleKind.cobalt: 40,
      AppleKind.bronze: 10,
    };
    if (overrides != null) {
      for (final entry in overrides.entries) {
        if (entry.value <= 0) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '${entry.key.label} 的回复 AP 必须大于 0（${entry.value}）。',
            causeCode: 'event_rewards.invalid_apple_ap',
          );
        }
        defaults[entry.key] = entry.value;
      }
    }
    return AppleApValues._(Map<AppleKind, int>.unmodifiable(defaults));
  }

  const AppleApValues._(this._values);

  final Map<AppleKind, int> _values;

  int apFor(AppleKind kind) => _values[kind]!;

  Map<AppleKind, int> get asMap => _values;
}

/// Canonical globally unique reward IDs shared across P2.04 event rewards,
/// Layer-2 snapshot reconciliation, and the P3 Saint Quartz ledger so every
/// reward source is counted at most once.
abstract final class CanonicalRewardId {
  static String shop({
    required Region region,
    required DecimalId eventId,
    required DecimalId shopId,
    required int ordinal,
  }) {
    if (ordinal <= 0) {
      throw RangeError.value(ordinal, 'ordinal', 'ordinal must be >= 1');
    }
    return '${region.code.toLowerCase()}/${eventId.value}/shop/${shopId.value}/$ordinal';
  }

  static String box({
    required Region region,
    required DecimalId eventId,
    required int boxIndex,
    required DecimalId rewardId,
    int ordinal = 1,
  }) {
    if (boxIndex <= 0) {
      throw RangeError.value(boxIndex, 'boxIndex', 'boxIndex must be >= 1');
    }
    if (ordinal <= 0) {
      throw RangeError.value(ordinal, 'ordinal', 'ordinal must be >= 1');
    }
    return '${region.code.toLowerCase()}/${eventId.value}/box/$boxIndex/${rewardId.value}/$ordinal';
  }

  static String point({
    required Region region,
    required DecimalId eventId,
    required int threshold,
    DecimalId? pointItemId,
  }) {
    if (threshold <= 0) {
      throw RangeError.value(threshold, 'threshold', 'threshold must be >= 1');
    }
    if (pointItemId != null) {
      return '${region.code.toLowerCase()}/${eventId.value}/point/${pointItemId.value}/$threshold';
    }
    return '${region.code.toLowerCase()}/${eventId.value}/point/$threshold';
  }

  static String mission({
    required Region region,
    required DecimalId eventId,
    required DecimalId missionId,
  }) {
    return '${region.code.toLowerCase()}/${eventId.value}/mission/${missionId.value}';
  }
}

/// Distinguishes confirmed snapshot baselines from predicted run-triggered
/// branches (predicted rewards are NEVER written into account snapshots).
enum RewardProvenanceKind {
  confirmedSnapshot('confirmed_snapshot', '已确认快照进度'),
  predictedFromRuns('predicted_from_runs', '预测刷本分支');

  const RewardProvenanceKind(this.code, this.label);

  final String code;
  final String label;
}

/// Audit entry recorded whenever a canonical reward ID is credited.
final class RewardLedgerEntry {
  RewardLedgerEntry({
    required this.rewardId,
    required this.provenance,
    required this.sourceKind,
    required Map<DecimalId, int> grantedItems,
    required Map<AppleKind, int> grantedApples,
  })  : grantedItems = Map<DecimalId, int>.unmodifiable(grantedItems),
        grantedApples = Map<AppleKind, int>.unmodifiable(grantedApples);

  final String rewardId;
  final RewardProvenanceKind provenance;
  final String sourceKind;
  final Map<DecimalId, int> grantedItems;
  final Map<AppleKind, int> grantedApples;
}

/// Per-lottery progress state (`currentBoxIndex` is 1-based: `1` = Box 1,
/// `2` = Box 2, etc.).
final class LotteryProgressState {
  LotteryProgressState({
    required this.lotteryId,
    required this.currentBoxIndex,
    required this.remainingDrawsInCurrentBox,
    Map<DecimalId, int>? confirmedRemainingItemsInCurrentBox,
  }) : confirmedRemainingItemsInCurrentBox =
            confirmedRemainingItemsInCurrentBox == null
                ? null
                : Map<DecimalId, int>.unmodifiable(
                    confirmedRemainingItemsInCurrentBox,
                  ) {
    if (currentBoxIndex < 1) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '抽箱起始箱数必须 >= 1（当前：$currentBoxIndex）。',
        causeCode: 'event_rewards.invalid_box_index',
      );
    }
    if (remainingDrawsInCurrentBox < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '当前箱剩余抽数不能为负（当前：$remainingDrawsInCurrentBox）。',
        causeCode: 'event_rewards.negative_remaining_draws',
      );
    }
  }

  final DecimalId lotteryId;

  /// 1-based current box index (`1` = first finite box, `2` = second box, ...).
  final int currentBoxIndex;

  /// Number of draws remaining to finish [currentBoxIndex].
  final int remainingDrawsInCurrentBox;

  /// Confirmed remaining items inside [currentBoxIndex] when intra-box
  /// distribution is known; `null` forces conservative full-box-clear-only
  /// accounting.
  final Map<DecimalId, int>? confirmedRemainingItemsInCurrentBox;

  LotteryProgressState copyWith({
    int? currentBoxIndex,
    int? remainingDrawsInCurrentBox,
    Map<DecimalId, int>? confirmedRemainingItemsInCurrentBox,
    bool clearConfirmedRemainingItems = false,
  }) {
    return LotteryProgressState(
      lotteryId: lotteryId,
      currentBoxIndex: currentBoxIndex ?? this.currentBoxIndex,
      remainingDrawsInCurrentBox:
          remainingDrawsInCurrentBox ?? this.remainingDrawsInCurrentBox,
      confirmedRemainingItemsInCurrentBox: clearConfirmedRemainingItems
          ? null
          : (confirmedRemainingItemsInCurrentBox ??
              this.confirmedRemainingItemsInCurrentBox),
    );
  }
}

/// Pure, immutable, replayable event reward progress state (`03-MODULES.md` § P2.04).
///
/// Strictly separates confirmed snapshot baselines from predicted farming
/// gains and never mutates Layer-2 account snapshots.
final class RewardState {
  RewardState({
    required this.region,
    required this.eventId,
    Map<DecimalId, int> currencyBalances = const {},
    Map<DecimalId, RationalQuantity> fractionalCurrencyCarry = const {},
    Map<DecimalId, int> shopPurchasedCounts = const {},
    Map<DecimalId, int> pointTotals = const {},
    Map<DecimalId, RationalQuantity> fractionalPointCarry = const {},
    Map<DecimalId, Set<int>> claimedPointThresholds = const {},
    Map<DecimalId, LotteryProgressState> lotteryStates = const {},
    Set<DecimalId> completedMissionIds = const {},
    Map<DecimalId, int> predictedDirectDropItems = const {},
    Map<DecimalId, RationalQuantity> fractionalDirectDropCarry = const {},
    Map<DecimalId, int> predictedRewardItems = const {},
    Map<AppleKind, int> returnedApplesByKind = const {},
    Set<String> claimedRewardIds = const {},
    List<RewardLedgerEntry> ledger = const [],
    this.baseSnapshotId,
  })  : currencyBalances = Map<DecimalId, int>.unmodifiable(currencyBalances),
        fractionalCurrencyCarry = Map<DecimalId, RationalQuantity>.unmodifiable(
          fractionalCurrencyCarry,
        ),
        shopPurchasedCounts = Map<DecimalId, int>.unmodifiable(
          shopPurchasedCounts,
        ),
        pointTotals = Map<DecimalId, int>.unmodifiable(pointTotals),
        fractionalPointCarry = Map<DecimalId, RationalQuantity>.unmodifiable(
          fractionalPointCarry,
        ),
        claimedPointThresholds = Map<DecimalId, Set<int>>.unmodifiable({
          for (final e in claimedPointThresholds.entries)
            e.key: Set<int>.unmodifiable(e.value),
        }),
        lotteryStates = Map<DecimalId, LotteryProgressState>.unmodifiable(
          lotteryStates,
        ),
        completedMissionIds = Set<DecimalId>.unmodifiable(completedMissionIds),
        predictedDirectDropItems = Map<DecimalId, int>.unmodifiable(
          predictedDirectDropItems,
        ),
        fractionalDirectDropCarry =
            Map<DecimalId, RationalQuantity>.unmodifiable(
          fractionalDirectDropCarry,
        ),
        predictedRewardItems = Map<DecimalId, int>.unmodifiable(
          predictedRewardItems,
        ),
        returnedApplesByKind = Map<AppleKind, int>.unmodifiable(
          returnedApplesByKind,
        ),
        claimedRewardIds = Set<String>.unmodifiable(claimedRewardIds),
        ledger = List<RewardLedgerEntry>.unmodifiable(ledger);

  final Region region;
  final DecimalId eventId;
  final Map<DecimalId, int> currencyBalances;
  final Map<DecimalId, RationalQuantity> fractionalCurrencyCarry;
  final Map<DecimalId, int> shopPurchasedCounts;
  final Map<DecimalId, int> pointTotals;
  final Map<DecimalId, RationalQuantity> fractionalPointCarry;
  final Map<DecimalId, Set<int>> claimedPointThresholds;
  final Map<DecimalId, LotteryProgressState> lotteryStates;
  final Set<DecimalId> completedMissionIds;
  final Map<DecimalId, int> predictedDirectDropItems;
  final Map<DecimalId, RationalQuantity> fractionalDirectDropCarry;
  final Map<DecimalId, int> predictedRewardItems;
  final Map<AppleKind, int> returnedApplesByKind;
  final Set<String> claimedRewardIds;
  final List<RewardLedgerEntry> ledger;
  final String? baseSnapshotId;

  int currencyBalanceFor(DecimalId itemId) => currencyBalances[itemId] ?? 0;

  int shopPurchasedFor(DecimalId shopId) => shopPurchasedCounts[shopId] ?? 0;

  int pointTotalFor(DecimalId pointItemId) => pointTotals[pointItemId] ?? 0;

  int totalPointsAllTracks() =>
      pointTotals.values.fold<int>(0, (sum, value) => sum + value);

  int returnedApplesFor(AppleKind kind) => returnedApplesByKind[kind] ?? 0;

  RewardState copyWith({
    Map<DecimalId, int>? currencyBalances,
    Map<DecimalId, RationalQuantity>? fractionalCurrencyCarry,
    Map<DecimalId, int>? shopPurchasedCounts,
    Map<DecimalId, int>? pointTotals,
    Map<DecimalId, RationalQuantity>? fractionalPointCarry,
    Map<DecimalId, Set<int>>? claimedPointThresholds,
    Map<DecimalId, LotteryProgressState>? lotteryStates,
    Set<DecimalId>? completedMissionIds,
    Map<DecimalId, int>? predictedDirectDropItems,
    Map<DecimalId, RationalQuantity>? fractionalDirectDropCarry,
    Map<DecimalId, int>? predictedRewardItems,
    Map<AppleKind, int>? returnedApplesByKind,
    Set<String>? claimedRewardIds,
    List<RewardLedgerEntry>? ledger,
  }) {
    return RewardState(
      region: region,
      eventId: eventId,
      currencyBalances: currencyBalances ?? this.currencyBalances,
      fractionalCurrencyCarry:
          fractionalCurrencyCarry ?? this.fractionalCurrencyCarry,
      shopPurchasedCounts: shopPurchasedCounts ?? this.shopPurchasedCounts,
      pointTotals: pointTotals ?? this.pointTotals,
      fractionalPointCarry: fractionalPointCarry ?? this.fractionalPointCarry,
      claimedPointThresholds:
          claimedPointThresholds ?? this.claimedPointThresholds,
      lotteryStates: lotteryStates ?? this.lotteryStates,
      completedMissionIds: completedMissionIds ?? this.completedMissionIds,
      predictedDirectDropItems:
          predictedDirectDropItems ?? this.predictedDirectDropItems,
      fractionalDirectDropCarry:
          fractionalDirectDropCarry ?? this.fractionalDirectDropCarry,
      predictedRewardItems: predictedRewardItems ?? this.predictedRewardItems,
      returnedApplesByKind: returnedApplesByKind ?? this.returnedApplesByKind,
      claimedRewardIds: claimedRewardIds ?? this.claimedRewardIds,
      ledger: ledger ?? this.ledger,
      baseSnapshotId: baseSnapshotId,
    );
  }
}

/// One mutually exclusive feasible shop exchange branch for a shared currency.
final class ShopExchangeBranch {
  ShopExchangeBranch({
    required this.currencyItemId,
    required Map<DecimalId, int> purchaseCountsByShopId,
    required this.totalSpent,
    required this.remainingCurrency,
    required this.resultingState,
  }) : purchaseCountsByShopId = Map<DecimalId, int>.unmodifiable(
          purchaseCountsByShopId,
        );

  final DecimalId currencyItemId;
  final Map<DecimalId, int> purchaseCountsByShopId;
  final int totalSpent;
  final int remainingCurrency;
  final RewardState resultingState;

  int totalUnitsPurchased() =>
      purchaseCountsByShopId.values.fold<int>(0, (sum, v) => sum + v);
}

/// Single step in an event farming + reward-return cashflow replay.
final class CashflowStepPlan {
  CashflowStepPlan({
    required this.questProfile,
    required this.requestedRuns,
    this.claimPoints = true,
    this.openLotteries = true,
    this.allowAppleRefill = true,
    Set<int>? enabledPointThresholds,
    Set<DecimalId>? enabledLotteryIds,
    List<ShopClaimInstruction> shopClaims = const [],
    Map<DecimalId, int> missionProgressById = const {},
  })  : enabledPointThresholds = enabledPointThresholds == null
            ? null
            : Set<int>.unmodifiable(enabledPointThresholds),
        enabledLotteryIds = enabledLotteryIds == null
            ? null
            : Set<DecimalId>.unmodifiable(enabledLotteryIds),
        shopClaims = List<ShopClaimInstruction>.unmodifiable(shopClaims),
        missionProgressById = Map<DecimalId, int>.unmodifiable(
          missionProgressById,
        ) {
    if (requestedRuns < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '现金流模拟的刷本次数不能为负（$requestedRuns）。',
        causeCode: 'event_rewards.negative_runs',
      );
    }
  }

  final QuestProfile questProfile;
  final int requestedRuns;
  final bool claimPoints;
  final bool openLotteries;
  final bool allowAppleRefill;
  final Set<int>? enabledPointThresholds;
  final Set<DecimalId>? enabledLotteryIds;
  final List<ShopClaimInstruction> shopClaims;
  final Map<DecimalId, int> missionProgressById;
}

/// Explicit ordered shop purchase instruction inside a cashflow step.
final class ShopClaimInstruction {
  const ShopClaimInstruction({
    required this.shopId,
    this.maxCount,
  });

  final DecimalId shopId;
  final int? maxCount;
}

/// Step-level audit trace emitted by [EventRewardEngine.simulateCashflow].
final class CashflowStepTrace {
  CashflowStepTrace({
    required this.stepIndex,
    required this.questId,
    required this.requestedRuns,
    required this.completedRuns,
    required this.apSpent,
    required this.stoppedDueToInsufficientAp,
    required Map<AppleKind, int> applesSpent,
    required Map<AppleKind, int> applesReturned,
    required List<String> newlyClaimedRewardIds,
  })  : applesSpent = Map<AppleKind, int>.unmodifiable(applesSpent),
        applesReturned = Map<AppleKind, int>.unmodifiable(applesReturned),
        newlyClaimedRewardIds = List<String>.unmodifiable(
          newlyClaimedRewardIds,
        );

  final int stepIndex;
  final DecimalId questId;
  final int requestedRuns;
  final int completedRuns;
  final int apSpent;
  final bool stoppedDueToInsufficientAp;
  final Map<AppleKind, int> applesSpent;
  final Map<AppleKind, int> applesReturned;
  final List<String> newlyClaimedRewardIds;
}

/// Input specification for [EventRewardEngine.simulateCashflow].
final class EventCashflowInput {
  EventCashflowInput({
    required this.initialState,
    required this.event,
    required this.startingNaturalAp,
    required Map<AppleKind, int> startingSpendableApples,
    required List<CashflowStepPlan> steps,
    AppleApValues? appleApValues,
  })  : startingSpendableApples = Map<AppleKind, int>.unmodifiable({
          for (final kind in AppleKind.values)
            kind: startingSpendableApples[kind] ?? 0,
        }),
        steps = List<CashflowStepPlan>.unmodifiable(steps),
        appleApValues = appleApValues ?? AppleApValues() {
    if (startingNaturalAp < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '初始可用 AP 不能为负（$startingNaturalAp）。',
        causeCode: 'event_rewards.negative_starting_ap',
      );
    }
    for (final entry in this.startingSpendableApples.entries) {
      if (entry.value < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '初始可用 ${entry.key.label} 数量不能为负（${entry.value}）。',
          causeCode: 'event_rewards.negative_starting_apples',
        );
      }
    }
  }

  final RewardState initialState;
  final CatalogEvent event;
  final int startingNaturalAp;
  final Map<AppleKind, int> startingSpendableApples;
  final List<CashflowStepPlan> steps;
  final AppleApValues appleApValues;
}

/// Complete cashflow replay result with exact AP & apple conservation totals.
final class EventCashflowResult {
  EventCashflowResult({
    required this.finalState,
    required this.requestedRuns,
    required this.completedRuns,
    required this.stoppedDueToInsufficientAp,
    required this.startingNaturalAp,
    required this.grossApFromApples,
    required this.totalApSpent,
    required this.endingAp,
    required Map<AppleKind, int> startingApples,
    required Map<AppleKind, int> grossApplesSpent,
    required Map<AppleKind, int> returnedApples,
    required Map<AppleKind, int> netApplesConsumed,
    required Map<AppleKind, int> endingApples,
    required List<CashflowStepTrace> stepTraces,
    required Map<DecimalId, List<ShopExchangeBranch>>
        mutuallyExclusiveShopBranchesByCurrency,
  })  : startingApples = Map<AppleKind, int>.unmodifiable(startingApples),
        grossApplesSpent = Map<AppleKind, int>.unmodifiable(grossApplesSpent),
        returnedApples = Map<AppleKind, int>.unmodifiable(returnedApples),
        netApplesConsumed = Map<AppleKind, int>.unmodifiable(netApplesConsumed),
        endingApples = Map<AppleKind, int>.unmodifiable(endingApples),
        stepTraces = List<CashflowStepTrace>.unmodifiable(stepTraces),
        mutuallyExclusiveShopBranchesByCurrency =
            Map<DecimalId, List<ShopExchangeBranch>>.unmodifiable({
          for (final e in mutuallyExclusiveShopBranchesByCurrency.entries)
            e.key: List<ShopExchangeBranch>.unmodifiable(e.value),
        });

  final RewardState finalState;
  final int requestedRuns;
  final int completedRuns;
  final bool stoppedDueToInsufficientAp;
  final int startingNaturalAp;
  final int grossApFromApples;
  final int totalApSpent;
  final int endingAp;
  final Map<AppleKind, int> startingApples;
  final Map<AppleKind, int> grossApplesSpent;
  final Map<AppleKind, int> returnedApples;
  final Map<AppleKind, int> netApplesConsumed;
  final Map<AppleKind, int> endingApples;
  final List<CashflowStepTrace> stepTraces;
  final Map<DecimalId, List<ShopExchangeBranch>>
      mutuallyExclusiveShopBranchesByCurrency;

  /// Exact AP conservation check:
  /// `startingNaturalAp + grossApFromApples == totalApSpent + endingAp`.
  bool get isApConserved =>
      startingNaturalAp + grossApFromApples == totalApSpent + endingAp;

  /// Exact per-apple conservation check:
  /// `starting[k] - grossSpent[k] + returned[k] == ending[k]`.
  bool get areApplesConserved {
    for (final kind in AppleKind.values) {
      final start = startingApples[kind] ?? 0;
      final spent = grossApplesSpent[kind] ?? 0;
      final ret = returnedApples[kind] ?? 0;
      final end = endingApples[kind] ?? 0;
      final net = netApplesConsumed[kind] ?? 0;
      if (start - spent + ret != end || spent - ret != net) {
        return false;
      }
    }
    return true;
  }
}
