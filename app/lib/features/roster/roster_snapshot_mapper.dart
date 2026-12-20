// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

final RegExp _digitsOnlyPattern = RegExp(r'^\d+$');
final RegExp _syntheticCoinKeyPattern = RegExp(r'^990001(\d{10})$');
final RegExp _syntheticEquipKeyPattern = RegExp(r'^990002(\d{10})$');
final RegExp _leadingZerosPattern = RegExp(r'^0+(?=\d)');

/// Bridges a Layer-2 [AccountSnapshotRecord] (`packages/account`) into the
/// decoupled [RosterAccountInput] consumed by [RosterViewBuilder]
/// (`packages/game_data`) without coupling the two packages.
///
/// Decodes P1.02 synthetic namespaces (`userEquip:<equipId>` / `990002...` and
/// `userSvtCoin:<svtId>` / `990001...`) back to canonical IDs so Mystic Codes
/// and Servant Coins join cleanly against [DataCatalog].
RosterAccountInput mapSnapshotToRosterInput({
  required AccountSnapshotRecord snapshot,
  required Region region,
}) {
  return RosterAccountInput(
    accountKey: snapshot.accountKey,
    region: region,
    snapshotId: snapshot.snapshotId,
    snapshotDataVersion: snapshot.dataVersion,
    ownedCards: [
      for (final card in snapshot.ownedCards)
        RosterOwnedCardInput(
          instanceId: card.instanceId,
          cardId: card.svtId,
          cardKind: switch (card.cardKind) {
            OwnedCardKind.servant => RosterCardKind.servant,
            OwnedCardKind.craftEssence => RosterCardKind.craftEssence,
            OwnedCardKind.unknown => RosterCardKind.unknown,
          },
          inStorage: card.inStorage,
          isLocked: card.isLocked,
          isGrand: card.isGrand,
          level: card.lv,
          ascension: card.limitCount,
          skillLevels: [card.skillLv1, card.skillLv2, card.skillLv3],
          npLevel: card.npLv,
          grailExceedCount: card.grailExceedCount,
          hpFou: card.adjustHp,
          atkFou: card.adjustAtk,
          appendLevels: card.appendLvs,
          commandCodeIds: [
            for (final code in card.cmdCodes)
              code == null || code <= 0 ? null : DecimalId(code.toString()),
          ],
          limitBreak: card.limitCount,
        ),
    ],
    bonds: [
      for (final bond in snapshot.bonds)
        RosterBondInput(
          bondGroupId: bond.bondGroupId,
          svtId: bond.svtId,
          points: bond.points,
          rank: bond.rank,
          exceedCount: bond.exceedCount,
          unlockedMaxRank: bond.unlockedMaxRank,
          unlockedRankSource: bond.unlockedRankSource,
          costumeIds: bond.costumeIds,
        ),
    ],
    inventory: [
      for (final item in snapshot.inventory) _mapInventoryEntry(item),
    ],
  );
}

RosterInventoryInput _mapInventoryEntry(SnapshotInventoryEntry item) {
  switch (item.itemKind) {
    case InventoryItemKind.mysticCode:
      return RosterInventoryInput(
        itemId: _decodeMysticCodeId(item),
        quantity: item.quantity,
        itemKind: RosterInventoryKind.mysticCode,
      );
    case InventoryItemKind.svtCoin:
      return RosterInventoryInput(
        itemId: item.itemId,
        quantity: item.quantity,
        itemKind: RosterInventoryKind.svtCoin,
        relatedSvtId: _decodeCoinRelatedSvtId(item),
      );
    case InventoryItemKind.item:
      return RosterInventoryInput(
        itemId: item.itemId,
        quantity: item.quantity,
        itemKind: RosterInventoryKind.item,
      );
    case InventoryItemKind.unknown:
      return RosterInventoryInput(
        itemId: item.itemId,
        quantity: item.quantity,
        itemKind: RosterInventoryKind.unknown,
      );
  }
}

DecimalId _decodeMysticCodeId(SnapshotInventoryEntry item) {
  const prefix = 'userEquip:';
  if (item.sourceTable.startsWith(prefix)) {
    final suffix = item.sourceTable.substring(prefix.length).trim();
    if (_digitsOnlyPattern.hasMatch(suffix)) {
      return DecimalId(suffix.replaceFirst(_leadingZerosPattern, ''));
    }
  }
  final match = _syntheticEquipKeyPattern.firstMatch(item.itemId.value);
  if (match != null) {
    return DecimalId(match.group(1)!.replaceFirst(_leadingZerosPattern, ''));
  }
  return item.itemId;
}

DecimalId? _decodeCoinRelatedSvtId(SnapshotInventoryEntry item) {
  const prefix = 'userSvtCoin:';
  if (item.sourceTable.startsWith(prefix)) {
    final suffix = item.sourceTable.substring(prefix.length).trim();
    if (_digitsOnlyPattern.hasMatch(suffix)) {
      return DecimalId(suffix.replaceFirst(_leadingZerosPattern, ''));
    }
  }
  final match = _syntheticCoinKeyPattern.firstMatch(item.itemId.value);
  if (match != null) {
    return DecimalId(match.group(1)!.replaceFirst(_leadingZerosPattern, ''));
  }
  return null;
}
