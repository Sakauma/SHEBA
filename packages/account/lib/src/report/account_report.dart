// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import '../classification_projection.dart';
import '../diff/snapshot_diff.dart';
import '../identity.dart';
import '../import/models.dart';
import '../snapshot.dart';
import '../store.dart';

/// Explicit record of a missing field surfaced in an [AccountReport].
final class AccountReportMissingField {
  const AccountReportMissingField({
    required this.fieldKey,
    required this.label,
    this.reason,
  });

  final String fieldKey;
  final String label;
  final String? reason;
}

/// Preserved card or item whose ID is not yet mapped by the active catalog.
final class AccountReportUnknownEntry {
  const AccountReportUnknownEntry({
    required this.kind,
    required this.externalId,
    required this.sourceTable,
    this.quantityOrCount,
  });

  final String kind;
  final DecimalId externalId;
  final String sourceTable;
  final int? quantityOrCount;
}

/// Summary of owned servant / craft-essence roster distribution.
final class CardDistributionSummary {
  CardDistributionSummary({
    required this.totalServantInstances,
    required this.uniqueServantIds,
    required this.inStorageServants,
    required this.grandServants,
    required this.totalCeInstances,
    required this.inStorageCes,
    required this.unknownCards,
    required this.maxSkillServants,
    required this.grailedServants,
    required Map<int, int> npLevelHistogram,
  }) : npLevelHistogram = Map<int, int>.unmodifiable(npLevelHistogram);

  final int totalServantInstances;
  final int uniqueServantIds;
  final int inStorageServants;
  final int grandServants;
  final int totalCeInstances;
  final int inStorageCes;
  final int unknownCards;
  final int maxSkillServants;
  final int grailedServants;
  final Map<int, int> npLevelHistogram;
}

/// Summary of shared bond distribution, strictly separating exact records from
/// incomplete (`DataMissing`) entries.
final class BondDistributionSummary {
  BondDistributionSummary({
    required this.totalTrackedServants,
    required this.exactBondCount,
    required this.missingBondCount,
    required this.bond10OrAboveCount,
    required this.unlockedAbove10Count,
    required Map<int, int> rankHistogram,
  }) : rankHistogram = Map<int, int>.unmodifiable(rankHistogram);

  final int totalTrackedServants;
  final int exactBondCount;
  final int missingBondCount;
  final int bond10OrAboveCount;
  final int unlockedAbove10Count;
  final Map<int, int> rankHistogram;
}

/// Reconciliation view of Layer-3 plan execution progress kept strictly
/// separate from real Layer-2 snapshot inventory/apple holdings.
final class PlanExecutionSummary {
  PlanExecutionSummary({
    required this.planId,
    required this.confirmedRuns,
    required this.pendingSyncRuns,
    required this.totalExecutedRuns,
    required List<String> pendingEventIds,
    this.plannedRuns,
  }) : pendingEventIds = List<String>.unmodifiable(pendingEventIds);

  final String planId;
  final int? plannedRuns;
  final int confirmedRuns;
  final int pendingSyncRuns;
  final int totalExecutedRuns;
  final List<String> pendingEventIds;

  /// Remaining planned runs (`max(0, plannedRuns - totalExecutedRuns)`), or
  /// `null` when no target run count is declared on the plan revision.
  int? get remainingRuns =>
      plannedRuns == null ? null : math.max(0, plannedRuns! - totalExecutedRuns);
}

/// Structured, truthful account report built from immutable snapshots, audit
/// history, and Layer-3 execution reconciliation state.
final class AccountReport {
  AccountReport({
    required this.accountProfile,
    required this.snapshotHistoryCount,
    required this.cardDistribution,
    required this.bondDistribution,
    required List<AccountSnapshotRecord> filteredHistory,
    required List<SyncEventRecord> recentSyncEvents,
    required List<SnapshotInventoryEntry> confirmedInventory,
    required List<SnapshotGachaEntry> gachaRecords,
    required List<AccountReportMissingField> missingFields,
    required List<AccountReportUnknownEntry> unknownCatalogEntries,
    required List<PlanExecutionSummary> executionProgress,
    this.activeSnapshot,
    this.latestDiff,
  })  : filteredHistory = List<AccountSnapshotRecord>.unmodifiable(
          filteredHistory,
        ),
        recentSyncEvents =
            List<SyncEventRecord>.unmodifiable(recentSyncEvents),
        confirmedInventory =
            List<SnapshotInventoryEntry>.unmodifiable(confirmedInventory),
        gachaRecords = List<SnapshotGachaEntry>.unmodifiable(gachaRecords),
        missingFields =
            List<AccountReportMissingField>.unmodifiable(missingFields),
        unknownCatalogEntries = List<AccountReportUnknownEntry>.unmodifiable(
          unknownCatalogEntries,
        ),
        executionProgress =
            List<PlanExecutionSummary>.unmodifiable(executionProgress);

  final AccountProfile accountProfile;
  final AccountSnapshotRecord? activeSnapshot;
  final int snapshotHistoryCount;
  final List<AccountSnapshotRecord> filteredHistory;
  final List<SyncEventRecord> recentSyncEvents;
  final List<SnapshotInventoryEntry> confirmedInventory;
  final CardDistributionSummary cardDistribution;
  final BondDistributionSummary bondDistribution;
  final List<SnapshotGachaEntry> gachaRecords;
  final List<AccountReportMissingField> missingFields;
  final List<AccountReportUnknownEntry> unknownCatalogEntries;
  final List<PlanExecutionSummary> executionProgress;
  final SnapshotDiff? latestDiff;

  bool get hasSnapshot => activeSnapshot != null;
}

/// Pure builder assembling [AccountReport] from persisted account data.
final class AccountReportBuilder {
  const AccountReportBuilder._();

  /// Loads strictly scoped account data from [store] and builds an
  /// [AccountReport]. Returns `null` if [accountKey] has no bound profile.
  static AccountReport? buildFromStore({
    required AccountStore store,
    required AccountKey accountKey,
    String? compareFromSnapshotId,
    String? compareToSnapshotId,
    DateTime? filterFromUtc,
    DateTime? filterToUtc,
    ImportCatalogClassifier? catalogClassifier,
  }) {
    final profile = store.getAccount(accountKey);
    if (profile == null) {
      return null;
    }
    return build(
      profile: profile,
      snapshots: store.listSnapshots(accountKey),
      syncEvents: store.listSyncEvents(accountKey),
      planRevisions: store.listPlanRevisions(accountKey: accountKey),
      executions: store.listAllExecutions(accountKey),
      compareFromSnapshotId: compareFromSnapshotId,
      compareToSnapshotId: compareToSnapshotId,
      filterFromUtc: filterFromUtc,
      filterToUtc: filterToUtc,
      catalogClassifier: catalogClassifier,
    );
  }

  static AccountReport build({
    required AccountProfile profile,
    required List<AccountSnapshotRecord> snapshots,
    List<SyncEventRecord> syncEvents = const <SyncEventRecord>[],
    List<AccountPlanRevisionRecord> planRevisions =
        const <AccountPlanRevisionRecord>[],
    List<PlanExecutionEventRecord> executions =
        const <PlanExecutionEventRecord>[],
    String? compareFromSnapshotId,
    String? compareToSnapshotId,
    DateTime? filterFromUtc,
    DateTime? filterToUtc,
    ImportCatalogClassifier? catalogClassifier,
  }) {
    final ownedSnapshots = snapshots
        .where(
          (s) =>
              s.accountKey == profile.accountKey && s.softDeletedAtUtc == null,
        )
        .toList(growable: false);

    final filtered = ownedSnapshots.where((snap) {
      final ts = snap.serverAtUtc ?? snap.importedAtUtc;
      if (filterFromUtc != null && ts.isBefore(filterFromUtc.toUtc())) {
        return false;
      }
      if (filterToUtc != null && ts.isAfter(filterToUtc.toUtc())) {
        return false;
      }
      return true;
    }).toList(growable: false);

    AccountSnapshotRecord? active;
    if (profile.activeSnapshotId != null) {
      for (final s in ownedSnapshots) {
        if (s.snapshotId == profile.activeSnapshotId) {
          active = s;
          break;
        }
      }
    }
    active ??= ownedSnapshots.isEmpty ? null : ownedSnapshots.first;
    if (active != null && catalogClassifier != null) {
      active = projectSnapshotClassification(
        active,
        catalogClassifier: catalogClassifier,
      );
    }

    final missingFields = <AccountReportMissingField>[];
    final unknownEntries = <AccountReportUnknownEntry>[];
    final confirmedInventory = <SnapshotInventoryEntry>[];

    var totalSvt = 0;
    final uniqueSvts = <String>{};
    var inStorageSvts = 0;
    var grandSvts = 0;
    var totalCes = 0;
    var inStorageCes = 0;
    var unknownCards = 0;
    var maxSkillSvts = 0;
    var grailedSvts = 0;
    final npHist = <int, int>{};

    var totalBonds = 0;
    var exactBonds = 0;
    var missingBonds = 0;
    var bond10Plus = 0;
    var unlockedAbove10 = 0;
    final rankHist = <int, int>{};

    if (active != null) {
      void checkHeader(String key, String label, DataPresence<int> p) {
        if (p is DataMissing<int>) {
          missingFields.add(
            AccountReportMissingField(
              fieldKey: key,
              label: label,
              reason: p.reason,
            ),
          );
        }
      }

      checkHeader('totalStone', '总圣晶石', active.totalStone);
      checkHeader('freeStone', '免费圣晶石', active.freeStone);
      checkHeader('chargeStone', '付费圣晶石', active.chargeStone);
      checkHeader('qp', 'QP', active.qp);
      checkHeader('manaPrism', '魔力棱镜', active.manaPrism);
      checkHeader('rarePrism', '稀有魔力棱镜', active.rarePrism);
      checkHeader('masterLv', '御主等级', active.masterLv);
      checkHeader('actMax', 'AP 上限', active.actMax);
      checkHeader('totalLoginCount', '累计登录', active.totalLoginCount);
      checkHeader('seqLoginCount', '连续登录', active.seqLoginCount);

      for (final item in active.inventory) {
        if (item.quantity is DataMissing<int>) {
          missingFields.add(
            AccountReportMissingField(
              fieldKey: 'item:${item.itemId.value}',
              label: '物品 ${item.itemId.value}',
              reason: (item.quantity as DataMissing<int>).reason,
            ),
          );
        } else {
          confirmedInventory.add(item);
        }
        if (item.itemKind == InventoryItemKind.unknown) {
          unknownEntries.add(
            AccountReportUnknownEntry(
              kind: 'item',
              externalId: item.itemId,
              sourceTable: item.sourceTable,
              quantityOrCount: item.quantity.valueOrNull,
            ),
          );
        }
      }

      for (final card in active.ownedCards) {
        switch (card.cardKind) {
          case OwnedCardKind.servant:
            totalSvt++;
            uniqueSvts.add(card.svtId.value);
            if (card.inStorage) {
              inStorageSvts++;
            }
            if (card.isGrand) {
              grandSvts++;
            }
            if (card.skillLv1 >= 10 &&
                card.skillLv2 >= 10 &&
                card.skillLv3 >= 10) {
              maxSkillSvts++;
            }
            if (card.grailExceedCount > 0) {
              grailedSvts++;
            }
            npHist[card.npLv] = (npHist[card.npLv] ?? 0) + 1;
          case OwnedCardKind.craftEssence:
            totalCes++;
            if (card.inStorage) {
              inStorageCes++;
            }
          case OwnedCardKind.unknown:
            unknownCards++;
            unknownEntries.add(
              AccountReportUnknownEntry(
                kind: 'card',
                externalId: card.svtId,
                sourceTable: card.inStorage ? 'userSvtStorage' : 'userSvt',
              ),
            );
        }
      }

      for (final bond in active.bonds) {
        totalBonds++;
        if (bond.isEligibleForExactBondPlanning) {
          exactBonds++;
        } else {
          missingBonds++;
          missingFields.add(
            AccountReportMissingField(
              fieldKey: 'bond:${bond.svtId.value}',
              label: '从者 ${bond.svtId.value} 精确羁绊',
              reason: bond.points is DataMissing<int>
                  ? (bond.points as DataMissing<int>).reason
                  : 'missing_bond_threshold',
            ),
          );
        }
        if (bond.rank.isPresent) {
          final r = bond.rank.valueOrNull!;
          rankHist[r] = (rankHist[r] ?? 0) + 1;
          if (r >= 10) {
            bond10Plus++;
          }
        }
        if (bond.unlockedMaxRank.isPresent &&
            bond.unlockedMaxRank.valueOrNull! > 10) {
          unlockedAbove10++;
        }
      }
    }

    // Build Layer-3 execution reconciliation summaries per planId.
    final latestTargetByPlan = <String, int?>{};
    final revisionsByPlan = <String, AccountPlanRevisionRecord>{};
    for (final rev in planRevisions) {
      if (rev.accountKey != profile.accountKey) {
        continue;
      }
      final prev = revisionsByPlan[rev.planId];
      if (prev == null || rev.revision > prev.revision) {
        revisionsByPlan[rev.planId] = rev;
      }
    }
    for (final entry in revisionsByPlan.entries) {
      latestTargetByPlan[entry.key] = _extractPlannedRuns(entry.value.inputsJson);
    }

    final execByPlan = <String, List<PlanExecutionEventRecord>>{};
    for (final ev in executions) {
      if (ev.accountKey != profile.accountKey ||
          ev.status == ExecutionStatus.reverted) {
        continue;
      }
      (execByPlan[ev.planId] ??= <PlanExecutionEventRecord>[]).add(ev);
    }
    final allPlanIds = <String>{
      ...revisionsByPlan.keys,
      ...execByPlan.keys,
    }.toList()
      ..sort();
    final executionSummaries = <PlanExecutionSummary>[];
    for (final planId in allPlanIds) {
      final events = execByPlan[planId] ?? const <PlanExecutionEventRecord>[];
      var confirmed = 0;
      var pending = 0;
      final pendingIds = <String>[];
      for (final ev in events) {
        if (ev.status == ExecutionStatus.confirmed) {
          confirmed += ev.runsDelta;
        } else if (ev.status == ExecutionStatus.pendingSync) {
          pending += ev.runsDelta;
          pendingIds.add(ev.eventId);
        }
      }
      executionSummaries.add(
        PlanExecutionSummary(
          planId: planId,
          plannedRuns: latestTargetByPlan[planId],
          confirmedRuns: confirmed,
          pendingSyncRuns: pending,
          totalExecutedRuns: confirmed + pending,
          pendingEventIds: pendingIds,
        ),
      );
    }

    // Compute two-snapshot diff when explicit pair or >= 2 snapshots exist.
    SnapshotDiff? diff;
    if (compareFromSnapshotId != null && compareToSnapshotId != null) {
      final older = _findById(ownedSnapshots, compareFromSnapshotId);
      final newer = _findById(ownedSnapshots, compareToSnapshotId);
      if (older != null && newer != null) {
        diff = SnapshotDiffEngine.compare(older: older, newer: newer);
      }
    } else if (active != null && ownedSnapshots.length >= 2) {
      AccountSnapshotRecord? prior;
      for (final s in ownedSnapshots) {
        if (s.snapshotId != active.snapshotId) {
          prior = s;
          break;
        }
      }
      if (prior != null) {
        diff = SnapshotDiffEngine.compare(older: prior, newer: active);
      }
    }

    return AccountReport(
      accountProfile: profile,
      activeSnapshot: active,
      snapshotHistoryCount: ownedSnapshots.length,
      filteredHistory: filtered,
      recentSyncEvents: syncEvents
          .where((e) => e.accountKey == profile.accountKey)
          .toList(growable: false),
      confirmedInventory: confirmedInventory,
      cardDistribution: CardDistributionSummary(
        totalServantInstances: totalSvt,
        uniqueServantIds: uniqueSvts.length,
        inStorageServants: inStorageSvts,
        grandServants: grandSvts,
        totalCeInstances: totalCes,
        inStorageCes: inStorageCes,
        unknownCards: unknownCards,
        maxSkillServants: maxSkillSvts,
        grailedServants: grailedSvts,
        npLevelHistogram: npHist,
      ),
      bondDistribution: BondDistributionSummary(
        totalTrackedServants: totalBonds,
        exactBondCount: exactBonds,
        missingBondCount: missingBonds,
        bond10OrAboveCount: bond10Plus,
        unlockedAbove10Count: unlockedAbove10,
        rankHistogram: rankHist,
      ),
      gachaRecords: active?.gachaRecords ?? const <SnapshotGachaEntry>[],
      missingFields: missingFields,
      unknownCatalogEntries: unknownEntries,
      executionProgress: executionSummaries,
      latestDiff: diff,
    );
  }

  static AccountSnapshotRecord? _findById(
    List<AccountSnapshotRecord> list,
    String id,
  ) {
    for (final s in list) {
      if (s.snapshotId == id) {
        return s;
      }
    }
    return null;
  }

  static int? _extractPlannedRuns(String inputsJson) {
    try {
      final decoded = jsonDecode(inputsJson);
      if (decoded is Map<Object?, Object?>) {
        final raw = decoded['targetRuns'] ?? decoded['plannedRuns'];
        if (raw is num && raw >= 0) {
          return raw.toInt();
        }
      }
    } catch (_) {}
    return null;
  }
}
