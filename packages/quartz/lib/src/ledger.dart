// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'calendar.dart';

/// Strict integer currency buckets (`03-MODULES.md` § P3.03 item 1).
///
/// Free SQ, Paid SQ, Summon Tickets, SQ Fragments, and integer apple stocks are
/// NEVER merged into floating-point equivalents or silently substituted.
enum QuartzCurrency {
  freeStone('free_stone', '免费圣晶石'),
  paidStone('paid_stone', '付费圣晶石'),
  summonTicket('summon_ticket', '呼符'),
  saintQuartzFragment('sq_fragment', '圣晶片'),
  goldApple('gold_apple', '黄金果实'),
  silverApple('silver_apple', '白银果实'),
  bronzeApple('bronze_apple', '赤铜果实');

  const QuartzCurrency(this.code, this.label);

  final String code;
  final String label;

  static QuartzCurrency fromCode(String code) {
    for (final QuartzCurrency c in values) {
      if (c.code == code) {
        return c;
      }
    }
    return QuartzCurrency.freeStone;
  }
}

/// Four toggleable evidence layers (`03-MODULES.md` § P3.03 item 2).
enum LedgerEvidenceLayer {
  snapshot('snapshot', '已到账快照'),
  confirmedSchedule('confirmed_schedule', '已确认日程'),
  conditionalBondOrEvent('conditional_bond_or_event', '条件达成'),
  personalAssumption('personal_assumption', '个人假设');

  const LedgerEvidenceLayer(this.code, this.label);

  final String code;
  final String label;

  static LedgerEvidenceLayer fromCode(String code) {
    for (final LedgerEvidenceLayer l in values) {
      if (l.code == code) {
        return l;
      }
    }
    return LedgerEvidenceLayer.personalAssumption;
  }
}

/// Lifecycle state of one ledger entry inside a projection scenario.
enum LedgerEntryStatus {
  active('active', '计入预算'),
  potentialOnly('potential_only', '仅潜力（不计入预算）'),
  invalidatedBySnapshot('invalidated_by_snapshot', '快照已过线作废'),
  duplicateSuppressed('duplicate_suppressed', '重复来源已归并');

  const LedgerEntryStatus(this.code, this.label);

  final String code;
  final String label;
}

/// Snapshot-anchored integer inventory separating every currency strictly.
final class QuartzInventory {
  QuartzInventory({
    this.freeStone = 0,
    this.paidStone = 0,
    this.summonTicket = 0,
    this.saintQuartzFragments = 0,
    this.goldApples = 0,
    this.silverApples = 0,
    this.bronzeApples = 0,
  }) {
    if (freeStone < 0 ||
        paidStone < 0 ||
        summonTicket < 0 ||
        saintQuartzFragments < 0 ||
        goldApples < 0 ||
        silverApples < 0 ||
        bronzeApples < 0) {
      throw const FormatException('QuartzInventory balances must be >= 0');
    }
  }

  final int freeStone;
  final int paidStone;
  final int summonTicket;
  final int saintQuartzFragments;
  final int goldApples;
  final int silverApples;
  final int bronzeApples;

  /// Whole free SQ obtainable if fragments are explicitly exchanged (7 -> 1).
  int get exchangeableFragmentStone => saintQuartzFragments ~/ 7;

  int balanceOf(QuartzCurrency currency) => switch (currency) {
        QuartzCurrency.freeStone => freeStone,
        QuartzCurrency.paidStone => paidStone,
        QuartzCurrency.summonTicket => summonTicket,
        QuartzCurrency.saintQuartzFragment => saintQuartzFragments,
        QuartzCurrency.goldApple => goldApples,
        QuartzCurrency.silverApple => silverApples,
        QuartzCurrency.bronzeApple => bronzeApples,
      };

  QuartzInventory copyWith({
    int? freeStone,
    int? paidStone,
    int? summonTicket,
    int? saintQuartzFragments,
    int? goldApples,
    int? silverApples,
    int? bronzeApples,
  }) =>
      QuartzInventory(
        freeStone: freeStone ?? this.freeStone,
        paidStone: paidStone ?? this.paidStone,
        summonTicket: summonTicket ?? this.summonTicket,
        saintQuartzFragments: saintQuartzFragments ?? this.saintQuartzFragments,
        goldApples: goldApples ?? this.goldApples,
        silverApples: silverApples ?? this.silverApples,
        bronzeApples: bronzeApples ?? this.bronzeApples,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'freeStone': freeStone,
        'paidStone': paidStone,
        'summonTicket': summonTicket,
        'saintQuartzFragments': saintQuartzFragments,
        'goldApples': goldApples,
        'silverApples': silverApples,
        'bronzeApples': bronzeApples,
      };

  factory QuartzInventory.fromJson(Map<String, Object?> json) => QuartzInventory(
        freeStone: (json['freeStone'] as num?)?.toInt() ?? 0,
        paidStone: (json['paidStone'] as num?)?.toInt() ?? 0,
        summonTicket: (json['summonTicket'] as num?)?.toInt() ?? 0,
        saintQuartzFragments:
            (json['saintQuartzFragments'] as num?)?.toInt() ?? 0,
        goldApples: (json['goldApples'] as num?)?.toInt() ?? 0,
        silverApples: (json['silverApples'] as num?)?.toInt() ?? 0,
        bronzeApples: (json['bronzeApples'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QuartzInventory &&
          other.freeStone == freeStone &&
          other.paidStone == paidStone &&
          other.summonTicket == summonTicket &&
          other.saintQuartzFragments == saintQuartzFragments &&
          other.goldApples == goldApples &&
          other.silverApples == silverApples &&
          other.bronzeApples == bronzeApples;

  @override
  int get hashCode => Object.hash(
        freeStone,
        paidStone,
        summonTicket,
        saintQuartzFragments,
        goldApples,
        silverApples,
        bronzeApples,
      );
}

/// Toggle switches controlling which evidence layers aggregate into banner
/// budgets (`snapshot` is always the baseline).
final class LedgerLayerToggles {
  const LedgerLayerToggles({
    this.includeConfirmedSchedule = true,
    this.includeConditionalBondOrEvent = true,
    this.includePersonalAssumption = false,
  });

  final bool includeConfirmedSchedule;
  final bool includeConditionalBondOrEvent;
  final bool includePersonalAssumption;

  bool isEnabled(LedgerEvidenceLayer layer) => switch (layer) {
        LedgerEvidenceLayer.snapshot => true,
        LedgerEvidenceLayer.confirmedSchedule => includeConfirmedSchedule,
        LedgerEvidenceLayer.conditionalBondOrEvent =>
          includeConditionalBondOrEvent,
        LedgerEvidenceLayer.personalAssumption => includePersonalAssumption,
      };

  LedgerLayerToggles copyWith({
    bool? includeConfirmedSchedule,
    bool? includeConditionalBondOrEvent,
    bool? includePersonalAssumption,
  }) =>
      LedgerLayerToggles(
        includeConfirmedSchedule:
            includeConfirmedSchedule ?? this.includeConfirmedSchedule,
        includeConditionalBondOrEvent:
            includeConditionalBondOrEvent ?? this.includeConditionalBondOrEvent,
        includePersonalAssumption:
            includePersonalAssumption ?? this.includePersonalAssumption,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'includeConfirmedSchedule': includeConfirmedSchedule,
        'includeConditionalBondOrEvent': includeConditionalBondOrEvent,
        'includePersonalAssumption': includePersonalAssumption,
      };

  factory LedgerLayerToggles.fromJson(Map<String, Object?> json) =>
      LedgerLayerToggles(
        includeConfirmedSchedule:
            json['includeConfirmedSchedule'] as bool? ?? true,
        includeConditionalBondOrEvent:
            json['includeConditionalBondOrEvent'] as bool? ?? true,
        includePersonalAssumption:
            json['includePersonalAssumption'] as bool? ?? false,
      );
}

/// Single atomic income entry inside [QuartzLedger] (`03-MODULES.md` § P3.03 item 2).
///
/// Keyed globally by [sourceKey] (canonical `rewardId`, e.g. `bond/702/6`,
/// `cn/9001/shop/1/1`, `cn/9001/box/1/sq/1`, `cn/daily_login/2026-07-02`) so
/// cross-module merges and snapshot refreshes NEVER double-count one source.
final class LedgerEntry {
  LedgerEntry({
    required this.sourceKey,
    required this.availableAtUtc,
    required this.currency,
    required this.quantity,
    required this.evidenceLayer,
    required this.status,
    required this.accountKey,
    required this.scenarioId,
    required this.label,
    this.dateSource = ScheduleDateSource.confirmedOfficial,
    this.sameSecondUnknownOrder = false,
    this.note,
  }) {
    if (sourceKey.trim().isEmpty) {
      throw const FormatException('sourceKey must not be empty');
    }
    if (!availableAtUtc.isUtc) {
      throw const FormatException('availableAtUtc must be UTC');
    }
    if (quantity < 0) {
      throw RangeError.value(quantity, 'quantity', 'must be >= 0');
    }
    if (scenarioId.trim().isEmpty) {
      throw const FormatException('scenarioId must not be empty');
    }
  }

  final String sourceKey;
  final DateTime availableAtUtc;
  final QuartzCurrency currency;
  final int quantity;
  final LedgerEvidenceLayer evidenceLayer;
  final LedgerEntryStatus status;
  final AccountKey accountKey;
  final String scenarioId;
  final String label;
  final ScheduleDateSource dateSource;

  /// When true and `availableAtUtc == banner.spendAtUtc`, the exact causal
  /// order within that same second is unknown so the entry is withheld as
  /// potential for that banner and rolls safely into subsequent banners.
  final bool sameSecondUnknownOrder;
  final String? note;

  LedgerEntry withStatus(LedgerEntryStatus nextStatus, {String? note}) =>
      LedgerEntry(
        sourceKey: sourceKey,
        availableAtUtc: availableAtUtc,
        currency: currency,
        quantity: quantity,
        evidenceLayer: evidenceLayer,
        status: nextStatus,
        accountKey: accountKey,
        scenarioId: scenarioId,
        label: label,
        dateSource: dateSource,
        sameSecondUnknownOrder: sameSecondUnknownOrder,
        note: note ?? this.note,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'sourceKey': sourceKey,
        'availableAtUtc': availableAtUtc.toIso8601String(),
        'currency': currency.code,
        'quantity': quantity,
        'evidenceLayer': evidenceLayer.code,
        'status': status.code,
        'accountKey': accountKey.value,
        'scenarioId': scenarioId,
        'label': label,
        'dateSource': dateSource.code,
        'sameSecondUnknownOrder': sameSecondUnknownOrder,
        if (note != null) 'note': note,
      };

  factory LedgerEntry.fromJson(Map<String, Object?> json) => LedgerEntry(
        sourceKey: json['sourceKey']! as String,
        availableAtUtc:
            DateTime.parse(json['availableAtUtc']! as String).toUtc(),
        currency: QuartzCurrency.fromCode(json['currency']! as String),
        quantity: (json['quantity']! as num).toInt(),
        evidenceLayer:
            LedgerEvidenceLayer.fromCode(json['evidenceLayer']! as String),
        status: LedgerEntryStatus.values.firstWhere(
          (LedgerEntryStatus s) => s.code == json['status'],
          orElse: () => LedgerEntryStatus.active,
        ),
        accountKey: AccountKey(json['accountKey']! as String),
        scenarioId: json['scenarioId']! as String,
        label: json['label'] as String? ?? json['sourceKey']! as String,
        dateSource: ScheduleDateSource.fromCode(
          json['dateSource'] as String? ?? 'manual_user_plan',
        ),
        sameSecondUnknownOrder:
            json['sameSecondUnknownOrder'] as bool? ?? false,
        note: json['note'] as String?,
      );
}

/// Optional recurring login/mission/shop parameters anchored to a snapshot.
final class RecurringScheduleConfig {
  const RecurringScheduleConfig({
    this.includeDailyLoginCycle = true,
    this.includeTotalLoginMilestones = true,
    this.includeWeeklyMissions = true,
    this.includeMonthlyShopTickets = true,
    this.currentConsecutiveLoginDay,
    this.currentTotalLoginDays,
  });

  final bool includeDailyLoginCycle;
  final bool includeTotalLoginMilestones;
  final bool includeWeeklyMissions;
  final bool includeMonthlyShopTickets;

  /// Position `0..6` in the 7-day weekly login cycle as of the snapshot, or
  /// `null` when the snapshot did not provide a login count.
  final int? currentConsecutiveLoginDay;

  /// Total cumulative login days recorded in the snapshot, or `null` when the
  /// snapshot did not provide a login count.
  final int? currentTotalLoginDays;
}

/// Deduplicated, chronologically ordered quartz income ledger built strictly
/// AFTER one Layer-2 snapshot without mutating the real account snapshot.
final class QuartzLedger {
  QuartzLedger({
    required this.accountKey,
    required this.region,
    required this.scenarioId,
    required this.snapshotId,
    required this.snapshotAtUtc,
    required this.startingInventory,
    required List<LedgerEntry> entries,
    required List<LedgerEntry> suppressedDuplicates,
  })  : entries = List<LedgerEntry>.unmodifiable(entries),
        suppressedDuplicates =
            List<LedgerEntry>.unmodifiable(suppressedDuplicates) {
    if (!snapshotAtUtc.isUtc) {
      throw const FormatException('snapshotAtUtc must be UTC');
    }
  }

  final AccountKey accountKey;
  final Region region;
  final String scenarioId;
  final String snapshotId;
  final DateTime snapshotAtUtc;

  /// Real snapshot baseline ONLY (never inflated by predicted/conditional SQ!).
  final QuartzInventory startingInventory;

  /// Deduplicated entries ordered chronologically by `(availableAtUtc, sourceKey)`.
  final List<LedgerEntry> entries;

  /// Entries dropped because their global `sourceKey` (`rewardId`) already
  /// appeared earlier in the ledger merge.
  final List<LedgerEntry> suppressedDuplicates;

  /// Expands post-snapshot recurring server-time rewards and merges them with
  /// [externalEntries] (event shop/box/mission, bond rewards, manual items)
  /// under strict global `sourceKey` deduplication and snapshot-claim invalidation.
  factory QuartzLedger.build({
    required AccountKey accountKey,
    required Region region,
    required String scenarioId,
    required String snapshotId,
    required DateTime snapshotAtUtc,
    required QuartzInventory startingInventory,
    DateTime? recurringThroughUtc,
    RecurringScheduleConfig? recurringConfig,
    List<LedgerEntry> externalEntries = const <LedgerEntry>[],
    Set<String> alreadyClaimedRewardIds = const <String>{},
  }) {
    if (!snapshotAtUtc.isUtc) {
      throw const FormatException('snapshotAtUtc must be UTC');
    }

    final List<LedgerEntry> raw = <LedgerEntry>[];

    // 1. Expand server-time recurring rewards strictly AFTER snapshotAtUtc.
    if (recurringConfig != null &&
        recurringThroughUtc != null &&
        recurringThroughUtc.isAfter(snapshotAtUtc)) {
      if (recurringConfig.includeDailyLoginCycle ||
          recurringConfig.includeTotalLoginMilestones) {
        final List<({ServerDate gameDay, DateTime rolloverUtc})> days =
            RegionCalendar.enumerateDailyLoginRollovers(
          region,
          afterUtc: snapshotAtUtc,
          throughUtc: recurringThroughUtc,
        );
        int? streak = recurringConfig.currentConsecutiveLoginDay;
        int? totalDays = recurringConfig.currentTotalLoginDays;
        for (final ({ServerDate gameDay, DateTime rolloverUtc}) d in days) {
          if (streak != null) {
            streak = (streak % 7) + 1;
          }
          if (totalDays != null) {
            totalDays += 1;
          }

          // Missing login counts are unknown, not zero: omit only the rewards
          // that depend on the missing count and keep unrelated schedules.
          if (recurringConfig.includeDailyLoginCycle && streak != null) {
            if (streak == 2 || streak == 4) {
              raw.add(
                LedgerEntry(
                  sourceKey: '${region.code}/daily_login/${d.gameDay.isoDate}',
                  availableAtUtc: d.rolloverUtc,
                  currency: QuartzCurrency.freeStone,
                  quantity: 1,
                  evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
                  status: LedgerEntryStatus.active,
                  accountKey: accountKey,
                  scenarioId: scenarioId,
                  label: '连续登录第 $streak 天 (${d.gameDay.isoDate})',
                  dateSource: ScheduleDateSource.recurringStandard,
                ),
              );
            } else if (streak == 6) {
              raw.add(
                LedgerEntry(
                  sourceKey: '${region.code}/daily_login/${d.gameDay.isoDate}',
                  availableAtUtc: d.rolloverUtc,
                  currency: QuartzCurrency.freeStone,
                  quantity: 2,
                  evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
                  status: LedgerEntryStatus.active,
                  accountKey: accountKey,
                  scenarioId: scenarioId,
                  label: '连续登录第 6 天 (${d.gameDay.isoDate})',
                  dateSource: ScheduleDateSource.recurringStandard,
                ),
              );
            } else if (streak == 7) {
              raw.add(
                LedgerEntry(
                  sourceKey:
                      '${region.code}/daily_login_ticket/${d.gameDay.isoDate}',
                  availableAtUtc: d.rolloverUtc,
                  currency: QuartzCurrency.summonTicket,
                  quantity: 1,
                  evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
                  status: LedgerEntryStatus.active,
                  accountKey: accountKey,
                  scenarioId: scenarioId,
                  label: '连续登录第 7 天呼符 (${d.gameDay.isoDate})',
                  dateSource: ScheduleDateSource.recurringStandard,
                ),
              );
            }
          }

          if (recurringConfig.includeTotalLoginMilestones &&
              totalDays != null &&
              totalDays >= 100 &&
              totalDays % 50 == 0) {
            raw.add(
              LedgerEntry(
                sourceKey: '${region.code}/total_login/$totalDays',
                availableAtUtc: d.rolloverUtc,
                currency: QuartzCurrency.freeStone,
                quantity: 30,
                evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
                status: LedgerEntryStatus.active,
                accountKey: accountKey,
                scenarioId: scenarioId,
                label: '累计登录 $totalDays 天奖励',
                dateSource: ScheduleDateSource.recurringStandard,
              ),
            );
          }
        }
      }

      if (recurringConfig.includeWeeklyMissions) {
        final List<({ServerDate weekDate, DateTime rolloverUtc})> weeks =
            RegionCalendar.enumerateWeeklyMissionRollovers(
          region,
          afterUtc: snapshotAtUtc,
          throughUtc: recurringThroughUtc,
        );
        for (final ({ServerDate weekDate, DateTime rolloverUtc}) w in weeks) {
          raw.add(
            LedgerEntry(
              sourceKey: '${region.code}/weekly_mission/${w.weekDate.isoDate}',
              availableAtUtc: w.rolloverUtc,
              currency: QuartzCurrency.freeStone,
              quantity: 3,
              evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
              status: LedgerEntryStatus.active,
              accountKey: accountKey,
              scenarioId: scenarioId,
              label: '周常御主任务 (${w.weekDate.isoDate})',
              dateSource: ScheduleDateSource.recurringStandard,
            ),
          );
        }
      }

      if (recurringConfig.includeMonthlyShopTickets) {
        final List<({ServerDate monthDate, DateTime rolloverUtc})> months =
            RegionCalendar.enumerateMonthlyShopRollovers(
          region,
          afterUtc: snapshotAtUtc,
          throughUtc: recurringThroughUtc,
        );
        for (final ({ServerDate monthDate, DateTime rolloverUtc}) m in months) {
          raw.add(
            LedgerEntry(
              sourceKey:
                  '${region.code}/monthly_shop_tickets/${m.monthDate.isoDate}',
              availableAtUtc: m.rolloverUtc,
              currency: QuartzCurrency.summonTicket,
              quantity: 5,
              evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
              status: LedgerEntryStatus.active,
              accountKey: accountKey,
              scenarioId: scenarioId,
              label: '达芬奇商店月常呼符 (${m.monthDate.year}-${m.monthDate.month.toString().padLeft(2, '0')})',
              dateSource: ScheduleDateSource.recurringStandard,
            ),
          );
        }
      }
    }

    // 2. Append external entries (scoped strictly to this accountKey).
    for (final LedgerEntry e in externalEntries) {
      if (e.accountKey != accountKey) {
        throw ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '账本条目账号 ${e.accountKey.value} 与当前账号 ${accountKey.value} 不一致。',
          causeCode: 'quartz.account_mismatch',
        );
      }
      raw.add(e);
    }

    // 3. Global sourceKey deduplication & already-claimed snapshot invalidation.
    final Set<String> seenKeys = <String>{};
    final List<LedgerEntry> deduped = <LedgerEntry>[];
    final List<LedgerEntry> duplicates = <LedgerEntry>[];

    for (final LedgerEntry entry in raw) {
      if (!seenKeys.add(entry.sourceKey)) {
        duplicates.add(
          entry.withStatus(
            LedgerEntryStatus.duplicateSuppressed,
            note: '重复奖励键 ${entry.sourceKey} 已归并',
          ),
        );
        continue;
      }

      if (alreadyClaimedRewardIds.contains(entry.sourceKey)) {
        deduped.add(
          entry.withStatus(
            LedgerEntryStatus.invalidatedBySnapshot,
            note: '最新快照或已确认记录已包含 ${entry.sourceKey}，不重复入账',
          ),
        );
        continue;
      }

      deduped.add(entry);
    }

    deduped.sort((LedgerEntry a, LedgerEntry b) {
      final int t = a.availableAtUtc.compareTo(b.availableAtUtc);
      if (t != 0) return t;
      return a.sourceKey.compareTo(b.sourceKey);
    });

    return QuartzLedger(
      accountKey: accountKey,
      region: region,
      scenarioId: scenarioId,
      snapshotId: snapshotId,
      snapshotAtUtc: snapshotAtUtc,
      startingInventory: startingInventory,
      entries: deduped,
      suppressedDuplicates: duplicates,
    );
  }
}
