// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import '../design/sheba_components.dart';
import '../design/sheba_formatters.dart';
import '../design/sheba_split_pane.dart';
import '../design/sheba_theme.dart';
import '../features/battle/battle_editor_view.dart';
import '../features/bond/bond_overview_view.dart';
import '../features/events/event_drops_view.dart';
import '../features/material/material_development_view.dart';
import '../features/planner/planner_models.dart';
import '../features/planner/planner_panels.dart';
import '../features/quartz/quartz_ledger_view.dart';
import '../features/roster/roster_dex_view.dart';
import 'sheba_lens_mark.dart';
import 'workspace_controller.dart';
import 'workspace_models.dart';
import 'workspace_shortcuts.dart';

const String kShebaAppTitle = '示巴 · SHEBA';

/// Main responsive multi-tab desktop workspace shell (`04-UI-SPEC.md`).
final class ShebaWorkspacePage extends StatefulWidget {
  const ShebaWorkspacePage({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<ShebaWorkspacePage> createState() => _ShebaWorkspacePageState();
}

final class _ShebaWorkspacePageState extends State<ShebaWorkspacePage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  final FocusScopeNode _railScope = FocusScopeNode(debugLabel: 'nav_rail');
  final FocusScopeNode _tabBarScope = FocusScopeNode(debugLabel: 'tab_bar');
  final FocusScopeNode _mainScope = FocusScopeNode(debugLabel: 'main_pane');
  final FocusScopeNode _inspectorScope = FocusScopeNode(
    debugLabel: 'inspector_pane',
  );

  final ScrollController _workspaceScroll = ScrollController();
  WorkspaceTabKey? _boundScrollTabKey;
  bool _inspectorExpandedCompact = true;

  WorkspaceController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleControllerChanged);
    _workspaceScroll.addListener(_handleScrollMoved);
    _boundScrollTabKey = _controller.activeTab?.key;
  }

  @override
  void didUpdateWidget(ShebaWorkspacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _boundScrollTabKey = widget.controller.activeTab?.key;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_handleControllerChanged);
    _workspaceScroll
      ..removeListener(_handleScrollMoved)
      ..dispose();
    _railScope.dispose();
    _tabBarScope.dispose();
    _mainScope.dispose();
    _inspectorScope.dispose();
    super.dispose();
  }

  void _handleScrollMoved() {
    final key = _boundScrollTabKey;
    if (key != null && _workspaceScroll.hasClients) {
      _controller.recordTabScrollOffset(key, _workspaceScroll.offset);
    }
  }

  void _handleControllerChanged() {
    final currentTab = _controller.activeTab;
    final nextKey = currentTab?.key;
    if (nextKey != _boundScrollTabKey) {
      _boundScrollTabKey = nextKey;
      final targetOffset = currentTab?.scrollOffset ?? 0.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_workspaceScroll.hasClients) {
          return;
        }
        final clamped = targetOffset.clamp(
          0.0,
          _workspaceScroll.position.maxScrollExtent,
        );
        _workspaceScroll.jumpTo(clamped);
      });
    }
  }

  List<FocusScopeNode> _mountedLandmarkScopes() {
    return [
      for (final scope in [
        _railScope,
        _tabBarScope,
        _mainScope,
        _inspectorScope,
      ])
        if (scope.context != null &&
            scope.descendants.any((node) => node.canRequestFocus))
          scope,
    ];
  }

  void _focusIntoScope(FocusScopeNode scope) {
    final firstFocusable = scope.traversalDescendants
        .cast<FocusNode?>()
        .firstWhere(
          (node) => node != null && node.canRequestFocus && !node.skipTraversal,
          orElse: () => null,
        );
    if (firstFocusable != null) {
      firstFocusable.requestFocus();
    } else {
      scope.requestFocus();
    }
  }

  void _cycleRegion({required bool reverse}) {
    final scopes = _mountedLandmarkScopes();
    if (scopes.isEmpty) {
      return;
    }
    var currentIdx = scopes.indexWhere((s) => s.hasFocus);
    if (currentIdx < 0) {
      _focusIntoScope(reverse ? scopes.last : scopes.first);
      return;
    }
    final nextIdx = reverse
        ? (currentIdx - 1 + scopes.length) % scopes.length
        : (currentIdx + 1) % scopes.length;
    _focusIntoScope(scopes[nextIdx]);
  }

  void _dismissOrFocusMain() {
    final scaffoldState = _scaffoldKey.currentState;
    if (scaffoldState != null && scaffoldState.isDrawerOpen) {
      Navigator.of(context).pop();
      return;
    }
    _focusIntoScope(_mainScope);
  }

  void _openCommandPalette() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final entries = <ShebaCommandEntry>[
      for (var i = 0; i < _controller.tabs.length; i++)
        ShebaCommandEntry(
          id: 'tab_$i',
          title: _controller.tabs[i].title,
          subtitle: _controller.tabs[i].isDirty ? '已打开标签 · 未保存' : '已打开标签',
          icon: Icons.description_outlined,
          onExecute: () => _controller.activateTab(i),
        ),
      if (_controller.hasAccounts)
        ShebaCommandEntry(
          id: 'new_draft',
          title: '新建计划草稿',
          subtitle: '在当前账号下创建新的空白计划标签',
          icon: Icons.note_add_outlined,
          onExecute: _controller.createBlankPlanDraft,
        ),
      if (_controller.activeTab != null)
        ShebaCommandEntry(
          id: 'duplicate_tab',
          title: '复制当前标签为独立草稿',
          subtitle: '深拷贝预算、活动与选项，不与原标签互相覆盖',
          icon: Icons.content_copy_outlined,
          onExecute: _controller.duplicateActiveTab,
        ),
      if (_controller.canUndoClose)
        ShebaCommandEntry(
          id: 'reopen_tab',
          title: '恢复最近关闭的标签',
          subtitle: '撤销关闭并恢复草稿编辑状态',
          icon: Icons.restore_outlined,
          shortcutHint: 'Ctrl+Shift+T',
          onExecute: _controller.undoCloseTab,
        ),
      ShebaCommandEntry(
        id: 'route_workspace',
        title: '切换到工作区',
        subtitle: '查看已打开标签与当前计划',
        icon: Icons.space_dashboard_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.workspace),
      ),
      ShebaCommandEntry(
        id: 'route_roster',
        title: '切换到图鉴',
        subtitle: '浏览游戏资料目录、账号持有实例与共享羁绊',
        icon: Icons.menu_book_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.roster),
      ),
      ShebaCommandEntry(
        id: 'route_development',
        title: '切换到养成',
        subtitle: '管理从者养成目标、消耗拆解与本轮素材需求',
        icon: Icons.upgrade_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.development),
      ),
      ShebaCommandEntry(
        id: 'route_events',
        title: '切换到活动',
        subtitle: '筛选参与活动、配置礼装加成与查看直接掉落统计',
        icon: Icons.event_available_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.events),
      ),
      ShebaCommandEntry(
        id: 'route_bond',
        title: '切换到羁绊',
        subtitle: '核验已解锁羁绊上限、下一奖励门槛与独立梦火建议',
        icon: Icons.favorite_border,
        onExecute: () => _controller.selectRoute(ShellRoute.bond),
      ),
      ShebaCommandEntry(
        id: 'route_summon',
        title: '切换到召唤',
        subtitle: '查看分币种攒石台账、逐池结余与双向羁绊联动',
        icon: Icons.auto_awesome_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.summon),
      ),
      ShebaCommandEntry(
        id: 'route_battle',
        title: '切换到战斗',
        subtitle: '编辑共用时间线并执行离线最低乱数逐回合验证',
        icon: Icons.sports_martial_arts_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.battle),
      ),
      ShebaCommandEntry(
        id: 'route_accounts',
        title: '切换到账号档案',
        subtitle: '查看或切换国服 / 日服本地档案',
        icon: Icons.badge_outlined,
        onExecute: () => _controller.selectRoute(ShellRoute.accounts),
      ),
      ShebaCommandEntry(
        id: 'toggle_theme',
        title: isDark ? '切换为浅色主题' : '切换为深色主题',
        subtitle: '立即应用并持久化外观偏好',
        icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        onExecute: () => _controller.toggleBrightness(currentlyDark: isDark),
      ),
      for (final account in _controller.accounts)
        ShebaCommandEntry(
          id: 'account_${account.accountKey.value}',
          title: '切换账号：${account.alias}',
          subtitle: account.region.displayName,
          icon: Icons.person_outline,
          onExecute: () {
            _controller.selectAccount(account.accountKey);
            _controller.selectRoute(ShellRoute.workspace);
          },
        ),
    ];

    unawaited(showShebaCommandPalette(context: context, entries: entries));
  }

  Future<void> _openEventScopeDialog(WorkspaceTab tab) async {
    final draft = tab.planDraft;
    if (draft == null) {
      return;
    }
    final previousFocus = FocusManager.instance.primaryFocus;
    final working = [for (final e in draft.events) e.copyWith()];
    try {
      final applied = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                key: const Key('event_scope_dialog'),
                title: const Text('参与活动'),
                content: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: working.isEmpty
                      ? Text(
                          '当前没有可选的活动统计数据。',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      : SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < working.length; i++)
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: working[i].selected,
                                  title: Text(working[i].name),
                                  subtitle: working[i].hasStats
                                      ? null
                                      : const Text('无掉落统计'),
                                  onChanged: working[i].hasStats
                                      ? (checked) {
                                          setDialogState(() {
                                            working[i] = working[i].copyWith(
                                              selected: checked ?? false,
                                            );
                                          });
                                        }
                                      : null,
                                ),
                            ],
                          ),
                        ),
                ),
                actions: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    key: const Key('event_scope_apply_button'),
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('应用'),
                  ),
                ],
              );
            },
          );
        },
      );
      if (applied == true && mounted) {
        await _controller.updateActivePlanDraft(
          (current) => current.copyWith(events: working),
        );
      }
    } finally {
      if (previousFocus != null && previousFocus.canRequestFocus) {
        previousFocus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return Shortcuts(
      shortcuts: kShebaWorkspaceShortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          OpenCommandPaletteIntent: CallbackAction<OpenCommandPaletteIntent>(
            onInvoke: (_) {
              _openCommandPalette();
              return null;
            },
          ),
          NextTabIntent: CallbackAction<NextTabIntent>(
            onInvoke: (_) {
              _controller.cycleTab(reverse: false);
              return null;
            },
          ),
          PreviousTabIntent: CallbackAction<PreviousTabIntent>(
            onInvoke: (_) {
              _controller.cycleTab(reverse: true);
              return null;
            },
          ),
          CloseActiveTabIntent: CallbackAction<CloseActiveTabIntent>(
            onInvoke: (_) {
              if (_controller.activeTabIndex >= 0) {
                unawaited(
                  _controller.requestCloseTab(_controller.activeTabIndex),
                );
              }
              return null;
            },
          ),
          ReopenClosedTabIntent: CallbackAction<ReopenClosedTabIntent>(
            onInvoke: (_) {
              _controller.undoCloseTab();
              return null;
            },
          ),
          SaveActiveDraftIntent: CallbackAction<SaveActiveDraftIntent>(
            onInvoke: (_) {
              unawaited(_controller.saveActiveTab());
              return null;
            },
          ),
          UndoWorkspaceEditIntent: _GuardedEditAction<UndoWorkspaceEditIntent>(
            canRun: () => !isEditableTextFocused() && _controller.canUndoEdit,
            onRun: () => unawaited(_controller.undoActiveEdit()),
          ),
          RedoWorkspaceEditIntent: _GuardedEditAction<RedoWorkspaceEditIntent>(
            canRun: () => !isEditableTextFocused() && _controller.canRedoEdit,
            onRun: () => unawaited(_controller.redoActiveEdit()),
          ),
          DismissOrFocusMainIntent: CallbackAction<DismissOrFocusMainIntent>(
            onInvoke: (_) {
              _dismissOrFocusMain();
              return null;
            },
          ),
          CycleFocusRegionIntent: CallbackAction<CycleFocusRegionIntent>(
            onInvoke: (intent) {
              _cycleRegion(reverse: intent.reverse);
              return null;
            },
          ),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final layoutMode = ShebaBreakpoints.layoutModeFor(
              logicalWidth: width,
              textScale: textScale,
            );
            final shortViewport =
                height <= ShebaBreakpoints.shortViewportMaxHeight;

            return Scaffold(
              key: _scaffoldKey,
              backgroundColor: colors.canvas,
              drawer: layoutMode == WorkspaceLayoutMode.compact
                  ? Drawer(
                      backgroundColor: colors.rail,
                      width: 248,
                      child: SafeArea(
                        child: _NavigationRailContent(
                          controller: _controller,
                          compactIconsOnly: false,
                          isDark: isDark,
                          showInlineEvents: true,
                          onSelectComplete: () => Navigator.of(context).pop(),
                        ),
                      ),
                    )
                  : null,
              body: Row(
                children: [
                  if (layoutMode != WorkspaceLayoutMode.compact)
                    FocusScope(
                      node: _railScope,
                      child: FocusTraversalGroup(
                        policy: OrderedTraversalPolicy(),
                        child: Container(
                          width: ShebaBreakpoints.railWidthFor(
                            logicalWidth: width,
                            mode: layoutMode,
                          ),
                          decoration: BoxDecoration(
                            color: colors.rail,
                            border: Border(
                              right: BorderSide(color: colors.edge),
                            ),
                          ),
                          child: _NavigationRailContent(
                            controller: _controller,
                            compactIconsOnly:
                                layoutMode == WorkspaceLayoutMode.medium,
                            isDark: isDark,
                            showInlineEvents:
                                layoutMode == WorkspaceLayoutMode.wide,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      children: [
                        FocusScope(
                          node: _tabBarScope,
                          child: FocusTraversalGroup(
                            policy: OrderedTraversalPolicy(),
                            child: _WorkspaceTabStrip(
                              controller: _controller,
                              showDrawerButton:
                                  layoutMode == WorkspaceLayoutMode.compact,
                              isDark: isDark,
                              onOpenDrawer: () =>
                                  _scaffoldKey.currentState?.openDrawer(),
                              onOpenCommandPalette: _openCommandPalette,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _buildBody(
                            context: context,
                            layoutMode: layoutMode,
                            availableWidth:
                                width -
                                ShebaBreakpoints.railWidthFor(
                                  logicalWidth: width,
                                  mode: layoutMode,
                                ),
                            shortViewport: shortViewport,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required WorkspaceLayoutMode layoutMode,
    required double availableWidth,
    required bool shortViewport,
  }) {
    final startupError = _controller.startupError;
    if (startupError != null) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ShebaActionBanner(
                summary: startupError.summary,
                detail: startupError.nextAction,
                icon: Icons.error_outline,
                accentColor: context.shebaColors.danger,
                diagnosticDetail: startupError.diagnosticDetail,
              ),
            ),
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.roster) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: RosterDexView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.development) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: MaterialDevelopmentView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.events) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: EventDropsView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.bond) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: BondOverviewView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.summon) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: QuartzLedgerView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.battle) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: BattleEditorView(
            controller: _controller,
            availableWidth: availableWidth,
          ),
        ),
      );
    }

    if (_controller.route == ShellRoute.accounts) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: _AccountsArchiveView(controller: _controller),
        ),
      );
    }

    final activeAccount = _controller.activeAccount;
    if (activeAccount == null) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: _EmptyAccountLanding(controller: _controller),
        ),
      );
    }

    final currentTab = _controller.activeTab;
    if (currentTab == null) {
      return FocusScope(
        node: _mainScope,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: _RecentEmptyWorkspaceView(
            controller: _controller,
            account: activeAccount,
          ),
        ),
      );
    }

    return _PlanDraftWorkspaceBody(
      controller: _controller,
      account: activeAccount,
      tab: currentTab,
      layoutMode: layoutMode,
      availableWidth: availableWidth,
      shortViewport: shortViewport,
      scrollController: _workspaceScroll,
      mainScope: _mainScope,
      inspectorScope: _inspectorScope,
      inspectorExpandedCompact: _inspectorExpandedCompact,
      onToggleCompactInspector: () => setState(
        () => _inspectorExpandedCompact = !_inspectorExpandedCompact,
      ),
      onOpenEventScopeDialog: () =>
          unawaited(_openEventScopeDialog(currentTab)),
    );
  }
}

final class _GuardedEditAction<T extends Intent> extends Action<T> {
  _GuardedEditAction({required this.canRun, required this.onRun});

  final bool Function() canRun;
  final VoidCallback onRun;

  @override
  bool isEnabled(T intent) => canRun();

  @override
  Object? invoke(T intent) {
    if (canRun()) {
      onRun();
    }
    return null;
  }
}

final class _NavigationRailContent extends StatelessWidget {
  const _NavigationRailContent({
    required this.controller,
    required this.compactIconsOnly,
    required this.isDark,
    required this.showInlineEvents,
    this.onSelectComplete,
  });

  final WorkspaceController controller;
  final bool compactIconsOnly;
  final bool isDark;
  final bool showInlineEvents;
  final VoidCallback? onSelectComplete;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final activeAccount = controller.activeAccount;
    final activeDraft = controller.activeTab?.planDraft;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compactIconsOnly ? 8 : 14,
        vertical: 14,
      ),
      child: Column(
        crossAxisAlignment: compactIconsOnly
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            label: kShebaAppTitle,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compactIconsOnly ? 0 : 6,
                vertical: 8,
              ),
              child: Row(
                mainAxisAlignment: compactIconsOnly
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  ShebaLensMark(size: 36, color: colors.accentText),
                  if (!compactIconsOnly) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '示巴',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.5,
                              color: colors.ink,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'SHEBA',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 3.0,
                              color: colors.accentText,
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
          const SizedBox(height: 6),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (!compactIconsOnly)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
                    child: Text(
                      '工作区',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                _RailNavItem(
                  key: const Key('nav_workspace'),
                  icon: Icons.space_dashboard_outlined,
                  label: '工作区',
                  selected: controller.route == ShellRoute.workspace,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.workspace);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_roster'),
                  icon: Icons.menu_book_outlined,
                  label: '图鉴',
                  selected: controller.route == ShellRoute.roster,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.roster);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_development'),
                  icon: Icons.upgrade_outlined,
                  label: '养成',
                  selected: controller.route == ShellRoute.development,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.development);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_events'),
                  icon: Icons.event_available_outlined,
                  label: '活动',
                  selected: controller.route == ShellRoute.events,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.events);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_bond'),
                  icon: Icons.favorite_border,
                  label: '羁绊',
                  selected: controller.route == ShellRoute.bond,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.bond);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_summon'),
                  icon: Icons.auto_awesome_outlined,
                  label: '召唤',
                  selected: controller.route == ShellRoute.summon,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.summon);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_battle'),
                  icon: Icons.sports_martial_arts_outlined,
                  label: '战斗',
                  selected: controller.route == ShellRoute.battle,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.battle);
                    onSelectComplete?.call();
                  },
                ),
                const SizedBox(height: 2),
                _RailNavItem(
                  key: const Key('nav_accounts'),
                  icon: Icons.badge_outlined,
                  label: '账号档案',
                  selected: controller.route == ShellRoute.accounts,
                  compact: compactIconsOnly,
                  onPressed: () {
                    controller.selectRoute(ShellRoute.accounts);
                    onSelectComplete?.call();
                  },
                ),
                if (showInlineEvents &&
                    !compactIconsOnly &&
                    activeDraft != null &&
                    activeDraft.events.isNotEmpty) ...[
                  Divider(height: 24, color: colors.edge),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                    child: Text(
                      '参与活动',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  for (var i = 0; i < activeDraft.events.length; i++)
                    _RailEventCheckbox(
                      event: activeDraft.events[i],
                      onChanged: activeDraft.events[i].hasStats
                          ? (checked) {
                              controller.setDraftEventSelected(
                                activeDraft.events[i].eventId,
                                checked,
                              );
                            }
                          : null,
                    ),
                ],
              ],
            ),
          ),
          Divider(height: 20, color: colors.edge),
          _RailNavItem(
            key: const Key('theme_toggle_button'),
            icon: isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            label: isDark ? '切换浅色' : '切换深色',
            selected: false,
            compact: compactIconsOnly,
            onPressed: () => controller.toggleBrightness(currentlyDark: isDark),
          ),
          const SizedBox(height: 8),
          Tooltip(
            message: activeAccount == null
                ? '未载入账号'
                : '${activeAccount.alias} (${activeAccount.region.displayName})',
            child: InkWell(
              key: const Key('rail_account_status'),
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                controller.selectRoute(ShellRoute.accounts);
                onSelectComplete?.call();
              },
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compactIconsOnly ? 6 : 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.edge),
                ),
                child: Row(
                  mainAxisAlignment: compactIconsOnly
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    Icon(
                      activeAccount == null
                          ? Icons.person_off_outlined
                          : Icons.person_outline,
                      size: 18,
                      color: activeAccount == null
                          ? colors.dim
                          : colors.accentText,
                    ),
                    if (!compactIconsOnly) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeAccount?.alias ?? '未载入账号',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colors.ink,
                              ),
                            ),
                            Text(
                              activeAccount == null
                                  ? '等待导入'
                                  : activeAccount.region.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: colors.dim),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _RailNavItem extends StatelessWidget {
  const _RailNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final button = TextButton(
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(40, 36)),
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 6),
        ),
        alignment: compact ? Alignment.center : Alignment.centerLeft,
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (selected) {
            return colors.surface;
          }
          if (states.contains(WidgetState.hovered)) {
            return colors.surface.withValues(alpha: 0.72);
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStatePropertyAll(
          selected ? colors.accentText : colors.dim,
        ),
        shape: WidgetStateProperty.resolveWith((states) {
          final focused = states.contains(WidgetState.focused);
          return RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: focused
                ? BorderSide(color: colors.focusRing, width: 2)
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
                maxLines: 1,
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

final class _RailEventCheckbox extends StatelessWidget {
  const _RailEventCheckbox({required this.event, required this.onChanged});

  final PlanEventToggle event;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      key: Key('rail_event_${event.eventId}'),
      borderRadius: BorderRadius.circular(8),
      onTap: onChanged == null ? null : () => onChanged!(!event.selected),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: event.selected,
                onChanged: onChanged == null
                    ? null
                    : (checked) => onChanged!(checked ?? false),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: event.hasStats ? colors.ink : colors.dim,
                    ),
                  ),
                  if (!event.hasStats)
                    Text(
                      '无掉落统计',
                      style: TextStyle(fontSize: 11, color: colors.dim),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Global single workspace tab strip (`04-UI-SPEC.md §3.1`).
final class _WorkspaceTabStrip extends StatelessWidget {
  const _WorkspaceTabStrip({
    required this.controller,
    required this.showDrawerButton,
    required this.isDark,
    required this.onOpenDrawer,
    required this.onOpenCommandPalette,
  });

  final WorkspaceController controller;
  final bool showDrawerButton;
  final bool isDark;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenCommandPalette;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final tabs = controller.tabs;
    final activeIdx = controller.activeTabIndex;
    final hasAccount = controller.activeAccount != null;

    return Container(
      height: ShebaSpacing.tabBarHeight,
      decoration: BoxDecoration(
        color: colors.rail,
        border: Border(bottom: BorderSide(color: colors.edge)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (showDrawerButton) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 4),
              child: IconButton(
                key: const Key('drawer_menu_button'),
                tooltip: '打开导航栏',
                onPressed: onOpenDrawer,
                icon: const Icon(Icons.menu, size: 20),
              ),
            ),
          ],
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    _TabChip(
                      key: Key('workspace_tab_${tabs[i].key.instanceUuid}'),
                      tab: tabs[i],
                      selected:
                          i == activeIdx &&
                          controller.route == ShellRoute.workspace,
                      onSelect: () => controller.activateTab(i),
                      onClose: () => unawaited(controller.requestCloseTab(i)),
                    ),
                  if (hasAccount)
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 4),
                      child: IconButton(
                        key: const Key('tab_add_or_duplicate_button'),
                        tooltip: controller.activeTab != null
                            ? '复制到新标签'
                            : '新建计划草稿',
                        onPressed: controller.duplicateActiveTab,
                        icon: const Icon(Icons.add, size: 18),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const Key('command_palette_trigger'),
                  tooltip: '搜索对象与命令 (Ctrl+K)',
                  onPressed: onOpenCommandPalette,
                  icon: const Icon(Icons.search, size: 18),
                ),
                if (showDrawerButton)
                  IconButton(
                    key: const Key('topbar_theme_toggle_button'),
                    tooltip: isDark ? '切换浅色' : '切换深色',
                    onPressed: () =>
                        controller.toggleBrightness(currentlyDark: isDark),
                    icon: Icon(
                      isDark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      size: 18,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _TabChip extends StatelessWidget {
  const _TabChip({
    super.key,
    required this.tab,
    required this.selected,
    required this.onSelect,
    required this.onClose,
  });

  final WorkspaceTab tab;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final semanticName = tab.isDirty ? '${tab.title}（未保存）' : tab.title;

    return Container(
      margin: const EdgeInsets.only(right: 3),
      decoration: BoxDecoration(
        color: selected ? colors.canvas : Colors.transparent,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
        border: selected
            ? Border(
                top: BorderSide(color: colors.edge),
                left: BorderSide(color: colors.edge),
                right: BorderSide(color: colors.edge),
              )
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            selected: selected,
            label: semanticName,
            child: InkWell(
              onTap: onSelect,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38, maxWidth: 210),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.description_outlined,
                        size: 15,
                        color: selected ? colors.accentText : colors.dim,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          tab.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected ? colors.ink : colors.dim,
                          ),
                        ),
                      ),
                      if (tab.isDirty) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: '未保存',
                          child: Container(
                            key: Key('tab_dirty_dot_${tab.key.instanceUuid}'),
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: colors.accentText,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: Key('tab_close_${tab.key.instanceUuid}'),
            tooltip: '关闭 ${tab.title}',
            onPressed: onClose,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close, size: 14),
          ),
        ],
      ),
    );
  }
}

final class _EmptyAccountLanding extends StatelessWidget {
  const _EmptyAccountLanding({required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ShebaSurfacePanel(
            key: const Key('empty_account_entry'),
            padding: const EdgeInsets.all(24),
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
                      ShebaLensMark(size: 32, color: colors.accentText),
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
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: colors.dim),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const Key('open_accounts_button'),
                    onPressed: () =>
                        controller.selectRoute(ShellRoute.accounts),
                    child: const Text('打开账号档案'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _RecentEmptyWorkspaceView extends StatelessWidget {
  const _RecentEmptyWorkspaceView({
    required this.controller,
    required this.account,
  });

  final WorkspaceController controller;
  final AccountSummary account;

  @override
  Widget build(BuildContext context) {
    final notice = controller.lastClosedNotice;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (notice != null) ...[
                ShebaActionBanner(
                  key: const Key('undo_close_banner'),
                  summary: '已关闭「${notice.tab.title}」',
                  icon: Icons.restore_outlined,
                  primaryLabel: '撤销',
                  onPrimaryPressed: controller.undoCloseTab,
                  secondaryLabel: '忽略',
                  onSecondaryPressed: controller.dismissClosedNotice,
                ),
                const SizedBox(height: 16),
              ],
              ShebaSurfacePanel(
                key: const Key('active_account_workspace'),
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${account.alias} · ${account.region.displayName}',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '当前账号暂无已打开的工作区计划。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('create_plan_draft_button'),
                          onPressed: controller.createBlankPlanDraft,
                          child: const Text('新建计划草稿'),
                        ),
                        if (controller.canUndoClose)
                          OutlinedButton(
                            onPressed: controller.undoCloseTab,
                            child: const Text('恢复最近关闭标签'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _AccountsArchiveView extends StatelessWidget {
  const _AccountsArchiveView({required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final accounts = controller.accounts;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShebaSurfacePanel(
                key: const Key('accounts_status_view'),
                padding: const EdgeInsets.all(24),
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
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: colors.dim),
                      ),
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (controller.canManageAccounts) ...[
                            FilledButton(
                              key: const Key('create_account_button'),
                              onPressed: () =>
                                  _openRegisterAccountDialog(context),
                              child: const Text('登记账号身份'),
                            ),
                            OutlinedButton(
                              key: const Key('import_export_file_button'),
                              onPressed: () => _openImportExportDialog(context),
                              child: const Text('导入导出文件'),
                            ),
                            if (controller.canUseCaptureBridge)
                              OutlinedButton(
                                key: const Key('open_capture_bridge_button'),
                                onPressed: () =>
                                    _openCaptureBridgeDialog(context),
                                child: const Text('FGOCapture 采集桥'),
                              ),
                          ],
                          OutlinedButton(
                            key: const Key('back_to_workspace_button'),
                            onPressed: () =>
                                controller.selectRoute(ShellRoute.workspace),
                            child: const Text('返回工作区'),
                          ),
                        ],
                      ),
                    ] else ...[
                      for (final account in accounts) ...[
                        Builder(
                          builder: (context) {
                            final profile = controller.profileFor(
                              account.accountKey,
                            );
                            return ListTile(
                              key: Key(
                                'account_tile_${account.accountKey.value}',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                                side: BorderSide(
                                  color:
                                      controller.activeAccountKey ==
                                          account.accountKey
                                      ? colors.accentText
                                      : colors.edge,
                                ),
                              ),
                              title: Text(account.alias),
                              subtitle: profile == null
                                  ? Text(account.region.displayName)
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(account.region.displayName),
                                        Text(
                                          '${AccountIdentityResolver.channelLabel(profile.channel)} · ID ${profile.gameUserId.value}',
                                          key: Key(
                                            'account_identity_${account.accountKey.value}',
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(color: colors.dim),
                                        ),
                                      ],
                                    ),
                              trailing:
                                  controller.activeAccountKey ==
                                      account.accountKey
                                  ? Icon(Icons.check, color: colors.accentText)
                                  : null,
                              onTap: () =>
                                  controller.selectAccount(account.accountKey),
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (controller.canManageAccounts) ...[
                            FilledButton(
                              key: const Key('create_account_button'),
                              onPressed: () =>
                                  _openRegisterAccountDialog(context),
                              child: const Text('登记账号身份'),
                            ),
                            OutlinedButton(
                              key: const Key('import_export_file_button'),
                              onPressed: () => _openImportExportDialog(context),
                              child: const Text('导入导出文件'),
                            ),
                            if (controller.canUseCaptureBridge)
                              OutlinedButton(
                                key: const Key('open_capture_bridge_button'),
                                onPressed: () =>
                                    _openCaptureBridgeDialog(context),
                                child: const Text('FGOCapture 采集桥'),
                              ),
                          ],
                          OutlinedButton(
                            key: const Key('back_to_workspace_button'),
                            onPressed: () =>
                                controller.selectRoute(ShellRoute.workspace),
                            child: const Text('返回工作区'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (controller.activeAccountReport != null) ...[
                const SizedBox(height: 18),
                _AccountReportAndHistoryPanel(controller: controller),
              ],
              const SizedBox(height: 18),
              _CatalogStatusPanel(controller: controller),
              const SizedBox(height: 18),
              _PortabilityBackupRestoreCard(controller: controller),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRegisterAccountDialog(BuildContext context) async {
    controller.clearAccountError();
    await showDialog<void>(
      context: context,
      builder: (_) => _RegisterAccountDialog(controller: controller),
    );
  }

  Future<void> _openImportExportDialog(BuildContext context) async {
    controller.clearImportPreview();
    await showDialog<void>(
      context: context,
      builder: (_) => _ImportExportFileDialog(controller: controller),
    );
  }

  Future<void> _openCaptureBridgeDialog(BuildContext context) async {
    if (!controller.isCaptureRunning) {
      controller.resetCaptureBridge();
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _FgoCaptureBridgeDialog(controller: controller),
    );
  }
}

final class _PortabilityBackupRestoreCard extends StatefulWidget {
  const _PortabilityBackupRestoreCard({required this.controller});

  final WorkspaceController controller;

  @override
  State<_PortabilityBackupRestoreCard> createState() =>
      _PortabilityBackupRestoreCardState();
}

final class _PortabilityBackupRestoreCardState
    extends State<_PortabilityBackupRestoreCard> {
  final TextEditingController _exportDirController = TextEditingController();
  final TextEditingController _restoreDirController = TextEditingController();

  @override
  void dispose() {
    _exportDirController.dispose();
    _restoreDirController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final ctrl = widget.controller;
    final preview = ctrl.pendingRestorePreview;

    return ShebaSurfacePanel(
      key: const Key('portability_backup_card'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('示巴一致备份与校验恢复', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '采用 SQLite VACUUM INTO 一致性快照与 SHA-256 清单，不包含原始抓包文件、登录凭据与图片缓存。',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.dim),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('portability_export_dir_input'),
                  controller: _exportDirController,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '输入导出归档目录路径',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('portability_export_btn'),
                onPressed: () =>
                    ctrl.exportPortableArchive(_exportDirController.text),
                icon: const Icon(Icons.archive_outlined, size: 16),
                label: const Text('导出示巴备份'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('portability_restore_dir_input'),
                  controller: _restoreDirController,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '输入待校验恢复的归档目录路径',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('portability_inspect_btn'),
                onPressed: () =>
                    ctrl.inspectPortableRestore(_restoreDirController.text),
                icon: const Icon(Icons.verified_user_outlined, size: 16),
                label: const Text('校验并恢复示巴备份'),
              ),
            ],
          ),
          if (ctrl.portabilityNotice != null) ...[
            const SizedBox(height: 10),
            Text(
              ctrl.portabilityNotice!,
              key: const Key('portability_status_banner'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.success),
            ),
          ],
          if (ctrl.portabilityError != null) ...[
            const SizedBox(height: 10),
            ShebaActionBanner(
              key: const Key('portability_error_banner'),
              summary: ctrl.portabilityError!.summary,
              detail: ctrl.portabilityError!.nextAction,
              icon: Icons.error_outline,
              accentColor: colors.danger,
            ),
          ],
          if (preview != null) ...[
            const SizedBox(height: 12),
            Container(
              key: const Key('portability_conflict_preview'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.canvas,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: preview.hasConflicts ? colors.warning : colors.edge,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '恢复前冲突预览（临时库完整性校验已通过）',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '归档内含：${preview.manifest.accountCount} 个账号 / '
                    '${preview.manifest.snapshotCount} 份快照 / '
                    '${preview.manifest.planRevisionCount} 条计划修订 · '
                    '结构版本 v${preview.archiveSchemaVersion} → v${preview.migratedSchemaVersion}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    preview.hasConflicts
                        ? '重叠账号 ${preview.overlappingAccountKeys.length} 个（确认后将以归档内容整体替换当前库）'
                        : '新增账号 ${preview.newAccountKeys.length} 个，无重叠冲突',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton(
                        key: const Key('portability_confirm_restore_btn'),
                        onPressed: ctrl.confirmAndApplyPortableRestore,
                        child: const Text('确认恢复并替换当前库'),
                      ),
                      OutlinedButton(
                        key: const Key('portability_cancel_restore_btn'),
                        onPressed: ctrl.cancelPendingPortableRestore,
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _FgoCaptureBridgeDialog extends StatefulWidget {
  const _FgoCaptureBridgeDialog({required this.controller});

  final WorkspaceController controller;

  @override
  State<_FgoCaptureBridgeDialog> createState() =>
      _FgoCaptureBridgeDialogState();
}

final class _FgoCaptureBridgeDialogState
    extends State<_FgoCaptureBridgeDialog> {
  late final TextEditingController _exePathController;
  String? _onlyServerKey;

  @override
  void initState() {
    super.initState();
    _exePathController = TextEditingController(
      text: widget.controller.captureExecutablePath ?? '',
    );
  }

  @override
  void dispose() {
    _exePathController.dispose();
    super.dispose();
  }

  static String _stateLabel(CaptureSyncState state) => switch (state) {
    CaptureSyncState.idle => '空闲',
    CaptureSyncState.starting => '启动中',
    CaptureSyncState.waitingForExport => '等待导出文件',
    CaptureSyncState.parsing => '解析文件',
    CaptureSyncState.validating => '待逐号确认',
    CaptureSyncState.committed => '已写入快照',
    CaptureSyncState.failed => '采集失败',
    CaptureSyncState.canceled => '已取消',
  };

  void _saveExePath() {
    widget.controller.saveCaptureExecutablePath(_exePathController.text);
  }

  void _startSync() {
    widget.controller.saveCaptureExecutablePath(_exePathController.text);
    unawaited(
      widget.controller.startCaptureSync(
        durationSeconds: 180,
        onlyServerKey: _onlyServerKey,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final state = ctrl.captureSyncState;
        final isRunning = ctrl.isCaptureRunning;
        final error = ctrl.captureError;
        final candidates = ctrl.captureCandidates;
        final hasExePath =
            _exePathController.text.trim().isNotEmpty ||
            (ctrl.captureExecutablePath?.isNotEmpty ?? false);

        return AlertDialog(
          key: const Key('fgocapture_bridge_dialog'),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'FGOCapture 独立文件桥',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: const Key('capture_sync_state_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.field,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.edge),
                ),
                child: Text(
                  _stateLabel(state),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: state == CaptureSyncState.failed
                        ? colors.danger
                        : state == CaptureSyncState.committed
                        ? colors.accentText
                        : colors.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('capture_exe_path_field'),
                    controller: _exePathController,
                    enabled: !isRunning,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '外部 FGOCapture 可执行文件路径',
                      hintText: r'例如 D:\tools\FGOCapture\FGOCapture.exe',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      key: const Key('capture_save_exe_button'),
                      onPressed: isRunning ? null : _saveExePath,
                      child: const Text('保存路径'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    key: const Key('capture_only_server_field'),
                    initialValue: _onlyServerKey,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '采集范围（可选）'),
                    items: const [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text('全部已连模拟器', overflow: TextOverflow.ellipsis),
                      ),
                      DropdownMenuItem<String?>(
                        value: 'bilibili',
                        child: Text(
                          '简中B服 (bilibili)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem<String?>(
                        value: 'huawei',
                        child: Text(
                          '华为渠道服 (huawei)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem<String?>(
                        value: 'jp',
                        child: Text('日服 (jp)', overflow: TextOverflow.ellipsis),
                      ),
                    ],
                    onChanged: isRunning
                        ? null
                        : (next) => setState(() => _onlyServerKey = next),
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    key: const Key('capture_env_confirm_checkbox'),
                    value: ctrl.captureEnvConfirmed,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: isRunning
                        ? null
                        : (checked) =>
                              ctrl.setCaptureEnvConfirmed(checked ?? false),
                    title: Text(
                      '已确认本地模拟器与外部采集工具环境就绪',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('capture_start_button'),
                        onPressed:
                            (!isRunning &&
                                hasExePath &&
                                ctrl.captureEnvConfirmed)
                            ? _startSync
                            : null,
                        child: const Text('开始采集'),
                      ),
                      OutlinedButton(
                        key: const Key('capture_cancel_button'),
                        onPressed: isRunning
                            ? () => unawaited(ctrl.cancelCaptureSync())
                            : null,
                        child: const Text('取消采集'),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('capture_error_view'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.danger.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colors.danger),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error.summary,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: colors.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          if (error.nextAction != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              error.nextAction!,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (candidates.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Column(
                      key: const Key('capture_candidates_list'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '已定位导出文件（${candidates.length} 份，请逐一确认归属账号）',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < candidates.length; i++)
                          _CaptureCandidateCard(
                            key: ValueKey<String>(candidates[i].candidateId),
                            index: i,
                            candidate: candidates[i],
                            controller: ctrl,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              key: const Key('capture_close_button'),
              onPressed: () {
                if (isRunning) {
                  unawaited(ctrl.cancelCaptureSync());
                }
                Navigator.of(context).pop();
              },
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }
}

final class _CaptureCandidateCard extends StatefulWidget {
  const _CaptureCandidateCard({
    super.key,
    required this.index,
    required this.candidate,
    required this.controller,
  });

  final int index;
  final CaptureBridgeCandidate candidate;
  final WorkspaceController controller;

  @override
  State<_CaptureCandidateCard> createState() => _CaptureCandidateCardState();
}

final class _CaptureCandidateCardState extends State<_CaptureCandidateCard> {
  late Region _region;
  late AccountChannel _channel;
  late final TextEditingController _aliasController;

  @override
  void initState() {
    super.initState();
    final draft = widget.candidate.validationReport?.draft;
    _region = draft?.inferredRegion ?? Region.cn;
    final allowed = AccountIdentityResolver.channelsForRegion(_region);
    _channel =
        draft?.inferredChannel != null &&
            allowed.contains(draft!.inferredChannel)
        ? draft.inferredChannel!
        : allowed.first;
    _aliasController = TextEditingController(text: draft?.masterName ?? '');
  }

  @override
  void dispose() {
    _aliasController.dispose();
    super.dispose();
  }

  void _onRegionChanged(Region next) {
    setState(() {
      _region = next;
      final allowed = AccountIdentityResolver.channelsForRegion(next);
      if (!allowed.contains(_channel)) {
        _channel = allowed.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final cand = widget.candidate;
    final draft = cand.validationReport?.draft;
    final channels = AccountIdentityResolver.channelsForRegion(_region);

    return Container(
      key: Key('capture_candidate_${widget.index}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: cand.committed ? colors.accentText : colors.edge,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                cand.locatedFile.fileName,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (cand.committed)
                Text(
                  '已写入快照',
                  key: Key('capture_candidate_committed_${widget.index}'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.accentText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (cand.error != null || draft == null)
            Text(
              cand.error?.summary ?? '文件校验未通过',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.danger),
            )
          else ...[
            Text(
              '账号 ID ${draft.gameUserId.value}'
              '${draft.masterName != null ? ' · ${draft.masterName}' : ''}'
              ' · 圣晶石 ${ShebaFormatters.formatPresence(draft.totalStone, ShebaFormatters.formatInt)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!cand.committed) ...[
              const SizedBox(height: 8),
              ShebaSegmentedControl<Region>(
                semanticsLabel: '候选区服 ${widget.index}',
                selected: _region,
                segments: const [(Region.cn, '国服'), (Region.jp, '日服')],
                onSelected: _onRegionChanged,
              ),
              const SizedBox(height: 8),
              KeyedSubtree(
                key: ValueKey<String>('chan_${cand.candidateId}_$_region'),
                child: DropdownButtonFormField<AccountChannel>(
                  key: Key('capture_candidate_channel_${widget.index}'),
                  initialValue: _channel,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '确认渠道'),
                  items: [
                    for (final ch in channels)
                      DropdownMenuItem<AccountChannel>(
                        value: ch,
                        child: Text(
                          AccountIdentityResolver.channelLabel(ch),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null) {
                      setState(() => _channel = next);
                    }
                  },
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: Key('capture_candidate_alias_${widget.index}'),
                controller: _aliasController,
                decoration: const InputDecoration(labelText: '本地档案别名'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: Key('capture_commit_candidate_${widget.index}'),
                  onPressed: () => unawaited(
                    widget.controller.commitCaptureCandidate(
                      candidateId: cand.candidateId,
                      region: _region,
                      channel: _channel,
                      alias: _aliasController.text,
                    ),
                  ),
                  child: const Text('确认写入此账号'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

final class _ImportExportFileDialog extends StatefulWidget {
  const _ImportExportFileDialog({required this.controller});

  final WorkspaceController controller;

  @override
  State<_ImportExportFileDialog> createState() =>
      _ImportExportFileDialogState();
}

final class _ImportExportFileDialogState
    extends State<_ImportExportFileDialog> {
  final TextEditingController _pathController = TextEditingController();
  final TextEditingController _aliasController = TextEditingController();
  Region _region = Region.cn;
  AccountChannel _channel = AccountChannel.bilibiliAndroid;

  @override
  void dispose() {
    _pathController.dispose();
    _aliasController.dispose();
    super.dispose();
  }

  void _onRegionChanged(Region next) {
    setState(() {
      _region = next;
      final allowed = AccountIdentityResolver.channelsForRegion(next);
      if (!allowed.contains(_channel)) {
        _channel = allowed.first;
      }
    });
  }

  void _parseFile() {
    final report = widget.controller.previewExportFile(
      filePath: _pathController.text,
    );
    if (report != null) {
      final draft = report.draft;
      setState(() {
        if (draft.inferredRegion != null) {
          _region = draft.inferredRegion!;
          final allowed = AccountIdentityResolver.channelsForRegion(_region);
          if (draft.inferredChannel != null &&
              allowed.contains(draft.inferredChannel)) {
            _channel = draft.inferredChannel!;
          } else {
            _channel = allowed.first;
          }
        }
        if (_aliasController.text.trim().isEmpty && draft.masterName != null) {
          _aliasController.text = draft.masterName!;
        }
      });
    } else {
      setState(() {});
    }
  }

  void _commitImport() {
    final result = widget.controller.commitPendingImport(
      region: _region,
      channel: _channel,
      alias: _aliasController.text,
    );
    if (result != null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final preview = widget.controller.pendingImportPreview;
    final error = widget.controller.importError;
    final channels = AccountIdentityResolver.channelsForRegion(_region);

    return AlertDialog(
      key: const Key('import_export_dialog'),
      title: const Text('导入账号导出文件'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('import_file_path_field'),
                controller: _pathController,
                decoration: const InputDecoration(
                  labelText: '本地导出文件路径',
                  hintText: '输入完整明文或 Base64 JSON 文件路径',
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  key: const Key('import_parse_button'),
                  onPressed: _parseFile,
                  child: const Text('解析并校验'),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('import_error_view'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.danger),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error.summary,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (error.nextAction != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          error.nextAction!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (widget.controller.conflictPreviewDiff != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const Key('import_conflict_diff_card'),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: colors.edge),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '同刻冲突差异预览：',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              for (final d
                                  in widget
                                      .controller
                                      .conflictPreviewDiff!
                                      .changedCurrencyDeltas)
                                Text(
                                  '• ${d.label}：${d.formatNetDeltaLabel()}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              for (final inv
                                  in widget
                                      .controller
                                      .conflictPreviewDiff!
                                      .inventoryDeltas
                                      .take(4))
                                Text(
                                  '• 物品 ${inv.itemId.value}：${inv.formatNetDeltaLabel()}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              for (final card
                                  in widget
                                      .controller
                                      .conflictPreviewDiff!
                                      .cardDeltas
                                      .take(4))
                                Text(
                                  '• 卡片 ${card.instanceId.value}（${card.svtId.value}）：'
                                  '${switch (card.changeKind) {
                                    CardChangeKind.added => '新增',
                                    CardChangeKind.removed => '移除',
                                    CardChangeKind.modified => card.changedFields.entries.map((e) => '${e.key} ${e.value}').join('，'),
                                  }}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              for (final b
                                  in widget
                                      .controller
                                      .conflictPreviewDiff!
                                      .bondDeltas
                                      .take(4))
                                Text(
                                  '• 羁绊 ${b.svtId.value}：点数 ${b.pointsDelta.formatNetDeltaLabel()} · 等级 ${b.rankDelta.formatNetDeltaLabel()}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              for (final g
                                  in widget
                                      .controller
                                      .conflictPreviewDiff!
                                      .gachaDeltas
                                      .take(4))
                                Text(
                                  '• 卡池 ${g.gachaId.value}：${g.formatNetDeltaLabel()}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (preview != null) ...[
                const SizedBox(height: 14),
                Container(
                  key: const Key('import_preview_card'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.edge),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '账号 ID ${preview.draft.gameUserId.value}'
                        '${preview.draft.masterName != null ? ' · ${preview.draft.masterName}' : ''}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '编码：${preview.draft.wireFormat == ImportWireFormat.plainJson ? '明文 JSON' : 'Base64 JSON'}'
                        ' · 完整度：${preview.draft.completeness == SnapshotCompleteness.complete ? '完整' : '部分'}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.dim),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '圣晶石：${ShebaFormatters.formatPresence(preview.draft.totalStone, ShebaFormatters.formatInt)}'
                        ' · 卡片：${preview.draft.ownedCards.length}'
                        ' · 羁绊：${preview.draft.bonds.length}'
                        ' · 库存项：${preview.draft.inventory.length}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (preview.errors.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const Key('import_validation_errors_list'),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colors.danger.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: colors.danger),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final issue in preview.errors)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    '• ${issue.summary}',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.danger,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      if (preview.warnings.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Column(
                          key: const Key('import_warnings_list'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final warning in preview.warnings)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• ${warning.summary}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: colors.warning),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ShebaSegmentedControl<Region>(
                  semanticsLabel: '导入目标区服',
                  selected: _region,
                  segments: const [(Region.cn, '国服'), (Region.jp, '日服')],
                  onSelected: _onRegionChanged,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<AccountChannel>(
                  key: const Key('import_channel_field'),
                  initialValue: _channel,
                  decoration: const InputDecoration(labelText: '确认账号渠道'),
                  items: [
                    for (final channel in channels)
                      DropdownMenuItem<AccountChannel>(
                        value: channel,
                        child: Text(
                          AccountIdentityResolver.channelLabel(channel),
                        ),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null) {
                      setState(() => _channel = next);
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('import_alias_field'),
                  controller: _aliasController,
                  decoration: const InputDecoration(labelText: '本地档案别名'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () {
            widget.controller.clearImportPreview();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('import_commit_button'),
          onPressed: preview != null && preview.isValid ? _commitImport : null,
          child: const Text('确认写入快照'),
        ),
      ],
    );
  }
}

final class _RegisterAccountDialog extends StatefulWidget {
  const _RegisterAccountDialog({required this.controller});

  final WorkspaceController controller;

  @override
  State<_RegisterAccountDialog> createState() => _RegisterAccountDialogState();
}

final class _RegisterAccountDialogState extends State<_RegisterAccountDialog> {
  Region _region = Region.cn;
  AccountChannel _channel = AccountChannel.bilibiliAndroid;
  final TextEditingController _uidController = TextEditingController();
  final TextEditingController _aliasController = TextEditingController();
  ShebaError? _error;

  @override
  void dispose() {
    _uidController.dispose();
    _aliasController.dispose();
    super.dispose();
  }

  void _onRegionChanged(Region next) {
    setState(() {
      _region = next;
      final allowed = AccountIdentityResolver.channelsForRegion(next);
      if (!allowed.contains(_channel)) {
        _channel = allowed.first;
      }
      _error = null;
    });
  }

  void _submit() {
    final profile = widget.controller.registerAccount(
      region: _region,
      channel: _channel,
      rawGameUserId: _uidController.text,
      alias: _aliasController.text,
    );
    if (profile != null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _error = widget.controller.accountError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final channels = AccountIdentityResolver.channelsForRegion(_region);

    return AlertDialog(
      key: const Key('register_account_dialog'),
      title: const Text('登记账号身份'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShebaSegmentedControl<Region>(
                semanticsLabel: '账号区服',
                selected: _region,
                segments: const [(Region.cn, '国服'), (Region.jp, '日服')],
                onSelected: _onRegionChanged,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AccountChannel>(
                key: const Key('register_account_channel_field'),
                initialValue: _channel,
                decoration: const InputDecoration(labelText: '账号渠道'),
                items: [
                  for (final channel in channels)
                    DropdownMenuItem<AccountChannel>(
                      value: channel,
                      child: Text(
                        AccountIdentityResolver.channelLabel(channel),
                      ),
                    ),
                ],
                onChanged: (next) {
                  if (next != null) {
                    setState(() {
                      _channel = next;
                      _error = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('register_account_uid_field'),
                controller: _uidController,
                decoration: const InputDecoration(
                  labelText: '游戏数字 ID',
                  hintText: '例如 100001',
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('register_account_alias_field'),
                controller: _aliasController,
                decoration: const InputDecoration(
                  labelText: '本地档案别名',
                  hintText: '便于在工作区区分的名称',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!.summary,
                  key: const Key('register_account_error'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.danger),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('register_account_submit_button'),
          onPressed: _submit,
          child: const Text('确认登记'),
        ),
      ],
    );
  }
}

final class _AccountReportAndHistoryPanel extends StatelessWidget {
  const _AccountReportAndHistoryPanel({required this.controller});

  final WorkspaceController controller;

  static String _formatUtc(DateTime? dt) {
    if (dt == null) {
      return '时间未提供';
    }
    final u = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${u.year}-${two(u.month)}-${two(u.day)} ${two(u.hour)}:${two(u.minute)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final report = controller.activeAccountReport;
    if (report == null) {
      return const SizedBox.shrink();
    }
    final active = report.activeSnapshot;
    final snapshots = controller.activeAccountSnapshots;
    final diff = controller.selectedSnapshotDiff;

    return ShebaSurfacePanel(
      key: const Key('account_report_panel'),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '账号报告与快照历史 · ${report.accountProfile.alias}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (active == null)
            Text(
              '当前账号尚未导入任何快照。',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.dim),
            )
          else ...[
            // 1. Confirmed Account Report Summary
            Container(
              key: const Key('account_report_summary'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.edge),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '当前快照：${active.snapshotId}（${_formatUtc(active.serverAtUtc ?? active.importedAtUtc)}）',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.dim),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text(
                        '总圣晶石：${ShebaFormatters.formatPresence(active.totalStone, ShebaFormatters.formatInt)}',
                        key: const Key('report_total_stone'),
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'QP：${ShebaFormatters.formatPresence(active.qp, ShebaFormatters.formatInt)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '累计登录：${ShebaFormatters.formatPresence(active.totalLoginCount, ShebaFormatters.formatInt)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '从者实例：${report.cardDistribution.totalServantInstances}（去重 ${report.cardDistribution.uniqueServantIds}）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '概念礼装：${report.cardDistribution.totalCeInstances}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '共享羁绊：${report.bondDistribution.exactBondCount}/${report.bondDistribution.totalTrackedServants}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  if (report.missingFields.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '待补充字段（${report.missingFields.length}）：${report.missingFields.take(4).map((m) => m.label).join('、')}',
                      key: const Key('account_report_missing_section'),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.warning),
                    ),
                  ],
                  if (report.unknownCatalogEntries.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '待图鉴映射（${report.unknownCatalogEntries.length}）：${report.unknownCatalogEntries.take(4).map((u) => u.externalId.value).join('、')}',
                      key: const Key('account_report_unknown_section'),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.dim),
                    ),
                  ],
                  if (report.gachaRecords.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Column(
                      key: const Key('account_report_gacha_section'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '卡池实录计数（仅原表支持项）',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        for (final g in report.gachaRecords.take(4))
                          Text(
                            '• 卡池 ${g.gachaId.value}：${g.num} 次',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ],
                  if (report.executionProgress.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Column(
                      key: const Key('account_report_executions_section'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '执行进度对账（独立于快照真实库存）',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        for (final ex in report.executionProgress)
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '• ${ex.planId}：已记 ${ex.totalExecutedRuns}'
                                '${ex.remainingRuns != null ? ' · 剩余 ${ex.remainingRuns}' : ''}'
                                '${ex.pendingSyncRuns > 0 ? '（待同步 ${ex.pendingSyncRuns}）' : '（已确认）'}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (ex.pendingEventIds.isNotEmpty)
                                TextButton(
                                  key: Key('confirm_exec_${ex.planId}'),
                                  onPressed: () =>
                                      controller.confirmPlanExecutions(
                                        planId: ex.planId,
                                        snapshotId: active.snapshotId,
                                        eventIds: ex.pendingEventIds,
                                      ),
                                  child: const Text('标记已覆盖'),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // 2. Snapshot History & Revert
            const SizedBox(height: 14),
            Column(
              key: const Key('snapshot_history_panel'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快照历史（共 ${snapshots.length} 份）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final snap in snapshots) ...[
                  Container(
                    key: Key('snapshot_row_${snap.snapshotId}'),
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: snap.snapshotId == active.snapshotId
                            ? colors.accentText
                            : colors.edge,
                      ),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          '${snap.snapshotId} · ${_formatUtc(snap.serverAtUtc ?? snap.importedAtUtc)} · 圣晶石 ${ShebaFormatters.formatPresence(snap.totalStone, ShebaFormatters.formatInt)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (snap.snapshotId == active.snapshotId)
                          Text(
                            '当前活动',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: colors.accentText,
                                  fontWeight: FontWeight.w600,
                                ),
                          )
                        else
                          OutlinedButton(
                            key: Key('revert_snapshot_${snap.snapshotId}'),
                            onPressed: () => controller.revertActiveSnapshot(
                              snap.snapshotId,
                            ),
                            child: const Text('回切此快照'),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),

            // 3. Two-Snapshot Diff View
            if (snapshots.length >= 2 && diff != null) ...[
              const SizedBox(height: 14),
              Container(
                key: const Key('snapshot_diff_panel'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.edge),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '两次快照对比（净变动）',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: KeyedSubtree(
                            key: ValueKey<String>(
                              'older_${controller.activeAccountKey?.value}_${controller.diffOlderSnapshotId}',
                            ),
                            child: DropdownButtonFormField<String>(
                              key: const Key('diff_older_selector'),
                              initialValue: controller.diffOlderSnapshotId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: '基准快照（旧）',
                              ),
                              items: [
                                for (final s in snapshots)
                                  DropdownMenuItem<String>(
                                    value: s.snapshotId,
                                    child: Text(
                                      s.snapshotId,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (next) {
                                if (next != null &&
                                    controller.diffNewerSnapshotId != null) {
                                  controller.selectDiffPair(
                                    olderSnapshotId: next,
                                    newerSnapshotId:
                                        controller.diffNewerSnapshotId!,
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: KeyedSubtree(
                            key: ValueKey<String>(
                              'newer_${controller.activeAccountKey?.value}_${controller.diffNewerSnapshotId}',
                            ),
                            child: DropdownButtonFormField<String>(
                              key: const Key('diff_newer_selector'),
                              initialValue: controller.diffNewerSnapshotId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: '对比快照（新）',
                              ),
                              items: [
                                for (final s in snapshots)
                                  DropdownMenuItem<String>(
                                    value: s.snapshotId,
                                    child: Text(
                                      s.snapshotId,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (next) {
                                if (next != null &&
                                    controller.diffOlderSnapshotId != null) {
                                  controller.selectDiffPair(
                                    olderSnapshotId:
                                        controller.diffOlderSnapshotId!,
                                    newerSnapshotId: next,
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (diff.isEmpty)
                      Text(
                        '两份快照业务数据无变动。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.dim),
                      )
                    else ...[
                      for (final d in diff.changedCurrencyDeltas)
                        Text(
                          '• ${d.label}：${d.formatNetDeltaLabel()}',
                          key: Key('diff_currency_${d.fieldKey}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      for (final inv in diff.inventoryDeltas.take(8))
                        Text(
                          '• 物品 ${inv.itemId.value}：${inv.formatNetDeltaLabel()}',
                          key: Key('diff_inventory_${inv.itemId.value}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      for (final card in diff.cardDeltas.take(6))
                        Text(
                          '• 卡片 ${card.instanceId.value}（${card.svtId.value}）：'
                          '${switch (card.changeKind) {
                            CardChangeKind.added => '新增',
                            CardChangeKind.removed => '移除',
                            CardChangeKind.modified => card.changedFields.entries.map((e) => '${e.key} ${e.value}').join('，'),
                          }}',
                          key: Key('diff_card_${card.instanceId.value}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      for (final b in diff.bondDeltas.take(6))
                        Text(
                          '• 羁绊 ${b.svtId.value}：点数 ${b.pointsDelta.formatNetDeltaLabel()} · 等级 ${b.rankDelta.formatNetDeltaLabel()} · 上限 ${b.unlockedMaxRankDelta.formatNetDeltaLabel()}',
                          key: Key('diff_bond_${b.bondGroupId.value}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      for (final g in diff.gachaDeltas.take(4))
                        Text(
                          '• 卡池 ${g.gachaId.value}：${g.formatNetDeltaLabel()}',
                          key: Key('diff_gacha_${g.gachaId.value}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

final class _CatalogStatusPanel extends StatelessWidget {
  const _CatalogStatusPanel({required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final meta = controller.activeCatalogMetadata;
    final error = controller.catalogError;

    return ShebaSurfacePanel(
      key: const Key('catalog_status_panel'),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('游戏资料缓存', style: Theme.of(context).textTheme.titleMedium),
              ShebaSegmentedControl<Region>(
                semanticsLabel: '资料区服',
                selected: controller.selectedCatalogRegion,
                segments: const [(Region.cn, '国服'), (Region.jp, '日服')],
                onSelected: controller.selectCatalogRegion,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (meta == null)
            Text(
              '当前区服尚未缓存本地资料。离线状态下本地工作区仍可操作。',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本：${meta.dataVersion}',
                  key: const Key('catalog_active_version_text'),
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '来源：${meta.source} · 区服：${meta.region.displayName} · 分片：${meta.fileDigests.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          if (error != null) ...[
            const SizedBox(height: 12),
            ShebaActionBanner(
              key: const Key('catalog_error_banner'),
              summary: error.summary,
              detail: error.nextAction,
              icon: Icons.cloud_off_outlined,
              accentColor: colors.warning,
              primaryLabel: '重试刷新',
              onPrimaryPressed: controller.isUpdatingCatalog
                  ? null
                  : () => unawaited(controller.refreshCatalog()),
              diagnosticDetail: error.diagnosticDetail,
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('catalog_refresh_button'),
                onPressed: controller.isUpdatingCatalog
                    ? null
                    : () => unawaited(controller.refreshCatalog()),
                child: Text(controller.isUpdatingCatalog ? '更新中…' : '手动刷新资料'),
              ),
              if (controller.canRollbackCatalog)
                OutlinedButton(
                  key: const Key('catalog_rollback_button'),
                  onPressed: controller.isUpdatingCatalog
                      ? null
                      : controller.rollbackCatalog,
                  child: const Text('回滚上一版本'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _PlanDraftWorkspaceBody extends StatelessWidget {
  const _PlanDraftWorkspaceBody({
    required this.controller,
    required this.account,
    required this.tab,
    required this.layoutMode,
    required this.availableWidth,
    required this.shortViewport,
    required this.scrollController,
    required this.mainScope,
    required this.inspectorScope,
    required this.inspectorExpandedCompact,
    required this.onToggleCompactInspector,
    required this.onOpenEventScopeDialog,
  });

  final WorkspaceController controller;
  final AccountSummary account;
  final WorkspaceTab tab;
  final WorkspaceLayoutMode layoutMode;
  final double availableWidth;
  final bool shortViewport;
  final ScrollController scrollController;
  final FocusScopeNode mainScope;
  final FocusScopeNode inspectorScope;
  final bool inspectorExpandedCompact;
  final VoidCallback onToggleCompactInspector;
  final VoidCallback onOpenEventScopeDialog;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final draft = tab.planDraft ?? PlanDraftConfig();
    final evaluation = tab.evaluation;
    final hPad = layoutMode == WorkspaceLayoutMode.compact
        ? 14.0
        : ShebaBreakpoints.canvasHorizontalPadding(availableWidth);
    final vPad = shortViewport ? 16.0 : 24.0;
    final closedNotice = controller.lastClosedNotice;
    final assemblyIssues =
        controller.plannerAssemblyForAccount(account.accountKey)?.issues ??
        const [];

    final primaryColumn = FocusScope(
      node: mainScope,
      autofocus: true,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: _PrimaryPlanColumn(
          controller: controller,
          tab: tab,
          draft: draft,
          evaluation: evaluation,
          shortViewport: shortViewport,
          onOpenEventScopeDialog: onOpenEventScopeDialog,
        ),
      ),
    );

    final inspectorColumn = FocusScope(
      node: inspectorScope,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: _InspectorColumn(
          controller: controller,
          tab: tab,
          draft: draft,
          evaluation: evaluation,
          twoColumns:
              layoutMode == WorkspaceLayoutMode.compact &&
              availableWidth >= ShebaBreakpoints.compactSplitMin,
        ),
      ),
    );

    return SingleChildScrollView(
      key: Key('workspace_scroll_${tab.key.instanceUuid}'),
      controller: scrollController,
      padding: EdgeInsets.fromLTRB(hPad, vPad, hPad, vPad + 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1600),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tab.saveError != null) ...[
                ShebaActionBanner(
                  key: const Key('save_error_banner'),
                  summary: tab.saveError!.summary,
                  icon: Icons.warning_amber_rounded,
                  accentColor: colors.danger,
                  primaryLabel: '重试',
                  onPrimaryPressed: () =>
                      unawaited(controller.retryCloseActiveTab()),
                  secondaryLabel: '放弃更改',
                  onSecondaryPressed: controller.discardAndCloseActiveTab,
                  diagnosticDetail: tab.saveError!.diagnosticDetail,
                ),
                const SizedBox(height: 12),
              ] else if (closedNotice != null) ...[
                ShebaActionBanner(
                  key: const Key('undo_close_banner'),
                  summary: '已关闭「${closedNotice.tab.title}」',
                  icon: Icons.restore_outlined,
                  primaryLabel: '撤销',
                  onPrimaryPressed: controller.undoCloseTab,
                  secondaryLabel: '忽略',
                  onSecondaryPressed: controller.dismissClosedNotice,
                ),
                const SizedBox(height: 12),
              ],
              if (evaluation?.conflict != null) ...[
                ShebaActionBanner(
                  key: const Key('conflict_banner'),
                  summary: evaluation!.conflict!.summary,
                  icon: Icons.warning_amber_rounded,
                  accentColor: colors.warning,
                  primaryLabel: evaluation.conflict!.nextAction,
                  onPrimaryPressed: () => unawaited(
                    controller.updateActivePlanDraft(
                      (c) => c.copyWith(
                        budgetUnits: math.min(
                          c.maxBudgetUnits,
                          c.budgetUnits + c.budgetStep,
                        ),
                      ),
                    ),
                  ),
                  diagnosticDetail: evaluation.conflict!.diagnosticDetail,
                ),
                const SizedBox(height: 12),
              ],
              if (assemblyIssues.isNotEmpty) ...[
                ShebaSurfacePanel(
                  key: const Key('planner_assembly_issues_panel'),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '规划输入待补齐',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      for (var i = 0; i < assemblyIssues.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• ${assemblyIssues[i].summary}',
                            key: Key(
                              'planner_assembly_issue_${assemblyIssues[i].code}_$i',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              _WorkspaceHeader(
                account: account,
                tab: tab,
                draft: draft,
                showEventsButton:
                    layoutMode != WorkspaceLayoutMode.wide &&
                    draft.events.isNotEmpty,
                onOpenEvents: onOpenEventScopeDialog,
                onSave: tab.isDirty
                    ? () => unawaited(controller.saveActiveTab())
                    : null,
              ),
              SizedBox(height: shortViewport ? 14 : 20),
              if (layoutMode == WorkspaceLayoutMode.compact) ...[
                ShebaSurfacePanel(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        key: const Key('compact_inspector_toggle'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: onToggleCompactInspector,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '预算与目标参数',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                              Icon(
                                inspectorExpandedCompact
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 20,
                                color: colors.dim,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (inspectorExpandedCompact) ...[
                        const SizedBox(height: 12),
                        inspectorColumn,
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                primaryColumn,
              ] else
                ShebaSplitPane(
                  primary: primaryColumn,
                  inspector: inspectorColumn,
                  inspectorWidth: controller.inspectorWidth,
                  minInspectorWidth: layoutMode == WorkspaceLayoutMode.wide
                      ? ShebaSpacing.inspectorWideMin
                      : ShebaSpacing.inspectorMediumMin,
                  maxInspectorWidth: layoutMode == WorkspaceLayoutMode.wide
                      ? ShebaSpacing.inspectorWideMax
                      : ShebaSpacing.inspectorMediumMax,
                  gutter: layoutMode == WorkspaceLayoutMode.wide
                      ? ShebaSpacing.columnGutter
                      : ShebaSpacing.columnGutterCompact,
                  onInspectorWidthChanged: controller.setInspectorWidth,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({
    required this.account,
    required this.tab,
    required this.draft,
    required this.showEventsButton,
    required this.onOpenEvents,
    required this.onSave,
  });

  final AccountSummary account;
  final WorkspaceTab tab;
  final PlanDraftConfig draft;
  final bool showEventsButton;
  final VoidCallback onOpenEvents;
  final VoidCallback? onSave;

  ShebaStatusTone _mapTone(WorkspaceJobStatus status) {
    return switch (status) {
      WorkspaceJobStatus.computing => ShebaStatusTone.computing,
      WorkspaceJobStatus.currentBest => ShebaStatusTone.currentBest,
      WorkspaceJobStatus.provenOptimal => ShebaStatusTone.provenOptimal,
      WorkspaceJobStatus.conflict => ShebaStatusTone.conflict,
      WorkspaceJobStatus.waitingData => ShebaStatusTone.waitingData,
    };
  }

  @override
  Widget build(BuildContext context) {
    final summary = draft.events.isEmpty
        ? '${account.alias} · ${account.region.displayName}'
        : '${account.alias} · ${account.region.displayName} · 已选 ${draft.selectedEventCount} 个活动';

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Text(
                  tab.title,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                ShebaStatusBadge(tone: _mapTone(tab.jobStatus)),
              ],
            ),
            const SizedBox(height: 4),
            Text(summary, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (showEventsButton)
              OutlinedButton(
                key: const Key('header_events_button'),
                onPressed: onOpenEvents,
                child: const Text('参与活动'),
              ),
            if (onSave != null)
              FilledButton(
                key: const Key('save_draft_button'),
                onPressed: onSave,
                child: const Text('保存草稿'),
              ),
          ],
        ),
      ],
    );
  }
}

final class _PrimaryPlanColumn extends StatelessWidget {
  const _PrimaryPlanColumn({
    required this.controller,
    required this.tab,
    required this.draft,
    required this.evaluation,
    required this.shortViewport,
    required this.onOpenEventScopeDialog,
  });

  final WorkspaceController controller;
  final WorkspaceTab tab;
  final PlanDraftConfig draft;
  final PlanEvaluationResult? evaluation;
  final bool shortViewport;
  final VoidCallback onOpenEventScopeDialog;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final curve = evaluation?.curve ?? const <PlanCurvePoint>[];
    final rows = evaluation?.rows ?? const <PlanSegmentRow>[];
    final payload = evaluation?.solverPayload;
    final activeTab = controller.activeTab;
    final isComputing = activeTab?.jobStatus == WorkspaceJobStatus.computing;
    final isAdopted =
        activeTab != null && controller.isTabAdopted(activeTab.key);
    final adoptedSteps = activeTab == null
        ? const <int>{}
        : controller.adoptedStepsForTab(activeTab.key);
    final hasAnyEvents = draft.events.isNotEmpty;
    final noSelectedEvents = hasAnyEvents && draft.selectedEventCount == 0;
    final activeProblem = controller.activeAccountKey == null
        ? null
        : controller.plannerProblemForAccount(controller.activeAccountKey!);
    final legalChoices = activeProblem == null
        ? const <PlannerLegalChoiceOption>[]
        : plannerLegalChoiceOptions(activeProblem);
    final legacyExecutionReviews = controller.activeLegacyExecutionReviews;
    final progressChoices = <PlannerProgressChoiceOption>[
      for (final option in legalChoices)
        PlannerProgressChoiceOption(
          choiceId: option.choiceId,
          eventId: option.eventId,
          windowId: option.windowId,
          questId: option.questId,
          teamId: option.teamId,
          phase: option.phase,
          enemyVersion: option.enemyVersion,
          label: option.progressLabel,
        ),
    ];

    final chartData = _buildChartData(draft.metric, curve);
    final selectedPoint = _selectPoint(curve, draft.budgetUnits);
    final insetPad = EdgeInsets.symmetric(
      horizontal: 20,
      vertical: shortViewport ? 14 : 20,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (payload != null || isComputing) ...[
          PlannerActionStrip(
            isComputing: isComputing,
            payload: payload,
            isAdopted: isAdopted,
            adoptedSteps: adoptedSteps,
            comparisonVisible: controller.comparisonVisible,
            onAdoptPlan: controller.adoptActivePlan,
            onToggleComparison: controller.toggleComparisonPanel,
          ),
          const SizedBox(height: 12),
        ],
        if (controller.activeAccountKey != null &&
            controller.plannerProblemForAccount(controller.activeAccountKey!) !=
                null) ...[
          PlannerExecutionReplanPanel(
            key: ValueKey('execution-replan-${activeTab?.key.storageKey}'),
            isComputing: isComputing,
            accountKey: controller.activeAccountKey?.value ?? '',
            planId: controller.activeTab?.key.instanceUuid ?? '',
            inputHash: controller.activeTab?.planDraft?.effectiveInputHash,
            planRevision: controller
                .plannerProblemForAccount(controller.activeAccountKey!)!
                .planRevision,
            completedRuns: controller.activePlanCompletedRuns,
            canRevert: controller.canRevertActivePlanProgress,
            lastReplan: controller.lastReplanCompilation,
            invalidationNotice: controller.lastTemplateInvalidation,
            scriptAttachments: controller.activeScriptAttachments,
            steps: payload?.stepBreakdowns ?? const <PlannerStepBreakdown>[],
            userLocks:
                controller
                    .plannerProblemForAccount(controller.activeAccountKey!)
                    ?.userLocks ??
                const <RunLockSpec>[],
            legalChoices: progressChoices,
            completedByLock: controller.activeCompletedRunsByLockId,
            allocateOperationId: controller.allocateExecutionOperationId,
            onRecordProgress: (submission) =>
                controller.recordActivePlanProgress(
                  operationId: submission.operationId,
                  stepId: submission.stepId,
                  runsDelta: submission.runsDelta,
                  actualChoiceId: submission.actualChoiceId,
                  applicableLockIds: submission.applicableLockIds,
                  planRevision: submission.planRevision,
                  expectedAccountKey: submission.accountKey,
                  expectedPlanId: submission.planId,
                  expectedInputHash: submission.inputHash,
                ),
            onRevertProgress: () =>
                unawaited(controller.revertLastActivePlanProgress()),
            onReplanSnapshot: () =>
                unawaited(controller.replanActiveTabFromLatestSnapshot()),
          ),
          if (legacyExecutionReviews.isNotEmpty) ...[
            PlannerLegacyExecutionReviewPanel(
              key: ValueKey(
                'legacy-execution-review-${activeTab?.key.storageKey}',
              ),
              items: legacyExecutionReviews,
              onConfirm:
                  ({
                    required String stepId,
                    required String eventId,
                    required String choiceId,
                  }) =>
                      controller.confirmLegacyExecutionAttribution(
                        stepId: stepId,
                        eventId: eventId,
                        choiceId: choiceId,
                      ),
            ),
            const SizedBox(height: 12),
          ],
          PlannerRunLockEditorPanel(
            key: ValueKey('run-lock-editor-${activeTab?.key.storageKey}'),
            isComputing: isComputing,
            existingLocks: activeProblem?.userLocks ?? const <RunLockSpec>[],
            lockChoices: legalChoices,
            candidateDomainTruncated:
                activeProblem?.candidateGenerationTruncated ?? false,
            candidateDomainTruncationReason:
                activeProblem?.candidateGenerationTruncationReason,
            completedByLock: controller.activeCompletedRunsByLockId,
            pendingReviewCount:
                controller.activeUnreconciledExecutionEventIds.length,
            onSaveLock:
                ({
                  required String lockId,
                  required List<String> choiceIds,
                  int? minTotalRuns,
                  int? maxTotalRuns,
                  String? label,
                }) => controller.saveActiveRunLock(
                  lockId: lockId,
                  choiceIds: choiceIds,
                  minTotalRuns: minTotalRuns,
                  maxTotalRuns: maxTotalRuns,
                  label: label,
                ),
            onDeleteLock: controller.deleteActiveRunLock,
          ),
          const SizedBox(height: 12),
        ],
        if (payload?.switchDelta != null) ...[
          PlannerSwitchDeltaCard(delta: payload!.switchDelta!),
          const SizedBox(height: 12),
        ],
        if (payload != null && !payload.hasPlan) ...[
          PlannerConflictPanel(payload: payload),
          const SizedBox(height: 12),
        ],
        if (controller.comparisonVisible) ...[
          PlannerComparisonPanel(
            activeSnapshot: payload?.toComparisonSnapshot(
              activeTab?.title ?? draft.mode.label,
            ),
            comparisonSnapshot: controller.comparisonSnapshot,
            selectedComparisonMode: controller.comparisonMode,
            otherTabs: [
              for (final t in controller.tabs)
                if (activeTab == null || t.key != activeTab.key) t,
            ],
            selectedTabKey: controller.comparisonTabKey,
            isLoadingComparison: controller.isLoadingComparison,
            onSelectMode: (m) => unawaited(controller.selectComparisonMode(m)),
            onSelectTab: controller.selectComparisonTab,
          ),
          const SizedBox(height: 12),
        ],
        ShebaSurfacePanel(
          padding: insetPad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text('投入与收益', style: Theme.of(context).textTheme.titleMedium),
                  ShebaSegmentedControl<ChartMetricKind>(
                    semanticsLabel: '曲线指标',
                    selected: draft.metric,
                    segments: const [
                      (ChartMetricKind.materialSatisfaction, '素材满足率'),
                      (ChartMetricKind.effectiveBond, '有效羁绊'),
                      (ChartMetricKind.bondQuartz, '羁绊石'),
                    ],
                    onSelected: (metric) => unawaited(
                      controller.updateActivePlanDraft(
                        (c) => c.copyWith(metric: metric),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _HeroMetricReadout(
                metric: draft.metric,
                selectedPoint: selectedPoint,
              ),
              const SizedBox(height: 10),
              ShebaMarginalChart(
                points: chartData.points,
                selectedBudgetUnits: draft.budgetUnits,
                yMax: chartData.yMax,
                formatYAxis: chartData.formatY,
                semanticsSummary: chartData.semanticsSummary(
                  draft.budgetUnits,
                  selectedPoint,
                ),
                xAxisCaption: '预算上限（${draft.budgetUnitLabel}）',
                deltaCaption: chartData.deltaText(curve, draft.budgetUnits),
                emptyLabel: noSelectedEvents ? '未选择参与活动' : '等待游戏资料与已求解预算点',
                onSelectBudget: (budget) => unawaited(
                  controller.updateActivePlanDraft(
                    (c) => c.copyWith(budgetUnits: budget),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ShebaSurfacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Text(
                      '刷本安排',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (evaluation != null && rows.isNotEmpty)
                      Text(
                        '${ShebaFormatters.formatInt(evaluation!.totalRuns)} 次 · ${ShebaFormatters.formatAp(evaluation!.totalAp)}',
                        style: ShebaTypography.numeric(
                          colors,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colors.dim,
                        ),
                      ),
                  ],
                ),
              ),
              ShebaDataTable(
                semanticsLabel: '刷本安排',
                columns: const [
                  ShebaTableColumn(label: '活动 · 关卡', width: 170),
                  ShebaTableColumn(label: '编队', width: 120),
                  ShebaTableColumn(label: '次数', width: 76, numeric: true),
                  ShebaTableColumn(label: '消耗 AP', width: 96, numeric: true),
                  ShebaTableColumn(label: '有效羁绊', width: 108, numeric: true),
                ],
                rows: [
                  for (final row in rows)
                    [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            row.eventName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                          Text(
                            row.stageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: colors.dim),
                          ),
                        ],
                      ),
                      Text(
                        row.teamName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        ShebaFormatters.formatInt(row.runs),
                        style: ShebaTypography.numeric(colors),
                      ),
                      Text(
                        ShebaFormatters.formatInt(row.apCost),
                        style: ShebaTypography.numeric(
                          colors,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        ShebaFormatters.formatInt(row.effectiveBond),
                        style: ShebaTypography.numeric(
                          colors,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                ],
                emptyState: noSelectedEvents
                    ? Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '未选择参与活动',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          OutlinedButton(
                            key: const Key('empty_select_events_button'),
                            onPressed: onOpenEventScopeDialog,
                            child: const Text('选择活动'),
                          ),
                        ],
                      )
                    : Text(
                        '等待活动统计与候选编队数据',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
              ),
            ],
          ),
        ),
        if (payload != null && payload.stepBreakdowns.isNotEmpty) ...[
          const SizedBox(height: 16),
          PlannerStepDetailList(
            steps: payload.stepBreakdowns,
            itemNames: payload.itemNames,
            isComputing: isComputing,
            adoptedSteps: adoptedSteps,
            onAdoptStep: controller.adoptStepOnActiveTab,
          ),
        ],
      ],
    );
  }

  PlanCurvePoint? _selectPoint(List<PlanCurvePoint> curve, int budgetUnits) {
    if (curve.isEmpty) {
      return null;
    }
    var best = curve.first;
    var bestDist = (best.budgetUnits - budgetUnits).abs();
    for (final p in curve.skip(1)) {
      final dist = (p.budgetUnits - budgetUnits).abs();
      if (dist < bestDist) {
        best = p;
        bestDist = dist;
      }
    }
    return best;
  }

  _ChartSeries _buildChartData(
    ChartMetricKind metric,
    List<PlanCurvePoint> curve,
  ) {
    if (curve.isEmpty) {
      return _ChartSeries(
        points: const [],
        yMax: 1.0,
        metric: metric,
        formatY: (v) => '${(v * 100).round()}%',
      );
    }
    return switch (metric) {
      ChartMetricKind.materialSatisfaction => _ChartSeries(
        points: [
          for (final p in curve)
            ShebaChartDatum(budgetUnits: p.budgetUnits, yValue: p.materialRate),
        ],
        yMax: 1.0,
        metric: metric,
        formatY: (v) => '${(v * 100).round()}%',
      ),
      ChartMetricKind.effectiveBond => () {
        final peak = curve.fold<int>(0, (m, p) => math.max(m, p.effectiveBond));
        final yMax = math.max(4.0, (peak / 40000).ceil() * 4.0);
        return _ChartSeries(
          points: [
            for (final p in curve)
              ShebaChartDatum(
                budgetUnits: p.budgetUnits,
                yValue: p.effectiveBond / 10000.0,
              ),
          ],
          yMax: yMax,
          metric: metric,
          formatY: (v) =>
              '${ShebaFormatters.formatDecimal(v, maxFractionDigits: 1)}万',
        );
      }(),
      ChartMetricKind.bondQuartz => () {
        final peak = curve.fold<int>(0, (m, p) => math.max(m, p.bondQuartz));
        final yMax = math.max(4.0, (peak / 4).ceil() * 4.0);
        return _ChartSeries(
          points: [
            for (final p in curve)
              ShebaChartDatum(
                budgetUnits: p.budgetUnits,
                yValue: p.bondQuartz.toDouble(),
              ),
          ],
          yMax: yMax,
          metric: metric,
          formatY: (v) => '${v.round()}石',
        );
      }(),
    };
  }
}

final class _ChartSeries {
  const _ChartSeries({
    required this.points,
    required this.yMax,
    required this.metric,
    required this.formatY,
  });

  final List<ShebaChartDatum> points;
  final double yMax;
  final ChartMetricKind metric;
  final String Function(double) formatY;

  String semanticsSummary(int budget, PlanCurvePoint? selected) {
    if (selected == null) {
      return '${metric.label}，暂无已求解数据';
    }
    final valueText = switch (metric) {
      ChartMetricKind.materialSatisfaction => ShebaFormatters.formatPercent(
        selected.materialRate,
      ),
      ChartMetricKind.effectiveBond => ShebaFormatters.formatInt(
        selected.effectiveBond,
      ),
      ChartMetricKind.bondQuartz =>
        '${ShebaFormatters.formatInt(selected.bondQuartz)} 石',
    };
    return '${metric.label}，预算 $budget，当前 $valueText';
  }

  String deltaText(List<PlanCurvePoint> curve, int budget) {
    if (curve.length < 2) {
      return '等待数据';
    }
    var idx = 0;
    var dist = (curve[0].budgetUnits - budget).abs();
    for (var i = 1; i < curve.length; i++) {
      final d = (curve[i].budgetUnits - budget).abs();
      if (d < dist) {
        idx = i;
        dist = d;
      }
    }
    if (idx >= curve.length - 1) {
      return '已到当前预算上限';
    }
    final cur = curve[idx];
    final next = curve[idx + 1];
    final stepBudget = next.budgetUnits - cur.budgetUnits;
    return switch (metric) {
      ChartMetricKind.materialSatisfaction => () {
        final delta = (next.materialRate - cur.materialRate) * 100;
        if (delta.abs() < 0.05) {
          return '再加 $stepBudget：本项不变';
        }
        final sign = delta > 0 ? '+' : '';
        return '再加 $stepBudget：$sign${ShebaFormatters.formatDecimal(delta)} 个百分点';
      }(),
      ChartMetricKind.effectiveBond => () {
        final delta = next.effectiveBond - cur.effectiveBond;
        if (delta == 0) {
          return '再加 $stepBudget：本项不变';
        }
        final sign = delta > 0 ? '+' : '';
        return '再加 $stepBudget：$sign${ShebaFormatters.formatInt(delta)} 羁绊';
      }(),
      ChartMetricKind.bondQuartz => () {
        final delta = next.bondQuartz - cur.bondQuartz;
        if (delta == 0) {
          return '再加 $stepBudget：本项不变';
        }
        final sign = delta > 0 ? '+' : '';
        return '再加 $stepBudget：$sign${ShebaFormatters.formatInt(delta)} 石';
      }(),
    };
  }
}

final class _HeroMetricReadout extends StatelessWidget {
  const _HeroMetricReadout({required this.metric, required this.selectedPoint});

  final ChartMetricKind metric;
  final PlanCurvePoint? selectedPoint;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    if (selectedPoint == null) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          Text(
            ShebaFormatters.missingLabel,
            style: ShebaTypography.metricHero(colors)
                .copyWith(fontSize: 24, color: colors.dim),
          ),
          Text('等待已求解结果', style: Theme.of(context).textTheme.bodySmall),
        ],
      );
    }

    final p = selectedPoint!;
    final (primary, secondary) = switch (metric) {
      ChartMetricKind.materialSatisfaction => (
        ShebaFormatters.formatPercent(p.materialRate),
        '有效羁绊 ${ShebaFormatters.formatInt(p.effectiveBond)}',
      ),
      ChartMetricKind.effectiveBond => (
        ShebaFormatters.formatInt(p.effectiveBond),
        '素材满足率 ${ShebaFormatters.formatPercent(p.materialRate)}',
      ),
      ChartMetricKind.bondQuartz => (
        '${ShebaFormatters.formatInt(p.bondQuartz)} 石',
        '有效羁绊 ${ShebaFormatters.formatInt(p.effectiveBond)}',
      ),
    };

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Text(
          primary,
          key: const Key('hero_metric_value'),
          style: ShebaTypography.metricHero(colors),
        ),
        Text(secondary, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

final class _InspectorColumn extends StatelessWidget {
  const _InspectorColumn({
    required this.controller,
    required this.tab,
    required this.draft,
    required this.evaluation,
    required this.twoColumns,
  });

  final WorkspaceController controller;
  final WorkspaceTab tab;
  final PlanDraftConfig draft;
  final PlanEvaluationResult? evaluation;
  final bool twoColumns;

  @override
  Widget build(BuildContext context) {
    final budgetPanel = _BudgetSettingsPanel(
      controller: controller,
      draft: draft,
      evaluation: evaluation,
    );
    final targetsPanel = _TargetsPanel(
      targets: evaluation?.targets.isNotEmpty == true
          ? evaluation!.targets
          : draft.targets,
      solverPayload: evaluation?.solverPayload,
      jobStatus: evaluation?.status ?? WorkspaceJobStatus.waitingData,
    );

    if (twoColumns) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: budgetPanel),
          const SizedBox(width: 14),
          Expanded(child: targetsPanel),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [budgetPanel, const SizedBox(height: 16), targetsPanel],
    );
  }
}

final class _BudgetSettingsPanel extends StatelessWidget {
  const _BudgetSettingsPanel({
    required this.controller,
    required this.draft,
    required this.evaluation,
  });

  final WorkspaceController controller;
  final PlanDraftConfig draft;
  final PlanEvaluationResult? evaluation;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final naturalAp =
        evaluation?.naturalAp ?? const DataPresence<int>.missing();
    final actualSpent =
        evaluation?.actualSpent ?? const DataPresence<int>.missing();
    final remaining =
        evaluation?.remainingBudget ?? const DataPresence<int>.missing();
    final divisions = draft.budgetStep > 0 && draft.maxBudgetUnits > 0
        ? math.max(1, draft.maxBudgetUnits ~/ draft.budgetStep)
        : 1;

    return ShebaSurfacePanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('规划偏好', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          DropdownButtonFormField<PlannerPreferenceMode>(
            key: const Key('planner_mode_dropdown'),
            initialValue: draft.mode,
            isExpanded: true,
            items: [
              for (final mode in PlannerPreferenceMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
            onChanged: (next) {
              if (next != null) {
                unawaited(
                  controller.updateActivePlanDraft(
                    (c) => c.copyWith(mode: next),
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            key: const Key('planner_stones_first_switch'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('羁绊石优先', style: Theme.of(context).textTheme.bodySmall),
            value: draft.stonesFirst,
            onChanged: (v) => unawaited(
              controller.updateActivePlanDraft(
                (c) => c.copyWith(stonesFirst: v),
              ),
            ),
          ),
          SwitchListTile.adaptive(
            key: const Key('planner_switch_loss_switch'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              '减少换队（容差 1%）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            value: draft.switchLoss > 0,
            onChanged: (v) => unawaited(
              controller.updateActivePlanDraft(
                (c) => c.copyWith(switchLoss: v ? 0.01 : 0.0),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '苹果预算上限',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Text(
                '上限 ${ShebaFormatters.formatInt(draft.maxBudgetUnits)} ${draft.budgetUnitLabel}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          ShebaNumericStepper(
            value: draft.budgetUnits,
            min: 0,
            max: draft.maxBudgetUnits,
            step: draft.budgetStep,
            unitLabel: draft.budgetUnitLabel,
            semanticsLabel: '预算上限',
            onChanged: (next) => unawaited(
              controller.updateActivePlanDraft(
                (c) => c.copyWith(budgetUnits: next),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Slider(
            key: const Key('budget_slider'),
            value: draft.budgetUnits.toDouble().clamp(
              0.0,
              math.max(1.0, draft.maxBudgetUnits.toDouble()),
            ),
            min: 0,
            max: math.max(1.0, draft.maxBudgetUnits.toDouble()),
            divisions: divisions,
            onChanged: (v) {
              final snapped =
                  ((v / draft.budgetStep).round() * draft.budgetStep).clamp(
                    0,
                    draft.maxBudgetUnits,
                  );
              unawaited(
                controller.updateActivePlanDraft(
                  (c) => c.copyWith(budgetUnits: snapped),
                ),
              );
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0', style: Theme.of(context).textTheme.bodySmall),
              Text(
                ShebaFormatters.formatInt(draft.maxBudgetUnits),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          Divider(height: 24, color: colors.edge),
          _TotalsRow(
            label: '可用自然 AP',
            value: ShebaFormatters.formatPresence(
              naturalAp,
              ShebaFormatters.formatInt,
            ),
          ),
          const SizedBox(height: 8),
          _TotalsRow(
            label: '实际消耗',
            value: ShebaFormatters.formatPresence(
              actualSpent,
              ShebaFormatters.formatAppleCount,
            ),
          ),
          const SizedBox(height: 8),
          _TotalsRow(
            label: '预算剩余',
            value: ShebaFormatters.formatPresence(
              remaining,
              ShebaFormatters.formatAppleCount,
            ),
          ),
        ],
      ),
    );
  }
}

final class _TotalsRow extends StatelessWidget {
  const _TotalsRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(width: 8),
        Text(value, style: ShebaTypography.numeric(colors, fontSize: 13)),
      ],
    );
  }
}

final class _TargetsPanel extends StatelessWidget {
  const _TargetsPanel({
    required this.targets,
    this.solverPayload,
    this.jobStatus = WorkspaceJobStatus.waitingData,
  });

  final List<PlanTargetLine> targets;
  final PlannerSolverPayload? solverPayload;
  final WorkspaceJobStatus jobStatus;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('素材目标', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (targets.isEmpty)
            Text('尚未设置本轮素材目标', style: Theme.of(context).textTheme.bodySmall)
          else
            for (var i = 0; i < targets.length; i++) ...[
              _TargetProgressItem(
                target: targets[i],
                colors: colors,
                solverPayload: solverPayload,
                jobStatus: jobStatus,
              ),
              if (i < targets.length - 1) const SizedBox(height: 14),
            ],
        ],
      ),
    );
  }
}

final class _TargetProgressItem extends StatelessWidget {
  const _TargetProgressItem({
    required this.target,
    required this.colors,
    this.solverPayload,
    this.jobStatus = WorkspaceJobStatus.waitingData,
  });

  final PlanTargetLine target;
  final ShebaColors colors;
  final PlannerSolverPayload? solverPayload;
  final WorkspaceJobStatus jobStatus;

  @override
  Widget build(BuildContext context) {
    final accent = colors.resourceSlotColor(target.colorSlot);
    final stockText = ShebaFormatters.formatPresence(
      target.stock,
      ShebaFormatters.formatInt,
    );
    final isUnmet =
        target.requested > 0 && target.projectedGain + 1e-9 < target.requested;
    final missing = (target.requested - target.projectedGain).clamp(
      0.0,
      double.infinity,
    );
    final payload = solverPayload;
    final String unmetReason;
    if (jobStatus == WorkspaceJobStatus.computing) {
      unmetReason = '计算中，等待与当前草稿匹配的后台结果';
    } else if (payload == null) {
      unmetReason = '数据未齐或尚无有效求解结果';
    } else if (!payload.hasPlan) {
      unmetReason = payload.solverStatus == 'infeasible'
          ? '已证明不可行：当前硬目标与预算/约束冲突'
          : payload.solverStatus == 'unknown'
          ? '搜索未完成：尚未证明可行或不可行'
          : '数据未齐或等待求解';
    } else {
      unmetReason = '当前可执行方案未完全覆盖该目标';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ShebaResourceSwatch(color: accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                target.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              ShebaFormatters.formatDecimal(target.projectedGain),
              style: ShebaTypography.numeric(colors, fontSize: 13),
            ),
            Text(
              ' / ${ShebaFormatters.formatInt(target.requested)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '库存 $stockText · 预计掉落 ${ShebaFormatters.formatDecimal(target.projectedGain)}',
          style: TextStyle(fontSize: 12, color: colors.dim),
        ),
        if (isUnmet) ...[
          const SizedBox(height: 2),
          Text(
            '未满足 · 还缺 ${ShebaFormatters.formatDecimal(missing)} · $unmetReason',
            key: Key('planner_target_unmet_${target.itemId}'),
            style: TextStyle(fontSize: 12, color: colors.danger),
          ),
        ],
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: target.satisfactionRatio,
            minHeight: 6,
            backgroundColor: colors.field,
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
      ],
    );
  }
}
