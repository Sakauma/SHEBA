// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Bonus calculation mode aligned with Chaldea `QuestBonusPlan`:
/// - [flatPerStack]: `basePerRun + groupsPerRun * k` (disabled when stack
///   counts are missing; never silently treats item count as stack count).
/// - [percentTotal]: `basePerRun * (100 + p) / 100`.
enum DropBonusMode {
  flatPerStack('flat_per_stack', '每堆固定 +k'),
  percentTotal('percent_total', '百分比加成 +p%');

  const DropBonusMode(this.code, this.label);

  final String code;
  final String label;

  static DropBonusMode fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return DropBonusMode.flatPerStack;
  }
}

/// Craft essence or team drop bonus for a specific item.
final class ItemDropBonus {
  ItemDropBonus({
    required this.itemId,
    required this.mode,
    required this.amount,
    this.sourceLabel,
  }) {
    if (amount < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '掉落加成数值不允许为负数（$amount）。',
        causeCode: 'event_drops.negative_bonus',
      );
    }
  }

  final DecimalId itemId;
  final DropBonusMode mode;

  /// `k` for [DropBonusMode.flatPerStack], or `p` (percentage points, e.g. `50`
  /// for `+50%`) for [DropBonusMode.percentTotal].
  final int amount;
  final String? sourceLabel;

  Map<String, Object?> toJson() => {
        'itemId': itemId.value,
        'mode': mode.code,
        'amount': amount,
        'sourceLabel': sourceLabel,
      };

  factory ItemDropBonus.fromJson(Map<String, Object?> json) {
    return ItemDropBonus(
      itemId: DecimalId(json['itemId']! as String),
      mode: DropBonusMode.fromCode(
        (json['mode'] as String?) ?? DropBonusMode.flatPerStack.code,
      ),
      amount: (json['amount'] as num?)?.toInt() ?? 0,
      sourceLabel: json['sourceLabel'] as String?,
    );
  }
}

/// Reversible personal drop correction strictly scoped to an existing
/// Chaldea-recorded quest (NEVER creates synthetic stages or fabricates stats).
final class DropStatOverride {
  DropStatOverride({
    required this.questId,
    required this.itemId,
    required this.originalTotalItems,
    required this.originalTotalGroups,
    required this.originalRuns,
    required this.editedTotalItems,
    required this.editedTotalGroups,
    required this.editedRuns,
    required this.editedAtUtc,
    required this.dataVersion,
    this.unit = 'items_over_runs',
    this.phase,
    this.enemyVersion,
  }) {
    if (originalRuns <= 0 || editedRuns <= 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '掉落统计样本场次必须大于 0。',
        causeCode: 'event_drops.invalid_override_runs',
      );
    }
    if (originalTotalItems < 0 || editedTotalItems < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '掉落统计件数不允许为负数。',
        causeCode: 'event_drops.negative_override_items',
      );
    }
    final editedGroupsVal = editedTotalGroups.valueOrNull;
    if (editedGroupsVal != null && editedGroupsVal < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '掉落统计堆数不允许为负数。',
        causeCode: 'event_drops.negative_override_groups',
      );
    }
    if (!editedAtUtc.isUtc) {
      throw const FormatException('editedAtUtc must be UTC');
    }
  }

  final DecimalId questId;
  final DecimalId itemId;
  final int originalTotalItems;
  final DataPresence<int> originalTotalGroups;
  final int originalRuns;
  final int editedTotalItems;
  final DataPresence<int> editedTotalGroups;
  final int editedRuns;
  final DateTime editedAtUtc;
  final String dataVersion;
  final String unit;
  final int? phase;
  final String? enemyVersion;

  bool appliesTo(CatalogQuest quest) =>
      quest.questId == questId &&
      (phase == null || phase == quest.phase) &&
      (enemyVersion == null || enemyVersion == quest.enemyVersion);

  RationalQuantity get originalBasePerRun =>
      RationalQuantity(originalTotalItems, originalRuns);

  RationalQuantity get editedBasePerRun =>
      RationalQuantity(editedTotalItems, editedRuns);

  DataPresence<RationalQuantity> get editedGroupsPerRun {
    final val = editedTotalGroups.valueOrNull;
    if (val == null) {
      return const DataPresence<RationalQuantity>.missing(
        reason: 'missing_group_stack_count',
      );
    }
    return DataPresence<RationalQuantity>.present(
      RationalQuantity(val, editedRuns),
    );
  }

  Map<String, Object?> toJson() => {
        'questId': questId.value,
        'itemId': itemId.value,
        'originalTotalItems': originalTotalItems,
        'originalTotalGroups': originalTotalGroups.valueOrNull,
        'originalRuns': originalRuns,
        'editedTotalItems': editedTotalItems,
        'editedTotalGroups': editedTotalGroups.valueOrNull,
        'editedRuns': editedRuns,
        'editedAtUtc': editedAtUtc.toUtc().toIso8601String(),
        'dataVersion': dataVersion,
        'unit': unit,
        'phase': phase,
        'enemyVersion': enemyVersion,
      };

  factory DropStatOverride.fromJson(Map<String, Object?> json) {
    final origGroups = (json['originalTotalGroups'] as num?)?.toInt();
    final editGroups = (json['editedTotalGroups'] as num?)?.toInt();
    return DropStatOverride(
      questId: DecimalId(json['questId']! as String),
      itemId: DecimalId(json['itemId']! as String),
      originalTotalItems: (json['originalTotalItems'] as num?)?.toInt() ?? 0,
      originalTotalGroups: origGroups == null
          ? const DataPresence<int>.missing(reason: 'missing_group_stack_count')
          : DataPresence<int>.present(origGroups),
      originalRuns: (json['originalRuns'] as num?)?.toInt() ?? 1,
      editedTotalItems: (json['editedTotalItems'] as num?)?.toInt() ?? 0,
      editedTotalGroups: editGroups == null
          ? const DataPresence<int>.missing(reason: 'missing_group_stack_count')
          : DataPresence<int>.present(editGroups),
      editedRuns: (json['editedRuns'] as num?)?.toInt() ?? 1,
      editedAtUtc: DateTime.parse(json['editedAtUtc']! as String).toUtc(),
      dataVersion: (json['dataVersion'] as String?) ?? 'unknown',
      unit: (json['unit'] as String?) ?? 'items_over_runs',
      phase: (json['phase'] as num?)?.toInt(),
      enemyVersion: json['enemyVersion'] as String?,
    );
  }
}

/// Entry cost and run-limit constraints attached to a [QuestProfile].
final class QuestEntryCap {
  const QuestEntryCap({
    required this.hasNonApEntryCost,
    required this.hasSharedRunCap,
    this.maxRuns,
  });

  final bool hasNonApEntryCost;
  final bool hasSharedRunCap;
  final int? maxRuns;

  bool get isConstrained =>
      hasNonApEntryCost || hasSharedRunCap || maxRuns != null;
}

/// Transparent source provenance for a quest's drop statistics.
final class DropStatProvenance {
  DropStatProvenance({
    required this.source,
    required this.runs,
    required this.isSmallSample,
    required this.dataVersion,
    required this.ruleVersion,
    this.sampleRegion,
    Set<DecimalId> overriddenItemIds = const {},
  }) : overriddenItemIds = Set<DecimalId>.unmodifiable(overriddenItemIds);

  final String source;
  final Region? sampleRegion;
  final int runs;
  final bool isSmallSample;
  final String dataVersion;
  final String ruleVersion;
  final Set<DecimalId> overriddenItemIds;

  bool get hasUserOverrides => overriddenItemIds.isNotEmpty;
}

/// Lossless rational per-run drop profile for one item inside a [QuestProfile].
final class EffectiveDropRate {
  const EffectiveDropRate({
    required this.itemId,
    required this.itemCategory,
    required this.basePerRun,
    required this.groupsPerRun,
    required this.flatBonusPerStack,
    required this.percentBonus,
    required this.effectivePerRun,
    required this.flatBonusDisabledMissingGroups,
    this.missingGroupsReason,
    this.isUserOverridden = false,
    this.originalBasePerRun,
  });

  final DecimalId itemId;
  final String itemCategory;
  final RationalQuantity basePerRun;
  final DataPresence<RationalQuantity> groupsPerRun;
  final int flatBonusPerStack;
  final int percentBonus;
  final RationalQuantity effectivePerRun;
  final bool flatBonusDisabledMissingGroups;
  final String? missingGroupsReason;
  final bool isUserOverridden;
  final RationalQuantity? originalBasePerRun;
}

/// Complete, verified direct-drop profile emitted by P2.03 for P4 consumption.
final class QuestProfile {
  QuestProfile({
    required this.region,
    required this.eventId,
    required this.eventName,
    required this.questId,
    required this.questName,
    required this.phase,
    required this.enemyVersion,
    required this.window,
    required this.apCost,
    required this.entryCap,
    required this.baseBond,
    required this.dropStatProvenance,
    required Map<DecimalId, EffectiveDropRate> effectiveRatesByItem,
    List<String> approvedTemplateIds = const [],
  })  : effectiveRatesByItem = Map<DecimalId, EffectiveDropRate>.unmodifiable(
          effectiveRatesByItem,
        ),
        approvedTemplateIds = List<String>.unmodifiable(approvedTemplateIds);

  final Region region;
  final DecimalId eventId;
  final String eventName;
  final DecimalId questId;
  final String questName;
  final int phase;
  final String enemyVersion;
  final CatalogEventWindow window;
  final int apCost;
  final QuestEntryCap entryCap;
  final int baseBond;
  final DropStatProvenance dropStatProvenance;
  final Map<DecimalId, EffectiveDropRate> effectiveRatesByItem;
  final List<String> approvedTemplateIds;

  /// Unbound quests stay browsable in catalog views, but enter the joint
  /// planner only after user-approved templates are bound.
  bool get isReadyForJointSolver => approvedTemplateIds.isNotEmpty;
}

/// Per-quest catalog inspection row (eligible profile OR explicit exclusion).
final class EventQuestInspection {
  const EventQuestInspection({
    required this.quest,
    this.profile,
    this.exclusionReason,
  });

  final CatalogQuest quest;
  final QuestProfile? profile;
  final EventExclusionReason? exclusionReason;

  bool get isEligible => profile != null && exclusionReason == null;
}

/// Per-event UI & planner inspection view separating farmable vs exchange-only
/// windows and stat-backed vs stat-less events.
final class EventCatalogView {
  EventCatalogView({
    required this.event,
    required this.region,
    required this.isSelected,
    required this.hasAnyValidStats,
    required this.isFarmableAtCheckTime,
    required this.isExchangeOnlyAtCheckTime,
    required this.isFutureSightWithoutStats,
    required List<EventQuestInspection> quests,
    this.window,
    this.exclusionReason,
  }) : quests = List<EventQuestInspection>.unmodifiable(quests);

  final CatalogEvent event;
  final Region region;
  final CatalogEventWindow? window;
  final bool isSelected;
  final bool hasAnyValidStats;
  final bool isFarmableAtCheckTime;
  final bool isExchangeOnlyAtCheckTime;
  final bool isFutureSightWithoutStats;
  final EventExclusionReason? exclusionReason;
  final List<EventQuestInspection> quests;

  /// Only events backed by valid Chaldea drop stats can be checked into solver
  /// candidates (zero synthetic stages).
  bool get canSelectForSolver => hasAnyValidStats;

  List<QuestProfile> get eligibleProfiles => [
        for (final q in quests)
          if (q.profile != null) q.profile!,
      ];
}

/// Complete output of [EventDropEngine.resolve].
final class EventDropResolution {
  EventDropResolution({
    required this.region,
    required this.dataVersion,
    required List<QuestProfile> eligibleQuestProfiles,
    required List<EventCatalogView> eventViews,
    required Map<DecimalId, EventExclusionReason> excludedEvents,
    required Map<DecimalId, EventExclusionReason> excludedQuests,
    Map<String, EventExclusionReason> excludedQuestVariants = const {},
  })  : eligibleQuestProfiles = List<QuestProfile>.unmodifiable(
          eligibleQuestProfiles,
        ),
        eventViews = List<EventCatalogView>.unmodifiable(eventViews),
        excludedEvents =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedEvents),
        excludedQuests =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedQuests),
        excludedQuestVariants =
            Map<String, EventExclusionReason>.unmodifiable(
          excludedQuestVariants,
        );

  factory EventDropResolution.empty({required Region region}) =>
      EventDropResolution(
        region: region,
        dataVersion: null,
        eligibleQuestProfiles: const [],
        eventViews: const [],
        excludedEvents: const {},
        excludedQuests: const {},
        excludedQuestVariants: const {},
      );

  final Region region;
  final String? dataVersion;
  final List<QuestProfile> eligibleQuestProfiles;
  final List<EventCatalogView> eventViews;
  final Map<DecimalId, EventExclusionReason> excludedEvents;
  final Map<DecimalId, EventExclusionReason> excludedQuests;
  final Map<String, EventExclusionReason> excludedQuestVariants;
}

/// Pure offline event-filtering and rational direct-drop profile engine
/// (`03-MODULES.md` § P2.03). Zero network calls, zero AtlasApi fallbacks.
abstract final class EventDropEngine {
  /// Creates a validated, reversible [DropStatOverride] strictly against an
  /// existing Chaldea-recorded quest in [catalog]. Rejects quests without valid
  /// Chaldea stats so overrides can never fabricate synthetic stages.
  static DropStatOverride createOverride({
    required DataCatalog catalog,
    required DecimalId questId,
    required DecimalId itemId,
    required int editedTotalItems,
    required int editedRuns,
    int? phase,
    String? enemyVersion,
    DataPresence<int>? editedTotalGroups,
    DateTime? editedAtUtc,
  }) {
    final matchingVariants = catalog.questVariants
        .where((quest) => quest.questId == questId)
        .toList(growable: false);
    final CatalogQuest? questVariant;
    if (phase != null || enemyVersion != null) {
      questVariant = catalog.findQuestVariant(
        questId: questId,
        phase: phase,
        enemyVersion: enemyVersion,
      );
    } else if (matchingVariants.length == 1) {
      questVariant = matchingVariants.single;
    } else {
      questVariant = null;
    }
    final stat =
        questVariant == null ? null : catalog.dropStatForQuest(questVariant);
    if (stat == null || !stat.hasValidPositiveSamples) {
      final ambiguous = phase == null &&
          enemyVersion == null &&
          matchingVariants.length > 1;
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: ambiguous
            ? '该关卡存在多个阶段，需指定阶段后才能修正掉落。'
            : '该关卡缺少有效 Chaldea 掉落统计，不允许手工建关或覆盖。',
        causeCode: ambiguous
            ? 'event_drops.ambiguous_quest_phase'
            : 'event_drops.cannot_override_unrecorded_quest',
      );
    }
    if (!stat.items.containsKey(itemId)) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '该道具不在 Chaldea 原始掉落表中，不允许新增虚构掉落项。',
        causeCode: 'event_drops.item_not_in_chaldea_stat',
      );
    }
    final originalItems = stat.items[itemId]!;
    final originalGroups = stat.groups[itemId] ??
        const DataPresence<int>.missing(reason: 'missing_group_stack_count');

    return DropStatOverride(
      questId: questId,
      itemId: itemId,
      originalTotalItems: originalItems,
      originalTotalGroups: originalGroups,
      originalRuns: stat.runs,
      editedTotalItems: editedTotalItems,
      editedTotalGroups: editedTotalGroups ?? originalGroups,
      editedRuns: editedRuns,
      editedAtUtc: (editedAtUtc ?? DateTime.now().toUtc()).toUtc(),
      dataVersion: catalog.dataVersion,
      phase: questVariant?.phase,
      enemyVersion: questVariant?.enemyVersion,
    );
  }

  /// Resolves eligible [QuestProfile]s and full per-event inspection views.
  ///
  /// Strictly enforces:
  /// - `eligible = userSelectedEvents ∩ validChaldeaStats(runs > 0, source == 'chaldea') ∩ openFarmingWindow`
  /// - Retains ALL drop categories (materials, event currencies, event points).
  /// - Never silently coerces missing `groups` to `runs` (disables flat `+k`
  ///   bonus with explicit diagnostic instead).
  static EventDropResolution resolve({
    required DataCatalog catalog,
    required Region region,
    required Set<DecimalId> selectedEventIds,
    Set<DecimalId>? selectedQuestIds,
    DateTime? checkFarmingWindowAtUtc,
    Map<DecimalId, List<ItemDropBonus>> bonusesByEventId = const {},
    Map<DecimalId, List<ItemDropBonus>> bonusesByQuestId = const {},
    Map<DecimalId, List<DropStatOverride>> overridesByQuestId = const {},
    Map<DecimalId, List<String>> approvedTemplatesByQuestId = const {},
  }) {
    final eligibility = EventScopeFilter.resolve(
      catalog: catalog,
      region: region,
      selectedEventIds: selectedEventIds,
      selectedQuestIds: selectedQuestIds,
      checkFarmingWindowAtUtc: checkFarmingWindowAtUtc,
    );

    final eligibleByQuestKey = <String, EligibleQuestProfile>{
      for (final eq in eligibility.eligibleQuests) eq.quest.variantKey: eq,
    };

    final allEligibleProfiles = <QuestProfile>[];
    final eventViews = <EventCatalogView>[];

    final sortedEvents = List<CatalogEvent>.of(catalog.eventsById.values)
      ..sort((a, b) => a.eventId.value.compareTo(b.eventId.value));

    for (final event in sortedEvents) {
      final window = event.windowFor(region);
      final isSelected = selectedEventIds.contains(event.eventId);
      final isExchangeOnly = checkFarmingWindowAtUtc != null &&
          window != null &&
          window.isExchangeOnlyAt(checkFarmingWindowAtUtc);
      final isFarmable = window != null &&
          (checkFarmingWindowAtUtc == null ||
              window.isFarmableAt(checkFarmingWindowAtUtc));

      final eventQuests = catalog.questVariants
          .where(
            (q) =>
                q.eventId == event.eventId || event.warIds.contains(q.warId),
          )
          .toList()
        ..sort((a, b) => a.variantKey.compareTo(b.variantKey));

      var hasAnyValidStats = false;
      final inspections = <EventQuestInspection>[];

      for (final quest in eventQuests) {
        final rawStat = catalog.dropStatForQuest(quest);
        final statValid = rawStat != null &&
            rawStat.hasValidPositiveSamples &&
            quest.isRepeatable &&
            (quest.apCost > 0 || quest.hasNonApEntryCost);
        if (statValid) {
          hasAnyValidStats = true;
        }

        final eligibleQuest = eligibleByQuestKey[quest.variantKey];
        if (eligibleQuest != null) {
          final profile = _buildQuestProfile(
            catalog: catalog,
            event: event,
            eligible: eligibleQuest,
            bonuses: [
              ...?bonusesByEventId[event.eventId],
              ...?bonusesByQuestId[quest.questId],
            ],
            overrides: overridesByQuestId[quest.questId] ?? const [],
            approvedTemplateIds:
                approvedTemplatesByQuestId[quest.questId] ?? const [],
          );
          allEligibleProfiles.add(profile);
          inspections.add(EventQuestInspection(quest: quest, profile: profile));
        } else {
          final reason = eligibility.excludedQuestVariants[quest.variantKey] ??
              eligibility.excludedQuests[quest.questId] ??
              eligibility.excludedEvents[event.eventId] ??
              (statValid
                  ? EventExclusionReason.notSelected
                  : EventExclusionReason.noValidChaldeaStats);
          inspections.add(
            EventQuestInspection(quest: quest, exclusionReason: reason),
          );
        }
      }

      final isFutureSightNoStats = !hasAnyValidStats &&
          region == Region.cn &&
          window?.evidenceKind == TimeEvidenceKind.estimatedFromJp;

      eventViews.add(
        EventCatalogView(
          event: event,
          region: region,
          window: window,
          isSelected: isSelected,
          hasAnyValidStats: hasAnyValidStats,
          isFarmableAtCheckTime: isFarmable,
          isExchangeOnlyAtCheckTime: isExchangeOnly,
          isFutureSightWithoutStats: isFutureSightNoStats,
          exclusionReason: eligibility.excludedEvents[event.eventId],
          quests: inspections,
        ),
      );
    }

    return EventDropResolution(
      region: region,
      dataVersion: catalog.dataVersion,
      eligibleQuestProfiles: allEligibleProfiles,
      eventViews: eventViews,
      excludedEvents: eligibility.excludedEvents,
      excludedQuests: eligibility.excludedQuests,
      excludedQuestVariants: eligibility.excludedQuestVariants,
    );
  }

  static QuestProfile _buildQuestProfile({
    required DataCatalog catalog,
    required CatalogEvent event,
    required EligibleQuestProfile eligible,
    required List<ItemDropBonus> bonuses,
    required List<DropStatOverride> overrides,
    required List<String> approvedTemplateIds,
  }) {
    final quest = eligible.quest;
    final stat = eligible.dropStat;

    final flatBonusByItem = <DecimalId, int>{};
    final percentBonusByItem = <DecimalId, int>{};
    for (final b in bonuses) {
      if (b.amount <= 0) {
        continue;
      }
      switch (b.mode) {
        case DropBonusMode.flatPerStack:
          flatBonusByItem[b.itemId] =
              (flatBonusByItem[b.itemId] ?? 0) + b.amount;
        case DropBonusMode.percentTotal:
          percentBonusByItem[b.itemId] =
              (percentBonusByItem[b.itemId] ?? 0) + b.amount;
      }
    }

    final overrideByItem = <DecimalId, DropStatOverride>{
      for (final o in overrides)
        if (o.appliesTo(quest) && stat.items.containsKey(o.itemId))
          o.itemId: o,
    };

    final rates = <DecimalId, EffectiveDropRate>{};
    for (final itemId in stat.items.keys) {
      final override = overrideByItem[itemId];
      final originalBase = stat.basePerRun(itemId);
      final basePerRun =
          override == null ? originalBase : override.editedBasePerRun;
      final groupsPerRun = override == null
          ? stat.groupsPerRun(itemId)
          : override.editedGroupsPerRun;

      final flatK = flatBonusByItem[itemId] ?? 0;
      final pctP = percentBonusByItem[itemId] ?? 0;

      var effective = basePerRun;
      var flatDisabled = false;
      String? missingReason;

      if (flatK > 0) {
        if (groupsPerRun.isPresent) {
          effective = effective + groupsPerRun.valueOrNull!.multiplyInt(flatK);
        } else {
          flatDisabled = true;
          missingReason = switch (groupsPerRun) {
            DataMissing<RationalQuantity>(:final reason) =>
              reason ?? 'missing_group_stack_count',
            _ => 'missing_group_stack_count',
          };
        }
      }
      if (pctP > 0) {
        effective = effective * RationalQuantity(100 + pctP, 100);
      }

      rates[itemId] = EffectiveDropRate(
        itemId: itemId,
        itemCategory: catalog.findItem(itemId)?.category ?? 'material',
        basePerRun: basePerRun,
        groupsPerRun: groupsPerRun,
        flatBonusPerStack: flatK,
        percentBonus: pctP,
        effectivePerRun: effective,
        flatBonusDisabledMissingGroups: flatDisabled,
        missingGroupsReason: missingReason,
        isUserOverridden: override != null,
        originalBasePerRun: override == null ? null : originalBase,
      );
    }

    return QuestProfile(
      region: eligible.region,
      eventId: event.eventId,
      eventName: event.name,
      questId: quest.questId,
      questName: quest.name,
      phase: quest.phase,
      enemyVersion: quest.enemyVersion,
      window: eligible.window,
      apCost: quest.apCost,
      entryCap: QuestEntryCap(
        hasNonApEntryCost: quest.hasNonApEntryCost,
        hasSharedRunCap: quest.hasSharedRunCap,
        maxRuns: quest.runLimit,
      ),
      baseBond: quest.baseBond,
      dropStatProvenance: DropStatProvenance(
        source: stat.source,
        sampleRegion: stat.sampleRegion,
        runs: stat.runs,
        isSmallSample: eligible.isSmallSample,
        dataVersion: stat.dataVersion,
        ruleVersion: stat.ruleVersion,
        overriddenItemIds: overrideByItem.keys.toSet(),
      ),
      effectiveRatesByItem: rates,
      approvedTemplateIds: approvedTemplateIds,
    );
  }
}
