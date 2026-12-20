// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:test/test.dart';

CatalogEvent _buildRewardEvent({
  DecimalId? eventId,
  List<CatalogEventShopEntry> shopEntries = const [],
  List<CatalogEventPointMilestone> pointMilestones = const [],
  List<CatalogEventLottery> lotteries = const [],
  List<CatalogEventMission> missions = const [],
}) {
  final id = eventId ?? DecimalId('9001');
  return CatalogEvent(
    eventId: id,
    name: '冬日联合活动',
    warIds: [DecimalId('9101')],
    windowsByRegion: {
      Region.cn: CatalogEventWindow(
        region: Region.cn,
        evidenceKind: TimeEvidenceKind.confirmed,
        farmingStartUtc: DateTime.utc(2026, 12, 1),
        farmingEndUtc: DateTime.utc(2026, 12, 15),
        shopCloseUtc: DateTime.utc(2026, 12, 22),
      ),
    },
    shopEntries: shopEntries,
    pointMilestones: pointMilestones,
    lotteries: lotteries,
    missions: missions,
  );
}

QuestProfile _buildQuestProfile({
  required DecimalId eventId,
  required DecimalId questId,
  required int apCost,
  required Map<DecimalId, EffectiveDropRate> rates,
}) {
  return QuestProfile(
    region: Region.cn,
    eventId: eventId,
    eventName: '冬日联合活动',
    questId: questId,
    questName: '90++ 主刷本',
    phase: 1,
    enemyVersion: 'default',
    window: CatalogEventWindow(
      region: Region.cn,
      evidenceKind: TimeEvidenceKind.confirmed,
      farmingStartUtc: DateTime.utc(2026, 12, 1),
      farmingEndUtc: DateTime.utc(2026, 12, 15),
      shopCloseUtc: DateTime.utc(2026, 12, 22),
    ),
    apCost: apCost,
    entryCap: const QuestEntryCap(
      hasNonApEntryCost: false,
      hasSharedRunCap: false,
    ),
    baseBond: 1318,
    dropStatProvenance: DropStatProvenance(
      source: 'chaldea',
      sampleRegion: Region.jp,
      runs: 1000,
      isSmallSample: false,
      dataVersion: '2026.12.20-v1',
      ruleVersion: 'chaldea-drop-v1',
    ),
    effectiveRatesByItem: rates,
  );
}

void main() {
  group('P2.04 Event Rewards, Lottery & Cashflow State Machine', () {
    test(
      'shop respects integer stock/price limits (11 coins @ 4 limit 2 -> buy 2, left 3) and emits mutually exclusive branches for shared currency (10 coins vs two price-8 items -> <=1 bought)',
      () {
        final coinA = DecimalId('9401');
        final coinB = DecimalId('9402');
        final fang = DecimalId('6501');
        final bone = DecimalId('6502');
        final dust = DecimalId('6503');

        final event = _buildRewardEvent(
          shopEntries: [
            CatalogEventShopEntry(
              shopId: DecimalId('501'),
              name: '龙牙兑换',
              currencyItemId: coinA,
              unitPrice: 4,
              limitNum: 2,
              rewardItems: {fang: 1},
            ),
            CatalogEventShopEntry(
              shopId: DecimalId('601'),
              name: '凶骨兑换',
              currencyItemId: coinB,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: {bone: 1},
            ),
            CatalogEventShopEntry(
              shopId: DecimalId('602'),
              name: '虚影之尘兑换',
              currencyItemId: coinB,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: {dust: 1},
            ),
          ],
        );

        final initial = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
          currencyBalances: {coinA: 11, coinB: 10},
        );

        // Case 1: 11 coins, price 4, limit 2 -> buy at most 2, spend 8, leave 3.
        final afterShopA = EventRewardEngine.claimShop(
          state: initial,
          event: event,
          shopId: DecimalId('501'),
        );
        expect(afterShopA.shopPurchasedFor(DecimalId('501')), 2);
        expect(afterShopA.currencyBalanceFor(coinA), 3);
        expect(afterShopA.predictedRewardItems[fang], 2);
        expect(
          afterShopA.claimedRewardIds,
          containsAll(<String>[
            'cn/9001/shop/501/1',
            'cn/9001/shop/501/2',
          ]),
        );

        // Re-calling claimShop with 3 coins left and 0 remaining stock is a no-op.
        final afterRepeat = EventRewardEngine.claimShop(
          state: afterShopA,
          event: event,
          shopId: DecimalId('501'),
        );
        expect(afterRepeat.shopPurchasedFor(DecimalId('501')), 2);
        expect(afterRepeat.currencyBalanceFor(coinA), 3);

        // Case 2: 10 coins vs two price-8 items -> mutually exclusive branches,
        // each buying <= 1 item (never double-spending the 10 coins).
        final branchesByCurrency = EventRewardEngine.enumerateShopBranches(
          state: initial,
          event: event,
        );
        final coinBBranches = branchesByCurrency[coinB]!;
        expect(coinBBranches, hasLength(2));
        for (final branch in coinBBranches) {
          expect(branch.totalUnitsPurchased(), lessThanOrEqualTo(1));
          expect(branch.totalSpent, 8);
          expect(branch.remainingCurrency, 2);
        }
        final branchSignatures = {
          for (final b in coinBBranches)
            '${b.purchaseCountsByShopId[DecimalId('601')]}:${b.purchaseCountsByShopId[DecimalId('602')]}',
        };
        expect(branchSignatures, equals({'1:0', '0:1'}));
      },
    );

    test(
      'lottery starting at Box 2 mid-box never re-pays Box 1, credits zero returns on partial half-box when distribution is missing, and distinguishes finite vs repeating boxes',
      () {
        final ticket = DecimalId('9409');
        final fang = DecimalId('6501');
        final lore = DecimalId('6999');
        final goldenApple = AppleKind.golden.itemId;
        final silverApple = AppleKind.silver.itemId;

        final lottery = CatalogEventLottery(
          lotteryId: DecimalId('701'),
          name: '无限池抽箱',
          currencyItemId: ticket,
          ticketCostPerDraw: 2,
          drawsPerBox: 300,
          finiteBoxes: {
            1: {lore: 1, goldenApple: 2, fang: 5},
            2: {goldenApple: 1, fang: 4},
            3: {silverApple: 2, fang: 4},
          },
          repeatBoxItems: {AppleKind.bronze.itemId: 3, fang: 3},
          limited: false,
          hasKnownIntraBoxDistribution: false,
        );

        final event = _buildRewardEvent(lotteries: [lottery]);

        // Start mid-Box 2 (150 draws remaining out of 300). Box 1 is already done.
        final start = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
          currencyBalances: {ticket: 200}, // Only 100 draws -> half-box!
          lotteryStates: {
            DecimalId('701'): LotteryProgressState(
              lotteryId: DecimalId('701'),
              currentBoxIndex: 2,
              remainingDrawsInCurrentBox: 150,
            ),
          },
        );

        // Box 1 canonical IDs are already marked confirmedSnapshot; zero predicted gains.
        expect(start.claimedRewardIds, contains('cn/9001/box/1/6999/1'));
        expect(start.claimedRewardIds, contains('cn/9001/box/1/100/1'));
        expect(start.predictedRewardItems, isEmpty);
        expect(start.returnedApplesByKind, isEmpty);

        // Partial draws (100 of 150 remaining draws in Box 2): missing intra-box
        // distribution -> strictly 0 materials and 0 returned apples credited!
        final afterPartial = EventRewardEngine.openLotteryBoxes(
          state: start,
          event: event,
          lotteryId: DecimalId('701'),
        );
        expect(afterPartial.currencyBalanceFor(ticket), 0);
        expect(
          afterPartial.lotteryStates[DecimalId('701')]!.currentBoxIndex,
          2,
        );
        expect(
          afterPartial
              .lotteryStates[DecimalId('701')]!
              .remainingDrawsInCurrentBox,
          50,
        );
        expect(afterPartial.predictedRewardItems, isEmpty);
        expect(afterPartial.returnedApplesByKind, isEmpty);

        // Add exact 100 tickets (50 draws) to complete Box 2 -> Box 2 pays ONCE;
        // Box 1 is STILL never paid!
        final afterBox2Clear = EventRewardEngine.openLotteryBoxes(
          state: afterPartial.copyWith(currencyBalances: {ticket: 100}),
          event: event,
          lotteryId: DecimalId('701'),
        );
        expect(
          afterBox2Clear.lotteryStates[DecimalId('701')]!.currentBoxIndex,
          3,
        );
        expect(
          afterBox2Clear
              .lotteryStates[DecimalId('701')]!
              .remainingDrawsInCurrentBox,
          300,
        );
        expect(afterBox2Clear.predictedRewardItems[lore], isNull); // Box 1 NOT paid!
        expect(afterBox2Clear.predictedRewardItems[fang], 4); // Box 2 only
        expect(afterBox2Clear.returnedApplesFor(AppleKind.golden), 1);
        expect(
          afterBox2Clear.claimedRewardIds,
          containsAll(<String>[
            'cn/9001/box/2/100/1',
            'cn/9001/box/2/6501/1',
          ]),
        );

        // Clear finite Box 3 (600 tickets) + repeating Box 4 (600 tickets).
        final afterBox4 = EventRewardEngine.openLotteryBoxes(
          state: afterBox2Clear.copyWith(currencyBalances: {ticket: 1200}),
          event: event,
          lotteryId: DecimalId('701'),
        );
        expect(afterBox4.lotteryStates[DecimalId('701')]!.currentBoxIndex, 5);
        expect(afterBox4.predictedRewardItems[fang], 4 + 4 + 3);
        expect(afterBox4.returnedApplesFor(AppleKind.silver), 2);
        expect(afterBox4.returnedApplesFor(AppleKind.bronze), 3);
        expect(
          afterBox4.claimedRewardIds,
          containsAll(<String>[
            'cn/9001/box/3/101/1',
            'cn/9001/box/4/102/1',
          ]),
        );

        // Early reset requires grand prize confirmation and is forbidden on repeat boxes.
        expect(
          () => EventRewardEngine.resetLotteryBoxEarly(
            state: afterPartial,
            event: event,
            lotteryId: DecimalId('701'),
            grandPrizeConfirmedObtained: false,
          ),
          throwsA(isA<ShebaError>()),
        );
        final earlyReset = EventRewardEngine.resetLotteryBoxEarly(
          state: afterPartial,
          event: event,
          lotteryId: DecimalId('701'),
          grandPrizeConfirmedObtained: true,
        );
        expect(earlyReset.lotteryStates[DecimalId('701')]!.currentBoxIndex, 3);
        // Skipped Box 2 items were NOT gifted on early reset.
        expect(earlyReset.predictedRewardItems, isEmpty);
        // Repeating box (Box 5 > maxFiniteBoxIndex 3) rejects early reset.
        expect(
          () => EventRewardEngine.resetLotteryBoxEarly(
            state: afterBox4,
            event: event,
            lotteryId: DecimalId('701'),
            grandPrizeConfirmedObtained: true,
          ),
          throwsA(isA<ShebaError>()),
        );
      },
    );

    test(
      'indivisible point milestones and one-time missions trigger once above snapshot baseline and preserve canonical rewardId idempotency',
      () {
        final ptItem = DecimalId('9410');
        final sq = DecimalId('2');
        final goldenApple = AppleKind.golden.itemId;

        final event = _buildRewardEvent(
          pointMilestones: [
            CatalogEventPointMilestone(
              pointItemId: ptItem,
              threshold: 1000,
              rewardItems: {goldenApple: 1},
            ),
            CatalogEventPointMilestone(
              pointItemId: ptItem,
              threshold: 2000,
              rewardItems: {sq: 3},
            ),
          ],
          missions: [
            CatalogEventMission(
              missionId: DecimalId('801'),
              name: '首次通关主线',
              requiredProgress: 1,
              rewardItems: {sq: 1},
            ),
          ],
        );

        // Snapshot already reached 1000 points: threshold 1000 is confirmed baseline
        // and must NOT pay again; next payable threshold is 2000.
        final baseline = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
          pointTotals: {ptItem: 1000},
        );
        expect(baseline.claimedRewardIds, contains('cn/9001/point/1000'));

        // At 1999 points: indivisible threshold 2000 does NOT trigger!
        final at1999 = EventRewardEngine.claimThresholds(
          state: baseline.copyWith(pointTotals: {ptItem: 1999}),
          event: event,
          confirmedMissionProgressById: {DecimalId('801'): 0},
        );
        expect(at1999.predictedRewardItems, isEmpty);
        expect(at1999.returnedApplesByKind, isEmpty);

        // At 2000 points + mission progress 1: fires once each.
        final at2000 = EventRewardEngine.claimThresholds(
          state: baseline.copyWith(pointTotals: {ptItem: 2000}),
          event: event,
          confirmedMissionProgressById: {DecimalId('801'): 1},
        );
        expect(at2000.predictedRewardItems[sq], 4); // 3 from point + 1 from mission
        expect(
          at2000.claimedRewardIds,
          containsAll(<String>[
            'cn/9001/point/1000',
            'cn/9001/point/2000',
            'cn/9001/mission/801',
          ]),
        );

        // Duplicate replay does NOT double-credit.
        final replayed = EventRewardEngine.claimThresholds(
          state: at2000,
          event: event,
          confirmedMissionProgressById: {DecimalId('801'): 1},
        );
        expect(replayed.predictedRewardItems[sq], 4);

        // Pre-claimed rewardId from external P3 ledger prevents re-crediting even
        // on a fresh state.
        final preClaimed = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
          pointTotals: {ptItem: 0},
          preClaimedRewardIds: const {'cn/9001/point/2000'},
        );
        final afterSkip = EventRewardEngine.claimThresholds(
          state: preClaimed.copyWith(pointTotals: {ptItem: 2000}),
          event: event,
        );
        expect(afterSkip.predictedRewardItems[sq], isNull);
        expect(afterSkip.returnedApplesFor(AppleKind.golden), 1); // 1000 paid
      },
    );

    test(
      'strict cashflow order: 0 AP cannot borrow future returns to start; returned apples fund subsequent runs only with exact AP & apple conservation',
      () {
        final ptItem = DecimalId('9410');
        final eventId = DecimalId('9001');
        final questId = DecimalId('910101');
        final goldenApple = AppleKind.golden.itemId;

        final event = _buildRewardEvent(
          eventId: eventId,
          pointMilestones: [
            CatalogEventPointMilestone(
              pointItemId: ptItem,
              threshold: 100,
              rewardItems: {goldenApple: 1},
            ),
          ],
        );

        final quest = _buildQuestProfile(
          eventId: eventId,
          questId: questId,
          apCost: 40,
          rates: {
            ptItem: EffectiveDropRate(
              itemId: ptItem,
              itemCategory: 'eventPoint',
              basePerRun: RationalQuantity(100, 1),
              groupsPerRun: DataPresence<RationalQuantity>.present(
                RationalQuantity(1, 1),
              ),
              flatBonusPerStack: 0,
              percentBonus: 0,
              effectivePerRun: RationalQuantity(100, 1),
              flatBonusDisabledMissingGroups: false,
            ),
          },
        );

        final start = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
        );

        // Case A: 0 natural AP + 0 spendable apples -> CANNOT borrow the Run-1
        // golden apple return to start Run 1!
        final blocked = EventRewardEngine.simulateCashflow(
          EventCashflowInput(
            initialState: start,
            event: event,
            startingNaturalAp: 0,
            startingSpendableApples: const {},
            appleApValues: AppleApValues(maxAp: 140),
            steps: [CashflowStepPlan(questProfile: quest, requestedRuns: 3)],
          ),
        );
        expect(blocked.completedRuns, 0);
        expect(blocked.stoppedDueToInsufficientAp, isTrue);
        expect(blocked.totalApSpent, 0);
        expect(blocked.returnedApples[AppleKind.golden], 0);
        expect(blocked.isApConserved, isTrue);
        expect(blocked.areApplesConserved, isTrue);

        // Case B: 40 natural AP + 0 starting apples -> Run 1 runs on 40 AP,
        // earns 100 pts, claims 1 Golden Apple (+140 AP) AFTER Run 1, which
        // funds Runs 2, 3, 4 (120 AP spent, 20 AP left); Run 5 stops cleanly!
        final replay = EventRewardEngine.simulateCashflow(
          EventCashflowInput(
            initialState: start,
            event: event,
            startingNaturalAp: 40,
            startingSpendableApples: const {},
            appleApValues: AppleApValues(maxAp: 140),
            steps: [CashflowStepPlan(questProfile: quest, requestedRuns: 5)],
          ),
        );
        expect(replay.completedRuns, 4);
        expect(replay.requestedRuns, 5);
        expect(replay.stoppedDueToInsufficientAp, isTrue);
        expect(replay.startingNaturalAp, 40);
        expect(replay.grossApFromApples, 140);
        expect(replay.totalApSpent, 160);
        expect(replay.endingAp, 20);
        expect(replay.grossApplesSpent[AppleKind.golden], 1);
        expect(replay.returnedApples[AppleKind.golden], 1);
        expect(replay.netApplesConsumed[AppleKind.golden], 0);
        expect(replay.endingApples[AppleKind.golden], 0);
        expect(replay.isApConserved, isTrue);
        expect(replay.areApplesConserved, isTrue);

        // Fractional carry replay invariant: 3x applyRuns(1) == applyRuns(3).
        final fracItem = DecimalId('6501');
        final fracQuest = _buildQuestProfile(
          eventId: eventId,
          questId: DecimalId('910102'),
          apCost: 40,
          rates: {
            fracItem: EffectiveDropRate(
              itemId: fracItem,
              itemCategory: 'material',
              basePerRun: RationalQuantity(2, 3),
              groupsPerRun: const DataPresence<RationalQuantity>.missing(),
              flatBonusPerStack: 0,
              percentBonus: 0,
              effectivePerRun: RationalQuantity(2, 3),
              flatBonusDisabledMissingGroups: false,
            ),
          },
        );
        var stepped = start;
        for (var i = 0; i < 3; i++) {
          stepped = EventRewardEngine.applyRuns(
            state: stepped,
            event: event,
            profile: fracQuest,
            runs: 1,
          );
        }
        final batched = EventRewardEngine.applyRuns(
          state: start,
          event: event,
          profile: fracQuest,
          runs: 3,
        );
        expect(stepped.predictedDirectDropItems[fracItem], 2);
        expect(batched.predictedDirectDropItems[fracItem], 2);
        expect(stepped.fractionalDirectDropCarry, isEmpty);
      },
    );
  });
}
