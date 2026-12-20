// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

/// Canonical FGO item IDs verified against locked Chaldea `item.dart`.
final DecimalId kQuartzFragmentItemId = DecimalId('16');
final DecimalId kSummonTicketItemId = DecimalId('4001');
final DecimalId kGoldAppleItemId = DecimalId('100');
final DecimalId kSilverAppleItemId = DecimalId('101');
final DecimalId kBronzeAppleItemId = DecimalId('102');

/// Projected snapshot baseline for P3.03 quartz savings accounting, preserving
/// `DataPresence<int>` missing states separately from explicit `0`.
final class QuartzSnapshotBaseline {
  const QuartzSnapshotBaseline({
    required this.snapshotId,
    required this.snapshotAtUtc,
    required this.inventory,
    required this.freeStonePresence,
    required this.paidStonePresence,
    required this.ticketPresence,
    required this.fragmentPresence,
    required this.totalLoginCount,
    required this.seqLoginCount,
  });

  final String snapshotId;
  final DateTime snapshotAtUtc;
  final QuartzInventory inventory;
  final DataPresence<int> freeStonePresence;
  final DataPresence<int> paidStonePresence;
  final DataPresence<int> ticketPresence;
  final DataPresence<int> fragmentPresence;
  final int totalLoginCount;
  final int seqLoginCount;
}

/// Projects a Layer-2 [AccountSnapshotRecord] into an integer-exact
/// [QuartzSnapshotBaseline] without mutating the snapshot or merging currencies.
QuartzSnapshotBaseline mapSnapshotToQuartzBaseline(
  AccountSnapshotRecord snapshot,
) {
  DataPresence<int> ticket = const DataPresence<int>.missing();
  DataPresence<int> fragment = const DataPresence<int>.missing();
  int goldApples = 0;
  int silverApples = 0;
  int bronzeApples = 0;

  for (final SnapshotInventoryEntry entry in snapshot.inventory) {
    if (entry.itemId == kSummonTicketItemId) {
      ticket = entry.quantity;
    } else if (entry.itemId == kQuartzFragmentItemId) {
      fragment = entry.quantity;
    } else if (entry.itemId == kGoldAppleItemId) {
      goldApples = entry.quantity.valueOrNull ?? 0;
    } else if (entry.itemId == kSilverAppleItemId) {
      silverApples = entry.quantity.valueOrNull ?? 0;
    } else if (entry.itemId == kBronzeAppleItemId) {
      bronzeApples = entry.quantity.valueOrNull ?? 0;
    }
  }

  final int freeVal = snapshot.freeStone.valueOrNull ?? 0;
  final int paidVal = snapshot.chargeStone.valueOrNull ?? 0;
  final int ticketVal = ticket.valueOrNull ?? 0;
  final int fragVal = fragment.valueOrNull ?? 0;

  return QuartzSnapshotBaseline(
    snapshotId: snapshot.snapshotId,
    snapshotAtUtc: (snapshot.serverAtUtc ?? snapshot.importedAtUtc).toUtc(),
    inventory: QuartzInventory(
      freeStone: freeVal < 0 ? 0 : freeVal,
      paidStone: paidVal < 0 ? 0 : paidVal,
      summonTicket: ticketVal < 0 ? 0 : ticketVal,
      saintQuartzFragments: fragVal < 0 ? 0 : fragVal,
      goldApples: goldApples < 0 ? 0 : goldApples,
      silverApples: silverApples < 0 ? 0 : silverApples,
      bronzeApples: bronzeApples < 0 ? 0 : bronzeApples,
    ),
    freeStonePresence: snapshot.freeStone,
    paidStonePresence: snapshot.chargeStone,
    ticketPresence: ticket,
    fragmentPresence: fragment,
    totalLoginCount: snapshot.totalLoginCount.valueOrNull ?? 0,
    seqLoginCount: snapshot.seqLoginCount.valueOrNull ?? 0,
  );
}
