// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

/// Per-account Layer-3 persisted quartz banner budgets, layer toggles, custom
/// schedule/assumption entries, and explicitly adopted bond linkage events
/// (`account_plan_revisions`, `plan_id = 'quartz_banner_ledger'`).
///
/// Layer-2 snapshot refreshes NEVER overwrite banner plans or toggles, and
/// CN/JP accounts stay strictly isolated by `AccountKey`.
final class QuartzPlanState {
  QuartzPlanState({
    this.toggles = const LedgerLayerToggles(),
    this.includeRecurringSchedule = false,
    List<BannerBudgetPlan> banners = const <BannerBudgetPlan>[],
    List<LedgerEntry> customEntries = const <LedgerEntry>[],
    List<ProjectedBondRewardEvent> adoptedBondEvents =
        const <ProjectedBondRewardEvent>[],
    this.revision = 0,
  })  : banners = List<BannerBudgetPlan>.unmodifiable(banners),
        customEntries = List<LedgerEntry>.unmodifiable(customEntries),
        adoptedBondEvents =
            List<ProjectedBondRewardEvent>.unmodifiable(adoptedBondEvents);

  static const String planId = 'quartz_banner_ledger';
  static const String ruleVersion = 'p3.03-v1';

  final LedgerLayerToggles toggles;
  final bool includeRecurringSchedule;
  final List<BannerBudgetPlan> banners;
  final List<LedgerEntry> customEntries;
  final List<ProjectedBondRewardEvent> adoptedBondEvents;
  final int revision;

  QuartzPlanState copyWith({
    LedgerLayerToggles? toggles,
    bool? includeRecurringSchedule,
    List<BannerBudgetPlan>? banners,
    List<LedgerEntry>? customEntries,
    List<ProjectedBondRewardEvent>? adoptedBondEvents,
    int? revision,
  }) =>
      QuartzPlanState(
        toggles: toggles ?? this.toggles,
        includeRecurringSchedule:
            includeRecurringSchedule ?? this.includeRecurringSchedule,
        banners: banners ?? this.banners,
        customEntries: customEntries ?? this.customEntries,
        adoptedBondEvents: adoptedBondEvents ?? this.adoptedBondEvents,
        revision: revision ?? this.revision,
      );

  static Map<String, Object?> _encodeBondEvent(ProjectedBondRewardEvent e) =>
      <String, Object?>{
        'rewardId': e.rewardId,
        'bondGroupId': e.bondGroupId.value,
        'svtId': e.svtId.value,
        'targetRank': e.targetRank,
        'requiredPoints': e.requiredPoints,
        'remainingPoints': e.remainingPoints,
        'freeStone': e.freeStone,
        'goldApples': e.goldApples,
        'silverApples': e.silverApples,
        'bronzeApples': e.bronzeApples,
        'servantCoins': e.servantCoins,
        'isConfirmedUnlocked': e.isConfirmedUnlocked,
        if (e.sourceSegmentId != null) 'sourceSegmentId': e.sourceSegmentId,
        if (e.reliableUpperBoundUtc != null)
          'reliableUpperBoundUtc': e.reliableUpperBoundUtc!.toIso8601String(),
      };

  static ProjectedBondRewardEvent _decodeBondEvent(Map<String, Object?> json) =>
      ProjectedBondRewardEvent(
        rewardId: json['rewardId']! as String,
        bondGroupId: DecimalId(json['bondGroupId']! as String),
        svtId: DecimalId(json['svtId']! as String),
        targetRank: (json['targetRank']! as num).toInt(),
        requiredPoints: (json['requiredPoints']! as num).toInt(),
        remainingPoints: (json['remainingPoints']! as num).toInt(),
        freeStone: (json['freeStone']! as num).toInt(),
        goldApples: (json['goldApples'] as num?)?.toInt() ?? 0,
        silverApples: (json['silverApples'] as num?)?.toInt() ?? 0,
        bronzeApples: (json['bronzeApples'] as num?)?.toInt() ?? 0,
        servantCoins: (json['servantCoins'] as num?)?.toInt() ?? 0,
        isConfirmedUnlocked: json['isConfirmedUnlocked'] as bool? ?? false,
        sourceSegmentId: json['sourceSegmentId'] as String?,
        reliableUpperBoundUtc: json['reliableUpperBoundUtc'] is String
            ? DateTime.parse(json['reliableUpperBoundUtc']! as String).toUtc()
            : null,
      );

  String toInputsJson() => jsonEncode(<String, Object?>{
        'toggles': toggles.toJson(),
        'includeRecurringSchedule': includeRecurringSchedule,
        'banners': <Object?>[for (final BannerBudgetPlan b in banners) b.toJson()],
        'customEntries': <Object?>[
          for (final LedgerEntry e in customEntries) e.toJson(),
        ],
        'adoptedBondEvents': <Object?>[
          for (final ProjectedBondRewardEvent ev in adoptedBondEvents)
            _encodeBondEvent(ev),
        ],
      });

  factory QuartzPlanState.fromInputsJson(
    String rawJson, {
    required int revision,
  }) {
    final Object? decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      return QuartzPlanState(revision: revision);
    }
    final Map<String, Object?> map = Map<String, Object?>.from(decoded);
    final Object? rawToggles = map['toggles'];
    final Object? rawBanners = map['banners'];
    final Object? rawEntries = map['customEntries'];
    final Object? rawBondEvents = map['adoptedBondEvents'];

    return QuartzPlanState(
      toggles: rawToggles is Map<Object?, Object?>
          ? LedgerLayerToggles.fromJson(Map<String, Object?>.from(rawToggles))
          : const LedgerLayerToggles(),
      includeRecurringSchedule:
          map['includeRecurringSchedule'] as bool? ?? false,
      banners: rawBanners is List<Object?>
          ? <BannerBudgetPlan>[
              for (final Object? b in rawBanners)
                BannerBudgetPlan.fromJson(
                  Map<String, Object?>.from(b! as Map<Object?, Object?>),
                ),
            ]
          : const <BannerBudgetPlan>[],
      customEntries: rawEntries is List<Object?>
          ? <LedgerEntry>[
              for (final Object? e in rawEntries)
                LedgerEntry.fromJson(
                  Map<String, Object?>.from(e! as Map<Object?, Object?>),
                ),
            ]
          : const <LedgerEntry>[],
      adoptedBondEvents: rawBondEvents is List<Object?>
          ? <ProjectedBondRewardEvent>[
              for (final Object? ev in rawBondEvents)
                _decodeBondEvent(
                  Map<String, Object?>.from(ev! as Map<Object?, Object?>),
                ),
            ]
          : const <ProjectedBondRewardEvent>[],
      revision: revision,
    );
  }
}
