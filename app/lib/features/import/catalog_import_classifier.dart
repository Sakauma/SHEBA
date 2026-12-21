// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Bridges a verified, versioned [DataCatalog] into the pure account import
/// classifier port without storing catalog answers inside Layer-2 snapshots.
final class CatalogImportClassifier implements ImportCatalogClassifier {
  const CatalogImportClassifier(this.catalog);

  final DataCatalog catalog;

  @override
  OwnedCardKind classifyCard(DecimalId svtId) {
    if (catalog.findServant(svtId) != null) {
      return OwnedCardKind.servant;
    }
    if (catalog.findCraftEssence(svtId) != null) {
      return OwnedCardKind.craftEssence;
    }
    return OwnedCardKind.unknown;
  }

  @override
  InventoryItemKind classifyItem(DecimalId itemId) {
    return catalog.findItem(itemId) != null
        ? InventoryItemKind.item
        : InventoryItemKind.unknown;
  }

  @override
  String? authoritativeUserGameCurrencyForItem(DecimalId itemId) {
    return switch (itemId.value) {
      '1' => 'qp',
      '2' => 'stone',
      '3' => 'manaPrism',
      '18' => 'rarePrism',
      _ => null,
    };
  }
}
