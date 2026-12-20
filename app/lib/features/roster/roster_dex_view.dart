// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_split_pane.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../../shell/workspace_models.dart';

/// Desktop Account Roster & Catalog Dex (`P2.01`).
///
/// Joins the active read-only [DataCatalog] with the active account's Layer-2
/// snapshot strictly by stable [DecimalId], preserving multiple instances per
/// servant/CE while rendering shared bond strictly once, keeping `inStorage`
/// entries clearly excluded from deployable formations, surfacing unknown
/// snapshot IDs as `待图鉴映射`, and resolving artwork lazily via
/// [LazyImageCache] with crisp vector placeholders when offline.
final class RosterDexView extends StatefulWidget {
  const RosterDexView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<RosterDexView> createState() => _RosterDexViewState();
}

final class _RosterDexViewState extends State<RosterDexView> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _listScrollController = ScrollController();

  RosterCategory _category = RosterCategory.servants;
  RosterFilter _filter = const RosterFilter();
  DecimalId? _selectedId;
  double _inspectorWidth = 360;
  bool _showCompactDetail = false;
  bool _showAdvancedFilters = false;

  WorkspaceController get _controller => widget.controller;

  @override
  void dispose() {
    _searchController.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  void _updateFilter(RosterFilter next) {
    setState(() {
      _filter = next;
    });
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _filter = const RosterFilter();
    });
  }

  bool get _hasActiveFilters =>
      _filter.query.isNotEmpty ||
      _filter.ownership != RosterOwnershipFilter.all ||
      _filter.rarity != null ||
      _filter.classId != null ||
      _filter.minNpLevel != null ||
      _filter.minBondRank != null ||
      _filter.onlyReleasedInRegion ||
      _filter.itemCategory != null;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final dataset = _controller.activeRosterDataset;
    final region = _controller.activeRosterRegion;
    final catalogMeta = _controller.activeRosterCatalogMetadata;
    final activeAccount = _controller.activeAccount;
    final catalogError = _controller.catalogError;

    final filteredServants = _category == RosterCategory.servants
        ? dataset.filterServants(_filter)
        : const <RosterServantEntry>[];
    final filteredCes = _category == RosterCategory.craftEssences
        ? dataset.filterCraftEssences(_filter)
        : const <RosterCraftEssenceEntry>[];
    final filteredCcs = _category == RosterCategory.commandCodes
        ? dataset.filterCommandCodes(_filter)
        : const <RosterCommandCodeEntry>[];
    final filteredMcs = _category == RosterCategory.mysticCodes
        ? dataset.filterMysticCodes(_filter)
        : const <RosterMysticCodeEntry>[];
    final filteredItems = _category == RosterCategory.items
        ? dataset.filterItems(_filter)
        : const <RosterItemEntry>[];

    final currentCount = switch (_category) {
      RosterCategory.servants => filteredServants.length,
      RosterCategory.craftEssences => filteredCes.length,
      RosterCategory.commandCodes => filteredCcs.length,
      RosterCategory.mysticCodes => filteredMcs.length,
      RosterCategory.items => filteredItems.length,
    };

    // Resolve active selection inside current filtered category list.
    final resolvedSelectedId = _resolveSelectedId(
      servants: filteredServants,
      ces: filteredCes,
      ccs: filteredCcs,
      mcs: filteredMcs,
      items: filteredItems,
    );

    final useSplit = widget.availableWidth >= 680;
    final isCompactViewport = widget.availableWidth < 900;

    return Padding(
      key: const Key('roster_dex_view'),
      padding: EdgeInsets.all(isCompactViewport ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeaderBar(
            context: context,
            dataset: dataset,
            region: region,
            catalogMeta: catalogMeta,
            activeAccount: activeAccount,
            compact: isCompactViewport,
          ),
          if (catalogError != null) ...[
            const SizedBox(height: 8),
            ShebaActionBanner(
              key: const Key('roster_catalog_error_banner'),
              summary: catalogError.summary,
              detail: catalogError.nextAction,
              icon: Icons.warning_amber_rounded,
              accentColor: colors.warning,
              primaryLabel: '重试更新',
              onPrimaryPressed: _controller.isUpdatingCatalog
                  ? null
                  : () => unawaited(_controller.refreshRosterCatalog()),
              diagnosticDetail: catalogError.diagnosticDetail,
            ),
          ],
          const SizedBox(height: 10),
          _buildToolbar(
            context: context,
            dataset: dataset,
            compact: isCompactViewport,
            matchedCount: currentCount,
          ),
          const SizedBox(height: 10),
          Expanded(
            child: useSplit
                ? ShebaSplitPane(
                    primary: _buildListPanel(
                      context: context,
                      dataset: dataset,
                      servants: filteredServants,
                      ces: filteredCes,
                      ccs: filteredCcs,
                      mcs: filteredMcs,
                      items: filteredItems,
                      selectedId: resolvedSelectedId,
                      compactMode: false,
                    ),
                    inspector: _buildDetailPanel(
                      context: context,
                      dataset: dataset,
                      selectedId: resolvedSelectedId,
                      showBackToList: false,
                    ),
                    inspectorWidth: _inspectorWidth,
                    minInspectorWidth: 300,
                    maxInspectorWidth: 500,
                    minPrimaryWidth: 320,
                    onInspectorWidthChanged: (next) {
                      setState(() => _inspectorWidth = next);
                    },
                  )
                : (_showCompactDetail && resolvedSelectedId != null)
                    ? _buildDetailPanel(
                        context: context,
                        dataset: dataset,
                        selectedId: resolvedSelectedId,
                        showBackToList: true,
                      )
                    : _buildListPanel(
                        context: context,
                        dataset: dataset,
                        servants: filteredServants,
                        ces: filteredCes,
                        ccs: filteredCcs,
                        mcs: filteredMcs,
                        items: filteredItems,
                        selectedId: resolvedSelectedId,
                        compactMode: true,
                      ),
          ),
        ],
      ),
    );
  }

  DecimalId? _resolveSelectedId({
    required List<RosterServantEntry> servants,
    required List<RosterCraftEssenceEntry> ces,
    required List<RosterCommandCodeEntry> ccs,
    required List<RosterMysticCodeEntry> mcs,
    required List<RosterItemEntry> items,
  }) {
    final current = _selectedId;
    switch (_category) {
      case RosterCategory.servants:
        if (servants.isEmpty) {
          return null;
        }
        if (current != null && servants.any((e) => e.svtId == current)) {
          return current;
        }
        return servants.first.svtId;
      case RosterCategory.craftEssences:
        if (ces.isEmpty) {
          return null;
        }
        if (current != null && ces.any((e) => e.ceId == current)) {
          return current;
        }
        return ces.first.ceId;
      case RosterCategory.commandCodes:
        if (ccs.isEmpty) {
          return null;
        }
        if (current != null && ccs.any((e) => e.ccId == current)) {
          return current;
        }
        return ccs.first.ccId;
      case RosterCategory.mysticCodes:
        if (mcs.isEmpty) {
          return null;
        }
        if (current != null && mcs.any((e) => e.mcId == current)) {
          return current;
        }
        return mcs.first.mcId;
      case RosterCategory.items:
        if (items.isEmpty) {
          return null;
        }
        if (current != null && items.any((e) => e.itemId == current)) {
          return current;
        }
        return items.first.itemId;
    }
  }

  Widget _buildHeaderBar({
    required BuildContext context,
    required RosterDataset dataset,
    required Region region,
    required DataCatalogMetadata? catalogMeta,
    required AccountSummary? activeAccount,
    required bool compact,
  }) {
    final colors = context.shebaColors;
    final versionLabel = catalogMeta == null
        ? '尚未缓存资料'
        : '资料版本：${catalogMeta.dataVersion}';

    return ShebaSurfacePanel(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 16,
        vertical: compact ? 10 : 12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '账号图鉴',
                style: TextStyle(
                  fontSize: compact ? 16 : 18,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              _RosterTag(
                key: const Key('roster_region_badge'),
                label: region.displayName,
                fg: colors.accentText,
                bg: colors.softAccent,
              ),
              _RosterTag(
                key: const Key('roster_version_badge'),
                label: versionLabel,
                fg: catalogMeta == null ? colors.warning : colors.ink,
                bg: colors.field,
              ),
              _RosterTag(
                key: const Key('roster_account_badge'),
                label: activeAccount == null
                    ? '未载入账号 · 只读浏览'
                    : '账号：${activeAccount.alias}',
                fg: activeAccount == null ? colors.dim : colors.ink,
                bg: colors.field,
              ),
              if (activeAccount == null) ...[
                _RegionQuickSwitch(
                  selected: region,
                  onSelected: _controller.selectCatalogRegion,
                ),
                OutlinedButton(
                  key: const Key('roster_open_accounts_button'),
                  onPressed: () =>
                      _controller.selectRoute(ShellRoute.accounts),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 30),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  child: const Text('导入账号'),
                ),
              ],
              OutlinedButton.icon(
                key: const Key('roster_refresh_catalog_button'),
                onPressed: _controller.isUpdatingCatalog
                    ? null
                    : () => unawaited(_controller.refreshRosterCatalog()),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(76, 30),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                icon: Icon(
                  _controller.isUpdatingCatalog
                      ? Icons.hourglass_top
                      : Icons.sync,
                  size: 15,
                ),
                label: Text(_controller.isUpdatingCatalog ? '更新中' : '检查资料更新'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _MiniStat(
                label: '已持有从者',
                value: '${ShebaFormatters.formatInt(dataset.ownedServantSpeciesCount)} 种',
              ),
              _MiniStat(
                label: '可编队实例',
                value: ShebaFormatters.formatInt(
                  dataset.deployableServantInstanceCount,
                ),
              ),
              _MiniStat(
                label: '保管室实例',
                value: ShebaFormatters.formatInt(
                  dataset.storageServantInstanceCount,
                ),
              ),
              if (dataset.totalUnknownCount > 0)
                _RosterTag(
                  key: const Key('roster_unknown_count_badge'),
                  label:
                      '待图鉴映射：${ShebaFormatters.formatInt(dataset.totalUnknownCount)} 项',
                  fg: colors.warning,
                  bg: colors.field,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar({
    required BuildContext context,
    required RosterDataset dataset,
    required bool compact,
    required int matchedCount,
  }) {
    final colors = context.shebaColors;
    final categoryCounts = <RosterCategory, int>{
      RosterCategory.servants: dataset.servants.length,
      RosterCategory.craftEssences: dataset.craftEssences.length,
      RosterCategory.commandCodes: dataset.commandCodes.length,
      RosterCategory.mysticCodes: dataset.mysticCodes.length,
      RosterCategory.items: dataset.items.length,
    };

    final availableClasses = <int>{
      for (final svt in dataset.servants)
        if (svt.classId > 0) svt.classId,
    }.toList()
      ..sort();

    final availableItemCategories = <String>{
      for (final item in dataset.items)
        if (item.category.isNotEmpty) item.category,
    }.toList()
      ..sort();

    return ShebaSurfacePanel(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 8 : 10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final cat in RosterCategory.values)
                _CategoryChip(
                  key: Key('roster_tab_${cat.name}'),
                  label: '${cat.label} (${categoryCounts[cat] ?? 0})',
                  selected: _category == cat,
                  onTap: () {
                    setState(() {
                      _category = cat;
                      _selectedId = null;
                      _showCompactDetail = false;
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: compact ? 220 : 280,
                height: 36,
                child: TextField(
                  key: const Key('roster_search_field'),
                  controller: _searchController,
                  onChanged: (value) =>
                      _updateFilter(_filter.copyWith(query: value)),
                  style: TextStyle(fontSize: 13, color: colors.ink),
                  decoration: InputDecoration(
                    hintText: '搜索名称、ID 或图鉴号',
                    prefixIcon: Icon(Icons.search, size: 17, color: colors.dim),
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              for (final ownership in RosterOwnershipFilter.values)
                _FilterPill(
                  key: Key('roster_ownership_${ownership.name}'),
                  label: ownership.label,
                  selected: _filter.ownership == ownership,
                  onTap: () =>
                      _updateFilter(_filter.copyWith(ownership: ownership)),
                ),
              if (compact)
                TextButton.icon(
                  key: const Key('roster_toggle_advanced_filters'),
                  onPressed: () => setState(
                    () => _showAdvancedFilters = !_showAdvancedFilters,
                  ),
                  icon: Icon(
                    _showAdvancedFilters
                        ? Icons.expand_less
                        : Icons.tune_outlined,
                    size: 16,
                  ),
                  label: const Text('更多条件'),
                ),
              if (_hasActiveFilters)
                TextButton(
                  key: const Key('roster_reset_filters_button'),
                  onPressed: _resetFilters,
                  child: const Text('重置筛选'),
                ),
              Text(
                '当前匹配 ${ShebaFormatters.formatInt(matchedCount)} 条',
                key: const Key('roster_match_count'),
                style: TextStyle(
                  fontSize: 12,
                  color: colors.dim,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (!compact || _showAdvancedFilters) ...[
            if (_category == RosterCategory.servants) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _InlineDropdown<int?>(
                    key: const Key('roster_rarity_filter'),
                    label: '星级',
                    value: _filter.rarity,
                    items: const [
                      (null, '全部'),
                      (5, '5★'),
                      (4, '4★'),
                      (3, '3★'),
                      (2, '2★'),
                      (1, '1★'),
                    ],
                    onChanged: (v) => _updateFilter(
                      v == null
                          ? _filter.copyWith(clearRarity: true)
                          : _filter.copyWith(rarity: v),
                    ),
                  ),
                  _InlineDropdown<int?>(
                    key: const Key('roster_class_filter'),
                    label: '职阶',
                    value: availableClasses.contains(_filter.classId)
                        ? _filter.classId
                        : null,
                    items: [
                      const (null, '全部'),
                      for (final classId in availableClasses)
                        (classId, CatalogClassLabels.labelFor(classId)),
                    ],
                    onChanged: (v) => _updateFilter(
                      v == null
                          ? _filter.copyWith(clearClassId: true)
                          : _filter.copyWith(classId: v),
                    ),
                  ),
                  _InlineDropdown<int?>(
                    key: const Key('roster_np_filter'),
                    label: '宝具',
                    value: _filter.minNpLevel,
                    items: const [
                      (null, '全部'),
                      (2, 'NP 2+'),
                      (3, 'NP 3+'),
                      (5, 'NP 5'),
                    ],
                    onChanged: (v) => _updateFilter(
                      v == null
                          ? _filter.copyWith(clearMinNpLevel: true)
                          : _filter.copyWith(minNpLevel: v),
                    ),
                  ),
                  _InlineDropdown<int?>(
                    key: const Key('roster_bond_filter'),
                    label: '羁绊',
                    value: _filter.minBondRank,
                    items: const [
                      (null, '全部'),
                      (5, 'Lv.5+'),
                      (10, 'Lv.10+'),
                      (15, 'Lv.15'),
                    ],
                    onChanged: (v) => _updateFilter(
                      v == null
                          ? _filter.copyWith(clearMinBondRank: true)
                          : _filter.copyWith(minBondRank: v),
                    ),
                  ),
                  _FilterPill(
                    key: const Key('roster_released_only_toggle'),
                    label: '仅当前区服已实装',
                    selected: _filter.onlyReleasedInRegion,
                    onTap: () => _updateFilter(
                      _filter.copyWith(
                        onlyReleasedInRegion: !_filter.onlyReleasedInRegion,
                      ),
                    ),
                  ),
                ],
              ),
            ] else if (_category == RosterCategory.craftEssences ||
                _category == RosterCategory.commandCodes) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _InlineDropdown<int?>(
                    key: const Key('roster_rarity_filter'),
                    label: '星级',
                    value: _filter.rarity,
                    items: const [
                      (null, '全部'),
                      (5, '5★'),
                      (4, '4★'),
                      (3, '3★'),
                      (2, '2★'),
                      (1, '1★'),
                    ],
                    onChanged: (v) => _updateFilter(
                      v == null
                          ? _filter.copyWith(clearRarity: true)
                          : _filter.copyWith(rarity: v),
                    ),
                  ),
                ],
              ),
            ] else if (_category == RosterCategory.items &&
                availableItemCategories.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _FilterPill(
                    label: '全部分类',
                    selected: _filter.itemCategory == null,
                    onTap: () =>
                        _updateFilter(_filter.copyWith(clearItemCategory: true)),
                  ),
                  for (final cat in availableItemCategories)
                    _FilterPill(
                      label: _itemCategoryLabel(cat),
                      selected: _filter.itemCategory == cat,
                      onTap: () =>
                          _updateFilter(_filter.copyWith(itemCategory: cat)),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildListPanel({
    required BuildContext context,
    required RosterDataset dataset,
    required List<RosterServantEntry> servants,
    required List<RosterCraftEssenceEntry> ces,
    required List<RosterCommandCodeEntry> ccs,
    required List<RosterMysticCodeEntry> mcs,
    required List<RosterItemEntry> items,
    required DecimalId? selectedId,
    required bool compactMode,
  }) {
    final colors = context.shebaColors;
    final count = switch (_category) {
      RosterCategory.servants => servants.length,
      RosterCategory.craftEssences => ces.length,
      RosterCategory.commandCodes => ccs.length,
      RosterCategory.mysticCodes => mcs.length,
      RosterCategory.items => items.length,
    };

    if (count == 0) {
      final hasAnyData = dataset.servants.isNotEmpty ||
          dataset.craftEssences.isNotEmpty ||
          dataset.items.isNotEmpty;
      return ShebaSurfacePanel(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  hasAnyData ? Icons.filter_alt_off_outlined : Icons.menu_book_outlined,
                  size: 32,
                  color: colors.dim,
                ),
                const SizedBox(height: 10),
                Text(
                  hasAnyData ? '当前筛选条件下没有匹配条目' : '尚未加载本地游戏资料或账号快照',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  hasAnyData
                      ? '可清除搜索关键词或放宽持有、保管室、星级条件。'
                      : '可先更新当前区服的游戏资料，或在账号档案中导入导出文件。',
                  style: TextStyle(fontSize: 13, color: colors.dim),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (hasAnyData && _hasActiveFilters)
                      FilledButton(
                        onPressed: _resetFilters,
                        child: const Text('重置筛选'),
                      ),
                    if (!hasAnyData) ...[
                      FilledButton(
                        onPressed: _controller.isUpdatingCatalog
                            ? null
                            : () => unawaited(_controller.refreshRosterCatalog()),
                        child: const Text('检查资料更新'),
                      ),
                      OutlinedButton(
                        onPressed: () =>
                            _controller.selectRoute(ShellRoute.accounts),
                        child: const Text('前往账号档案'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final double textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final double scaledRowExtent = (74.0 * (textScale < 1.0 ? 1.0 : textScale)).ceilToDouble();

    return ShebaSurfacePanel(
      child: ListView.builder(
        key: const Key('roster_virtual_list'),
        controller: _listScrollController,
        itemCount: count,
        itemExtent: scaledRowExtent,
        itemBuilder: (context, index) {
          switch (_category) {
            case RosterCategory.servants:
              final entry = servants[index];
              return _ServantListRow(
                entry: entry,
                region: dataset.region,
                selected: selectedId == entry.svtId,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onTap: () => setState(() {
                  _selectedId = entry.svtId;
                  if (compactMode) {
                    _showCompactDetail = true;
                  }
                }),
              );
            case RosterCategory.craftEssences:
              final entry = ces[index];
              return _CraftEssenceListRow(
                entry: entry,
                region: dataset.region,
                selected: selectedId == entry.ceId,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onTap: () => setState(() {
                  _selectedId = entry.ceId;
                  if (compactMode) {
                    _showCompactDetail = true;
                  }
                }),
              );
            case RosterCategory.commandCodes:
              final entry = ccs[index];
              return _CommandCodeListRow(
                entry: entry,
                region: dataset.region,
                selected: selectedId == entry.ccId,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onTap: () => setState(() {
                  _selectedId = entry.ccId;
                  if (compactMode) {
                    _showCompactDetail = true;
                  }
                }),
              );
            case RosterCategory.mysticCodes:
              final entry = mcs[index];
              return _MysticCodeListRow(
                entry: entry,
                region: dataset.region,
                selected: selectedId == entry.mcId,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onTap: () => setState(() {
                  _selectedId = entry.mcId;
                  if (compactMode) {
                    _showCompactDetail = true;
                  }
                }),
              );
            case RosterCategory.items:
              final entry = items[index];
              return _ItemListRow(
                entry: entry,
                region: dataset.region,
                selected: selectedId == entry.itemId,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onTap: () => setState(() {
                  _selectedId = entry.itemId;
                  if (compactMode) {
                    _showCompactDetail = true;
                  }
                }),
              );
          }
        },
      ),
    );
  }

  Widget _buildDetailPanel({
    required BuildContext context,
    required RosterDataset dataset,
    required DecimalId? selectedId,
    required bool showBackToList,
  }) {
    final colors = context.shebaColors;
    if (selectedId == null) {
      return ShebaSurfacePanel(
        key: const Key('roster_detail_inspector'),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Text(
            '从左侧列表选择条目查看详情',
            style: TextStyle(fontSize: 13, color: colors.dim),
          ),
        ),
      );
    }

    Widget content;
    switch (_category) {
      case RosterCategory.servants:
        final entry = dataset.servantsById[selectedId];
        content = entry == null
            ? const SizedBox.shrink()
            : _ServantDetailBody(
                entry: entry,
                region: dataset.region,
                hasActiveAccount: _controller.activeAccount != null,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
                onCreatePlan: (instance) =>
                    _controller.createDevelopmentTargetFromRoster(
                  entry,
                  instance: instance,
                ),
              );
      case RosterCategory.craftEssences:
        final entry = dataset.craftEssencesById[selectedId];
        content = entry == null
            ? const SizedBox.shrink()
            : _CraftEssenceDetailBody(
                entry: entry,
                region: dataset.region,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
              );
      case RosterCategory.commandCodes:
        final entry = dataset.commandCodesById[selectedId];
        content = entry == null
            ? const SizedBox.shrink()
            : _CommandCodeDetailBody(
                entry: entry,
                region: dataset.region,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
              );
      case RosterCategory.mysticCodes:
        final entry = dataset.mysticCodesById[selectedId];
        content = entry == null
            ? const SizedBox.shrink()
            : _MysticCodeDetailBody(
                entry: entry,
                region: dataset.region,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
              );
      case RosterCategory.items:
        final entry = dataset.itemsById[selectedId];
        content = entry == null
            ? const SizedBox.shrink()
            : _ItemDetailBody(
                entry: entry,
                region: dataset.region,
                imageCache: _controller.imageCache,
                imageFetcher: _controller.imageFetcher,
              );
    }

    return ShebaSurfacePanel(
      key: const Key('roster_detail_inspector'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showBackToList)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.edge)),
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showCompactDetail = false),
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('返回列表'),
                ),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: content,
            ),
          ),
        ],
      ),
    );
  }

  static String _itemCategoryLabel(String category) {
    return switch (category) {
      'material' => '通用素材',
      'skill' => '技能石',
      'ascension' => '棋子',
      'event' => '活动道具',
      'eventPoint' => '活动积分',
      'coin' || 'svtCoin' => '从者硬币',
      _ => category,
    };
  }
}

final class _ServantListRow extends StatelessWidget {
  const _ServantListRow({
    required this.entry,
    required this.region,
    required this.selected,
    required this.imageCache,
    required this.imageFetcher,
    required this.onTap,
  });

  final RosterServantEntry entry;
  final Region region;
  final bool selected;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final bondText = entry.sharedBond == null
        ? null
        : '羁绊 ${ShebaFormatters.formatPresence(entry.sharedBond!.rank, (v) => 'Lv.$v')}';

    return InkWell(
      key: Key('roster_svt_row_${entry.svtId.value}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.edge)),
        ),
        child: Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 46,
              placeholderGlyph: Icons.shield_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                      ),
                      if (entry.rarity > 0)
                        Text(
                          '${entry.rarity}★',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.accentText,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        entry.collectionNo > 0
                            ? 'No.${entry.collectionNo} · ${CatalogClassLabels.labelFor(entry.classId)}'
                            : 'ID ${entry.svtId.value}',
                        style: TextStyle(fontSize: 12, color: colors.dim),
                      ),
                      const SizedBox(width: 8),
                      if (entry.isUnknownCatalog)
                        _RosterTag(
                          label: RosterServantEntry.unknownCatalogTag,
                          fg: colors.warning,
                          bg: colors.field,
                          compact: true,
                        )
                      else if (entry.isOwned) ...[
                        _RosterTag(
                          label: '可编队 ${entry.deployableInstances.length}',
                          fg: colors.accentText,
                          bg: colors.field,
                          compact: true,
                        ),
                        if (entry.hasStorage) ...[
                          const SizedBox(width: 4),
                          _RosterTag(
                            label: '保管室 ${entry.storageInstances.length}',
                            fg: colors.warning,
                            bg: colors.field,
                            compact: true,
                          ),
                        ],
                      ] else
                        Text(
                          '未持有',
                          style: TextStyle(fontSize: 11, color: colors.dim),
                        ),
                      const Spacer(),
                      if (bondText != null)
                        Text(
                          bondText,
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.dim,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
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

final class _CraftEssenceListRow extends StatelessWidget {
  const _CraftEssenceListRow({
    required this.entry,
    required this.region,
    required this.selected,
    required this.imageCache,
    required this.imageFetcher,
    required this.onTap,
  });

  final RosterCraftEssenceEntry entry;
  final Region region;
  final bool selected;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      key: Key('roster_ce_row_${entry.ceId.value}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.edge)),
        ),
        child: Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 46,
              placeholderGlyph: Icons.style_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                      ),
                      if (entry.rarity > 0)
                        Text(
                          '${entry.rarity}★',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.accentText,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        entry.collectionNo > 0
                            ? 'No.${entry.collectionNo} · COST ${entry.cost}'
                            : 'ID ${entry.ceId.value}',
                        style: TextStyle(fontSize: 12, color: colors.dim),
                      ),
                      const SizedBox(width: 8),
                      if (entry.isUnknownCatalog)
                        _RosterTag(
                          label: RosterServantEntry.unknownCatalogTag,
                          fg: colors.warning,
                          bg: colors.field,
                          compact: true,
                        )
                      else if (entry.isOwned) ...[
                        _RosterTag(
                          label: '可编队 ${entry.deployableInstances.length}',
                          fg: colors.accentText,
                          bg: colors.field,
                          compact: true,
                        ),
                        if (entry.hasStorage) ...[
                          const SizedBox(width: 4),
                          _RosterTag(
                            label: '保管室 ${entry.storageInstances.length}',
                            fg: colors.warning,
                            bg: colors.field,
                            compact: true,
                          ),
                        ],
                        if (entry.hasMaxLimitBreak) ...[
                          const SizedBox(width: 4),
                          _RosterTag(
                            label: '满破',
                            fg: colors.success,
                            bg: colors.softAccent,
                            compact: true,
                          ),
                        ],
                      ],
                    ],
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

final class _CommandCodeListRow extends StatelessWidget {
  const _CommandCodeListRow({
    required this.entry,
    required this.region,
    required this.selected,
    required this.imageCache,
    required this.imageFetcher,
    required this.onTap,
  });

  final RosterCommandCodeEntry entry;
  final Region region;
  final bool selected;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      key: Key('roster_cc_row_${entry.ccId.value}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.edge)),
        ),
        child: Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 46,
              placeholderGlyph: Icons.auto_awesome_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '已刻印 ${entry.equippedOnInstanceIds.length} 处 · 持有 ${ShebaFormatters.formatPresence(entry.ownedCount, ShebaFormatters.formatInt)}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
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

final class _MysticCodeListRow extends StatelessWidget {
  const _MysticCodeListRow({
    required this.entry,
    required this.region,
    required this.selected,
    required this.imageCache,
    required this.imageFetcher,
    required this.onTap,
  });

  final RosterMysticCodeEntry entry;
  final Region region;
  final bool selected;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      key: Key('roster_mc_row_${entry.mcId.value}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.edge)),
        ),
        child: Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 46,
              placeholderGlyph: Icons.checkroom_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '等级 ${ShebaFormatters.formatPresence(entry.level, (v) => 'Lv.$v / ${entry.maxLevel}')}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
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

final class _ItemListRow extends StatelessWidget {
  const _ItemListRow({
    required this.entry,
    required this.region,
    required this.selected,
    required this.imageCache,
    required this.imageFetcher,
    required this.onTap,
  });

  final RosterItemEntry entry;
  final Region region;
  final bool selected;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final qtyText = ShebaFormatters.formatPresence(
      entry.quantity,
      ShebaFormatters.formatInt,
    );

    return InkWell(
      key: Key('roster_item_row_${entry.itemId.value}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          border: Border(bottom: BorderSide(color: colors.edge)),
        ),
        child: Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 44,
              placeholderGlyph: Icons.inventory_2_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'ID ${entry.itemId.value}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
                ],
              ),
            ),
            Text(
              qtyText,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: entry.quantity.isMissing ? colors.dim : colors.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _ServantDetailBody extends StatelessWidget {
  const _ServantDetailBody({
    required this.entry,
    required this.region,
    required this.hasActiveAccount,
    required this.imageCache,
    required this.imageFetcher,
    required this.onCreatePlan,
  });

  final RosterServantEntry entry;
  final Region region;
  final bool hasActiveAccount;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;
  final void Function(RosterOwnedCardInput? instance) onCreatePlan;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final bond = entry.sharedBond;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 64,
              placeholderGlyph: Icons.shield_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _RosterTag(
                        label: 'ID ${entry.svtId.value}',
                        fg: colors.dim,
                        bg: colors.field,
                        compact: true,
                      ),
                      if (entry.collectionNo > 0)
                        _RosterTag(
                          label: 'No.${entry.collectionNo}',
                          fg: colors.dim,
                          bg: colors.field,
                          compact: true,
                        ),
                      if (entry.rarity > 0)
                        _RosterTag(
                          label: '${entry.rarity}★ · ${CatalogClassLabels.labelFor(entry.classId)}',
                          fg: colors.accentText,
                          bg: colors.softAccent,
                          compact: true,
                        ),
                      if (entry.cost > 0)
                        _RosterTag(
                          label: 'COST ${entry.cost}',
                          fg: colors.ink,
                          bg: colors.field,
                          compact: true,
                        ),
                      _RosterTag(
                        label: entry.isUnknownCatalog
                            ? RosterServantEntry.unknownCatalogTag
                            : (entry.isReleasedInRegion
                                ? '${region.displayName}已实装'
                                : '${region.displayName}未实装'),
                        fg: entry.isUnknownCatalog
                            ? colors.warning
                            : (entry.isReleasedInRegion
                                ? colors.success
                                : colors.dim),
                        bg: colors.field,
                        compact: true,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (entry.isUnknownCatalog) ...[
          const SizedBox(height: 12),
          ShebaActionBanner(
            summary: '当前资料版本尚未收录该 ID（${entry.svtId.value}）',
            detail: '实例与羁绊记录已完整保留，更新至包含该条目的资料版本后将自动完成图鉴映射。',
            icon: Icons.help_outline,
            accentColor: colors.warning,
          ),
        ],
        const SizedBox(height: 14),
        _DetailSection(
          key: const Key('roster_detail_shared_bond'),
          title: '共享羁绊（同图鉴号唯一）',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (bond == null)
                Text(
                  '尚无羁绊记录（待补充）',
                  style: TextStyle(fontSize: 13, color: colors.dim),
                )
              else
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    _KeyValueCell(
                      label: '羁绊等级',
                      value: ShebaFormatters.formatPresence(
                        bond.rank,
                        (v) => 'Lv.$v',
                      ),
                    ),
                    _KeyValueCell(
                      label: '当前点数',
                      value: ShebaFormatters.formatPresence(
                        bond.points,
                        ShebaFormatters.formatInt,
                      ),
                    ),
                    _KeyValueCell(
                      label: '已解锁上限',
                      value: ShebaFormatters.formatPresence(
                        bond.unlockedMaxRank,
                        (v) => 'Lv.$v',
                      ),
                    ),
                    _KeyValueCell(
                      label: '距下一级',
                      value: ShebaFormatters.formatPresence(
                        bond.pointsToNextRank,
                        ShebaFormatters.formatInt,
                      ),
                    ),
                    if (entry.catalog?.coinItemId != null ||
                        !entry.coinQuantity.isMissing)
                      _KeyValueCell(
                        label: '从者硬币',
                        value: ShebaFormatters.formatPresence(
                          entry.coinQuantity,
                          ShebaFormatters.formatInt,
                        ),
                      ),
                  ],
                ),
              if (bond == null &&
                  (entry.catalog?.coinItemId != null ||
                      !entry.coinQuantity.isMissing)) ...[
                const SizedBox(height: 8),
                _KeyValueCell(
                  label: '从者硬币',
                  value: ShebaFormatters.formatPresence(
                    entry.coinQuantity,
                    ShebaFormatters.formatInt,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _DetailSection(
          key: const Key('roster_detail_instances'),
          title:
              '持有实例（共 ${entry.allInstances.length} 份：可编队 ${entry.deployableInstances.length} · 保管室 ${entry.storageInstances.length}）',
          child: entry.allInstances.isEmpty
              ? Text(
                  '当前账号未持有该从者实例。',
                  style: TextStyle(fontSize: 13, color: colors.dim),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (entry.deployableInstances.isNotEmpty) ...[
                      Text(
                        '可编队实例',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.accentText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final inst in entry.deployableInstances)
                        _ServantInstanceCard(
                          instance: inst,
                          hasActiveAccount: hasActiveAccount,
                          onCreatePlan: () => onCreatePlan(inst),
                        ),
                    ],
                    if (entry.storageInstances.isNotEmpty) ...[
                      if (entry.deployableInstances.isNotEmpty)
                        const SizedBox(height: 10),
                      Text(
                        '保管室实例（默认不加入可部署阵容）',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.warning,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final inst in entry.storageInstances)
                        _ServantInstanceCard(
                          instance: inst,
                          hasActiveAccount: hasActiveAccount,
                          onCreatePlan: () => onCreatePlan(inst),
                        ),
                    ],
                  ],
                ),
        ),
        if (hasActiveAccount && entry.allInstances.isEmpty) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('roster_create_plan_button'),
            onPressed: () => onCreatePlan(null),
            icon: const Icon(Icons.playlist_add, size: 16),
            label: const Text('创建养成计划'),
          ),
        ],
      ],
    );
  }
}

final class _ServantInstanceCard extends StatelessWidget {
  const _ServantInstanceCard({
    required this.instance,
    required this.hasActiveAccount,
    required this.onCreatePlan,
  });

  final RosterOwnedCardInput instance;
  final bool hasActiveAccount;
  final VoidCallback onCreatePlan;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final skills = instance.skillLevels.isEmpty
        ? '1/0/0'
        : instance.skillLevels.join('/');
    final appends = instance.appendLevels.isEmpty
        ? null
        : instance.appendLevels.join('/');
    final equippedCcs =
        instance.commandCodeIds.whereType<DecimalId>().toList();

    return Container(
      key: Key('roster_instance_card_${instance.instanceId.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: instance.inStorage
              ? colors.warning.withValues(alpha: 0.45)
              : colors.edge,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '实例 #${instance.instanceId.value}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
              _RosterTag(
                label: instance.inStorage ? '保管室' : '可编队',
                fg: instance.inStorage ? colors.warning : colors.accentText,
                bg: colors.surface,
                compact: true,
              ),
              if (instance.isGrand)
                _RosterTag(
                  label: '冠位',
                  fg: colors.success,
                  bg: colors.softAccent,
                  compact: true,
                ),
              if (instance.isLocked)
                Icon(Icons.lock_outline, size: 14, color: colors.dim),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              _KeyValueCell(label: '等级', value: 'Lv.${instance.level}'),
              _KeyValueCell(label: '再临', value: '${instance.ascension} 破'),
              _KeyValueCell(label: '宝具', value: 'Lv.${instance.npLevel}'),
              _KeyValueCell(label: '技能', value: skills),
              if (appends != null)
                _KeyValueCell(label: '追加技能', value: appends),
              if (instance.hpFou > 0 || instance.atkFou > 0)
                _KeyValueCell(
                  label: '芙芙',
                  value: '+${instance.hpFou} / +${instance.atkFou}',
                ),
              if (equippedCcs.isNotEmpty)
                _KeyValueCell(
                  label: '指令纹章',
                  value: equippedCcs.map((c) => '#${c.value}').join(', '),
                ),
            ],
          ),
          if (hasActiveAccount) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: Key('roster_create_plan_${instance.instanceId.value}'),
                onPressed: onCreatePlan,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(88, 30),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                icon: const Icon(Icons.playlist_add, size: 15),
                label: const Text('创建养成计划'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _CraftEssenceDetailBody extends StatelessWidget {
  const _CraftEssenceDetailBody({
    required this.entry,
    required this.region,
    required this.imageCache,
    required this.imageFetcher,
  });

  final RosterCraftEssenceEntry entry;
  final Region region;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 58,
              placeholderGlyph: Icons.style_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID ${entry.ceId.value} · ${entry.rarity > 0 ? '${entry.rarity}★ · ' : ''}COST ${entry.cost}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _DetailSection(
          title:
              '持有副本（可编队 ${entry.deployableInstances.length} · 保管室 ${entry.storageInstances.length}）',
          child: entry.allInstances.isEmpty
              ? Text(
                  '当前账号未持有该概念礼装。',
                  style: TextStyle(fontSize: 13, color: colors.dim),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final inst in entry.allInstances)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colors.field,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colors.edge),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '#${inst.instanceId.value}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colors.ink,
                              ),
                            ),
                            _RosterTag(
                              label: inst.inStorage ? '保管室' : '可编队',
                              fg: inst.inStorage
                                  ? colors.warning
                                  : colors.accentText,
                              bg: colors.surface,
                              compact: true,
                            ),
                            Text(
                              'Lv.${inst.level}',
                              style: TextStyle(fontSize: 12, color: colors.ink),
                            ),
                            Text(
                              inst.isMaxLimitBreak
                                  ? '满破 (${inst.limitBreak}/4)'
                                  : '突破 ${inst.limitBreak}/4',
                              style: TextStyle(
                                fontSize: 12,
                                color: inst.isMaxLimitBreak
                                    ? colors.success
                                    : colors.dim,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

final class _CommandCodeDetailBody extends StatelessWidget {
  const _CommandCodeDetailBody({
    required this.entry,
    required this.region,
    required this.imageCache,
    required this.imageFetcher,
  });

  final RosterCommandCodeEntry entry;
  final Region region;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 56,
              placeholderGlyph: Icons.auto_awesome_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID ${entry.ccId.value} · ${entry.rarity > 0 ? '${entry.rarity}★' : RosterServantEntry.unknownCatalogTag}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _DetailSection(
          title: '刻印与持有状态',
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _KeyValueCell(
                label: '持有数量',
                value: ShebaFormatters.formatPresence(
                  entry.ownedCount,
                  ShebaFormatters.formatInt,
                ),
              ),
              _KeyValueCell(
                label: '已刻印实例',
                value: entry.equippedOnInstanceIds.isEmpty
                    ? '未刻印'
                    : entry.equippedOnInstanceIds
                        .map((id) => '#${id.value}')
                        .join(', '),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

final class _MysticCodeDetailBody extends StatelessWidget {
  const _MysticCodeDetailBody({
    required this.entry,
    required this.region,
    required this.imageCache,
    required this.imageFetcher,
  });

  final RosterMysticCodeEntry entry;
  final Region region;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 56,
              placeholderGlyph: Icons.checkroom_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID ${entry.mcId.value}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _DetailSection(
          title: '御主礼装等级',
          child: _KeyValueCell(
            label: '当前等级',
            value: ShebaFormatters.formatPresence(
              entry.level,
              (v) => 'Lv.$v / ${entry.maxLevel}',
            ),
          ),
        ),
      ],
    );
  }
}

final class _ItemDetailBody extends StatelessWidget {
  const _ItemDetailBody({
    required this.entry,
    required this.region,
    required this.imageCache,
    required this.imageFetcher,
  });

  final RosterItemEntry entry;
  final Region region;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _LazyRosterThumbnail(
              iconUrl: entry.iconUrl,
              region: region,
              size: 56,
              placeholderGlyph: Icons.inventory_2_outlined,
              label: entry.displayName,
              imageCache: imageCache,
              imageFetcher: imageFetcher,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ID ${entry.itemId.value} · 分类 ${entry.category}',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _DetailSection(
          title: '账号库存',
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _KeyValueCell(
                label: '当前库存',
                value: ShebaFormatters.formatPresence(
                  entry.quantity,
                  ShebaFormatters.formatInt,
                ),
              ),
              _KeyValueCell(
                label: '图鉴状态',
                value: entry.isUnknownCatalog
                    ? RosterServantEntry.unknownCatalogTag
                    : '已映射',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Lazily resolves external artwork through [LazyImageCache] without blocking
/// layout or calculations, rendering an original vector placeholder when
/// offline or when the URL is absent.
final class _LazyRosterThumbnail extends StatefulWidget {
  const _LazyRosterThumbnail({
    required this.iconUrl,
    required this.region,
    required this.size,
    required this.placeholderGlyph,
    required this.label,
    required this.imageCache,
    required this.imageFetcher,
  });

  final String? iconUrl;
  final Region region;
  final double size;
  final IconData placeholderGlyph;
  final String label;
  final LazyImageCache? imageCache;
  final ImageFetchPort imageFetcher;

  @override
  State<_LazyRosterThumbnail> createState() => _LazyRosterThumbnailState();
}

final class _LazyRosterThumbnailState extends State<_LazyRosterThumbnail> {
  String? _localFilePath;
  int _resolveToken = 0;

  @override
  void initState() {
    super.initState();
    _triggerResolve();
  }

  @override
  void didUpdateWidget(_LazyRosterThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.iconUrl != widget.iconUrl ||
        oldWidget.region != widget.region ||
        oldWidget.imageCache != widget.imageCache) {
      _localFilePath = null;
      _triggerResolve();
    }
  }

  void _triggerResolve() {
    final cache = widget.imageCache;
    final rawUrl = widget.iconUrl?.trim();
    if (cache == null || rawUrl == null || rawUrl.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme) {
      return;
    }
    final token = ++_resolveToken;
    unawaited(
      cache
          .resolve(
            url: uri,
            region: widget.region,
            language: 'zh',
            fetcher: widget.imageFetcher,
            allowNetwork: false,
          )
          .then((resolution) {
        if (!mounted || token != _resolveToken) {
          return;
        }
        final path = resolution.localFilePath;
        if (!resolution.placeholderRequired &&
            path != null &&
            File(path).existsSync()) {
          setState(() => _localFilePath = path);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final path = _localFilePath;

    return Semantics(
      image: true,
      label: '${widget.label} 图标',
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: colors.field,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: path != null
            ? Image.file(
                File(path),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _VectorPlaceholder(
                  glyph: widget.placeholderGlyph,
                  size: widget.size,
                ),
              )
            : _VectorPlaceholder(
                glyph: widget.placeholderGlyph,
                size: widget.size,
              ),
      ),
    );
  }
}

final class _VectorPlaceholder extends StatelessWidget {
  const _VectorPlaceholder({
    required this.glyph,
    required this.size,
  });

  final IconData glyph;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Center(
      key: const Key('roster_vector_placeholder'),
      child: Icon(
        glyph,
        size: size * 0.45,
        color: colors.dim,
      ),
    );
  }
}

final class _DetailSection extends StatelessWidget {
  const _DetailSection({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: colors.ink,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

final class _KeyValueCell extends StatelessWidget {
  const _KeyValueCell({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: colors.dim),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label ',
          style: TextStyle(fontSize: 12, color: colors.dim),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: colors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _RosterTag extends StatelessWidget {
  const _RosterTag({
    super.key,
    required this.label,
    required this.fg,
    required this.bg,
    this.compact = false,
  });

  final String label;
  final Color fg;
  final Color bg;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

final class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : colors.field,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? colors.accentText : colors.edge,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? colors.accentText : colors.ink,
          ),
        ),
      ),
    );
  }
}

final class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.softAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? colors.accentText : colors.edge,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? colors.accentText : colors.dim,
          ),
        ),
      ),
    );
  }
}

final class _RegionQuickSwitch extends StatelessWidget {
  const _RegionQuickSwitch({
    required this.selected,
    required this.onSelected,
  });

  final Region selected;
  final ValueChanged<Region> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _FilterPill(
          key: const Key('roster_switch_cn'),
          label: '国服',
          selected: selected == Region.cn,
          onTap: () => onSelected(Region.cn),
        ),
        const SizedBox(width: 4),
        _FilterPill(
          key: const Key('roster_switch_jp'),
          label: '日服',
          selected: selected == Region.jp,
          onTap: () => onSelected(Region.jp),
        ),
      ],
    );
  }
}

final class _InlineDropdown<T> extends StatelessWidget {
  const _InlineDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label：',
            style: TextStyle(fontSize: 12, color: colors.dim),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              style: TextStyle(fontSize: 12, color: colors.ink),
              dropdownColor: colors.surface,
              items: [
                for (final pair in items)
                  DropdownMenuItem<T>(
                    value: pair.$1,
                    child: Text(pair.$2),
                  ),
              ],
              onChanged: (next) {
                if (next != null || null is T) {
                  onChanged(next as T);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
