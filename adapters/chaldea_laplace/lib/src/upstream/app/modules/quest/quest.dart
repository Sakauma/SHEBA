// SPDX-License-Identifier: AGPL-3.0-only
// Headless UI detail page stub for unused gamedata routeTo() helper.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class QuestDetailPage extends StatelessWidget {
  const QuestDetailPage({super.key, this.quest, this.detail, this.phase, this.region});
  final Object? quest;
  final Object? detail;
  final int? phase;
  final Object? region;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
