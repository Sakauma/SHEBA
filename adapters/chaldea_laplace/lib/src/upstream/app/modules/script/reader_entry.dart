// SPDX-License-Identifier: AGPL-3.0-only
// Headless UI detail page stub for unused gamedata routeTo() helper.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class ScriptIdLoadingPage extends StatelessWidget {
  const ScriptIdLoadingPage({super.key, this.scriptId, this.script, this.region});
  final String? scriptId;
  final Object? script;
  final Object? region;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

typedef ScriptReaderPage = ScriptIdLoadingPage;
