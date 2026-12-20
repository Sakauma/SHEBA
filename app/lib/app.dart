// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'bootstrap.dart';
import 'design/sheba_theme.dart';
import 'shell/workspace_view.dart';

export 'shell/workspace_view.dart' show kShebaAppTitle;

/// Root Flutter desktop application widget for SHEBA.
final class ShebaApp extends StatelessWidget {
  const ShebaApp({
    super.key,
    required this.dependencies,
  });

  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) {
    final controller = dependencies.workspaceController;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return MaterialApp(
          title: kShebaAppTitle,
          debugShowCheckedModeBanner: false,
          themeMode: _toThemeMode(controller.themePreference),
          theme: ShebaTheme.light(),
          darkTheme: ShebaTheme.dark(),
          home: ShebaWorkspacePage(controller: controller),
        );
      },
    );
  }

  static ThemeMode _toThemeMode(ThemePreference preference) {
    return switch (preference) {
      ThemePreference.system => ThemeMode.system,
      ThemePreference.light => ThemeMode.light,
      ThemePreference.dark => ThemeMode.dark,
    };
  }
}
