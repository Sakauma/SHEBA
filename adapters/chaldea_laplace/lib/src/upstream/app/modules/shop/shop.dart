// SPDX-License-Identifier: AGPL-3.0-only
// Headless UI detail page stub for unused gamedata routeTo() helper.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class ShopDetailPage extends StatelessWidget {
  const ShopDetailPage({super.key, this.id, this.shop, this.detail, this.region});
  final int? id;
  final Object? shop;
  final Object? detail;
  final Object? region;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
