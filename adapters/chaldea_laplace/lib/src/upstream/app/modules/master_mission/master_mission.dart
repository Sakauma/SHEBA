// SPDX-License-Identifier: AGPL-3.0-only
// Headless UI detail page stub for unused gamedata routeTo() helper.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class MasterMissionDetailPage extends StatelessWidget {
  const MasterMissionDetailPage({
    super.key,
    this.id,
    this.mission,
    this.masterMission,
    this.detail,
    this.region,
  });

  final int? id;
  final Object? mission;
  final Object? masterMission;
  final Object? detail;
  final Object? region;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

typedef MasterMissionPage = MasterMissionDetailPage;
