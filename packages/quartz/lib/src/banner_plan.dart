// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'calendar.dart';
import 'ledger.dart';

/// User-configured summon banner budget scheduled in UTC (`03-MODULES.md` § P3.03 item 4).
final class BannerBudgetPlan {
  BannerBudgetPlan({
    required this.bannerId,
    required this.name,
    required this.region,
    required this.spendAtUtc,
    this.userOrder = 0,
    this.dateSource = ScheduleDateSource.confirmedOfficial,
    this.plannedFreeStone = 0,
    this.plannedPaidStone = 0,
    this.plannedTickets = 0,
    this.paidOnly = false,
    this.note,
  }) {
    if (bannerId.trim().isEmpty) {
      throw const FormatException('bannerId must not be empty');
    }
    if (name.trim().isEmpty) {
      throw const FormatException('name must not be empty');
    }
    if (!spendAtUtc.isUtc) {
      throw const FormatException('spendAtUtc must be UTC');
    }
    if (plannedFreeStone < 0 || plannedPaidStone < 0 || plannedTickets < 0) {
      throw const FormatException('Planned banner spend must be >= 0');
    }
    if (paidOnly && (plannedFreeStone > 0 || plannedTickets > 0)) {
      throw const FormatException(
        'Paid-only banners must budget paidStone only (freeStone/tickets forbidden)',
      );
    }
  }

  final String bannerId;
  final String name;
  final Region region;
  final DateTime spendAtUtc;
  final int userOrder;
  final ScheduleDateSource dateSource;
  final int plannedFreeStone;
  final int plannedPaidStone;
  final int plannedTickets;

  /// True for paid-only banners (e.g., GSSR / 福袋) that strictly check
  /// `paidStone` and NEVER substitute `freeStone` or `summonTicket`.
  final bool paidOnly;
  final String? note;

  bool get isFutureSightForecast =>
      dateSource == ScheduleDateSource.estimatedFromJp;

  BannerBudgetPlan copyWith({
    String? name,
    DateTime? spendAtUtc,
    int? userOrder,
    ScheduleDateSource? dateSource,
    int? plannedFreeStone,
    int? plannedPaidStone,
    int? plannedTickets,
    bool? paidOnly,
    String? note,
  }) =>
      BannerBudgetPlan(
        bannerId: bannerId,
        name: name ?? this.name,
        region: region,
        spendAtUtc: spendAtUtc ?? this.spendAtUtc,
        userOrder: userOrder ?? this.userOrder,
        dateSource: dateSource ?? this.dateSource,
        plannedFreeStone: plannedFreeStone ?? this.plannedFreeStone,
        plannedPaidStone: plannedPaidStone ?? this.plannedPaidStone,
        plannedTickets: plannedTickets ?? this.plannedTickets,
        paidOnly: paidOnly ?? this.paidOnly,
        note: note ?? this.note,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'bannerId': bannerId,
        'name': name,
        'region': region.code,
        'spendAtUtc': spendAtUtc.toIso8601String(),
        'userOrder': userOrder,
        'dateSource': dateSource.code,
        'plannedFreeStone': plannedFreeStone,
        'plannedPaidStone': plannedPaidStone,
        'plannedTickets': plannedTickets,
        'paidOnly': paidOnly,
        if (note != null) 'note': note,
      };

  factory BannerBudgetPlan.fromJson(Map<String, Object?> json) =>
      BannerBudgetPlan(
        bannerId: json['bannerId']! as String,
        name: json['name']! as String,
        region: Region.fromCode(json['region']! as String),
        spendAtUtc: DateTime.parse(json['spendAtUtc']! as String).toUtc(),
        userOrder: (json['userOrder'] as num?)?.toInt() ?? 0,
        dateSource: ScheduleDateSource.fromCode(
          json['dateSource'] as String? ?? 'confirmed_official',
        ),
        plannedFreeStone: (json['plannedFreeStone'] as num?)?.toInt() ?? 0,
        plannedPaidStone: (json['plannedPaidStone'] as num?)?.toInt() ?? 0,
        plannedTickets: (json['plannedTickets'] as num?)?.toInt() ?? 0,
        paidOnly: json['paidOnly'] as bool? ?? false,
        note: json['note'] as String?,
      );
}

/// Exact integer settlement breakdown for one currency on one banner.
final class BannerCurrencyLine {
  const BannerCurrencyLine({
    required this.currency,
    required this.opening,
    required this.addedBeforeBanner,
    required this.available,
    required this.plannedSpend,
    required this.executableSpend,
    required this.shortfall,
    required this.closing,
  });

  final QuartzCurrency currency;
  final int opening;
  final int addedBeforeBanner;
  final int available;
  final int plannedSpend;
  final int executableSpend;
  final int shortfall;
  final int closing;
}

/// Chronological settlement outcome for one banner (`03-MODULES.md` § P3.03 item 4).
final class BannerSettlement {
  BannerSettlement({
    required this.banner,
    required this.freeStone,
    required this.paidStone,
    required this.summonTicket,
    required List<LedgerEntry> includedEntries,
    required List<LedgerEntry> potentialOnlyEntries,
    required List<LedgerEntry> invalidatedEntries,
    required this.confirmedOnlyFreeStoneAvailable,
    required this.withConditionalFreeStoneAvailable,
    required this.withForecastFreeStoneAvailable,
  })  : includedEntries = List<LedgerEntry>.unmodifiable(includedEntries),
        potentialOnlyEntries =
            List<LedgerEntry>.unmodifiable(potentialOnlyEntries),
        invalidatedEntries = List<LedgerEntry>.unmodifiable(invalidatedEntries);

  final BannerBudgetPlan banner;
  final BannerCurrencyLine freeStone;
  final BannerCurrencyLine paidStone;
  final BannerCurrencyLine summonTicket;
  final List<LedgerEntry> includedEntries;
  final List<LedgerEntry> potentialOnlyEntries;
  final List<LedgerEntry> invalidatedEntries;

  /// Reference available free SQ under confirmed-only layer (`snapshot + confirmedSchedule`).
  final int confirmedOnlyFreeStoneAvailable;

  /// Reference available free SQ adding `conditionalBondOrEvent`.
  final int withConditionalFreeStoneAvailable;

  /// Reference available free SQ adding `personalAssumption` (full forecast).
  final int withForecastFreeStoneAvailable;

  bool get hasAnyShortfall =>
      freeStone.shortfall > 0 ||
      paidStone.shortfall > 0 ||
      summonTicket.shortfall > 0;
}

/// Complete multi-banner chronological deduction result.
final class BannerTimelineResult {
  BannerTimelineResult({
    required this.ledger,
    required this.toggles,
    required List<BannerSettlement> settlements,
    required this.endingFreeStone,
    required this.endingPaidStone,
    required this.endingTickets,
    required List<LedgerEntry> unassignedFutureEntries,
  })  : settlements = List<BannerSettlement>.unmodifiable(settlements),
        unassignedFutureEntries =
            List<LedgerEntry>.unmodifiable(unassignedFutureEntries);

  final QuartzLedger ledger;
  final LedgerLayerToggles toggles;
  final List<BannerSettlement> settlements;
  final int endingFreeStone;
  final int endingPaidStone;
  final int endingTickets;
  final List<LedgerEntry> unassignedFutureEntries;
}

/// Deterministic chronological multi-banner settlement engine.
///
/// Guarantees:
/// - Banners sort deterministically by `(spendAtUtc, userOrder, bannerId)`.
/// - Free SQ, Paid SQ, and Summon Tickets roll forward strictly separately.
/// - Paid-only banners check `paidStone` ONLY (never substituting `freeStone`).
/// - Unaffordable spend is recorded honestly as `shortfall` without ever
///   borrowing income scheduled after `banner.spendAtUtc`.
/// - Real snapshot balances are never mutated.
final class BannerTimelineEngine {
  const BannerTimelineEngine();

  BannerTimelineResult settle({
    required QuartzLedger ledger,
    required List<BannerBudgetPlan> banners,
    LedgerLayerToggles toggles = const LedgerLayerToggles(),
  }) {
    final List<BannerBudgetPlan> ordered = List<BannerBudgetPlan>.from(banners)
      ..sort((BannerBudgetPlan a, BannerBudgetPlan b) {
        final int t = a.spendAtUtc.compareTo(b.spendAtUtc);
        if (t != 0) return t;
        final int o = a.userOrder.compareTo(b.userOrder);
        if (o != 0) return o;
        return a.bannerId.compareTo(b.bannerId);
      });

    final _PassResult primary = _runPass(
      ledger: ledger,
      orderedBanners: ordered,
      toggles: toggles,
    );
    final _PassResult confirmedOnly = _runPass(
      ledger: ledger,
      orderedBanners: ordered,
      toggles: const LedgerLayerToggles(
        includeConfirmedSchedule: true,
        includeConditionalBondOrEvent: false,
        includePersonalAssumption: false,
      ),
    );
    final _PassResult withConditional = _runPass(
      ledger: ledger,
      orderedBanners: ordered,
      toggles: const LedgerLayerToggles(
        includeConfirmedSchedule: true,
        includeConditionalBondOrEvent: true,
        includePersonalAssumption: false,
      ),
    );
    final _PassResult withForecast = _runPass(
      ledger: ledger,
      orderedBanners: ordered,
      toggles: const LedgerLayerToggles(
        includeConfirmedSchedule: true,
        includeConditionalBondOrEvent: true,
        includePersonalAssumption: true,
      ),
    );

    final List<BannerSettlement> settlements = <BannerSettlement>[
      for (int i = 0; i < primary.rows.length; i++)
        BannerSettlement(
          banner: primary.rows[i].banner,
          freeStone: primary.rows[i].freeStone,
          paidStone: primary.rows[i].paidStone,
          summonTicket: primary.rows[i].summonTicket,
          includedEntries: primary.rows[i].includedEntries,
          potentialOnlyEntries: primary.rows[i].potentialOnlyEntries,
          invalidatedEntries: primary.rows[i].invalidatedEntries,
          confirmedOnlyFreeStoneAvailable:
              confirmedOnly.rows[i].freeStone.available,
          withConditionalFreeStoneAvailable:
              withConditional.rows[i].freeStone.available,
          withForecastFreeStoneAvailable:
              withForecast.rows[i].freeStone.available,
        ),
    ];

    return BannerTimelineResult(
      ledger: ledger,
      toggles: toggles,
      settlements: settlements,
      endingFreeStone: primary.endingFreeStone,
      endingPaidStone: primary.endingPaidStone,
      endingTickets: primary.endingTickets,
      unassignedFutureEntries: primary.unassignedEntries,
    );
  }

  _PassResult _runPass({
    required QuartzLedger ledger,
    required List<BannerBudgetPlan> orderedBanners,
    required LedgerLayerToggles toggles,
  }) {
    int freeBal = ledger.startingInventory.freeStone;
    int paidBal = ledger.startingInventory.paidStone;
    int ticketBal = ledger.startingInventory.summonTicket;

    final Set<String> consumedKeys = <String>{};
    final List<_PassRow> rows = <_PassRow>[];

    for (final BannerBudgetPlan banner in orderedBanners) {
      final int openFree = freeBal;
      final int openPaid = paidBal;
      final int openTickets = ticketBal;

      int addFree = 0;
      int addPaid = 0;
      int addTickets = 0;

      final List<LedgerEntry> included = <LedgerEntry>[];
      final List<LedgerEntry> potential = <LedgerEntry>[];
      final List<LedgerEntry> invalidated = <LedgerEntry>[];

      for (final LedgerEntry entry in ledger.entries) {
        if (consumedKeys.contains(entry.sourceKey)) continue;
        if (entry.availableAtUtc.isAfter(banner.spendAtUtc)) continue;

        // Same-second unknown causal order: withhold as potential for THIS
        // banner, leaving unconsumed so a strictly later banner can use it.
        if (entry.sameSecondUnknownOrder &&
            entry.availableAtUtc.isAtSameMomentAs(banner.spendAtUtc)) {
          potential.add(
            entry.withStatus(
              LedgerEntryStatus.potentialOnly,
              note: '与卡池同秒且先后未确认，保守不计入本池',
            ),
          );
          continue;
        }

        if (entry.status == LedgerEntryStatus.invalidatedBySnapshot) {
          consumedKeys.add(entry.sourceKey);
          invalidated.add(entry);
          continue;
        }

        if (entry.status == LedgerEntryStatus.potentialOnly) {
          consumedKeys.add(entry.sourceKey);
          potential.add(entry);
          continue;
        }

        if (entry.status != LedgerEntryStatus.active) {
          consumedKeys.add(entry.sourceKey);
          continue;
        }

        // Consume strictly in this chronological window; credit only if its
        // evidence layer is currently enabled!
        consumedKeys.add(entry.sourceKey);
        if (!toggles.isEnabled(entry.evidenceLayer)) {
          continue;
        }

        included.add(entry);
        switch (entry.currency) {
          case QuartzCurrency.freeStone:
            addFree += entry.quantity;
            break;
          case QuartzCurrency.paidStone:
            addPaid += entry.quantity;
            break;
          case QuartzCurrency.summonTicket:
            addTickets += entry.quantity;
            break;
          case QuartzCurrency.saintQuartzFragment:
          case QuartzCurrency.goldApple:
          case QuartzCurrency.silverApple:
          case QuartzCurrency.bronzeApple:
            // Kept strictly separate from SQ/ticket summon deductions.
            break;
        }
      }

      final int availFree = openFree + addFree;
      final int availPaid = openPaid + addPaid;
      final int availTickets = openTickets + addTickets;

      // Paid-only banners check paidStone ONLY; freeStone & tickets stay untouched!
      final int planFree = banner.paidOnly ? 0 : banner.plannedFreeStone;
      final int planPaid = banner.plannedPaidStone;
      final int planTickets = banner.paidOnly ? 0 : banner.plannedTickets;

      final int execFree = availFree < planFree ? availFree : planFree;
      final int execPaid = availPaid < planPaid ? availPaid : planPaid;
      final int execTickets =
          availTickets < planTickets ? availTickets : planTickets;

      final int shortFree = planFree - execFree;
      final int shortPaid = planPaid - execPaid;
      final int shortTickets = planTickets - execTickets;

      freeBal = availFree - execFree;
      paidBal = availPaid - execPaid;
      ticketBal = availTickets - execTickets;

      rows.add(
        _PassRow(
          banner: banner,
          freeStone: BannerCurrencyLine(
            currency: QuartzCurrency.freeStone,
            opening: openFree,
            addedBeforeBanner: addFree,
            available: availFree,
            plannedSpend: planFree,
            executableSpend: execFree,
            shortfall: shortFree,
            closing: freeBal,
          ),
          paidStone: BannerCurrencyLine(
            currency: QuartzCurrency.paidStone,
            opening: openPaid,
            addedBeforeBanner: addPaid,
            available: availPaid,
            plannedSpend: planPaid,
            executableSpend: execPaid,
            shortfall: shortPaid,
            closing: paidBal,
          ),
          summonTicket: BannerCurrencyLine(
            currency: QuartzCurrency.summonTicket,
            opening: openTickets,
            addedBeforeBanner: addTickets,
            available: availTickets,
            plannedSpend: planTickets,
            executableSpend: execTickets,
            shortfall: shortTickets,
            closing: ticketBal,
          ),
          includedEntries: included,
          potentialOnlyEntries: potential,
          invalidatedEntries: invalidated,
        ),
      );
    }

    final List<LedgerEntry> unassigned = ledger.entries
        .where((LedgerEntry e) => !consumedKeys.contains(e.sourceKey))
        .toList(growable: false);

    return _PassResult(
      rows: rows,
      endingFreeStone: freeBal,
      endingPaidStone: paidBal,
      endingTickets: ticketBal,
      unassignedEntries: unassigned,
    );
  }
}

final class _PassRow {
  const _PassRow({
    required this.banner,
    required this.freeStone,
    required this.paidStone,
    required this.summonTicket,
    required this.includedEntries,
    required this.potentialOnlyEntries,
    required this.invalidatedEntries,
  });

  final BannerBudgetPlan banner;
  final BannerCurrencyLine freeStone;
  final BannerCurrencyLine paidStone;
  final BannerCurrencyLine summonTicket;
  final List<LedgerEntry> includedEntries;
  final List<LedgerEntry> potentialOnlyEntries;
  final List<LedgerEntry> invalidatedEntries;
}

final class _PassResult {
  const _PassResult({
    required this.rows,
    required this.endingFreeStone,
    required this.endingPaidStone,
    required this.endingTickets,
    required this.unassignedEntries,
  });

  final List<_PassRow> rows;
  final int endingFreeStone;
  final int endingPaidStone;
  final int endingTickets;
  final List<LedgerEntry> unassignedEntries;
}
