// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import '../snapshot.dart';

/// Semantic classification of a [DataPresence<int>] comparison across two
/// snapshots. Never treats [DataMissing] as numeric zero.
enum PresenceDeltaKind {
  unchanged,
  numericDelta,
  appeared,
  disappeared,
  bothMissing,
  inheritedTransition,
}

/// Deterministic presence-aware numeric comparison for a single header or bond
/// field between two snapshots.
final class PresenceIntDelta {
  const PresenceIntDelta({
    required this.fieldKey,
    required this.label,
    required this.before,
    required this.after,
    required this.kind,
    this.delta,
  });

  final String fieldKey;
  final String label;
  final DataPresence<int> before;
  final DataPresence<int> after;
  final PresenceDeltaKind kind;

  /// Exact signed net difference `after - before`, populated ONLY when both
  /// sides are confirmed [DataPresent] integers.
  final int? delta;

  bool get hasChange => kind != PresenceDeltaKind.unchanged &&
      kind != PresenceDeltaKind.bothMissing;

  /// Formats net change strictly as `净变动` (e.g. `100 -> 80` becomes
  /// `净变动 -20`, never `消耗 20`).
  String formatNetDeltaLabel() {
    return switch (kind) {
      PresenceDeltaKind.unchanged => '净变动 0',
      PresenceDeltaKind.numericDelta =>
        delta! >= 0 ? '净变动 +$delta' : '净变动 $delta',
      PresenceDeltaKind.appeared => '新增记录 (${after.valueOrNull})',
      PresenceDeltaKind.disappeared => '记录缺失 (原 ${before.valueOrNull})',
      PresenceDeltaKind.bothMissing => '待补充',
      PresenceDeltaKind.inheritedTransition =>
        '含继承值 (${before.valueOrNull ?? '待补充'} → ${after.valueOrNull ?? '待补充'})',
    };
  }

  static PresenceIntDelta compute({
    required String fieldKey,
    required String label,
    required DataPresence<int> before,
    required DataPresence<int> after,
  }) {
    if (before is DataPresent<int> && after is DataPresent<int>) {
      final diff = after.value - before.value;
      return PresenceIntDelta(
        fieldKey: fieldKey,
        label: label,
        before: before,
        after: after,
        kind: diff == 0
            ? PresenceDeltaKind.unchanged
            : PresenceDeltaKind.numericDelta,
        delta: diff,
      );
    }
    if (before is DataMissing<int> && after is DataMissing<int>) {
      return PresenceIntDelta(
        fieldKey: fieldKey,
        label: label,
        before: before,
        after: after,
        kind: PresenceDeltaKind.bothMissing,
      );
    }
    if (before is DataInherited<int> || after is DataInherited<int>) {
      return PresenceIntDelta(
        fieldKey: fieldKey,
        label: label,
        before: before,
        after: after,
        kind: PresenceDeltaKind.inheritedTransition,
      );
    }
    if (before is DataMissing<int> && after is DataPresent<int>) {
      return PresenceIntDelta(
        fieldKey: fieldKey,
        label: label,
        before: before,
        after: after,
        kind: PresenceDeltaKind.appeared,
      );
    }
    return PresenceIntDelta(
      fieldKey: fieldKey,
      label: label,
      before: before,
      after: after,
      kind: PresenceDeltaKind.disappeared,
    );
  }
}

/// Net delta for an inventory entry between two snapshots.
final class InventoryItemDelta {
  const InventoryItemDelta({
    required this.itemId,
    required this.itemKind,
    required this.sourceTable,
    required this.quantityDelta,
  });

  final DecimalId itemId;
  final InventoryItemKind itemKind;
  final String sourceTable;
  final PresenceIntDelta quantityDelta;

  int? get delta => quantityDelta.delta;
  PresenceDeltaKind get kind => quantityDelta.kind;

  String formatNetDeltaLabel() => quantityDelta.formatNetDeltaLabel();
}

/// Structural change category for an owned servant or craft-essence instance.
enum CardChangeKind {
  added,
  removed,
  modified,
}

/// Per-instance owned card delta across two snapshots.
final class OwnedCardDelta {
  OwnedCardDelta({
    required this.instanceId,
    required this.svtId,
    required this.cardKind,
    required this.changeKind,
    Map<String, String> changedFields = const <String, String>{},
  }) : changedFields = Map<String, String>.unmodifiable(changedFields);

  final DecimalId instanceId;
  final DecimalId svtId;
  final OwnedCardKind cardKind;
  final CardChangeKind changeKind;
  final Map<String, String> changedFields;
}

/// Shared bond group delta across two snapshots (`userSvtCollection`).
final class BondDelta {
  const BondDelta({
    required this.bondGroupId,
    required this.svtId,
    required this.pointsDelta,
    required this.rankDelta,
    required this.exceedCountDelta,
    required this.unlockedMaxRankDelta,
  });

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final PresenceIntDelta pointsDelta;
  final PresenceIntDelta rankDelta;
  final PresenceIntDelta exceedCountDelta;
  final PresenceIntDelta unlockedMaxRankDelta;

  bool get hasAnyChange =>
      pointsDelta.hasChange ||
      rankDelta.hasChange ||
      exceedCountDelta.hasChange ||
      unlockedMaxRankDelta.hasChange;
}

/// Raw `userGacha` counter delta across two snapshots (never infers per-roll
/// results or exact pity).
final class GachaCounterDelta {
  const GachaCounterDelta({
    required this.gachaId,
    required this.beforeNum,
    required this.afterNum,
  });

  final DecimalId gachaId;
  final int? beforeNum;
  final int? afterNum;

  int? get delta =>
      beforeNum != null && afterNum != null ? afterNum! - beforeNum! : null;

  String formatNetDeltaLabel() {
    if (beforeNum == null && afterNum != null) {
      return '新增卡池计数 ($afterNum)';
    }
    if (beforeNum != null && afterNum == null) {
      return '原计数 $beforeNum（新快照未出现）';
    }
    final d = delta!;
    return d >= 0 ? '净变动 +$d' : '净变动 $d';
  }
}

/// Complete presence-aware diff between two snapshots of the same account.
final class SnapshotDiff {
  SnapshotDiff({
    required this.accountKey,
    required this.olderSnapshotId,
    required this.newerSnapshotId,
    required this.olderServerAtUtc,
    required this.newerServerAtUtc,
    required List<PresenceIntDelta> currencyDeltas,
    required List<InventoryItemDelta> inventoryDeltas,
    required List<OwnedCardDelta> cardDeltas,
    required List<BondDelta> bondDeltas,
    required List<GachaCounterDelta> gachaDeltas,
  })  : currencyDeltas = List<PresenceIntDelta>.unmodifiable(currencyDeltas),
        inventoryDeltas = List<InventoryItemDelta>.unmodifiable(inventoryDeltas),
        cardDeltas = List<OwnedCardDelta>.unmodifiable(cardDeltas),
        bondDeltas = List<BondDelta>.unmodifiable(bondDeltas),
        gachaDeltas = List<GachaCounterDelta>.unmodifiable(gachaDeltas);

  final AccountKey accountKey;
  final String olderSnapshotId;
  final String newerSnapshotId;
  final DateTime? olderServerAtUtc;
  final DateTime? newerServerAtUtc;
  final List<PresenceIntDelta> currencyDeltas;
  final List<InventoryItemDelta> inventoryDeltas;
  final List<OwnedCardDelta> cardDeltas;
  final List<BondDelta> bondDeltas;
  final List<GachaCounterDelta> gachaDeltas;

  List<PresenceIntDelta> get changedCurrencyDeltas =>
      currencyDeltas.where((d) => d.hasChange).toList(growable: false);

  bool get isEmpty =>
      changedCurrencyDeltas.isEmpty &&
      inventoryDeltas.isEmpty &&
      cardDeltas.isEmpty &&
      bondDeltas.isEmpty &&
      gachaDeltas.isEmpty;
}

/// Pure engine computing presence-aware net diffs between two immutable
/// snapshots belonging to the same account.
final class SnapshotDiffEngine {
  const SnapshotDiffEngine._();

  static SnapshotDiff compare({
    required AccountSnapshotRecord older,
    required AccountSnapshotRecord newer,
  }) {
    if (older.accountKey != newer.accountKey) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '两份快照属于不同账号，禁止跨账号比较。',
        causeCode: 'diff.cross_account_rejected',
      );
    }

    // 1. Header currencies & account counters.
    final currencyDeltas = <PresenceIntDelta>[
      PresenceIntDelta.compute(
        fieldKey: 'totalStone',
        label: '总圣晶石',
        before: older.totalStone,
        after: newer.totalStone,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'freeStone',
        label: '免费圣晶石',
        before: older.freeStone,
        after: newer.freeStone,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'chargeStone',
        label: '付费圣晶石',
        before: older.chargeStone,
        after: newer.chargeStone,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'qp',
        label: 'QP',
        before: older.qp,
        after: newer.qp,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'manaPrism',
        label: '魔力棱镜',
        before: older.manaPrism,
        after: newer.manaPrism,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'rarePrism',
        label: '稀有魔力棱镜',
        before: older.rarePrism,
        after: newer.rarePrism,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'masterLv',
        label: '御主等级',
        before: older.masterLv,
        after: newer.masterLv,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'actMax',
        label: 'AP 上限',
        before: older.actMax,
        after: newer.actMax,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'totalLoginCount',
        label: '累计登录',
        before: older.totalLoginCount,
        after: newer.totalLoginCount,
      ),
      PresenceIntDelta.compute(
        fieldKey: 'seqLoginCount',
        label: '连续登录',
        before: older.seqLoginCount,
        after: newer.seqLoginCount,
      ),
    ];

    // 2. Inventory net deltas (never fabricating 0 for omitted rows).
    final olderInv = <String, SnapshotInventoryEntry>{
      for (final e in older.inventory) e.itemId.value: e,
    };
    final newerInv = <String, SnapshotInventoryEntry>{
      for (final e in newer.inventory) e.itemId.value: e,
    };
    final allItemKeys = <String>{...olderInv.keys, ...newerInv.keys}.toList()
      ..sort();
    final inventoryDeltas = <InventoryItemDelta>[];
    for (final key in allItemKeys) {
      final beforeEntry = olderInv[key];
      final afterEntry = newerInv[key];
      final beforePresence = beforeEntry?.quantity ??
          const DataPresence<int>.missing(reason: 'absent_in_older_snapshot');
      final afterPresence = afterEntry?.quantity ??
          const DataPresence<int>.missing(reason: 'absent_in_newer_snapshot');
      final delta = PresenceIntDelta.compute(
        fieldKey: 'item:$key',
        label: '物品 $key',
        before: beforePresence,
        after: afterPresence,
      );
      if (delta.hasChange) {
        final meta = afterEntry ?? beforeEntry!;
        inventoryDeltas.add(
          InventoryItemDelta(
            itemId: meta.itemId,
            itemKind: meta.itemKind,
            sourceTable: meta.sourceTable,
            quantityDelta: delta,
          ),
        );
      }
    }

    // 3. Owned card instance deltas.
    final olderCards = <String, SnapshotOwnedCardEntry>{
      for (final c in older.ownedCards) c.instanceId.value: c,
    };
    final newerCards = <String, SnapshotOwnedCardEntry>{
      for (final c in newer.ownedCards) c.instanceId.value: c,
    };
    final allCardKeys = <String>{...olderCards.keys, ...newerCards.keys}
        .toList()
      ..sort();
    final cardDeltas = <OwnedCardDelta>[];
    for (final key in allCardKeys) {
      final before = olderCards[key];
      final after = newerCards[key];
      if (before == null && after != null) {
        cardDeltas.add(
          OwnedCardDelta(
            instanceId: after.instanceId,
            svtId: after.svtId,
            cardKind: after.cardKind,
            changeKind: CardChangeKind.added,
          ),
        );
      } else if (before != null && after == null) {
        cardDeltas.add(
          OwnedCardDelta(
            instanceId: before.instanceId,
            svtId: before.svtId,
            cardKind: before.cardKind,
            changeKind: CardChangeKind.removed,
          ),
        );
      } else if (before != null && after != null) {
        final changes = _diffCardFields(before, after);
        if (changes.isNotEmpty) {
          cardDeltas.add(
            OwnedCardDelta(
              instanceId: after.instanceId,
              svtId: after.svtId,
              cardKind: after.cardKind,
              changeKind: CardChangeKind.modified,
              changedFields: changes,
            ),
          );
        }
      }
    }

    // 4. Shared bond group deltas.
    final olderBonds = <String, SnapshotBondEntry>{
      for (final b in older.bonds) b.bondGroupId.value: b,
    };
    final newerBonds = <String, SnapshotBondEntry>{
      for (final b in newer.bonds) b.bondGroupId.value: b,
    };
    final allBondKeys = <String>{...olderBonds.keys, ...newerBonds.keys}
        .toList()
      ..sort();
    final bondDeltas = <BondDelta>[];
    for (final key in allBondKeys) {
      final before = olderBonds[key];
      final after = newerBonds[key];
      final meta = after ?? before!;
      final bd = BondDelta(
        bondGroupId: meta.bondGroupId,
        svtId: meta.svtId,
        pointsDelta: PresenceIntDelta.compute(
          fieldKey: 'bond:$key:points',
          label: '羁绊点数',
          before: before?.points ??
              const DataPresence<int>.missing(reason: 'absent_in_older'),
          after: after?.points ??
              const DataPresence<int>.missing(reason: 'absent_in_newer'),
        ),
        rankDelta: PresenceIntDelta.compute(
          fieldKey: 'bond:$key:rank',
          label: '羁绊等级',
          before: before?.rank ??
              const DataPresence<int>.missing(reason: 'absent_in_older'),
          after: after?.rank ??
              const DataPresence<int>.missing(reason: 'absent_in_newer'),
        ),
        exceedCountDelta: PresenceIntDelta.compute(
          fieldKey: 'bond:$key:exceedCount',
          label: '梦火解放次数',
          before: before?.exceedCount ??
              const DataPresence<int>.missing(reason: 'absent_in_older'),
          after: after?.exceedCount ??
              const DataPresence<int>.missing(reason: 'absent_in_newer'),
        ),
        unlockedMaxRankDelta: PresenceIntDelta.compute(
          fieldKey: 'bond:$key:unlockedMaxRank',
          label: '已解锁上限',
          before: before?.unlockedMaxRank ??
              const DataPresence<int>.missing(reason: 'absent_in_older'),
          after: after?.unlockedMaxRank ??
              const DataPresence<int>.missing(reason: 'absent_in_newer'),
        ),
      );
      if (bd.hasAnyChange) {
        bondDeltas.add(bd);
      }
    }

    // 5. Raw gacha counter deltas.
    final olderGacha = <String, SnapshotGachaEntry>{
      for (final g in older.gachaRecords) g.gachaId.value: g,
    };
    final newerGacha = <String, SnapshotGachaEntry>{
      for (final g in newer.gachaRecords) g.gachaId.value: g,
    };
    final allGachaKeys = <String>{...olderGacha.keys, ...newerGacha.keys}
        .toList()
      ..sort();
    final gachaDeltas = <GachaCounterDelta>[];
    for (final key in allGachaKeys) {
      final beforeNum = olderGacha[key]?.num;
      final afterNum = newerGacha[key]?.num;
      if (beforeNum != afterNum) {
        gachaDeltas.add(
          GachaCounterDelta(
            gachaId: DecimalId(key),
            beforeNum: beforeNum,
            afterNum: afterNum,
          ),
        );
      }
    }

    return SnapshotDiff(
      accountKey: newer.accountKey,
      olderSnapshotId: older.snapshotId,
      newerSnapshotId: newer.snapshotId,
      olderServerAtUtc: older.serverAtUtc,
      newerServerAtUtc: newer.serverAtUtc,
      currencyDeltas: currencyDeltas,
      inventoryDeltas: inventoryDeltas,
      cardDeltas: cardDeltas,
      bondDeltas: bondDeltas,
      gachaDeltas: gachaDeltas,
    );
  }

  static Map<String, String> _diffCardFields(
    SnapshotOwnedCardEntry a,
    SnapshotOwnedCardEntry b,
  ) {
    final changes = <String, String>{};
    void check(String key, Object? before, Object? after) {
      if (before != after) {
        changes[key] = '$before → $after';
      }
    }

    check('lv', a.lv, b.lv);
    check('limitCount', a.limitCount, b.limitCount);
    check('npLv', a.npLv, b.npLv);
    check('skillLv1', a.skillLv1, b.skillLv1);
    check('skillLv2', a.skillLv2, b.skillLv2);
    check('skillLv3', a.skillLv3, b.skillLv3);
    check('grailExceedCount', a.grailExceedCount, b.grailExceedCount);
    check('adjustHp', a.adjustHp, b.adjustHp);
    check('adjustAtk', a.adjustAtk, b.adjustAtk);
    check('inStorage', a.inStorage, b.inStorage);
    check('isLocked', a.isLocked, b.isLocked);
    check('isGrand', a.isGrand, b.isGrand);
    check('appendUnlockMask', a.appendUnlockMask, b.appendUnlockMask);
    if (a.appendLvs.join(',') != b.appendLvs.join(',')) {
      changes['appendLvs'] = '${a.appendLvs} → ${b.appendLvs}';
    }
    if (a.cmdCodes.join(',') != b.cmdCodes.join(',')) {
      changes['cmdCodes'] = '${a.cmdCodes} → ${b.cmdCodes}';
    }
    if (a.cmdCardStrengthen.join(',') != b.cmdCardStrengthen.join(',')) {
      changes['cmdCardStrengthen'] =
          '${a.cmdCardStrengthen} → ${b.cmdCardStrengthen}';
    }
    return changes;
  }
}
