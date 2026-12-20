// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import '../banner_plan.dart';
import '../ledger.dart';
import 'pool_rule.dart';
import 'rng.dart';

/// Atomic purchase action executed during summon simulation.
enum SummonActionKind {
  ticketSingle('ticket_single', '呼符单抽'),
  stoneSingle('stone_single', '免费石单抽'),
  stoneMulti('stone_multi', '免费石 10+1 连'),
  paidOnlyMulti('paid_only_multi', '付费石限定连抽');

  const SummonActionKind(this.code, this.label);

  final String code;
  final String label;
}

/// Why simulation stopped on a given banner.
enum SummonStopReason {
  targetCopiesReached('target_reached', '达成目标宝具数'),
  maxPullsReached('max_pulls', '达到最大抽数上限'),
  budgetCapReached('budget_cap', '达到本池预算限额'),
  insufficientCurrency('insufficient_currency', '余额不足');

  const SummonStopReason(this.code, this.label);

  final String code;
  final String label;
}

/// Per-banner simulation configuration cloned read-only from a P3.03 plan.
final class BannerSimConfig {
  BannerSimConfig({
    required this.bannerId,
    required this.poolRule,
    this.targetCopies = 1,
    this.maxPulls = 330,
    this.maxFreeStoneSpend,
    this.maxPaidStoneSpend,
    this.maxTicketSpend,
    this.preferTicketsFirst = true,
    this.carryOverUnused = true,
  }) {
    if (bannerId.trim().isEmpty) {
      throw const FormatException('bannerId must not be empty');
    }
    if (targetCopies < 1) {
      throw RangeError.value(targetCopies, 'targetCopies', 'must be >= 1');
    }
    if (maxPulls < 1) {
      throw RangeError.value(maxPulls, 'maxPulls', 'must be >= 1');
    }
    if ((maxFreeStoneSpend != null && maxFreeStoneSpend! < 0) ||
        (maxPaidStoneSpend != null && maxPaidStoneSpend! < 0) ||
        (maxTicketSpend != null && maxTicketSpend! < 0)) {
      throw const FormatException('Per-banner spend caps must be >= 0');
    }
  }

  final String bannerId;
  final PoolRule poolRule;
  final int targetCopies;
  final int maxPulls;
  final int? maxFreeStoneSpend;
  final int? maxPaidStoneSpend;
  final int? maxTicketSpend;
  final bool preferTicketsFirst;

  /// When true, unspent balances carry forward into the next banner.
  final bool carryOverUnused;
}

/// Read-only multi-banner simulation scenario cloned from P3.03 budgets.
///
/// Strictly isolated from real account snapshots and the main P3.03 ledger.
final class SummonScenario {
  SummonScenario({
    required this.scenarioId,
    required this.accountKey,
    required this.region,
    required this.startingInventory,
    required List<BannerSimConfig> bannerConfigs,
    Map<String, ({int freeStone, int paidStone, int tickets})>
        incomeBeforeBanner =
        const <String, ({int freeStone, int paidStone, int tickets})>{},
  })  : bannerConfigs = List<BannerSimConfig>.unmodifiable(bannerConfigs),
        incomeBeforeBanner = Map<String,
            ({int freeStone, int paidStone, int tickets})>.unmodifiable(
          incomeBeforeBanner,
        );

  /// Clones a P3.03 [BannerTimelineResult] into an isolated simulation scenario
  /// without ever mutating the source ledger or snapshot balances.
  factory SummonScenario.fromTimeline({
    required String scenarioId,
    required BannerTimelineResult timeline,
    required Map<String, PoolRule> poolRulesByBannerId,
    Map<String, int> targetCopiesByBannerId = const <String, int>{},
    Map<String, int> maxPullsByBannerId = const <String, int>{},
  }) {
    final List<BannerSimConfig> configs = <BannerSimConfig>[];
    final Map<String, ({int freeStone, int paidStone, int tickets})> income =
        <String, ({int freeStone, int paidStone, int tickets})>{};

    for (final BannerSettlement s in timeline.settlements) {
      final BannerBudgetPlan b = s.banner;
      final PoolRule rule = poolRulesByBannerId[b.bannerId] ??
          (b.paidOnly
              ? PoolRule.paidOnlyGssr(
                  region: b.region,
                  poolId: b.bannerId,
                  name: b.name,
                )
              : PoolRule.standardPickup(
                  region: b.region,
                  poolId: b.bannerId,
                  name: b.name,
                ));
      configs.add(
        BannerSimConfig(
          bannerId: b.bannerId,
          poolRule: rule,
          targetCopies: targetCopiesByBannerId[b.bannerId] ?? 1,
          maxPulls: maxPullsByBannerId[b.bannerId] ?? (b.paidOnly ? 11 : 330),
          maxFreeStoneSpend: b.paidOnly
              ? 0
              : (b.plannedFreeStone > 0 ? b.plannedFreeStone : null),
          maxPaidStoneSpend: b.plannedPaidStone > 0 ? b.plannedPaidStone : null,
          maxTicketSpend:
              b.paidOnly ? 0 : (b.plannedTickets > 0 ? b.plannedTickets : null),
        ),
      );
      income[b.bannerId] = (
        freeStone: s.freeStone.addedBeforeBanner,
        paidStone: s.paidStone.addedBeforeBanner,
        tickets: s.summonTicket.addedBeforeBanner,
      );
    }

    return SummonScenario(
      scenarioId: scenarioId,
      accountKey: timeline.ledger.accountKey,
      region: timeline.ledger.region,
      startingInventory: timeline.ledger.startingInventory.copyWith(),
      bannerConfigs: configs,
      incomeBeforeBanner: income,
    );
  }

  final String scenarioId;
  final AccountKey accountKey;
  final Region region;
  final QuartzInventory startingInventory;
  final List<BannerSimConfig> bannerConfigs;

  /// Additional scheduled/conditional income arriving strictly before each banner.
  final Map<String, ({int freeStone, int paidStone, int tickets})>
      incomeBeforeBanner;
}

/// Single pull outcome recorded inside an atomic batch replay.
final class SummonPullRecord {
  const SummonPullRecord({
    required this.pullNumberInPool,
    required this.batchIndex,
    required this.cardId,
    required this.name,
    required this.kind,
    this.isBonusPull = false,
    this.isPityTriggered = false,
    this.isGuaranteeSlot = false,
  });

  final int pullNumberInPool;
  final int batchIndex;
  final String cardId;
  final String name;
  final PoolOutcomeKind kind;
  final bool isBonusPull;
  final bool isPityTriggered;
  final bool isGuaranteeSlot;
}

/// Atomic purchase batch executed on one banner (zero mid-batch refunds).
final class SummonBatchRecord {
  SummonBatchRecord({
    required this.batchIndex,
    required this.actionKind,
    required this.currencySpent,
    required this.amountSpent,
    required List<SummonPullRecord> pulls,
  }) : pulls = List<SummonPullRecord>.unmodifiable(pulls);

  final int batchIndex;
  final SummonActionKind actionKind;
  final QuartzCurrency currencySpent;
  final int amountSpent;
  final List<SummonPullRecord> pulls;
}

/// Per-banner result of one deterministic single-run simulation.
final class BannerSimOutcome {
  BannerSimOutcome({
    required this.bannerId,
    required this.poolId,
    required this.poolRuleVersion,
    required this.openingFreeStone,
    required this.openingPaidStone,
    required this.openingTickets,
    required this.freeStoneSpent,
    required this.paidStoneSpent,
    required this.ticketsSpent,
    required this.totalPulls,
    required this.bonusPulls,
    required this.targetCopiesObtained,
    required this.pityTriggeredCount,
    required this.stopReason,
    required this.closingFreeStone,
    required this.closingPaidStone,
    required this.closingTickets,
    required List<SummonBatchRecord> batches,
  }) : batches = List<SummonBatchRecord>.unmodifiable(batches);

  final String bannerId;
  final String poolId;
  final String poolRuleVersion;
  final int openingFreeStone;
  final int openingPaidStone;
  final int openingTickets;
  final int freeStoneSpent;
  final int paidStoneSpent;
  final int ticketsSpent;
  final int totalPulls;
  final int bonusPulls;
  final int targetCopiesObtained;
  final int pityTriggeredCount;
  final SummonStopReason stopReason;
  final int closingFreeStone;
  final int closingPaidStone;
  final int closingTickets;
  final List<SummonBatchRecord> batches;
}

/// Full deterministic single-run replay record (`seed`, `algorithmVersion`,
/// per-banner `poolRuleVersion`, and exact atomic purchase batches).
final class SummonReplayResult {
  SummonReplayResult({
    required this.seed,
    required this.algorithmVersion,
    required this.scenarioId,
    required List<BannerSimOutcome> bannerOutcomes,
    required this.endingFreeStone,
    required this.endingPaidStone,
    required this.endingTickets,
  }) : bannerOutcomes = List<BannerSimOutcome>.unmodifiable(bannerOutcomes);

  final int seed;
  final String algorithmVersion;
  final String scenarioId;
  final List<BannerSimOutcome> bannerOutcomes;
  final int endingFreeStone;
  final int endingPaidStone;
  final int endingTickets;
}

/// Monte Carlo aggregate statistics for one banner, strictly separating
/// `officialSinglePullTargetRate` from empirical `simulatedTargetSuccessRate`.
final class BannerMonteCarloStats {
  const BannerMonteCarloStats({
    required this.bannerId,
    required this.poolId,
    required this.poolRuleVersion,
    required this.officialSinglePullTargetRate,
    required this.trials,
    required this.simulatedTargetSuccessRate,
    required this.p50TotalPulls,
    required this.p90TotalPulls,
    required this.p50FreeStoneSpent,
    required this.p90FreeStoneSpent,
    required this.p10ClosingFreeStone,
    required this.p50ClosingFreeStone,
    required this.p90ClosingFreeStone,
  });

  final String bannerId;
  final String poolId;
  final String poolRuleVersion;

  /// Official published single-pull rate (NOT empirical simulation frequency!).
  final double officialSinglePullTargetRate;
  final int trials;

  /// Empirical fraction of trials achieving `targetCopiesObtained >= targetCopies`.
  final double simulatedTargetSuccessRate;
  final int p50TotalPulls;
  final int p90TotalPulls;
  final int p50FreeStoneSpent;
  final int p90FreeStoneSpent;
  final int p10ClosingFreeStone;
  final int p50ClosingFreeStone;
  final int p90ClosingFreeStone;
}

/// Multi-trial Monte Carlo summary across all banners in a [SummonScenario].
final class SummonMonteCarloSummary {
  SummonMonteCarloSummary({
    required this.baseSeed,
    required this.algorithmVersion,
    required this.trials,
    required List<BannerMonteCarloStats> bannerStats,
  }) : bannerStats = List<BannerMonteCarloStats>.unmodifiable(bannerStats);

  final int baseSeed;
  final String algorithmVersion;
  final int trials;
  final List<BannerMonteCarloStats> bannerStats;
}

/// Seeded, pure-Dart multi-banner gacha simulator (`03-MODULES.md` § P3.04).
///
/// Guarantees:
/// - Injected deterministic [SummonRandomPort] used for EVERY draw & shuffle.
/// - Atomic purchase batches (check -> deduct -> roll -> update counters ->
///   evaluate stop condition; zero mid-batch refund).
/// - Strict pool-scoped 10+1 bonus and 330-pull pity counters (never shared
///   across banners).
/// - Paid-only pools enforce `paidStone` ONLY (zero free SQ/ticket fallback).
/// - Invalid or `isUnsupportedMechanic` pool rules are rejected explicitly.
/// - Read-only isolation from real snapshots and main P3.03 ledger.
final class SummonSimulator {
  const SummonSimulator({
    this.rngFactory = SeededMulberry32Rng.new,
  });

  final SummonRandomPort Function(int seed) rngFactory;

  /// Executes one deterministic replay of [scenario] under [seed].
  SummonReplayResult runSingleReplay({
    required SummonScenario scenario,
    required int seed,
  }) {
    // 1. Validate every PoolRule upfront before spending anything.
    for (final BannerSimConfig cfg in scenario.bannerConfigs) {
      final List<String> errors = cfg.poolRule.validate();
      if (errors.isNotEmpty) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '卡池 ${cfg.poolRule.poolId} 规则校验失败：${errors.join('；')}',
          causeCode: 'summon.unsupported_or_invalid_pool_rule',
        );
      }
    }

    final SummonRandomPort rng = rngFactory(seed);

    int freeBal = scenario.startingInventory.freeStone;
    int paidBal = scenario.startingInventory.paidStone;
    int ticketBal = scenario.startingInventory.summonTicket;

    final List<BannerSimOutcome> outcomes = <BannerSimOutcome>[];

    for (final BannerSimConfig cfg in scenario.bannerConfigs) {
      final ({int freeStone, int paidStone, int tickets}) inc =
          scenario.incomeBeforeBanner[cfg.bannerId] ??
              (freeStone: 0, paidStone: 0, tickets: 0);
      freeBal += inc.freeStone;
      paidBal += inc.paidStone;
      ticketBal += inc.tickets;

      final int openFree = freeBal;
      final int openPaid = paidBal;
      final int openTickets = ticketBal;

      int freeSpent = 0;
      int paidSpent = 0;
      int ticketSpent = 0;

      // Pool-scoped counters — strictly reset per banner (NEVER shared across pools!).
      int totalPulls = 0;
      int bonusPulls = 0;
      int regularPullsSinceBonus = 0;
      int targetCopies = 0;
      int pityTriggeredCount = 0;
      int batchIdx = 0;
      final List<SummonBatchRecord> batches = <SummonBatchRecord>[];
      SummonStopReason stopReason = SummonStopReason.insufficientCurrency;

      final PoolRule rule = cfg.poolRule;

      while (true) {
        if (targetCopies >= cfg.targetCopies) {
          stopReason = SummonStopReason.targetCopiesReached;
          break;
        }
        if (totalPulls >= cfg.maxPulls) {
          stopReason = SummonStopReason.maxPullsReached;
          break;
        }

        final ({
          SummonActionKind action,
          QuartzCurrency currency,
          int cost,
          int regularPulls,
        })? nextAction = _selectNextAtomicAction(
          cfg: cfg,
          freeBal: freeBal,
          paidBal: paidBal,
          ticketBal: ticketBal,
          freeSpent: freeSpent,
          paidSpent: paidSpent,
          ticketSpent: ticketSpent,
          remainingPullBudget: cfg.maxPulls - totalPulls,
        );

        if (nextAction == null) {
          final bool hitCap = (cfg.maxFreeStoneSpend != null &&
                  freeSpent >= cfg.maxFreeStoneSpend!) ||
              (cfg.maxPaidStoneSpend != null &&
                  paidSpent >= cfg.maxPaidStoneSpend!) ||
              (cfg.maxTicketSpend != null && ticketSpent >= cfg.maxTicketSpend!);
          stopReason = hitCap
              ? SummonStopReason.budgetCapReached
              : SummonStopReason.insufficientCurrency;
          break;
        }

        // Atomic step 1: deduct exact integer currency BEFORE rolling!
        switch (nextAction.currency) {
          case QuartzCurrency.freeStone:
            freeBal -= nextAction.cost;
            freeSpent += nextAction.cost;
            break;
          case QuartzCurrency.paidStone:
            paidBal -= nextAction.cost;
            paidSpent += nextAction.cost;
            break;
          case QuartzCurrency.summonTicket:
            ticketBal -= nextAction.cost;
            ticketSpent += nextAction.cost;
            break;
          case QuartzCurrency.saintQuartzFragment:
          case QuartzCurrency.goldApple:
          case QuartzCurrency.silverApple:
          case QuartzCurrency.bronzeApple:
            break;
        }

        // Atomic step 2: compute exact regular + bonus pulls in this batch.
        int batchBonusCount = 0;
        if (rule.bonusEveryNPulls > 0) {
          regularPullsSinceBonus += nextAction.regularPulls;
          while (regularPullsSinceBonus >= rule.bonusEveryNPulls) {
            regularPullsSinceBonus -= rule.bonusEveryNPulls;
            batchBonusCount += 1;
          }
        }
        final int batchTotalPulls = nextAction.regularPulls + batchBonusCount;
        final bool applyMultiGuarantee = rule.guaranteeRule != null &&
            nextAction.regularPulls >= rule.guaranteeRule!.minBatchPulls;

        // Atomic step 3: roll complete batch (zero mid-batch refund!).
        final List<SummonPullRecord> pulls = <SummonPullRecord>[];
        bool hasSrPlus = false;
        bool hasServant = false;
        bool hasSsrServant = false;

        for (int p = 0; p < batchTotalPulls; p++) {
          totalPulls += 1;
          final bool isBonus = p >= nextAction.regularPulls;
          if (isBonus) bonusPulls += 1;

          // Check pool-scoped pity (e.g. pull #330 with 0 target copies so far).
          final PoolPityRule? pity = rule.pityRule;
          final bool triggerPity = pity != null &&
              totalPulls == pity.pityPullCount &&
              targetCopies == 0 &&
              pityTriggeredCount < pity.maxTriggersPerPool;

          PoolGroupEntry drawn;
          bool pityNow = false;
          if (triggerPity) {
            drawn = _resolvePityEntry(rule);
            pityNow = true;
            pityTriggeredCount += 1;
          } else {
            drawn = _sampleWeighted(rule.entries, rng);
          }

          if (drawn.kind == PoolOutcomeKind.targetSsr) targetCopies += 1;
          if (drawn.rarity >= 4) hasSrPlus = true;
          if (drawn.kind.isServant) hasServant = true;
          if (drawn.kind.isServant && drawn.rarity == 5) hasSsrServant = true;

          pulls.add(
            SummonPullRecord(
              pullNumberInPool: totalPulls,
              batchIndex: batchIdx,
              cardId: drawn.cardId,
              name: drawn.name,
              kind: drawn.kind,
              isBonusPull: isBonus,
              isPityTriggered: pityNow,
            ),
          );
        }

        // Enforce multi-batch guarantee slots cleanly using the SAME injected RNG!
        if (applyMultiGuarantee) {
          final PoolGuaranteeRule g = rule.guaranteeRule!;
          final List<int> replaceable = <int>[
            for (int i = 0; i < pulls.length; i++)
              if (!pulls[i].isPityTriggered &&
                  pulls[i].kind != PoolOutcomeKind.targetSsr)
                i,
          ];
          _shuffleIndices(replaceable, rng);
          int cursor = 0;

          if (g.requireAtLeastOneSsrServant &&
              !hasSsrServant &&
              cursor < replaceable.length) {
            final int slot = replaceable[cursor++];
            final PoolGroupEntry drawn = _sampleWeighted(
              rule.entries
                  .where((e) => e.kind.isServant && e.rarity == 5)
                  .toList(growable: false),
              rng,
            );
            if (drawn.kind == PoolOutcomeKind.targetSsr) targetCopies += 1;
            hasSsrServant = true;
            hasServant = true;
            hasSrPlus = true;
            pulls[slot] = SummonPullRecord(
              pullNumberInPool: pulls[slot].pullNumberInPool,
              batchIndex: batchIdx,
              cardId: drawn.cardId,
              name: drawn.name,
              kind: drawn.kind,
              isBonusPull: pulls[slot].isBonusPull,
              isGuaranteeSlot: true,
            );
          }

          if (g.requireAtLeastOneSrOrHigher &&
              !hasSrPlus &&
              cursor < replaceable.length) {
            final int slot = replaceable[cursor++];
            final PoolGroupEntry drawn = _sampleWeighted(
              rule.entries.where((e) => e.rarity >= 4).toList(growable: false),
              rng,
            );
            if (drawn.kind == PoolOutcomeKind.targetSsr) targetCopies += 1;
            hasSrPlus = true;
            if (drawn.kind.isServant) hasServant = true;
            pulls[slot] = SummonPullRecord(
              pullNumberInPool: pulls[slot].pullNumberInPool,
              batchIndex: batchIdx,
              cardId: drawn.cardId,
              name: drawn.name,
              kind: drawn.kind,
              isBonusPull: pulls[slot].isBonusPull,
              isGuaranteeSlot: true,
            );
          }

          if (g.requireAtLeastOneServant &&
              !hasServant &&
              cursor < replaceable.length) {
            final int slot = replaceable[cursor++];
            final PoolGroupEntry drawn = _sampleWeighted(
              rule.entries
                  .where((e) => e.kind.isServant)
                  .toList(growable: false),
              rng,
            );
            if (drawn.kind == PoolOutcomeKind.targetSsr) targetCopies += 1;
            hasServant = true;
            pulls[slot] = SummonPullRecord(
              pullNumberInPool: pulls[slot].pullNumberInPool,
              batchIndex: batchIdx,
              cardId: drawn.cardId,
              name: drawn.name,
              kind: drawn.kind,
              isBonusPull: pulls[slot].isBonusPull,
              isGuaranteeSlot: true,
            );
          }
        }

        batches.add(
          SummonBatchRecord(
            batchIndex: batchIdx++,
            actionKind: nextAction.action,
            currencySpent: nextAction.currency,
            amountSpent: nextAction.cost,
            pulls: pulls,
          ),
        );
      }

      outcomes.add(
        BannerSimOutcome(
          bannerId: cfg.bannerId,
          poolId: rule.poolId,
          poolRuleVersion: rule.ruleVersion,
          openingFreeStone: openFree,
          openingPaidStone: openPaid,
          openingTickets: openTickets,
          freeStoneSpent: freeSpent,
          paidStoneSpent: paidSpent,
          ticketsSpent: ticketSpent,
          totalPulls: totalPulls,
          bonusPulls: bonusPulls,
          targetCopiesObtained: targetCopies,
          pityTriggeredCount: pityTriggeredCount,
          stopReason: stopReason,
          closingFreeStone: freeBal,
          closingPaidStone: paidBal,
          closingTickets: ticketBal,
          batches: batches,
        ),
      );

      if (!cfg.carryOverUnused) {
        freeBal = 0;
        paidBal = 0;
        ticketBal = 0;
      }
    }

    return SummonReplayResult(
      seed: seed,
      algorithmVersion: rng.algorithmVersion,
      scenarioId: scenario.scenarioId,
      bannerOutcomes: outcomes,
      endingFreeStone: freeBal,
      endingPaidStone: paidBal,
      endingTickets: ticketBal,
    );
  }

  /// Runs [trials] independent simulations (`seed = baseSeed + i`), rebuilding
  /// state cleanly per trial, and aggregates empirical percentiles separately
  /// from each pool's official published single-pull rate.
  SummonMonteCarloSummary runMonteCarlo({
    required SummonScenario scenario,
    required int baseSeed,
    int trials = 200,
  }) {
    if (trials <= 0) {
      throw RangeError.value(trials, 'trials', 'must be > 0');
    }

    final int bannerCount = scenario.bannerConfigs.length;
    final List<int> successCounts = List<int>.filled(bannerCount, 0);
    final List<List<int>> pullsDist =
        List<List<int>>.generate(bannerCount, (_) => <int>[]);
    final List<List<int>> freeSpendDist =
        List<List<int>>.generate(bannerCount, (_) => <int>[]);
    final List<List<int>> closingFreeDist =
        List<List<int>>.generate(bannerCount, (_) => <int>[]);

    String algoVersion = SeededMulberry32Rng.kAlgorithmVersion;
    for (int t = 0; t < trials; t++) {
      final SummonReplayResult replay = runSingleReplay(
        scenario: scenario,
        seed: baseSeed + t,
      );
      algoVersion = replay.algorithmVersion;
      for (int b = 0; b < bannerCount; b++) {
        final BannerSimOutcome out = replay.bannerOutcomes[b];
        if (out.targetCopiesObtained >= scenario.bannerConfigs[b].targetCopies) {
          successCounts[b] += 1;
        }
        pullsDist[b].add(out.totalPulls);
        freeSpendDist[b].add(out.freeStoneSpent);
        closingFreeDist[b].add(out.closingFreeStone);
      }
    }

    final List<BannerMonteCarloStats> stats = <BannerMonteCarloStats>[];
    for (int b = 0; b < bannerCount; b++) {
      final BannerSimConfig cfg = scenario.bannerConfigs[b];
      pullsDist[b].sort();
      freeSpendDist[b].sort();
      closingFreeDist[b].sort();

      stats.add(
        BannerMonteCarloStats(
          bannerId: cfg.bannerId,
          poolId: cfg.poolRule.poolId,
          poolRuleVersion: cfg.poolRule.ruleVersion,
          officialSinglePullTargetRate:
              cfg.poolRule.officialSinglePullTargetRate,
          trials: trials,
          simulatedTargetSuccessRate: successCounts[b] / trials,
          p50TotalPulls: _percentile(pullsDist[b], 0.50),
          p90TotalPulls: _percentile(pullsDist[b], 0.90),
          p50FreeStoneSpent: _percentile(freeSpendDist[b], 0.50),
          p90FreeStoneSpent: _percentile(freeSpendDist[b], 0.90),
          p10ClosingFreeStone: _percentile(closingFreeDist[b], 0.10),
          p50ClosingFreeStone: _percentile(closingFreeDist[b], 0.50),
          p90ClosingFreeStone: _percentile(closingFreeDist[b], 0.90),
        ),
      );
    }

    return SummonMonteCarloSummary(
      baseSeed: baseSeed,
      algorithmVersion: algoVersion,
      trials: trials,
      bannerStats: stats,
    );
  }

  /// Creates a NEW list of [BannerBudgetPlan]s adopting a replay's simulated
  /// spend ONLY when [userConfirmed] is explicitly true (never mutating the
  /// original banners or real account snapshot!).
  List<BannerBudgetPlan> buildAdoptedBudgetBanners({
    required List<BannerBudgetPlan> originalBanners,
    required SummonReplayResult replay,
    required bool userConfirmed,
  }) {
    if (!userConfirmed) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '将模拟支出写入新预算版本前必须经用户显式确认。',
        causeCode: 'summon.adoption_requires_confirmation',
      );
    }
    final Map<String, BannerSimOutcome> byId = <String, BannerSimOutcome>{
      for (final BannerSimOutcome out in replay.bannerOutcomes) out.bannerId: out,
    };
    return List<BannerBudgetPlan>.unmodifiable(<BannerBudgetPlan>[
      for (final BannerBudgetPlan b in originalBanners)
        byId.containsKey(b.bannerId)
            ? b.copyWith(
                plannedFreeStone: b.paidOnly ? 0 : byId[b.bannerId]!.freeStoneSpent,
                plannedPaidStone: byId[b.bannerId]!.paidStoneSpent,
                plannedTickets: b.paidOnly ? 0 : byId[b.bannerId]!.ticketsSpent,
              )
            : b,
    ]);
  }

  ({
    SummonActionKind action,
    QuartzCurrency currency,
    int cost,
    int regularPulls,
  })? _selectNextAtomicAction({
    required BannerSimConfig cfg,
    required int freeBal,
    required int paidBal,
    required int ticketBal,
    required int freeSpent,
    required int paidSpent,
    required int ticketSpent,
    required int remainingPullBudget,
  }) {
    final PoolRule rule = cfg.poolRule;

    if (rule.paidOnly) {
      final int paidCapRem = cfg.maxPaidStoneSpend == null
          ? paidBal
          : (cfg.maxPaidStoneSpend! - paidSpent);
      if (paidBal >= rule.multiCost &&
          paidCapRem >= rule.multiCost &&
          remainingPullBudget >= rule.multiBatchPulls) {
        return (
          action: SummonActionKind.paidOnlyMulti,
          currency: QuartzCurrency.paidStone,
          cost: rule.multiCost,
          regularPulls: rule.multiBatchPulls,
        );
      }
      return null;
    }

    final int ticketCapRem = cfg.maxTicketSpend == null
        ? ticketBal
        : (cfg.maxTicketSpend! - ticketSpent);
    final int freeCapRem = cfg.maxFreeStoneSpend == null
        ? freeBal
        : (cfg.maxFreeStoneSpend! - freeSpent);

    if (cfg.preferTicketsFirst &&
        ticketBal >= 1 &&
        ticketCapRem >= 1 &&
        remainingPullBudget >= 1) {
      return (
        action: SummonActionKind.ticketSingle,
        currency: QuartzCurrency.summonTicket,
        cost: 1,
        regularPulls: 1,
      );
    }

    if (freeBal >= rule.multiCost &&
        freeCapRem >= rule.multiCost &&
        remainingPullBudget >= rule.multiBatchPulls) {
      return (
        action: SummonActionKind.stoneMulti,
        currency: QuartzCurrency.freeStone,
        cost: rule.multiCost,
        regularPulls: rule.multiBatchPulls,
      );
    }

    if (freeBal >= rule.singleCost &&
        freeCapRem >= rule.singleCost &&
        remainingPullBudget >= 1) {
      return (
        action: SummonActionKind.stoneSingle,
        currency: QuartzCurrency.freeStone,
        cost: rule.singleCost,
        regularPulls: 1,
      );
    }

    if (!cfg.preferTicketsFirst &&
        ticketBal >= 1 &&
        ticketCapRem >= 1 &&
        remainingPullBudget >= 1) {
      return (
        action: SummonActionKind.ticketSingle,
        currency: QuartzCurrency.summonTicket,
        cost: 1,
        regularPulls: 1,
      );
    }

    return null;
  }

  PoolGroupEntry _resolvePityEntry(PoolRule rule) {
    final String? targetId = rule.pityRule?.targetCardId;
    for (final PoolGroupEntry e in rule.entries) {
      if (e.kind == PoolOutcomeKind.targetSsr &&
          (targetId == null || e.cardId == targetId)) {
        return e;
      }
    }
    return rule.entries.first;
  }

  PoolGroupEntry _sampleWeighted(
    List<PoolGroupEntry> pool,
    SummonRandomPort rng,
  ) {
    final int total = pool.fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);
    final int roll = rng.nextInt(total);
    int acc = 0;
    for (final PoolGroupEntry e in pool) {
      acc += e.weight;
      if (roll < acc) return e;
    }
    return pool.last;
  }

  void _shuffleIndices(List<int> list, SummonRandomPort rng) {
    for (int i = list.length - 1; i > 0; i--) {
      final int j = rng.nextInt(i + 1);
      final int tmp = list[i];
      list[i] = list[j];
      list[j] = tmp;
    }
  }

  static int _percentile(List<int> sorted, double q) {
    if (sorted.isEmpty) return 0;
    final int idx = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }
}
