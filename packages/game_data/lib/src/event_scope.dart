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
    Map<String, EventExclusionReason> excludedQuestVariants = const {},
  })  : eligibleQuests = List<EligibleQuestProfile>.unmodifiable(eligibleQuests),
        excludedEvents =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedEvents),
        excludedQuests =
            Map<DecimalId, EventExclusionReason>.unmodifiable(excludedQuests),
        excludedQuestVariants =
            Map<String, EventExclusionReason>.unmodifiable(
          excludedQuestVariants,
        );

  final List<EligibleQuestProfile> eligibleQuests;
  final Map<DecimalId, EventExclusionReason> excludedEvents;
  final Map<DecimalId, EventExclusionReason> excludedQuests;
  final Map<String, EventExclusionReason> excludedQuestVariants;
}

/// Enforces the strict eligibility gate:
/// `eligible = userSelectedEvents ∩ validChaldeaStats(runs > 0) ∩ openFarmingWindow`.
///
/// CN Future Sight (`estimatedFromJp`) is strictly prohibited from fabricating
/// stages or drop rates without Chaldea statistics.
abstract final class EventScopeFilter {
  static const int smallSampleThreshold = 10;

  /// Remaining farming interval of [quest] inside [window], optionally clipped
  /// to the planning instant [atUtc].
  ///
  /// A quest is future-plannable when its effective interval still has
  /// positive duration at/after [atUtc]. This allows known future events and
  /// future quest phases while excluding expired events, quests already
  /// closed, and exchange-only (post-farming) periods.
  static ({DateTime startUtc, DateTime endUtc})? futureFarmingInterval({
    required CatalogEventWindow window,
    required CatalogQuest quest,
    DateTime? atUtc,
  }) {
    final windowStart = window.farmingStartUtc;
    final windowEnd = window.farmingEndUtc;
    if (windowStart == null || windowEnd == null) {
      return null;
    }
    var start = windowStart;
    var end = windowEnd;
    final opened = quest.openedAtUtc;
    if (opened != null && opened.isAfter(start)) {
      start = opened;
    }
    final closed = quest.closedAtUtc;
    if (closed != null && closed.isBefore(end)) {
      end = closed;
    }
    if (atUtc != null && atUtc.isAfter(start)) {
      start = atUtc;
    }
    if (!end.isAfter(start)) {
      return null;
    }
    return (startUtc: start, endUtc: end);
  }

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
    final excludedQuestVariants = <String, EventExclusionReason>{};
    void excludeQuest(CatalogQuest quest, EventExclusionReason reason) {
      excludedQuests[quest.questId] = reason;
      excludedQuestVariants[quest.variantKey] = reason;
    }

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
      if (checkFarmingWindowAtUtc != null) {
        final windowEnd = window.farmingEndUtc;
        if (window.farmingStartUtc == null ||
            windowEnd == null ||
            !windowEnd.isAfter(checkFarmingWindowAtUtc)) {
          excludedEvents[event.eventId] =
              EventExclusionReason.outsideFarmingWindow;
          continue;
        }
      }

      final eventQuests = catalog.questVariants
          .where(
            (q) =>
                q.eventId == event.eventId || event.warIds.contains(q.warId),
          )
          .toList()
        ..sort((a, b) => a.variantKey.compareTo(b.variantKey));

      var eventHasAnyEligible = false;
      final entireEventBeforeStart =
          checkFarmingWindowAtUtc != null &&
          window.farmingStartUtc != null &&
          window.farmingStartUtc!.isAfter(checkFarmingWindowAtUtc);
      var sawFutureSightNoStats = false;
      var sawMissingStats = false;
      var sawQuestOutsideWindow = false;
      var sawDeselectedQuest = false;

      for (final quest in eventQuests) {
        if (selectedQuestIds != null &&
            !selectedQuestIds.contains(quest.questId)) {
          sawDeselectedQuest = true;
          excludeQuest(quest, EventExclusionReason.notSelected);
          continue;
        }
        if (checkFarmingWindowAtUtc != null &&
            futureFarmingInterval(
                  window: window,
                  quest: quest,
                  atUtc: checkFarmingWindowAtUtc,
                ) ==
                null) {
          sawQuestOutsideWindow = true;
          excludeQuest(quest, EventExclusionReason.outsideFarmingWindow);
          continue;
        }
        if (!quest.isRepeatable) {
          excludeQuest(quest, EventExclusionReason.notRepeatableQuest);
          continue;
        }
        if (quest.apCost <= 0 && !quest.hasNonApEntryCost) {
          excludeQuest(quest, EventExclusionReason.invalidApCost);
          continue;
        }

        final stat = catalog.dropStatForQuest(quest);
        if (stat == null || !stat.hasValidPositiveSamples) {
          if (region == Region.cn &&
              window.evidenceKind == TimeEvidenceKind.estimatedFromJp) {
            sawFutureSightNoStats = true;
            excludeQuest(quest, EventExclusionReason.futureSightWithoutStats);
          } else {
            sawMissingStats = true;
            excludeQuest(quest, EventExclusionReason.noValidChaldeaStats);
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
        if (entireEventBeforeStart) {
          excludedEvents[event.eventId] =
              EventExclusionReason.outsideFarmingWindow;
        } else if (sawFutureSightNoStats) {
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

    final eligibleQuestIds = <DecimalId>{
      for (final entry in eligible) entry.quest.questId,
    };
    excludedQuests.removeWhere(
      (questId, _) => eligibleQuestIds.contains(questId),
    );
    return EventEligibilityReport(
      eligibleQuests: eligible,
      excludedEvents: excludedEvents,
      excludedQuests: excludedQuests,
      excludedQuestVariants: excludedQuestVariants,
    );
  }
}
