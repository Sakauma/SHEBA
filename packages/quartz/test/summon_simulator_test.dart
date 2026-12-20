// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';
import 'package:test/test.dart';

void main() {
  final AccountKey cnAccount = AccountKey('cn:10001');

  PoolRule make100PercentPool(String poolId) => PoolRule(
        region: Region.cn,
        poolId: poolId,
        name: '100% 命中合成池',
        ruleVersion: 'test-100pct-v1',
        validFromUtc: DateTime.utc(2026, 1, 1),
        validUntilUtc: DateTime.utc(2027, 1, 1),
        entries: <PoolGroupEntry>[
          PoolGroupEntry(
            cardId: 'svt_up',
            name: '合成 UP 5★',
            kind: PoolOutcomeKind.targetSsr,
            weight: 10000,
          ),
        ],
        singleCost: 3,
        multiCost: 30,
        multiBatchPulls: 10,
        bonusEveryNPulls: 10,
        guaranteeRule: const PoolGuaranteeRule(
          minBatchPulls: 10,
          requireAtLeastOneSrOrHigher: true,
          requireAtLeastOneServant: true,
        ),
        pityRule: const PoolPityRule(
          pityPullCount: 330,
          maxTriggersPerPool: 1,
          targetCardId: 'svt_up',
        ),
        source: 'synthetic_test',
      );

  PoolRule make0PercentPityPool(String poolId) => PoolRule(
        region: Region.cn,
        poolId: poolId,
        name: '0% 命中保底测试池',
        ruleVersion: 'test-0pct-pity-v1',
        validFromUtc: DateTime.utc(2026, 1, 1),
        validUntilUtc: DateTime.utc(2027, 1, 1),
        entries: <PoolGroupEntry>[
          PoolGroupEntry(
            cardId: 'svt_up',
            name: '保底 UP 5★',
            kind: PoolOutcomeKind.targetSsr,
            weight: 0, // 0% natural rate -> ONLY pity at #330 can hit!
          ),
          PoolGroupEntry(
            cardId: 'sr_svt',
            name: '4★从者',
            kind: PoolOutcomeKind.srServant,
            weight: 5000,
          ),
          PoolGroupEntry(
            cardId: 'r_ce',
            name: '3★礼装',
            kind: PoolOutcomeKind.rCe,
            weight: 5000,
          ),
        ],
        singleCost: 3,
        multiCost: 30,
        multiBatchPulls: 10,
        bonusEveryNPulls: 10,
        guaranteeRule: const PoolGuaranteeRule(
          minBatchPulls: 10,
          requireAtLeastOneSrOrHigher: true,
          requireAtLeastOneServant: true,
        ),
        pityRule: const PoolPityRule(
          pityPullCount: 330,
          maxTriggersPerPool: 1,
          targetCardId: 'svt_up',
        ),
        source: 'synthetic_test',
      );

  group('P3.04 Seeded Multi-Banner Gacha Simulator', () {
    test(
      'handles 100%-hit atomic multi batch (zero mid-batch refund, 10+1 bonus), 0%-hit 330-pull pity, and insufficient single-pull balance',
      () {
        const SummonSimulator sim = SummonSimulator();

        // 1) 100%-hit pool: pull #1 hits target, FULL 30 SQ deducted, 11 pulls emitted (zero refund!).
        final SummonScenario hit100 = SummonScenario(
          scenarioId: 'sc-100',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 60),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'b_100',
              poolRule: make100PercentPool('pool_100'),
              targetCopies: 1,
              maxPulls: 100,
            ),
          ],
        );
        final SummonReplayResult r100 =
            sim.runSingleReplay(scenario: hit100, seed: 42);
        final BannerSimOutcome o100 = r100.bannerOutcomes.single;
        expect(o100.freeStoneSpent, equals(30));
        expect(o100.closingFreeStone, equals(30));
        expect(o100.totalPulls, equals(11));
        expect(o100.bonusPulls, equals(1));
        expect(o100.batches.length, equals(1));
        expect(o100.batches.single.pulls.last.isBonusPull, isTrue);
        expect(o100.stopReason, equals(SummonStopReason.targetCopiesReached));

        // 2) 0%-hit pool with 900 SQ -> 30 multi batches = 330 pulls (30 bonus),
        //    pity triggers EXACTLY on pull #330!
        final SummonScenario pity330 = SummonScenario(
          scenarioId: 'sc-pity',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 930),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'b_pity',
              poolRule: make0PercentPityPool('pool_pity'),
              targetCopies: 1,
              maxPulls: 330,
            ),
          ],
        );
        final SummonReplayResult rPity =
            sim.runSingleReplay(scenario: pity330, seed: 7);
        final BannerSimOutcome oPity = rPity.bannerOutcomes.single;
        expect(oPity.totalPulls, equals(330));
        expect(oPity.bonusPulls, equals(30));
        expect(oPity.freeStoneSpent, equals(900));
        expect(oPity.closingFreeStone, equals(30));
        expect(oPity.pityTriggeredCount, equals(1));
        expect(oPity.targetCopiesObtained, equals(1));
        expect(oPity.stopReason, equals(SummonStopReason.targetCopiesReached));
        expect(oPity.batches.last.pulls.last.pullNumberInPool, equals(330));
        expect(oPity.batches.last.pulls.last.isPityTriggered, isTrue);

        // 3) Insufficient balance for even 1 single pull (2 SQ, 0 tickets) -> 0 pulls!
        final SummonScenario broke = SummonScenario(
          scenarioId: 'sc-broke',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 2, summonTicket: 0),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'b_broke',
              poolRule: make100PercentPool('pool_broke'),
              targetCopies: 1,
            ),
          ],
        );
        final SummonReplayResult rBroke =
            sim.runSingleReplay(scenario: broke, seed: 1);
        expect(rBroke.bannerOutcomes.single.totalPulls, equals(0));
        expect(rBroke.bannerOutcomes.single.closingFreeStone, equals(2));
        expect(
          rBroke.bannerOutcomes.single.stopReason,
          equals(SummonStopReason.insufficientCurrency),
        );
      },
    );

    test(
      'guarantees deterministic seeded replay, 10-ticket +1 bonus pull, and strictly isolated pool-scoped pity counters',
      () {
        const SummonSimulator sim = SummonSimulator();
        final PoolRule stdPool = PoolRule.standardPickup(
          region: Region.cn,
          poolId: 'pool_std_1',
          name: '标准 UP 池',
        );
        final SummonScenario sc = SummonScenario(
          scenarioId: 'sc-det',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 300, summonTicket: 10),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'b1',
              poolRule: stdPool,
              targetCopies: 2,
              maxPulls: 120,
            ),
          ],
        );

        final SummonReplayResult runA =
            sim.runSingleReplay(scenario: sc, seed: 20261220);
        final SummonReplayResult runB =
            sim.runSingleReplay(scenario: sc, seed: 20261220);
        expect(runA.algorithmVersion, equals(SeededMulberry32Rng.kAlgorithmVersion));
        expect(runA.bannerOutcomes.single.poolRuleVersion, equals(stdPool.ruleVersion));
        expect(runA.endingFreeStone, equals(runB.endingFreeStone));
        expect(
          runA.bannerOutcomes.single.totalPulls,
          equals(runB.bannerOutcomes.single.totalPulls),
        );
        expect(
          runA.bannerOutcomes.single.targetCopiesObtained,
          equals(runB.bannerOutcomes.single.targetCopiesObtained),
        );

        // 10 single tickets -> 10th ticket grants +1 bonus pull (11 pulls total)!
        final SummonScenario ticketBonus = SummonScenario(
          scenarioId: 'sc-tickets',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 0, summonTicket: 10),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'b_tkt',
              poolRule: make0PercentPityPool('pool_tkt'),
              targetCopies: 1,
              maxPulls: 20,
            ),
          ],
        );
        final SummonReplayResult rTkt =
            sim.runSingleReplay(scenario: ticketBonus, seed: 99);
        expect(rTkt.bannerOutcomes.single.ticketsSpent, equals(10));
        expect(rTkt.bannerOutcomes.single.totalPulls, equals(11));
        expect(rTkt.bannerOutcomes.single.bonusPulls, equals(1));

        // Pool-scoped pity isolation: Banner 1 does 220 pulls (0 hits), Banner 2
        // does 220 pulls (0 hits) -> NEITHER reaches 330 pulls because counters
        // NEVER carry across pools!
        final SummonScenario twoPityPools = SummonScenario(
          scenarioId: 'sc-two-pity',
          accountKey: cnAccount,
          region: Region.cn,
          startingInventory: QuartzInventory(freeStone: 1200),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'p1',
              poolRule: make0PercentPityPool('pool_p1'),
              targetCopies: 1,
              maxPulls: 220,
              maxFreeStoneSpend: 600,
            ),
            BannerSimConfig(
              bannerId: 'p2',
              poolRule: make0PercentPityPool('pool_p2'),
              targetCopies: 1,
              maxPulls: 220,
              maxFreeStoneSpend: 600,
            ),
          ],
        );
        final SummonReplayResult rTwo =
            sim.runSingleReplay(scenario: twoPityPools, seed: 5);
        expect(rTwo.bannerOutcomes[0].totalPulls, equals(220));
        expect(rTwo.bannerOutcomes[0].pityTriggeredCount, equals(0));
        expect(rTwo.bannerOutcomes[1].totalPulls, equals(220));
        expect(rTwo.bannerOutcomes[1].pityTriggeredCount, equals(0));
      },
    );

    test(
      'enforces paid-only GSSR paidStone check and rejects unsupported or invalid pool rules',
      () {
        const SummonSimulator sim = SummonSimulator();
        final PoolRule gssr = PoolRule.paidOnlyGssr(
          region: Region.jp,
          poolId: 'gssr_2026',
          name: '周年必得福袋',
        );

        // Insufficient paidStone (10 < 15) despite 900 freeStone -> 0 pulls, freeStone untouched!
        final SummonScenario noPaid = SummonScenario(
          scenarioId: 'sc-gssr-fail',
          accountKey: AccountKey('jp:10001'),
          region: Region.jp,
          startingInventory: QuartzInventory(freeStone: 900, paidStone: 10),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'gssr_1',
              poolRule: gssr,
              targetCopies: 1,
              maxPulls: 11,
            ),
          ],
        );
        final SummonReplayResult rNoPaid =
            sim.runSingleReplay(scenario: noPaid, seed: 1);
        expect(rNoPaid.bannerOutcomes.single.totalPulls, equals(0));
        expect(rNoPaid.endingFreeStone, equals(900));
        expect(rNoPaid.endingPaidStone, equals(10));

        // 15 paidStone -> executes 11 pulls with guaranteed >= 1 SSR servant, freeStone untouched!
        final SummonScenario hasPaid = SummonScenario(
          scenarioId: 'sc-gssr-ok',
          accountKey: AccountKey('jp:10001'),
          region: Region.jp,
          startingInventory: QuartzInventory(freeStone: 900, paidStone: 15),
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'gssr_1',
              poolRule: gssr,
              targetCopies: 1,
              maxPulls: 11,
            ),
          ],
        );
        final SummonReplayResult rPaid =
            sim.runSingleReplay(scenario: hasPaid, seed: 12);
        final BannerSimOutcome oPaid = rPaid.bannerOutcomes.single;
        expect(oPaid.paidStoneSpent, equals(15));
        expect(oPaid.freeStoneSpent, equals(0));
        expect(oPaid.totalPulls, equals(11));
        expect(
          oPaid.batches.single.pulls.any((p) => p.kind.isServant && p.kind.rarity == 5),
          isTrue,
        );
        expect(rPaid.endingFreeStone, equals(900));
        expect(rPaid.endingPaidStone, equals(0));

        // Unsupported pool mechanic rejected explicitly (never silently inherits!).
        final PoolRule unsupported = PoolRule(
          region: Region.jp,
          poolId: 'destiny_order_unmodeled',
          name: '未建模命运召唤',
          ruleVersion: 'unsupported-v0',
          validFromUtc: DateTime.utc(2026, 1, 1),
          validUntilUtc: DateTime.utc(2027, 1, 1),
          entries: const <PoolGroupEntry>[],
          source: 'unknown',
          isUnsupportedMechanic: true,
          unsupportedReason: '命运召唤9选1机制尚未建模（待补）',
        );
        expect(
          () => sim.runSingleReplay(
            scenario: SummonScenario(
              scenarioId: 'sc-unsup',
              accountKey: cnAccount,
              region: Region.jp,
              startingInventory: QuartzInventory(paidStone: 30),
              bannerConfigs: <BannerSimConfig>[
                BannerSimConfig(bannerId: 'u1', poolRule: unsupported),
              ],
            ),
            seed: 1,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'summon.unsupported_or_invalid_pool_rule',
            ),
          ),
        );
      },
    );

    test(
      'clones P3.03 timeline read-only, computes Monte Carlo percentiles separately from official rate, and adopts spend only on explicit confirmation',
      () {
        final DateTime snapAt = DateTime.utc(2026, 7, 1);
        final QuartzLedger ledger = QuartzLedger.build(
          accountKey: cnAccount,
          region: Region.cn,
          scenarioId: 'sc-p303',
          snapshotId: 'snap-1',
          snapshotAtUtc: snapAt,
          startingInventory: QuartzInventory(freeStone: 300, summonTicket: 10),
        );
        final List<BannerBudgetPlan> origBanners = <BannerBudgetPlan>[
          BannerBudgetPlan(
            bannerId: 'b_a',
            name: 'A 池',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 10),
            plannedFreeStone: 180,
            plannedTickets: 10,
          ),
          BannerBudgetPlan(
            bannerId: 'b_b',
            name: 'B 池',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 20),
            plannedFreeStone: 120,
          ),
        ];

        const BannerTimelineEngine timelineEngine = BannerTimelineEngine();
        final BannerTimelineResult timeline = timelineEngine.settle(
          ledger: ledger,
          banners: origBanners,
        );

        final SummonScenario scenario = SummonScenario.fromTimeline(
          scenarioId: 'sim-from-p303',
          timeline: timeline,
          poolRulesByBannerId: <String, PoolRule>{
            'b_a': PoolRule.standardPickup(
              region: Region.cn,
              poolId: 'b_a',
              name: 'A 池',
            ),
            'b_b': PoolRule.standardPickup(
              region: Region.cn,
              poolId: 'b_b',
              name: 'B 池',
            ),
          },
        );

        const SummonSimulator sim = SummonSimulator();
        final SummonMonteCarloSummary mc = sim.runMonteCarlo(
          scenario: scenario,
          baseSeed: 1000,
          trials: 100,
        );
        expect(mc.trials, equals(100));
        expect(mc.bannerStats.length, equals(2));
        // Official single-pull rate is strictly 0.008 (0.80%), separate from empirical rate!
        expect(
          mc.bannerStats[0].officialSinglePullTargetRate,
          closeTo(0.008, 1e-12),
        );
        expect(
          mc.bannerStats[0].simulatedTargetSuccessRate,
          inInclusiveRange(0.0, 1.0),
        );
        expect(
          mc.bannerStats[0].p90FreeStoneSpent,
          greaterThanOrEqualTo(mc.bannerStats[0].p50FreeStoneSpent),
        );

        // Main P3.03 ledger & original banners are 100% untouched!
        expect(ledger.startingInventory.freeStone, equals(300));
        expect(origBanners[0].plannedFreeStone, equals(180));

        // Explicit confirmation required to adopt simulated spend into a new budget list!
        final SummonReplayResult replay =
            sim.runSingleReplay(scenario: scenario, seed: 1000);
        expect(
          () => sim.buildAdoptedBudgetBanners(
            originalBanners: origBanners,
            replay: replay,
            userConfirmed: false,
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'summon.adoption_requires_confirmation',
            ),
          ),
        );

        final List<BannerBudgetPlan> adopted = sim.buildAdoptedBudgetBanners(
          originalBanners: origBanners,
          replay: replay,
          userConfirmed: true,
        );
        expect(
          adopted[0].plannedFreeStone,
          equals(replay.bannerOutcomes[0].freeStoneSpent),
        );
        // Original list remains untouched!
        expect(origBanners[0].plannedFreeStone, equals(180));
      },
    );
  });
}
