// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'import/models.dart';
import 'snapshot.dart';

/// Projects a card kind from the verified catalog classifier rather than from
/// persisted card-kind guesses or ID ranges.
OwnedCardKind projectCardClassification(
  DecimalId svtId,
  ImportCatalogClassifier classifier,
) => classifier.classifyCard(svtId);

/// Projects an inventory kind from the verified catalog classifier while
/// preserving structural kinds (servant coins and mystic codes) derived from
/// their source tables.
InventoryItemKind projectItemClassification(
  DecimalId itemId,
  InventoryItemKind storedKind,
  ImportCatalogClassifier classifier,
) {
  if (storedKind == InventoryItemKind.svtCoin ||
      storedKind == InventoryItemKind.mysticCode) {
    return storedKind;
  }
  return classifier.classifyItem(itemId);
}

/// Returns a derived, immutable snapshot projection classified according to
/// [catalogClassifier]. The persisted Layer-2 snapshot is never modified.
AccountSnapshotRecord projectSnapshotClassification(
  AccountSnapshotRecord snapshot, {
  required ImportCatalogClassifier catalogClassifier,
}) {
  return AccountSnapshotRecord(
    snapshotId: snapshot.snapshotId,
    accountKey: snapshot.accountKey,
    importedAtUtc: snapshot.importedAtUtc,
    sourceKind: snapshot.sourceKind,
    sourceVersion: snapshot.sourceVersion,
    dataVersion: snapshot.dataVersion,
    completeness: snapshot.completeness,
    serverAtUtc: snapshot.serverAtUtc,
    revertedFromSnapshotId: snapshot.revertedFromSnapshotId,
    softDeletedAtUtc: snapshot.softDeletedAtUtc,
    masterLv: snapshot.masterLv,
    masterName: snapshot.masterName,
    qp: snapshot.qp,
    freeStone: snapshot.freeStone,
    chargeStone: snapshot.chargeStone,
    totalStone: snapshot.totalStone,
    stoneConflictDelta: snapshot.stoneConflictDelta,
    manaPrism: snapshot.manaPrism,
    rarePrism: snapshot.rarePrism,
    actMax: snapshot.actMax,
    totalLoginCount: snapshot.totalLoginCount,
    seqLoginCount: snapshot.seqLoginCount,
    lastLoginAtUtc: snapshot.lastLoginAtUtc,
    issues: snapshot.issues,
    inventory: <SnapshotInventoryEntry>[
      for (final item in snapshot.inventory)
        SnapshotInventoryEntry(
          itemId: item.itemId,
          quantity: item.quantity,
          itemKind: projectItemClassification(
            item.itemId,
            item.itemKind,
            catalogClassifier,
          ),
          sourceTable: item.sourceTable,
        ),
    ],
    ownedCards: <SnapshotOwnedCardEntry>[
      for (final card in snapshot.ownedCards)
        SnapshotOwnedCardEntry(
          instanceId: card.instanceId,
          svtId: card.svtId,
          cardKind: projectCardClassification(card.svtId, catalogClassifier),
          inStorage: card.inStorage,
          statusFlags: card.statusFlags,
          isLocked: card.isLocked,
          isGrand: card.isGrand,
          lv: card.lv,
          limitCount: card.limitCount,
          dispLimitCount: card.dispLimitCount,
          transformVal: card.transformVal,
          dispLimitCount2: card.dispLimitCount2,
          skillLv1: card.skillLv1,
          skillLv2: card.skillLv2,
          skillLv3: card.skillLv3,
          npLv: card.npLv,
          grailExceedCount: card.grailExceedCount,
          adjustHp: card.adjustHp,
          adjustAtk: card.adjustAtk,
          appendUnlockMask: card.appendUnlockMask,
          appendLvs: card.appendLvs,
          cmdCodes: card.cmdCodes,
          cmdCardStrengthen: card.cmdCardStrengthen,
          createdAtUtc: card.createdAtUtc,
        ),
    ],
    bonds: snapshot.bonds,
    gachaRecords: snapshot.gachaRecords,
    eventProgress: snapshot.eventProgress,
  );
}
