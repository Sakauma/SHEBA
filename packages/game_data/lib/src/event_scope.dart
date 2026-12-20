// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';

/// Reason an event or quest is excluded from farming optimization candidates.
enum EventExclusionReason {
  notSelected,
  noValidChaldeaStats,
  futureSightWithoutStats,
  outsideFarmingWindow,
  notRepeatableQuest,
  invalidApCost,
}

/// Qualified farming quest entry passing all P0.07/P2.03 eligibility rules.
final class EligibleQuestProfile {
  const EligibleQuestProfile({
    required this.region,
    required this.eventId,
    required this.quest,
    required this.dropStat,
    required this.window,
    required this.isSmallSample,
  });

  final Region region;
  final DecimalId eventId;
  final CatalogQuest quest;
  final CatalogQuestDropStat dropStat;
  final CatalogEventWindow window;
  final bool isSmallSample;
}

/// Result of resolving candidate farming quests for a region and selection set.
final class EventEligibilityReport {
  EventEligibilityReport({
    required List<EligibleQuestProfile> eligibleQuests,
    required Map<DecimalId, EventExclusionReason> excludedEvents,
    required Map<DecimalId, EventExclusionReason> excludedQuests,
  })  : eligibleQuests = List<EligibleQuestProfile>.unmodifiable(eligibleQuests),
        excludedEvents =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedEvents),
        excludedQuests =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedQuests);

  final List<EligibleQuestProfile> eligibleQuests;
  final Map<DecimalId, EventExclusionReason> excludedEvents;
  final Map<DecimalId, EventExclusionReason> excludedQuests;
}

/// Enforces the strict eligibility gate:
/// `eligible = userSelectedEvents ∩ validChaldeaStats(runs > 0) ∩ openFarmingWindow`.
///
/// CN Future Sight (`estimatedFromJp`) is strictly prohibited from fabricating
/// stages or drop rates without Chaldea statistics.
abstract final class EventScopeFilter {
  static const int smallSampleThreshold = 10;

  static EventEligibilityReport resolve({
    required DataCatalog catalog,
    required Region region,
    required Set<DecimalId> selectedEventIds,
    Set<DecimalId>? selectedQuestIds,
    DateTime? checkFarmingWindowAtUtc,
  }) {
    final eligible = <EligibleQuestProfile>[];
    final excludedEvents = <DecimalId, EventExclusionReason>{};
    final excludedQuests = <DecimalId, EventExclusionReason>{};

    for (final event in catalog.eventsById.values) {
      if (!selectedEventIds.contains(event.eventId)) {
        excludedEvents[event.eventId] = EventExclusionReason.notSelected;
        continue;
      }

      final window = event.windowFor(region);
      if (window == null) {
        excludedEvents[event.eventId] =
            EventExclusionReason.outsideFarmingWindow;
        continue;
      }
      if (checkFarmingWindowAtUtc != null &&
          !window.isFarmableAt(checkFarmingWindowAtUtc)) {
        excludedEvents[event.eventId] =
            EventExclusionReason.outsideFarmingWindow;
        continue;
      }

      final eventQuests = catalog.questsById.values.where(
        (q) =>
            q.eventId == event.eventId || event.warIds.contains(q.warId),
      );

      var eventHasAnyEligible = false;
      var sawFutureSightNoStats = false;
      var sawMissingStats = false;
      var sawQuestOutsideWindow = false;
      var sawDeselectedQuest = false;

      for (final quest in eventQuests) {
        if (selectedQuestIds != null &&
            !selectedQuestIds.contains(quest.questId)) {
          sawDeselectedQuest = true;
          excludedQuests[quest.questId] = EventExclusionReason.notSelected;
          continue;
        }
        if (checkFarmingWindowAtUtc != null) {
          if ((quest.openedAtUtc != null &&
                  checkFarmingWindowAtUtc.isBefore(quest.openedAtUtc!)) ||
              (quest.closedAtUtc != null &&
                  !checkFarmingWindowAtUtc.isBefore(quest.closedAtUtc!))) {
            sawQuestOutsideWindow = true;
            excludedQuests[quest.questId] =
                EventExclusionReason.outsideFarmingWindow;
            continue;
          }
        }
        if (!quest.isRepeatable) {
          excludedQuests[quest.questId] =
              EventExclusionReason.notRepeatableQuest;
          continue;
        }
        if (quest.apCost <= 0 && !quest.hasNonApEntryCost) {
          excludedQuests[quest.questId] = EventExclusionReason.invalidApCost;
          continue;
        }

        final stat = catalog.eventFreeDropsByQuestId[quest.questId];
        if (stat == null || !stat.hasValidPositiveSamples) {
          if (region == Region.cn &&
              window.evidenceKind == TimeEvidenceKind.estimatedFromJp) {
            sawFutureSightNoStats = true;
            excludedQuests[quest.questId] =
                EventExclusionReason.futureSightWithoutStats;
          } else {
            sawMissingStats = true;
            excludedQuests[quest.questId] =
                EventExclusionReason.noValidChaldeaStats;
          }
          continue;
        }

        eventHasAnyEligible = true;
        eligible.add(
          EligibleQuestProfile(
            region: region,
            eventId: event.eventId,
            quest: quest,
            dropStat: stat,
            window: window,
            isSmallSample: stat.runs < smallSampleThreshold,
          ),
        );
      }

      if (!eventHasAnyEligible) {
        if (sawFutureSightNoStats) {
          excludedEvents[event.eventId] =
              EventExclusionReason.futureSightWithoutStats;
        } else if (sawMissingStats) {
          excludedEvents[event.eventId] =
              EventExclusionReason.noValidChaldeaStats;
        } else if (sawQuestOutsideWindow) {
          excludedEvents[event.eventId] =
              EventExclusionReason.outsideFarmingWindow;
        } else if (sawDeselectedQuest) {
          excludedEvents[event.eventId] = EventExclusionReason.notSelected;
        } else {
          excludedEvents[event.eventId] =
              EventExclusionReason.noValidChaldeaStats;
        }
      }
    }

    return EventEligibilityReport(
      eligibleQuests: eligible,
      excludedEvents: excludedEvents,
      excludedQuests: excludedQuests,
    );
  }
}
