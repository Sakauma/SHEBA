// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'bootstrap.dart';
import 'shell/sheba_lens_mark.dart';
import 'shell/shell_controller.dart';

const String kShebaAppTitle = '示巴 · SHEBA';

/// Root Flutter desktop application widget for SHEBA.
final class ShebaApp extends StatelessWidget {
  const ShebaApp({
    super.key,
    required this.dependencies,
  });

  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) {
    final controller = dependencies.shellController;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return MaterialApp(
          title: kShebaAppTitle,
          debugShowCheckedModeBanner: false,
          themeMode: _toThemeMode(controller.themePreference),
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          home: ShebaShellPage(controller: controller),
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

  static ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? _ShellPalette.dark : _ShellPalette.light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: palette.primaryFill,
      onPrimary: palette.primaryOnFill,
      secondary: palette.accent,
      onSecondary: palette.primaryOnFill,
      error: palette.danger,
      onError: isDark ? const Color(0xFF10181F) : const Color(0xFFFFFFFF),
      surface: palette.surface,
      onSurface: palette.ink,
      outline: palette.controlBorder,
      outlineVariant: palette.edge,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.canvas,
      fontFamily: 'Microsoft YaHei UI',
      fontFamilyFallback: const [
        'Segoe UI Variable',
        'Segoe UI',
        'PingFang SC',
        'sans-serif',
      ],
      dividerColor: palette.edge,
      focusColor: palette.focusRing.withValues(alpha: 0.18),
      extensions: [palette],
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          fontSize: 26,
          height: 34 / 26,
          fontWeight: FontWeight.w600,
          color: palette.ink,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          height: 23 / 16,
          fontWeight: FontWeight.w600,
          color: palette.ink,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          height: 21 / 14,
          color: palette.ink,
        ),
        bodySmall: TextStyle(
          fontSize: 13,
          height: 19 / 13,
          color: palette.dim,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.primaryFill,
          foregroundColor: palette.primaryOnFill,
          minimumSize: const Size(88, 38),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.ink,
          side: BorderSide(color: palette.controlBorder),
          minimumSize: const Size(88, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}

final class _ShellPalette extends ThemeExtension<_ShellPalette> {
  const _ShellPalette({
    required this.canvas,
    required this.rail,
    required this.surface,
    required this.field,
    required this.ink,
    required this.dim,
    required this.edge,
    required this.controlBorder,
    required this.accent,
    required this.focusRing,
    required this.primaryFill,
    required this.primaryOnFill,
    required this.danger,
  });

  final Color canvas;
  final Color rail;
  final Color surface;
  final Color field;
  final Color ink;
  final Color dim;
  final Color edge;
  final Color controlBorder;
  final Color accent;
  final Color focusRing;
  final Color primaryFill;
  final Color primaryOnFill;
  final Color danger;

  static const light = _ShellPalette(
    canvas: Color(0xFFF6F8FA),
    rail: Color(0xFFEDF1F5),
    surface: Color(0xFFFFFFFF),
    field: Color(0xFFF0F3F6),
    ink: Color(0xFF182C3D),
    dim: Color(0xFF516578),
    edge: Color(0xFFDCE4EA),
    controlBorder: Color(0xFF8295A6),
    accent: Color(0xFF00796F),
    focusRing: Color(0xFF006E85),
    primaryFill: Color(0xFF006F68),
    primaryOnFill: Color(0xFFFFFFFF),
    danger: Color(0xFFB42318),
  );

  static const dark = _ShellPalette(
    canvas: Color(0xFF10181F),
    rail: Color(0xFF0C141B),
    surface: Color(0xFF17242E),
    field: Color(0xFF1F303E),
    ink: Color(0xFFE0EDF6),
    dim: Color(0xFFA2B9CC),
    edge: Color(0xFF2A3C4B),
    controlBorder: Color(0xFF5C7B94),
    accent: Color(0xFF68DFCE),
    focusRing: Color(0xFF7ED5FF),
    primaryFill: Color(0xFF70DFCE),
    primaryOnFill: Color(0xFF103631),
    danger: Color(0xFFFDA29B),
  );

  @override
  _ShellPalette copyWith({
    Color? canvas,
    Color? rail,
    Color? surface,
    Color? field,
    Color? ink,
    Color? dim,
    Color? edge,
    Color? controlBorder,
    Color? accent,
    Color? focusRing,
    Color? primaryFill,
    Color? primaryOnFill,
    Color? danger,
  }) {
    return _ShellPalette(
      canvas: canvas ?? this.canvas,
      rail: rail ?? this.rail,
      surface: surface ?? this.surface,
      field: field ?? this.field,
      ink: ink ?? this.ink,
      dim: dim ?? this.dim,
      edge: edge ?? this.edge,
      controlBorder: controlBorder ?? this.controlBorder,
      accent: accent ?? this.accent,
      focusRing: focusRing ?? this.focusRing,
      primaryFill: primaryFill ?? this.primaryFill,
      primaryOnFill: primaryOnFill ?? this.primaryOnFill,
      danger: danger ?? this.danger,
    );
  }

  @override
  _ShellPalette lerp(ThemeExtension<_ShellPalette>? other, double t) {
    if (other is! _ShellPalette) {
      return this;
    }
    return _ShellPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      field: Color.lerp(field, other.field, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      dim: Color.lerp(dim, other.dim, t)!,
      edge: Color.lerp(edge, other.edge, t)!,
      controlBorder: Color.lerp(controlBorder, other.controlBorder, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      focusRing: Color.lerp(focusRing, other.focusRing, t)!,
      primaryFill: Color.lerp(primaryFill, other.primaryFill, t)!,
      primaryOnFill: Color.lerp(primaryOnFill, other.primaryOnFill, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

final class _CycleRegionIntent extends Intent {
  const _CycleRegionIntent();
}

final class _FocusMainIntent extends Intent {
  const _FocusMainIntent();
}

/// Minimal P0.02 Windows desktop shell with honest empty-account entry.
final class ShebaShellPage extends StatefulWidget {
  const ShebaShellPage({
    super.key,
    required this.controller,
  });

  final ShellController controller;

  @override
  State<ShebaShellPage> createState() => _ShebaShellPageState();
}

final class _ShebaShellPageState extends State<ShebaShellPage> {
  final FocusScopeNode _railScope = FocusScopeNode(debugLabel: 'nav_rail');
  final FocusScopeNode _mainScope = FocusScopeNode(debugLabel: 'main_pane');

  @override
  void dispose() {
    _railScope.dispose();
    _mainScope.dispose();
    super.dispose();
  }

  void _cycleRegion() {
    if (_railScope.hasFocus) {
      _mainScope.requestFocus();
    } else {
      _railScope.requestFocus();
    }
  }

  void _focusMain() {
    _mainScope.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).extension<_ShellPalette>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = widget.controller;

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.f6): _CycleRegionIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _FocusMainIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _CycleRegionIntent: CallbackAction<_CycleRegionIntent>(
            onInvoke: (_) {
              _cycleRegion();
              return null;
            },
          ),
          _FocusMainIntent: CallbackAction<_FocusMainIntent>(
            onInvoke: (_) {
              _focusMain();
              return null;
            },
          ),
        },
        child: Scaffold(
          backgroundColor: palette.canvas,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final compactRail = constraints.maxWidth < 931;
              return Row(
                children: [
                  FocusScope(
                    node: _railScope,
                    child: FocusTraversalGroup(
                      policy: OrderedTraversalPolicy(),
                      child: _NavigationRail(
                        controller: controller,
                        palette: palette,
                        compact: compactRail,
                        isDark: isDark,
                      ),
                    ),
                  ),
                  Expanded(
                    child: FocusScope(
                      node: _mainScope,
                      autofocus: true,
                      child: FocusTraversalGroup(
                        policy: OrderedTraversalPolicy(),
                        child: _MainWorkspacePane(
                          controller: controller,
                          palette: palette,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

final class _NavigationRail extends StatelessWidget {
  const _NavigationRail({
    required this.controller,
    required this.palette,
    required this.compact,
    required this.isDark,
  });

  final ShellController controller;
  final _ShellPalette palette;
  final bool compact;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final activeAccount = controller.activeAccount;

    return Container(
      width: compact ? 72 : 208,
      decoration: BoxDecoration(
        color: palette.rail,
        border: Border(right: BorderSide(color: palette.edge)),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 14,
        vertical: 16,
      ),
      child: Column(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            label: kShebaAppTitle,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 0 : 6,
                vertical: 8,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  ShebaLensMark(size: 36, color: palette.accent),
                  if (!compact) ...[
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '示巴',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5,
                            color: palette.ink,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'SHEBA',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 3.0,
                            color: palette.accent,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _RailNavButton(
            key: const Key('nav_workspace'),
            icon: Icons.space_dashboard_outlined,
            label: '工作区',
            selected: controller.route == ShellRoute.workspace,
            compact: compact,
            palette: palette,
            onPressed: () => controller.selectRoute(ShellRoute.workspace),
          ),
          const SizedBox(height: 4),
          _RailNavButton(
            key: const Key('nav_accounts'),
            icon: Icons.badge_outlined,
            label: '账号档案',
            selected: controller.route == ShellRoute.accounts,
            compact: compact,
            palette: palette,
            onPressed: () => controller.selectRoute(ShellRoute.accounts),
          ),
          const Spacer(),
          Divider(height: 24, color: palette.edge),
          _RailNavButton(
            key: const Key('theme_toggle_button'),
            icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            label: isDark ? '切换浅色' : '切换深色',
            selected: false,
            compact: compact,
            palette: palette,
            onPressed: () =>
                controller.toggleBrightness(currentlyDark: isDark),
          ),
          const SizedBox(height: 10),
          Tooltip(
            message: activeAccount == null
                ? '未载入账号'
                : '${activeAccount.alias} (${activeAccount.region.displayName})',
            child: Container(
              key: const Key('rail_account_status'),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6 : 10,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.edge),
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Icon(
                    activeAccount == null
                        ? Icons.person_off_outlined
                        : Icons.person_outline,
                    size: 18,
                    color: activeAccount == null ? palette.dim : palette.accent,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeAccount?.alias ?? '未载入账号',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: palette.ink,
                            ),
                          ),
                          Text(
                            activeAccount == null
                                ? '等待导入'
                                : activeAccount.region.displayName,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.dim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _RailNavButton extends StatelessWidget {
  const _RailNavButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.palette,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool compact;
  final _ShellPalette palette;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final button = TextButton(
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 8),
        ),
        alignment: compact ? Alignment.center : Alignment.centerLeft,
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (selected) {
            return palette.surface;
          }
          if (states.contains(WidgetState.hovered)) {
            return palette.surface.withValues(alpha: 0.7);
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStatePropertyAll(
          selected ? palette.accent : palette.dim,
        ),
        shape: WidgetStateProperty.resolveWith((states) {
          final isFocused = states.contains(WidgetState.focused);
          return RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: isFocused
                ? BorderSide(color: palette.focusRing, width: 2)
                : BorderSide.none,
          );
        }),
      ),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(icon, size: 18),
          if (!compact) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: compact ? Tooltip(message: label, child: button) : button,
    );
  }
}

final class _MainWorkspacePane extends StatelessWidget {
  const _MainWorkspacePane({
    required this.controller,
    required this.palette,
  });

  final ShellController controller;
  final _ShellPalette palette;

  @override
  Widget build(BuildContext context) {
    final startupError = controller.startupError;
    if (startupError != null) {
      return _CenteredCard(
        palette: palette,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, color: palette.danger, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    startupError.summary,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            if (startupError.nextAction != null) ...[
              const SizedBox(height: 10),
              Text(
                startupError.nextAction!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      );
    }

    return switch (controller.route) {
      ShellRoute.workspace => _WorkspaceEmptyOrActiveView(
          controller: controller,
          palette: palette,
        ),
      ShellRoute.accounts => _AccountsStatusView(
          controller: controller,
          palette: palette,
        ),
    };
  }
}

final class _WorkspaceEmptyOrActiveView extends StatelessWidget {
  const _WorkspaceEmptyOrActiveView({
    required this.controller,
    required this.palette,
  });

  final ShellController controller;
  final _ShellPalette palette;

  @override
  Widget build(BuildContext context) {
    final activeAccount = controller.activeAccount;
    if (activeAccount == null) {
      return _CenteredCard(
        key: const Key('empty_account_entry'),
        palette: palette,
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: '空账号入口',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ShebaLensMark(size: 32, color: palette.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '未载入账号',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '当前没有本地账号档案。进入账号档案查看本地存储状态。',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: palette.dim,
                    ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('open_accounts_button'),
                onPressed: () => controller.selectRoute(ShellRoute.accounts),
                child: const Text('打开账号档案'),
              ),
            ],
          ),
        ),
      );
    }

    return _CenteredCard(
      key: const Key('active_account_workspace'),
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${activeAccount.alias} · ${activeAccount.region.displayName}',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 10),
          Text(
            '当前账号暂无已打开的工作区计划。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

final class _AccountsStatusView extends StatelessWidget {
  const _AccountsStatusView({
    required this.controller,
    required this.palette,
  });

  final ShellController controller;
  final _ShellPalette palette;

  @override
  Widget build(BuildContext context) {
    final accounts = controller.accounts;
    return _CenteredCard(
      key: const Key('accounts_status_view'),
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '账号档案',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 12),
          if (accounts.isEmpty) ...[
            Text(
              '暂无本地账号档案。国服与日服账号将按独立身份隔离存储。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.dim,
                  ),
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              key: const Key('back_to_workspace_button'),
              onPressed: () => controller.selectRoute(ShellRoute.workspace),
              child: const Text('返回工作区'),
            ),
          ] else ...[
            for (final account in accounts) ...[
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(
                    color: controller.activeAccountKey == account.accountKey
                        ? palette.accent
                        : palette.edge,
                  ),
                ),
                title: Text(account.alias),
                subtitle: Text(account.region.displayName),
                trailing: controller.activeAccountKey == account.accountKey
                    ? Icon(Icons.check, color: palette.accent)
                    : null,
                onTap: () => controller.selectAccount(account.accountKey),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('back_to_workspace_button'),
              onPressed: () => controller.selectRoute(ShellRoute.workspace),
              child: const Text('返回工作区'),
            ),
          ],
        ],
      ),
    );
  }
}

final class _CenteredCard extends StatelessWidget {
  const _CenteredCard({
    super.key,
    required this.palette,
    required this.child,
  });

  final _ShellPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            color: palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: palette.edge),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
