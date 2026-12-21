// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Origin channel of an ingested account snapshot.
enum SnapshotSourceKind {
  fgocaptureBridge('fgocapture_bridge'),
  manualFile('manual_file'),
  syntheticFixture('synthetic_fixture');

  const SnapshotSourceKind(this.code);

  final String code;

  static SnapshotSourceKind fromCode(String code) {
    for (final kind in values) {
      if (kind.code == code) {
        return kind;
      }
    }
    throw FormatException('Unsupported SnapshotSourceKind: $code');
  }
}

/// Completeness classification of a normalized snapshot.
enum SnapshotCompleteness {
  complete('complete'),
  partial('partial');

  const SnapshotCompleteness(this.code);

  final String code;

  static SnapshotCompleteness fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    throw FormatException('Unsupported SnapshotCompleteness: $code');
  }
}

/// Category of an inventory entry preserved inside a snapshot.
enum InventoryItemKind {
  item('item'),
  svtCoin('svt_coin'),
  mysticCode('mystic_code'),
  unknown('unknown');

  const InventoryItemKind(this.code);

  final String code;

  static InventoryItemKind fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    throw FormatException('Unsupported InventoryItemKind: $code');
  }
}

/// Classification of an owned card instance (`userSvt` / `userSvtStorage`).
enum OwnedCardKind {
  servant('servant'),
  craftEssence('ce'),
  unknown('unknown');

  const OwnedCardKind(this.code);

  final String code;

  static OwnedCardKind fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    throw FormatException('Unsupported OwnedCardKind: $code');
  }
}

/// Outcome recorded in `sync_events` for every snapshot commit attempt.
enum SyncOutcome {
  committed('committed'),
  duplicateNoop('duplicate_noop'),
  historicalOnly('historical_only'),
  conflictBlocked('conflict_blocked'),
  reverted('reverted'),
  failed('failed');

  const SyncOutcome(this.code);

  final String code;

  static SyncOutcome fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    throw FormatException('Unsupported SyncOutcome: $code');
  }
}

/// Reconciliation state of a recorded plan execution event.
enum ExecutionStatus {
  pendingSync('pending_sync'),
  confirmed('confirmed'),
  reverted('reverted');

  const ExecutionStatus(this.code);

  final String code;

  static ExecutionStatus fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    throw FormatException('Unsupported ExecutionStatus: $code');
  }
}

/// Normalized inventory row belonging to a single immutable snapshot.
final class SnapshotInventoryEntry {
  const SnapshotInventoryEntry({
    required this.itemId,
    required this.quantity,
    this.itemKind = InventoryItemKind.item,
    this.sourceTable = 'userItem',
  });

  final DecimalId itemId;
  final DataPresence<int> quantity;
  final InventoryItemKind itemKind;
  final String sourceTable;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
        'itemId': itemId.value,
        'quantity': DataPresenceCodec.toCanonicalMap(quantity),
        'itemKind': itemKind.code,
        'sourceTable': sourceTable,
      };
}

/// Normalized servant or craft-essence card instance belonging to a snapshot.
final class SnapshotOwnedCardEntry {
  const SnapshotOwnedCardEntry({
    required this.instanceId,
    required this.svtId,
    required this.cardKind,
    this.inStorage = false,
    this.statusFlags = 0,
    this.isLocked = false,
    this.isGrand = false,
    this.lv = 1,
    this.limitCount = 0,
    this.dispLimitCount = 0,
    this.transformVal = 0,
    this.dispLimitCount2 = 0,
    this.skillLv1 = 1,
    this.skillLv2 = 0,
    this.skillLv3 = 0,
    this.npLv = 1,
    this.grailExceedCount = 0,
    this.adjustHp = 0,
    this.adjustAtk = 0,
    this.appendUnlockMask = 0,
    this.appendLvs = const <int>[],
    this.cmdCodes = const <int?>[],
    this.cmdCardStrengthen = const <int>[],
    this.createdAtUtc,
  });

  final DecimalId instanceId;
  final DecimalId svtId;
  final OwnedCardKind cardKind;
  final bool inStorage;
  final int statusFlags;
  final bool isLocked;
  final bool isGrand;
  final int lv;
  final int limitCount;
  final int dispLimitCount;
  final int transformVal;
  final int dispLimitCount2;
  final int skillLv1;
  final int skillLv2;
  final int skillLv3;
  final int npLv;
  final int grailExceedCount;
  final int adjustHp;
  final int adjustAtk;
  final int appendUnlockMask;
  final List<int> appendLvs;
  final List<int?> cmdCodes;
  final List<int> cmdCardStrengthen;
  final DateTime? createdAtUtc;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
        'instanceId': instanceId.value,
        'svtId': svtId.value,
        'cardKind': cardKind.code,
        'inStorage': inStorage,
        'statusFlags': statusFlags,
        'isLocked': isLocked,
        'isGrand': isGrand,
        'lv': lv,
        'limitCount': limitCount,
        'dispLimitCount': dispLimitCount,
        'transformVal': transformVal,
        'dispLimitCount2': dispLimitCount2,
        'skillLv1': skillLv1,
        'skillLv2': skillLv2,
        'skillLv3': skillLv3,
        'npLv': npLv,
        'grailExceedCount': grailExceedCount,
        'adjustHp': adjustHp,
        'adjustAtk': adjustAtk,
        'appendUnlockMask': appendUnlockMask,
        'appendLvs': appendLvs,
        'cmdCodes': cmdCodes,
        'cmdCardStrengthen': cmdCardStrengthen,
        'createdAtUtc': createdAtUtc?.toUtc().toIso8601String(),
      };
}

/// Shared bond fact per servant group (`userSvtCollection`).
final class SnapshotBondEntry {
  const SnapshotBondEntry({
    required this.bondGroupId,
    required this.svtId,
    required this.status,
    required this.points,
    required this.rank,
    required this.exceedCount,
    required this.unlockedMaxRank,
    this.unlockedRankSource,
    this.costumeIds = const <int>[],
  });

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final int status;
  final DataPresence<int> points;
  final DataPresence<int> rank;
  final DataPresence<int> exceedCount;
  final DataPresence<int> unlockedMaxRank;
  final String? unlockedRankSource;
  final List<int> costumeIds;

  /// True only when exact points, rank, and unlocked cap are all known.
  bool get isEligibleForExactBondPlanning =>
      points.isPresent && rank.isPresent && unlockedMaxRank.isPresent;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
        'bondGroupId': bondGroupId.value,
        'svtId': svtId.value,
        'status': status,
        'points': DataPresenceCodec.toCanonicalMap(points),
        'rank': DataPresenceCodec.toCanonicalMap(rank),
        'exceedCount': DataPresenceCodec.toCanonicalMap(exceedCount),
        'unlockedMaxRank': DataPresenceCodec.toCanonicalMap(unlockedMaxRank),
        'unlockedRankSource': unlockedRankSource,
        'costumeIds': costumeIds,
      };
}

/// Explicit banner-level gacha counter preserved verbatim from `userGacha`.
final class SnapshotGachaEntry {
  const SnapshotGachaEntry({
    required this.gachaId,
    required this.num,
    this.freeDrawAtUtc,
    this.status = 0,
    this.createdAtUtc,
    this.updatedAtUtc,
  });

  final DecimalId gachaId;
  final int num;
  final DateTime? freeDrawAtUtc;
  final int status;
  final DateTime? createdAtUtc;
  final DateTime? updatedAtUtc;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
        'gachaId': gachaId.value,
        'num': num,
        'freeDrawAtUtc': freeDrawAtUtc?.toUtc().toIso8601String(),
        'status': status,
        'createdAtUtc': createdAtUtc?.toUtc().toIso8601String(),
        'updatedAtUtc': updatedAtUtc?.toUtc().toIso8601String(),
      };
}

/// Explicit event/shop/box counter preserved from supported upstream tables.
final class SnapshotEventProgressEntry {
  const SnapshotEventProgressEntry({
    required this.tableName,
    required this.recordKey,
    required this.payloadJson,
  });

  final String tableName;
  final String recordKey;
  final String payloadJson;

  Map<String, Object?> toCanonicalMap() => <String, Object?>{
        'tableName': tableName,
        'recordKey': recordKey,
        'payloadJson': payloadJson,
      };
}

/// Immutable Layer-2 account fact snapshot stored in SQLite.
final class AccountSnapshotRecord {
  AccountSnapshotRecord({
    required this.snapshotId,
    required this.accountKey,
    required this.importedAtUtc,
    required this.sourceKind,
    required this.sourceVersion,
    required this.dataVersion,
    required this.completeness,
    this.serverAtUtc,
    String? contentSha256,
    this.revertedFromSnapshotId,
    this.softDeletedAtUtc,
    this.masterLv = const DataPresence<int>.missing(),
    this.masterName,
    this.qp = const DataPresence<int>.missing(),
    this.freeStone = const DataPresence<int>.missing(),
    this.chargeStone = const DataPresence<int>.missing(),
    this.totalStone = const DataPresence<int>.missing(),
    this.stoneConflictDelta,
    this.manaPrism = const DataPresence<int>.missing(),
    this.rarePrism = const DataPresence<int>.missing(),
    this.actMax = const DataPresence<int>.missing(),
    this.totalLoginCount = const DataPresence<int>.missing(),
    this.seqLoginCount = const DataPresence<int>.missing(),
    this.lastLoginAtUtc,
    List<String> issues = const <String>[],
    List<SnapshotInventoryEntry> inventory = const <SnapshotInventoryEntry>[],
    List<SnapshotOwnedCardEntry> ownedCards = const <SnapshotOwnedCardEntry>[],
    List<SnapshotBondEntry> bonds = const <SnapshotBondEntry>[],
    List<SnapshotGachaEntry> gachaRecords = const <SnapshotGachaEntry>[],
    List<SnapshotEventProgressEntry> eventProgress =
        const <SnapshotEventProgressEntry>[],
  })  : issues = List<String>.unmodifiable(issues),
        inventory = List<SnapshotInventoryEntry>.unmodifiable(inventory),
        ownedCards = List<SnapshotOwnedCardEntry>.unmodifiable(ownedCards),
        bonds = List<SnapshotBondEntry>.unmodifiable(bonds),
        gachaRecords = List<SnapshotGachaEntry>.unmodifiable(gachaRecords),
        eventProgress = List<SnapshotEventProgressEntry>.unmodifiable(
          eventProgress,
        ),
        contentSha256 = contentSha256 ??
            computeContentSha256(
              accountKey: accountKey,
              completeness: completeness,
              masterLv: masterLv,
              masterName: masterName,
              qp: qp,
              freeStone: freeStone,
              chargeStone: chargeStone,
              totalStone: totalStone,
              stoneConflictDelta: stoneConflictDelta,
              manaPrism: manaPrism,
              rarePrism: rarePrism,
              actMax: actMax,
              totalLoginCount: totalLoginCount,
              seqLoginCount: seqLoginCount,
              lastLoginAtUtc: lastLoginAtUtc,
              inventory: inventory,
              ownedCards: ownedCards,
              bonds: bonds,
              gachaRecords: gachaRecords,
              eventProgress: eventProgress,
            ) {
    if (snapshotId.trim().isEmpty) {
      throw const FormatException('snapshotId must not be empty');
    }
    if (!importedAtUtc.isUtc) {
      throw const FormatException('importedAtUtc must be UTC');
    }
    if (serverAtUtc != null && !serverAtUtc!.isUtc) {
      throw const FormatException('serverAtUtc must be UTC');
    }
    if (softDeletedAtUtc != null && !softDeletedAtUtc!.isUtc) {
      throw const FormatException('softDeletedAtUtc must be UTC');
    }
    if (lastLoginAtUtc != null && !lastLoginAtUtc!.isUtc) {
      throw const FormatException('lastLoginAtUtc must be UTC');
    }
  }

  final String snapshotId;
  final AccountKey accountKey;
  final DateTime? serverAtUtc;
  final DateTime importedAtUtc;
  final SnapshotSourceKind sourceKind;
  final String sourceVersion;
  final String dataVersion;
  final SnapshotCompleteness completeness;
  final String contentSha256;
  final String? revertedFromSnapshotId;
  final DateTime? softDeletedAtUtc;
  final DataPresence<int> masterLv;
  final String? masterName;
  final DataPresence<int> qp;
  final DataPresence<int> freeStone;
  final DataPresence<int> chargeStone;
  final DataPresence<int> totalStone;
  final int? stoneConflictDelta;
  final DataPresence<int> manaPrism;
  final DataPresence<int> rarePrism;
  final DataPresence<int> actMax;
  final DataPresence<int> totalLoginCount;
  final DataPresence<int> seqLoginCount;
  final DateTime? lastLoginAtUtc;
  final List<String> issues;
  final List<SnapshotInventoryEntry> inventory;
  final List<SnapshotOwnedCardEntry> ownedCards;
  final List<SnapshotBondEntry> bonds;
  final List<SnapshotGachaEntry> gachaRecords;
  final List<SnapshotEventProgressEntry> eventProgress;

  /// Computes a deterministic SHA-256 fingerprint over the normalized business
  /// content (independent of file paths or import timestamps).
  static String computeContentSha256({
    required AccountKey accountKey,
    required SnapshotCompleteness completeness,
    required DataPresence<int> masterLv,
    required String? masterName,
    required DataPresence<int> qp,
    required DataPresence<int> freeStone,
    required DataPresence<int> chargeStone,
    required DataPresence<int> totalStone,
    required int? stoneConflictDelta,
    required DataPresence<int> manaPrism,
    required DataPresence<int> rarePrism,
    required DataPresence<int> actMax,
    required DataPresence<int> totalLoginCount,
    required DataPresence<int> seqLoginCount,
    required DateTime? lastLoginAtUtc,
    required List<SnapshotInventoryEntry> inventory,
    required List<SnapshotOwnedCardEntry> ownedCards,
    required List<SnapshotBondEntry> bonds,
    required List<SnapshotGachaEntry> gachaRecords,
    required List<SnapshotEventProgressEntry> eventProgress,
  }) {
    final sortedInventory = List<SnapshotInventoryEntry>.of(inventory)
      ..sort((a, b) => a.itemId.compareTo(b.itemId));
    final sortedCards = List<SnapshotOwnedCardEntry>.of(ownedCards)
      ..sort((a, b) => a.instanceId.compareTo(b.instanceId));
    final sortedBonds = List<SnapshotBondEntry>.of(bonds)
      ..sort((a, b) => a.bondGroupId.compareTo(b.bondGroupId));
    final sortedGacha = List<SnapshotGachaEntry>.of(gachaRecords)
      ..sort((a, b) => a.gachaId.compareTo(b.gachaId));
    final sortedEvents = List<SnapshotEventProgressEntry>.of(eventProgress)
      ..sort((a, b) {
        final byTable = a.tableName.compareTo(b.tableName);
        return byTable != 0 ? byTable : a.recordKey.compareTo(b.recordKey);
      });

    final payload = <String, Object?>{
      'accountKey': accountKey.value,
      'completeness': completeness.code,
      'masterLv': DataPresenceCodec.toCanonicalMap(masterLv),
      'masterName': masterName,
      'qp': DataPresenceCodec.toCanonicalMap(qp),
      'freeStone': DataPresenceCodec.toCanonicalMap(freeStone),
      'chargeStone': DataPresenceCodec.toCanonicalMap(chargeStone),
      'totalStone': DataPresenceCodec.toCanonicalMap(totalStone),
      'stoneConflictDelta': stoneConflictDelta,
      'manaPrism': DataPresenceCodec.toCanonicalMap(manaPrism),
      'rarePrism': DataPresenceCodec.toCanonicalMap(rarePrism),
      'actMax': DataPresenceCodec.toCanonicalMap(actMax),
      'totalLoginCount': DataPresenceCodec.toCanonicalMap(totalLoginCount),
      'seqLoginCount': DataPresenceCodec.toCanonicalMap(seqLoginCount),
      'lastLoginAtUtc': lastLoginAtUtc?.toUtc().toIso8601String(),
      'inventory': [for (final e in sortedInventory) e.toCanonicalMap()],
      'ownedCards': [for (final e in sortedCards) e.toCanonicalMap()],
      'bonds': [for (final e in sortedBonds) e.toCanonicalMap()],
      'gachaRecords': [for (final e in sortedGacha) e.toCanonicalMap()],
      'eventProgress': [for (final e in sortedEvents) e.toCanonicalMap()],
    };
    return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
  }
}

/// Layer-3 personal plan revision isolated from snapshot refreshes.
final class AccountPlanRevisionRecord {
  AccountPlanRevisionRecord({
    required this.accountKey,
    required this.planId,
    required this.revision,
    required this.ruleVersion,
    required this.dataVersion,
    required this.inputsJson,
    required this.locksJson,
    required this.createdAtUtc,
    this.baseSnapshotId,
  }) {
    if (planId.trim().isEmpty) {
      throw const FormatException('planId must not be empty');
    }
    if (revision <= 0) {
      throw RangeError.value(revision, 'revision', 'revision must be > 0');
    }
    if (!createdAtUtc.isUtc) {
      throw const FormatException('createdAtUtc must be UTC');
    }
  }

  final AccountKey accountKey;
  final String planId;
  final int revision;
  final String? baseSnapshotId;
  final String ruleVersion;
  final String dataVersion;
  final String inputsJson;
  final String locksJson;
  final DateTime createdAtUtc;
}

/// Layer-3 idempotent execution progress record keyed by
/// `(accountKey, planId, stepId, eventId)`.
final class PlanExecutionEventRecord {
  PlanExecutionEventRecord({
    required this.accountKey,
    required this.planId,
    required this.stepId,
    required this.eventId,
    required this.runsDelta,
    required this.recordedAtUtc,
    this.status = ExecutionStatus.pendingSync,
    this.confirmedBySnapshotId,
    this.revertedEventId,
    this.planRevision = 1,
    this.actualChoiceId = '',
    List<String> applicableLockIds = const <String>[],
  }) : applicableLockIds = List<String>.unmodifiable(
          <String>{...applicableLockIds}..removeWhere((id) => id.trim().isEmpty),
        ) {
    if (planId.trim().isEmpty ||
        stepId.trim().isEmpty ||
        eventId.trim().isEmpty) {
      throw const FormatException('planId, stepId, and eventId are required');
    }
    if (!recordedAtUtc.isUtc) {
      throw const FormatException('recordedAtUtc must be UTC');
    }
    if (planRevision < 1) {
      throw const FormatException('planRevision must be >= 1');
    }
  }

  final AccountKey accountKey;
  final String planId;
  final String stepId;
  final String eventId;
  final int runsDelta;
  final DateTime recordedAtUtc;
  final ExecutionStatus status;
  final String? confirmedBySnapshotId;
  final String? revertedEventId;
  final int planRevision;
  final String actualChoiceId;
  final List<String> applicableLockIds;
}

/// Audit log row for snapshot ingestion/revert attempts.
final class SyncEventRecord {
  const SyncEventRecord({
    required this.eventId,
    required this.accountKey,
    required this.requestId,
    required this.outcome,
    required this.occurredAtUtc,
    required this.summary,
    this.snapshotId,
  });

  final String eventId;
  final AccountKey accountKey;
  final int requestId;
  final String? snapshotId;
  final SyncOutcome outcome;
  final DateTime occurredAtUtc;
  final String summary;
}

/// Return envelope from [AccountStore.commitSnapshot].
final class SnapshotCommitResult {
  const SnapshotCommitResult({
    required this.snapshotId,
    required this.outcome,
    required this.activeSnapshotId,
    required this.requestContext,
  });

  final String snapshotId;
  final SyncOutcome outcome;
  final String? activeSnapshotId;
  final RequestContext requestContext;
}

/// Encodes/decodes [DataPresence<int>] to SQLite-safe columns so explicit `0`
/// is strictly distinguished from `missing` and `inherited`.
final class DataPresenceCodec {
  const DataPresenceCodec._();

  static String kindOf(DataPresence<int> presence) => switch (presence) {
        DataPresent<int>() => 'present',
        DataMissing<int>() => 'missing',
        DataInherited<int>() => 'inherited',
      };

  static int? valueOf(DataPresence<int> presence) => presence.valueOrNull;

  static String? reasonOf(DataPresence<int> presence) => switch (presence) {
        DataMissing<int>(:final reason) => reason,
        _ => null,
      };

  static String? inheritedFromOf(DataPresence<int> presence) =>
      switch (presence) {
        DataInherited<int>(:final fromSnapshotId) => fromSnapshotId,
        _ => null,
      };

  static DataPresence<int> decode({
    required String? kind,
    required Object? rawValue,
    String? reason,
    String? inheritedFrom,
  }) {
    final intValue = (rawValue as num?)?.toInt();
    return switch (kind) {
      'present' when intValue != null => DataPresence<int>.present(intValue),
      'inherited' when intValue != null && inheritedFrom != null =>
        DataPresence<int>.inherited(
          value: intValue,
          fromSnapshotId: inheritedFrom,
        ),
      _ => DataPresence<int>.missing(reason: reason),
    };
  }

  static Map<String, Object?> toCanonicalMap(DataPresence<int> presence) =>
      switch (presence) {
        DataPresent<int>(:final value) => <String, Object?>{
            'kind': 'present',
            'value': value,
          },
        DataMissing<int>(:final reason) => <String, Object?>{
            'kind': 'missing',
            'reason': reason,
          },
        DataInherited<int>(:final value, :final fromSnapshotId) =>
          <String, Object?>{
            'kind': 'inherited',
            'value': value,
            'fromSnapshotId': fromSnapshotId,
          },
      };
}
