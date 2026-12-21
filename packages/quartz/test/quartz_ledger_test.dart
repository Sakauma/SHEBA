// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';
import 'package:test/test.dart';

void main() {
  final AccountKey cnAccount = AccountKey('cn:10001');
  final AccountKey jpAccount = AccountKey('jp:10001');

  group('RegionCalendar timezone-invariant server rollovers', () {
    test(
      'separates CN UTC+8 04:00 and JP UTC+9 04:00 boundaries regardless of host timezone',
      () {
        // 2026-07-01T19:30:00Z = JP 2026-07-02 04:30 (rolled!), CN 2026-07-02 03:30 (not yet!).
        final DateTime instant = DateTime.utc(2026, 7, 1, 19, 30, 0);
        expect(
          RegionCalendar.gameLoginDay(Region.jp, instant),
          equals(const ServerDate(year: 2026, month: 7, day: 2)),
        );
        expect(
          RegionCalendar.gameLoginDay(Region.cn, instant),
          equals(const ServerDate(year: 2026, month: 7, day: 1)),
        );

        // Next CN rollover is 30 minutes later at 20:00Z; next JP rollover is next day 19:00Z!
        expect(
          RegionCalendar.nextDailyLoginRolloverAfter(Region.cn, instant),
          equals(DateTime.utc(2026, 7, 1, 20, 0, 0)),
        );
        expect(
          RegionCalendar.nextDailyLoginRolloverAfter(Region.jp, instant),
          equals(DateTime.utc(2026, 7, 2, 19, 0, 0)),
        );

        // Weekly Monday 00:00 server rollover:
        // 2026-07-06 is Monday -> JP Monday 00:00 = 2026-07-05T15:00Z; CN Monday 00:00 = 2026-07-05T16:00Z.
        final DateTime sun1530Z = DateTime.utc(2026, 7, 5, 15, 30, 0);
        final DateTime mon1200Z = DateTime.utc(2026, 7, 6, 12, 0, 0);
        expect(
          RegionCalendar.enumerateWeeklyMissionRollovers(
            Region.jp,
            afterUtc: sun1530Z,
            throughUtc: mon1200Z,
          ),
          isEmpty,
          reason: 'JP weekly reset already passed at 15:00Z',
        );
        final List<({ServerDate weekDate, DateTime rolloverUtc})> cnWeeks =
            RegionCalendar.enumerateWeeklyMissionRollovers(
          Region.cn,
          afterUtc: sun1530Z,
          throughUtc: mon1200Z,
        );
        expect(cnWeeks.length, equals(1));
        expect(cnWeeks.first.rolloverUtc, equals(DateTime.utc(2026, 7, 5, 16, 0)));

        // Monthly 1st 00:00 server rollover:
        // 2026-08-01 00:00 -> JP: 2026-07-31T15:00Z; CN: 2026-07-31T16:00Z.
        final DateTime jul31At1530Z = DateTime.utc(2026, 7, 31, 15, 30, 0);
        final DateTime aug02Z = DateTime.utc(2026, 8, 2, 0, 0, 0);
        expect(
          RegionCalendar.enumerateMonthlyShopRollovers(
            Region.jp,
            afterUtc: jul31At1530Z,
            throughUtc: aug02Z,
          ),
          isEmpty,
        );
        final List<({ServerDate monthDate, DateTime rolloverUtc})> cnMonths =
            RegionCalendar.enumerateMonthlyShopRollovers(
          Region.cn,
          afterUtc: jul31At1530Z,
          throughUtc: aug02Z,
        );
        expect(cnMonths.length, equals(1));
        expect(cnMonths.first.rolloverUtc, equals(DateTime.utc(2026, 7, 31, 16, 0)));

        // Future sight projection marks source strictly as estimatedFromJp.
        final projected = RegionCalendar.projectCnFutureSightFromJp(
          DateTime.utc(2025, 8, 10, 9, 0),
        );
        expect(projected.dateSource, equals(ScheduleDateSource.estimatedFromJp));
        expect(projected.estimatedCnUtc, equals(DateTime.utc(2026, 8, 10, 9, 0)));
      },
    );

    test('expands post-snapshot recurring login, weekly mission, and monthly ticket schedules', () {
      // Snapshot at CN 2026-07-31 12:00 (04:00Z). Window through CN 2026-08-07 12:00 (04:00Z):
      // 7 daily login rollovers (Aug 1..7), 1 monthly reset (Aug 1 00:00 CN = Jul 31 16:00Z),
      // 1 weekly Monday reset (Aug 3 00:00 CN = Aug 2 16:00Z).
      final QuartzLedger ledger = QuartzLedger.build(
        accountKey: cnAccount,
        region: Region.cn,
        scenarioId: 'sc-recurring',
        snapshotId: 'snap-rec',
        snapshotAtUtc: DateTime.utc(2026, 7, 31, 4, 0),
        startingInventory: QuartzInventory(freeStone: 10, summonTicket: 0),
        recurringThroughUtc: DateTime.utc(2026, 8, 7, 4, 0),
        recurringConfig: const RecurringScheduleConfig(
          currentConsecutiveLoginDay: 0,
          currentTotalLoginDays: 97, // hits day 100 on Aug 3 -> +30 SQ!
        ),
      );

      final int totalFreeSq = ledger.entries
          .where((e) => e.currency == QuartzCurrency.freeStone)
          .fold<int>(0, (s, e) => s + e.quantity);
      final int totalTickets = ledger.entries
          .where((e) => e.currency == QuartzCurrency.summonTicket)
          .fold<int>(0, (s, e) => s + e.quantity);

      // 7-day cycle: Day2(+1) + Day4(+1) + Day6(+2) = 4 SQ
      // Total login 100 days: +30 SQ
      // Weekly mission (Aug 3): +3 SQ -> total 37 SQ!
      expect(totalFreeSq, equals(37));
      // Day 7 login ticket (+1) + Monthly Da Vinci tickets (+5) = 6 tickets!
      expect(totalTickets, equals(6));
    });

    test('unknown login counts omit only count-dependent recurring rewards', () {
      final QuartzLedger ledger = QuartzLedger.build(
        accountKey: cnAccount,
        region: Region.cn,
        scenarioId: 'sc-unknown-login',
        snapshotId: 'snap-unknown-login',
        snapshotAtUtc: DateTime.utc(2026, 7, 31, 4, 0),
        startingInventory: QuartzInventory(freeStone: 10, summonTicket: 1),
        recurringThroughUtc: DateTime.utc(2026, 8, 7, 4, 0),
        recurringConfig: const RecurringScheduleConfig(),
        externalEntries: <LedgerEntry>[
          LedgerEntry(
            sourceKey: 'cn/campaign/known_7',
            availableAtUtc: DateTime.utc(2026, 8, 2, 0, 0),
            currency: QuartzCurrency.freeStone,
            quantity: 7,
            evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
            status: LedgerEntryStatus.active,
            accountKey: cnAccount,
            scenarioId: 'sc-unknown-login',
            label: '已知确认日程',
          ),
        ],
      );

      final List<String> keys =
          ledger.entries.map((e) => e.sourceKey).toList(growable: false);
      expect(keys.where((k) => k.startsWith('CN/daily_login')), isEmpty);
      expect(keys.where((k) => k.startsWith('CN/total_login/')), isEmpty);
      expect(keys.where((k) => k.startsWith('CN/weekly_mission/')), hasLength(1));
      expect(
        keys.where((k) => k.startsWith('CN/monthly_shop_tickets/')),
        hasLength(1),
      );
      expect(keys, contains('cn/campaign/known_7'));
      expect(ledger.startingInventory.freeStone, 10);
      expect(ledger.startingInventory.summonTicket, 1);
      final int knownFree = ledger.entries
          .where((e) => e.currency == QuartzCurrency.freeStone)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      expect(knownFree, 10); // +7 known campaign +3 weekly mission
      final int knownTickets = ledger.entries
          .where((e) => e.currency == QuartzCurrency.summonTicket)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      expect(knownTickets, 5); // monthly shop only
    });

    test('confirmed zero login counts start the cycle at zero', () {
      final QuartzLedger ledger = QuartzLedger.build(
        accountKey: cnAccount,
        region: Region.cn,
        scenarioId: 'sc-zero-login',
        snapshotId: 'snap-zero-login',
        snapshotAtUtc: DateTime.utc(2026, 7, 31, 4, 0),
        startingInventory: QuartzInventory(freeStone: 10, summonTicket: 0),
        recurringThroughUtc: DateTime.utc(2026, 8, 7, 4, 0),
        recurringConfig: const RecurringScheduleConfig(
          currentConsecutiveLoginDay: 0,
          currentTotalLoginDays: 0,
        ),
      );

      final int dailyFree = ledger.entries
          .where((e) =>
              e.sourceKey.startsWith('CN/daily_login/') &&
              e.currency == QuartzCurrency.freeStone)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      final int dailyTickets = ledger.entries
          .where((e) =>
              e.sourceKey.startsWith('CN/daily_login_ticket/') &&
              e.currency == QuartzCurrency.summonTicket)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      expect(dailyFree, 4);
      expect(dailyTickets, 1);
      expect(
        ledger.entries.where((e) => e.sourceKey.startsWith('CN/total_login/')),
        isEmpty,
      );
    });

    test('confirmed nonzero login counts expand daily and milestone rewards', () {
      final QuartzLedger ledger = QuartzLedger.build(
        accountKey: cnAccount,
        region: Region.cn,
        scenarioId: 'sc-nonzero-login',
        snapshotId: 'snap-nonzero-login',
        snapshotAtUtc: DateTime.utc(2026, 7, 31, 4, 0),
        startingInventory: QuartzInventory(freeStone: 10, summonTicket: 0),
        recurringThroughUtc: DateTime.utc(2026, 8, 7, 4, 0),
        recurringConfig: const RecurringScheduleConfig(
          currentConsecutiveLoginDay: 3,
          currentTotalLoginDays: 99,
        ),
      );

      final int dailyFree = ledger.entries
          .where((e) =>
              e.sourceKey.startsWith('CN/daily_login/') &&
              e.currency == QuartzCurrency.freeStone)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      final int dailyTickets = ledger.entries
          .where((e) =>
              e.sourceKey.startsWith('CN/daily_login_ticket/') &&
              e.currency == QuartzCurrency.summonTicket)
          .fold<int>(0, (sum, e) => sum + e.quantity);
      final List<LedgerEntry> totalMilestones = ledger.entries
          .where((e) => e.sourceKey.startsWith('CN/total_login/'))
          .toList(growable: false);
      expect(dailyFree, 4);
      expect(dailyTickets, 1);
      expect(totalMilestones, hasLength(1));
      expect(totalMilestones.single.sourceKey, 'CN/total_login/100');
      expect(totalMilestones.single.quantity, 30);
    });

    test('a known total login count still yields its milestone when streak is unknown', () {
      final QuartzLedger ledger = QuartzLedger.build(
        accountKey: cnAccount,
        region: Region.cn,
        scenarioId: 'sc-partial-login',
        snapshotId: 'snap-partial-login',
        snapshotAtUtc: DateTime.utc(2026, 7, 31, 4, 0),
        startingInventory: QuartzInventory(freeStone: 10, summonTicket: 0),
        recurringThroughUtc: DateTime.utc(2026, 8, 7, 4, 0),
        recurringConfig: const RecurringScheduleConfig(
          currentTotalLoginDays: 97,
        ),
      );

      expect(
        ledger.entries.where((e) => e.sourceKey.startsWith('CN/daily_login')),
        isEmpty,
      );
      final List<LedgerEntry> totalMilestones = ledger.entries
          .where((e) => e.sourceKey.startsWith('CN/total_login/'))
          .toList(growable: false);
      expect(totalMilestones, hasLength(1));
      expect(totalMilestones.single.quantity, 30);
    });
  });

  group('QuartzLedger, BannerTimelineEngine & P3.03 Acceptance Scenarios', () {
    test(
      'matches exact 03-MODULES P3.03 2-banner scenario (100 SQ + 2 tickets, +3 conditional, +10 confirmed, toggle OFF, and post-snapshot 103 SQ zero double-count)',
      () {
        final DateTime snapAt = DateTime.utc(2026, 7, 1, 0, 0);
        final DateTime bondReadyAt = DateTime.utc(2026, 7, 5, 0, 0);
        final DateTime bannerAAt = DateTime.utc(2026, 7, 10, 12, 0);
        final DateTime bonusAt = DateTime.utc(2026, 7, 15, 0, 0);
        final DateTime bannerBAt = DateTime.utc(2026, 7, 20, 12, 0);

        final BannerBudgetPlan bannerA = BannerBudgetPlan(
          bannerId: 'banner_a',
          name: 'A 池',
          region: Region.cn,
          spendAtUtc: bannerAAt,
          plannedFreeStone: 60,
          plannedTickets: 1,
        );
        final BannerBudgetPlan bannerB = BannerBudgetPlan(
          bannerId: 'banner_b',
          name: 'B 池',
          region: Region.cn,
          spendAtUtc: bannerBAt,
          plannedFreeStone: 60,
        );

        final ProjectedBondRewardEvent bond702Lv6 = ProjectedBondRewardEvent(
          rewardId: 'bond/702/6',
          bondGroupId: DecimalId('702'),
          svtId: DecimalId('702'),
          targetRank: 6,
          requiredPoints: 720,
          remainingPoints: 8,
          freeStone: 3,
          isConfirmedUnlocked: true,
          sourceSegmentId: 'seg_1',
          reliableUpperBoundUtc: bondReadyAt,
        );

        const BondQuartzLinker linker = BondQuartzLinker();
        final List<BondLinkAssessment> linked = linker.projectBondEventsToLedger(
          accountKey: cnAccount,
          scenarioId: 'sc-main',
          fallbackAnchorUtc: snapAt,
          events: <ProjectedBondRewardEvent>[bond702Lv6],
        );

        final LedgerEntry confirmedBonus10 = LedgerEntry(
          sourceKey: 'cn/campaign/summer_bonus_10',
          availableAtUtc: bonusAt,
          currency: QuartzCurrency.freeStone,
          quantity: 10,
          evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
          status: LedgerEntryStatus.active,
          accountKey: cnAccount,
          scenarioId: 'sc-main',
          label: '官方确认签到 10 石',
        );

        final QuartzLedger ledger1 = QuartzLedger.build(
          accountKey: cnAccount,
          region: Region.cn,
          scenarioId: 'sc-main',
          snapshotId: 'snap-1',
          snapshotAtUtc: snapAt,
          startingInventory: QuartzInventory(freeStone: 100, summonTicket: 2),
          externalEntries: <LedgerEntry>[
            linked.single.entry!,
            confirmedBonus10,
          ],
        );

        const BannerTimelineEngine engine = BannerTimelineEngine();

        // 1) Conditional layer ON: A closing = 43 SQ + 1 ticket; B avail = 53, shortfall = 7.
        final BannerTimelineResult withCond = engine.settle(
          ledger: ledger1,
          banners: <BannerBudgetPlan>[bannerB, bannerA], // intentionally unsorted
          toggles: const LedgerLayerToggles(
            includeConfirmedSchedule: true,
            includeConditionalBondOrEvent: true,
            includePersonalAssumption: false,
          ),
        );

        expect(withCond.settlements[0].banner.bannerId, equals('banner_a'));
        expect(withCond.settlements[0].freeStone.opening, equals(100));
        expect(withCond.settlements[0].freeStone.addedBeforeBanner, equals(3));
        expect(withCond.settlements[0].freeStone.available, equals(103));
        expect(withCond.settlements[0].freeStone.executableSpend, equals(60));
        expect(withCond.settlements[0].freeStone.shortfall, equals(0));
        expect(withCond.settlements[0].freeStone.closing, equals(43));
        expect(withCond.settlements[0].summonTicket.closing, equals(1));

        expect(withCond.settlements[1].banner.bannerId, equals('banner_b'));
        expect(withCond.settlements[1].freeStone.opening, equals(43));
        expect(withCond.settlements[1].freeStone.addedBeforeBanner, equals(10));
        expect(withCond.settlements[1].freeStone.available, equals(53));
        expect(withCond.settlements[1].freeStone.executableSpend, equals(53));
        expect(withCond.settlements[1].freeStone.shortfall, equals(7));
        expect(withCond.settlements[1].freeStone.closing, equals(0));

        // 2) Conditional layer OFF: B available = 50, shortfall = 10!
        final BannerTimelineResult withoutCond = engine.settle(
          ledger: ledger1,
          banners: <BannerBudgetPlan>[bannerA, bannerB],
          toggles: const LedgerLayerToggles(
            includeConfirmedSchedule: true,
            includeConditionalBondOrEvent: false,
            includePersonalAssumption: false,
          ),
        );
        expect(withoutCond.settlements[0].freeStone.closing, equals(40));
        expect(withoutCond.settlements[1].freeStone.available, equals(50));
        expect(withoutCond.settlements[1].freeStone.shortfall, equals(10));

        // 3) New snapshot arrives with 103 free SQ AND 702 already crossed Lv6 ->
        //    old conditional +3 entry MUST be invalidated (available == 103, NOT 106!).
        final List<BondLinkAssessment> relinkedAfterSnap =
            linker.projectBondEventsToLedger(
          accountKey: cnAccount,
          scenarioId: 'sc-main',
          fallbackAnchorUtc: DateTime.utc(2026, 7, 6, 0, 0),
          events: <ProjectedBondRewardEvent>[bond702Lv6],
          currentRankByGroup: <DecimalId, int>{DecimalId('702'): 6},
          currentPointsByGroup: <DecimalId, int>{DecimalId('702'): 724},
        );
        expect(
          relinkedAfterSnap.single.classification,
          equals(BondLinkClassification.invalidatedAlreadyCrossed),
        );
        expect(
          relinkedAfterSnap.single.entry!.status,
          equals(LedgerEntryStatus.invalidatedBySnapshot),
        );

        final QuartzLedger ledgerAfterSnap = QuartzLedger.build(
          accountKey: cnAccount,
          region: Region.cn,
          scenarioId: 'sc-main',
          snapshotId: 'snap-2',
          snapshotAtUtc: DateTime.utc(2026, 7, 6, 0, 0),
          startingInventory: QuartzInventory(freeStone: 103, summonTicket: 2),
          externalEntries: <LedgerEntry>[
            relinkedAfterSnap.single.entry!,
            confirmedBonus10,
          ],
        );
        final BannerTimelineResult afterSnap = engine.settle(
          ledger: ledgerAfterSnap,
          banners: <BannerBudgetPlan>[bannerA, bannerB],
        );
        expect(afterSnap.settlements[0].freeStone.available, equals(103));
        expect(afterSnap.settlements[0].freeStone.closing, equals(43));
        expect(afterSnap.settlements[0].invalidatedEntries.length, equals(1));
        expect(afterSnap.settlements[1].freeStone.shortfall, equals(7));
      },
    );

    test(
      'enforces strict currency separation (paid-only banner rejects free SQ), integer apples/fragments, and global rewardId dedup across bond/event/manual layers',
      () {
        final DateTime snapAt = DateTime.utc(2026, 7, 1);
        final QuartzInventory inv = QuartzInventory(
          freeStone: 500,
          paidStone: 10,
          summonTicket: 20,
          saintQuartzFragments: 23,
          goldApples: 12,
        );
        expect(inv.exchangeableFragmentStone, equals(3));

        // Paid-only banner cannot accept freeStone or ticket budgets.
        expect(
          () => BannerBudgetPlan(
            bannerId: 'bad_gssr',
            name: '非法福袋',
            region: Region.jp,
            spendAtUtc: DateTime.utc(2026, 8, 1),
            plannedFreeStone: 15,
            paidOnly: true,
          ),
          throwsFormatException,
        );

        final BannerBudgetPlan gssr = BannerBudgetPlan(
          bannerId: 'gssr_2026',
          name: '周年必得福袋',
          region: Region.jp,
          spendAtUtc: DateTime.utc(2026, 8, 1),
          plannedPaidStone: 15,
          paidOnly: true,
        );

        // Global rewardId dedup across event shop, event box, bond, and manual assumption.
        final LedgerEntry eventShop1 = LedgerEntry(
          sourceKey: 'jp/9001/shop/1/1',
          availableAtUtc: DateTime.utc(2026, 7, 10),
          currency: QuartzCurrency.summonTicket,
          quantity: 1,
          evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
          status: LedgerEntryStatus.active,
          accountKey: jpAccount,
          scenarioId: 'sc-jp',
          label: '活动商店呼符',
        );
        final LedgerEntry eventShopDup = LedgerEntry(
          sourceKey: 'jp/9001/shop/1/1',
          availableAtUtc: DateTime.utc(2026, 7, 11),
          currency: QuartzCurrency.summonTicket,
          quantity: 1,
          evidenceLayer: LedgerEvidenceLayer.conditionalBondOrEvent,
          status: LedgerEntryStatus.active,
          accountKey: jpAccount,
          scenarioId: 'sc-jp',
          label: '重复活动商店呼符',
        );
        final LedgerEntry personalPaidTopUp = LedgerEntry(
          sourceKey: 'jp/manual/topup_paid_15',
          availableAtUtc: DateTime.utc(2026, 7, 25),
          currency: QuartzCurrency.paidStone,
          quantity: 15,
          evidenceLayer: LedgerEvidenceLayer.personalAssumption,
          status: LedgerEntryStatus.active,
          accountKey: jpAccount,
          scenarioId: 'sc-jp',
          label: '假设课金 15 付费石',
          dateSource: ScheduleDateSource.manualUserPlan,
        );

        final QuartzLedger ledger = QuartzLedger.build(
          accountKey: jpAccount,
          region: Region.jp,
          scenarioId: 'sc-jp',
          snapshotId: 'snap-jp',
          snapshotAtUtc: snapAt,
          startingInventory: inv,
          externalEntries: <LedgerEntry>[
            eventShop1,
            eventShopDup,
            personalPaidTopUp,
          ],
        );
        expect(ledger.suppressedDuplicates.length, equals(1));
        expect(
          ledger.suppressedDuplicates.single.sourceKey,
          equals('jp/9001/shop/1/1'),
        );

        const BannerTimelineEngine engine = BannerTimelineEngine();
        // With personalAssumption OFF: paidStone = 10 -> shortfall = 5; freeStone stays untouched 500!
        final BannerTimelineResult noPersonal = engine.settle(
          ledger: ledger,
          banners: <BannerBudgetPlan>[gssr],
          toggles: const LedgerLayerToggles(includePersonalAssumption: false),
        );
        expect(noPersonal.settlements.single.paidStone.available, equals(10));
        expect(noPersonal.settlements.single.paidStone.executableSpend, equals(10));
        expect(noPersonal.settlements.single.paidStone.shortfall, equals(5));
        expect(noPersonal.settlements.single.freeStone.closing, equals(500));
        // Duplicate shop ticket counted strictly ONCE (20 + 1 = 21)!
        expect(noPersonal.settlements.single.summonTicket.closing, equals(21));

        // With personalAssumption ON: paidStone = 25 -> shortfall = 0, closing = 10!
        final BannerTimelineResult withPersonal = engine.settle(
          ledger: ledger,
          banners: <BannerBudgetPlan>[gssr],
          toggles: const LedgerLayerToggles(includePersonalAssumption: true),
        );
        expect(withPersonal.settlements.single.paidStone.available, equals(25));
        expect(withPersonal.settlements.single.paidStone.shortfall, equals(0));
        expect(withPersonal.settlements.single.paidStone.closing, equals(10));
      },
    );

    test(
      'handles same-day userOrder tie-breaking, same-second unknown causal order, straddling bond potentialOnly, and reverse BondQuartzTargetRequest explicit adoption without compounding',
      () {
        final DateTime snapAt = DateTime.utc(2026, 7, 1, 0, 0);
        final DateTime sameDayInstant = DateTime.utc(2026, 7, 10, 12, 0);
        final DateTime laterBannerAt = DateTime.utc(2026, 7, 20, 12, 0);

        final BannerBudgetPlan bFirst = BannerBudgetPlan(
          bannerId: 'b_first',
          name: '同日先抽池',
          region: Region.cn,
          spendAtUtc: sameDayInstant,
          userOrder: 1,
          plannedFreeStone: 30,
        );
        final BannerBudgetPlan bSecond = BannerBudgetPlan(
          bannerId: 'b_second',
          name: '同日后抽池',
          region: Region.cn,
          spendAtUtc: sameDayInstant,
          userOrder: 2,
          plannedFreeStone: 30,
        );
        final BannerBudgetPlan bThird = BannerBudgetPlan(
          bannerId: 'b_third',
          name: '后续池',
          region: Region.cn,
          spendAtUtc: laterBannerAt,
          userOrder: 3,
          plannedFreeStone: 30,
        );

        // Straddling bond event (upper bound is AFTER sameDayInstant!) +
        // unbounded bond event + unconfirmed dreamfire event.
        final ProjectedBondRewardEvent straddlingBond = ProjectedBondRewardEvent(
          rewardId: 'bond/701/11',
          bondGroupId: DecimalId('701'),
          svtId: DecimalId('701'),
          targetRank: 11,
          requiredPoints: 240000,
          remainingPoints: 5000,
          freeStone: 30,
          isConfirmedUnlocked: true,
          reliableUpperBoundUtc: DateTime.utc(2026, 7, 12, 0, 0),
        );
        final ProjectedBondRewardEvent unboundedBond = ProjectedBondRewardEvent(
          rewardId: 'bond/702/7',
          bondGroupId: DecimalId('702'),
          svtId: DecimalId('702'),
          targetRank: 7,
          requiredPoints: 45000,
          remainingPoints: 2000,
          freeStone: 3,
          isConfirmedUnlocked: true,
          reliableUpperBoundUtc: null,
        );
        final ProjectedBondRewardEvent unconfirmedDreamfire =
            ProjectedBondRewardEvent(
          rewardId: 'bond/703/11',
          bondGroupId: DecimalId('703'),
          svtId: DecimalId('703'),
          targetRank: 11,
          requiredPoints: 240000,
          remainingPoints: 1000,
          freeStone: 30,
          isConfirmedUnlocked: false,
          reliableUpperBoundUtc: DateTime.utc(2026, 7, 5, 0, 0),
        );

        const BondQuartzLinker linker = BondQuartzLinker();
        expect(
          linker.classifyForBanner(
            event: straddlingBond,
            bannerSpendAtUtc: sameDayInstant,
            segmentStartUtc: DateTime.utc(2026, 7, 8, 0, 0),
          ),
          equals(BondLinkClassification.straddlingPotentialOnly),
        );
        expect(
          linker.classifyForBanner(
            event: unboundedBond,
            bannerSpendAtUtc: sameDayInstant,
          ),
          equals(BondLinkClassification.missingUpperBoundPotentialOnly),
        );
        expect(
          linker.classifyForBanner(
            event: unconfirmedDreamfire,
            bannerSpendAtUtc: sameDayInstant,
          ),
          equals(BondLinkClassification.excludedUnconfirmedUnlock),
        );

        final List<BondLinkAssessment> projected =
            linker.projectBondEventsToLedger(
          accountKey: cnAccount,
          scenarioId: 'sc-straddle',
          fallbackAnchorUtc: snapAt,
          targetBannerSpendAtUtc: sameDayInstant,
          events: <ProjectedBondRewardEvent>[
            straddlingBond,
            unboundedBond,
            unconfirmedDreamfire,
          ],
        );
        // Unconfirmed dreamfire has no ledger entry; straddling & unbounded are potentialOnly!
        expect(projected.where((a) => a.entry != null).length, equals(2));
        for (final BondLinkAssessment a in projected) {
          if (a.entry != null) {
            expect(a.entry!.status, equals(LedgerEntryStatus.potentialOnly));
          }
        }

        // Same-second unknown causal order entry at exact sameDayInstant:
        // withheld from bFirst & bSecond, rolls cleanly into strictly later bThird!
        final LedgerEntry sameSecEntry = LedgerEntry(
          sourceKey: 'cn/event/same_sec_5',
          availableAtUtc: sameDayInstant,
          currency: QuartzCurrency.freeStone,
          quantity: 5,
          evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
          status: LedgerEntryStatus.active,
          accountKey: cnAccount,
          scenarioId: 'sc-straddle',
          label: '同秒顺序未知奖励',
          sameSecondUnknownOrder: true,
        );

        final QuartzLedger ledger = QuartzLedger.build(
          accountKey: cnAccount,
          region: Region.cn,
          scenarioId: 'sc-straddle',
          snapshotId: 'snap-s',
          snapshotAtUtc: snapAt,
          startingInventory: QuartzInventory(freeStone: 40),
          externalEntries: <LedgerEntry>[
            for (final BondLinkAssessment a in projected)
              if (a.entry != null) a.entry!,
            sameSecEntry,
          ],
        );

        const BannerTimelineEngine engine = BannerTimelineEngine();
        final BannerTimelineResult settled = engine.settle(
          ledger: ledger,
          banners: <BannerBudgetPlan>[bSecond, bThird, bFirst],
        );
        expect(
          settled.settlements.map((s) => s.banner.bannerId).toList(),
          equals(<String>['b_first', 'b_second', 'b_third']),
        );
        // bFirst: 40 -> 10 (same-sec +5 withheld!).
        expect(settled.settlements[0].freeStone.available, equals(40));
        expect(settled.settlements[0].freeStone.closing, equals(10));
        // bSecond: 10 -> 0 (shortfall 20, same-sec +5 still withheld!).
        expect(settled.settlements[1].freeStone.available, equals(10));
        expect(settled.settlements[1].freeStone.shortfall, equals(20));
        // bThird: strictly later -> receives same-sec +5 -> available = 5, shortfall = 25!
        expect(settled.settlements[2].freeStone.available, equals(5));
        expect(settled.settlements[2].freeStone.shortfall, equals(25));

        // Reverse BondQuartzTargetRequest for bThird (shortfall 25, deadline laterBannerAt).
        final BondQuartzTargetRequest req = linker.buildTargetRequest(
          accountKey: cnAccount,
          region: Region.cn,
          settlement: settled.settlements[2],
          windowStartUtc: snapAt,
          requestRevision: 1,
        );
        expect(req.bannerId, equals('b_third'));
        expect(req.targetQuartzShortfall, equals(25));
        expect(req.deadlineUtc, equals(laterBannerAt));

        // Adoption MUST fail when userConfirmed == false!
        expect(
          () => linker.adoptBondPlanRevision(
            request: req,
            returnedEvents: <ProjectedBondRewardEvent>[straddlingBond],
            currentRevision: 1,
            userConfirmed: false,
            adoptedAtUtc: DateTime.utc(2026, 7, 2),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'quartz.adoption_requires_confirmation',
            ),
          ),
        );

        // Explicit adoption creates revision 2; rebuilding ledger uses UNCHANGED
        // startingInventory (40 SQ) so adopted +30 SQ never compounds!
        final AdoptedBondPlanRevision adopted = linker.adoptBondPlanRevision(
          request: req,
          returnedEvents: <ProjectedBondRewardEvent>[straddlingBond],
          currentRevision: 1,
          userConfirmed: true,
          adoptedAtUtc: DateTime.utc(2026, 7, 2),
        );
        expect(adopted.revision, equals(2));
        expect(adopted.totalAdoptedFreeStone, equals(30));

        final List<BondLinkAssessment> adoptedLinked =
            linker.projectBondEventsToLedger(
          accountKey: cnAccount,
          scenarioId: 'sc-rev2',
          fallbackAnchorUtc: snapAt,
          events: adopted.adoptedEvents,
        );
        final QuartzLedger rev2Ledger = QuartzLedger.build(
          accountKey: cnAccount,
          region: Region.cn,
          scenarioId: 'sc-rev2',
          snapshotId: 'snap-s',
          snapshotAtUtc: snapAt,
          startingInventory: ledger.startingInventory, // UNCHANGED 40 SQ!
          externalEntries: <LedgerEntry>[
            adoptedLinked.single.entry!,
            sameSecEntry,
          ],
        );
        expect(rev2Ledger.startingInventory.freeStone, equals(40));
        final BannerTimelineResult rev2Settled = engine.settle(
          ledger: rev2Ledger,
          banners: <BannerBudgetPlan>[bFirst, bSecond, bThird],
        );
        // bFirst & bSecond remain untouched (straddlingBond upper bound is Jul 12 > Jul 10!),
        // while bThird (Jul 20) gets +30 + 5 = 35 -> shortfall 0, closing 5!
        expect(rev2Settled.settlements[0].freeStone.available, equals(40));
        expect(rev2Settled.settlements[1].freeStone.available, equals(10));
        expect(rev2Settled.settlements[2].freeStone.available, equals(35));
        expect(rev2Settled.settlements[2].freeStone.shortfall, equals(0));
        expect(rev2Settled.settlements[2].freeStone.closing, equals(5));
      },
    );
  });
}
