// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'bootstrap.dart';
import 'design/sheba_theme.dart';
import 'shell/workspace_view.dart';

export 'shell/workspace_view.dart' show kShebaAppTitle;

/// Root Flutter desktop application widget for SHEBA.
final class ShebaApp extends StatefulWidget {
  const ShebaApp({
    super.key,
    required this.dependencies,
  });

  final AppDependencies dependencies;

  @override
  State<ShebaApp> createState() => _ShebaAppState();
}

final class _ShebaAppState extends State<ShebaApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.dependencies.workspaceController.attachTimeBoundaryWatch();
  }

  @override
  void didUpdateWidget(covariant ShebaApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dependencies != widget.dependencies) {
      oldWidget.dependencies.workspaceController.detachTimeBoundaryWatch();
      widget.dependencies.workspaceController.attachTimeBoundaryWatch();
    }
  }

  @override
  void dispose() {
    widget.dependencies.workspaceController.detachTimeBoundaryWatch();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = widget.dependencies.workspaceController;
    if (state == AppLifecycleState.resumed) {
      controller.handleAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      controller.handleAppPaused();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.dependencies.workspaceController;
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
