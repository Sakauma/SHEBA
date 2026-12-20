// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_split_pane.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../../shell/workspace_models.dart';
import 'material_state.dart';

/// Desktop Development Targets & Material Demand View (`P2.02`).
///
/// Connects Layer-3 servant development targets (`UpgradeCostCalculator`),
/// unified round-scoped material demand (`DemandBuilder`), and live S02
/// snapshot inventory reconciliation (`InventoryReconciler`) strictly isolated
/// per account.
final class MaterialDevelopmentView extends StatefulWidget {
  const MaterialDevelopmentView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<MaterialDevelopmentView> createState() =>
      _MaterialDevelopmentViewState();
}

final class _MaterialDevelopmentViewState
    extends State<MaterialDevelopmentView> {
  final TextEditingController _manualItemIdController = TextEditingController();
  final TextEditingController _manualQtyController = TextEditingController();

  bool _manualHard = false;
  double _rightPaneWidth = 420;
  bool _showCompactDemandPane = false;
  DecimalId? _expandedProvenanceItemId;

  WorkspaceController get _controller => widget.controller;

  @override
  void dispose() {
    _manualItemIdController.dispose();
    _manualQtyController.dispose();
    super.dispose();
  }

  void _submitManualDemand() {
    final rawId = _manualItemIdController.text.trim();
    final rawQty = _manualQtyController.text.trim();
    if (!RegExp(r'^\d+$').hasMatch(rawId)) {
      _showInlineSnack('请输入有效的纯数字道具 ID。');
      return;
    }
    final parsedQty = int.tryParse(rawQty);
    if (parsedQty == null || parsedQty < 0) {
      _showInlineSnack('本轮新增目标必须为非负整数。');
      return;
    }
    final ok = _controller.upsertManualDemandLine(
      itemId: DecimalId(rawId),
      requested: parsedQty,
      hard: _manualHard,
    );
    if (ok) {
      _manualItemIdController.clear();
      _manualQtyController.clear();
      setState(() => _manualHard = false);
    }
  }

  void _showInlineSnack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handlePrefillRequested() async {
    final state = _controller.activeMaterialState;
    if (state.demandLines.isEmpty) {
      _controller.applyDevelopmentPrefill();
      return;
    }
    final diffs = _controller.previewDevelopmentPrefill();
    final catalog = _controller.activeRosterCatalog;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('material_prefill_diff_dialog'),
          title: const Text('确认重新预填素材需求'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460, maxHeight: 360),
            child: diffs.isEmpty
                ? const Text('当前启用的养成目标没有新的通用素材缺口。')
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: diffs.length,
                    itemBuilder: (_, idx) {
                      final d = diffs[idx];
                      final name = catalog?.findItem(d.itemId)?.name ??
                          '道具 #${d.itemId.value}';
                      final stockText = ShebaFormatters.formatPresence(
                        d.currentStock,
                        ShebaFormatters.formatInt,
                      );
                      final prevText = d.existingRequested == null
                          ? '无'
                          : ShebaFormatters.formatInt(d.existingRequested!);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '$name：总需 ${d.grossRequired} · 库存 $stockText · 原需求 $prevText -> 建议 ${d.suggestedRequested}',
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('material_confirm_prefill_button'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('应用预填'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && mounted) {
      _controller.applyDevelopmentPrefill();
    }
  }

  Future<void> _openEditDemandDialog(DemandLine line, String itemName) async {
    final edited = await showDialog<_EditedDemandResult>(
      context: context,
      builder: (_) => _EditDemandDialog(
        itemName: itemName,
        initialRequested: line.requested,
        initialPriority: line.priority,
        initialHard: line.hard,
      ),
    );
    if (edited == null || !mounted) {
      return;
    }
    if (edited.requested < 0) {
      _showInlineSnack('需求数量必须为非负整数。');
      return;
    }
    _controller.editDemandLine(
      itemId: line.itemId,
      requested: edited.requested,
      priority: edited.priority,
      hard: edited.hard,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final activeAccount = _controller.activeAccount;
    final region = _controller.activeRosterRegion;
    final catalog = _controller.activeRosterCatalog;
    final catalogMeta = _controller.activeRosterCatalogMetadata;
    final state = _controller.activeMaterialState;
    final breakdown = _controller.activeUpgradeCostBreakdown;
    final projections = _controller.activeDemandProjections;
    final materialError = _controller.materialError;
    final compact = widget.availableWidth < 900;

    return Padding(
      key: const Key('material_development_view'),
      padding: EdgeInsets.all(compact ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ShebaSurfacePanel(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 16,
              vertical: compact ? 10 : 12,
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '养成与素材需求',
                  style: TextStyle(
                    fontSize: compact ? 16 : 18,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
                _TagChip(
                  key: const Key('material_region_badge'),
                  label: region.displayName,
                  fg: colors.accentText,
                  bg: colors.softAccent,
                ),
                _TagChip(
                  key: const Key('material_version_badge'),
                  label: catalogMeta == null
                      ? '尚未缓存资料'
                      : '资料版本：${catalogMeta.dataVersion}',
                  fg: catalogMeta == null ? colors.warning : colors.ink,
                  bg: colors.field,
                ),
                _TagChip(
                  key: const Key('material_account_badge'),
                  label: activeAccount == null
                      ? '未载入账号'
                      : '账号：${activeAccount.alias}',
                  fg: activeAccount == null ? colors.dim : colors.ink,
                  bg: colors.field,
                ),
                if (activeAccount != null)
                  OutlinedButton.icon(
                    key: const Key('material_open_roster_button'),
                    onPressed: () =>
                        _controller.selectRoute(ShellRoute.roster),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(84, 30),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    icon: const Icon(Icons.menu_book_outlined, size: 15),
                    label: const Text('从图鉴添加从者'),
                  ),
              ],
            ),
          ),
          if (materialError != null) ...[
            const SizedBox(height: 8),
            ShebaActionBanner(
              key: const Key('material_error_banner'),
              summary: materialError.summary,
              detail: materialError.nextAction,
              icon: Icons.error_outline,
              accentColor: colors.danger,
              primaryLabel: '关闭提示',
              onPrimaryPressed: _controller.clearMaterialError,
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: activeAccount == null
                ? _buildEmptyAccountState(context)
                : _buildMainSplit(
                    context: context,
                    catalog: catalog,
                    state: state,
                    breakdown: breakdown,
                    projections: projections,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyAccountState(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.person_off_outlined, size: 32, color: colors.dim),
              const SizedBox(height: 10),
              Text(
                '尚未载入本地账号档案',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '养成目标与本轮素材需求按账号隔离保存。请先登记或导入账号快照。',
                style: TextStyle(fontSize: 13, color: colors.dim),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('material_go_accounts_button'),
                onPressed: () =>
                    _controller.selectRoute(ShellRoute.accounts),
                child: const Text('前往账号档案'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMainSplit({
    required BuildContext context,
    required DataCatalog? catalog,
    required MaterialDevelopmentState state,
    required UpgradeCostBreakdown breakdown,
    required List<DemandProgressProjection> projections,
  }) {
    final leftPane = _buildTargetsAndBreakdownPane(
      context: context,
      catalog: catalog,
      state: state,
      breakdown: breakdown,
    );
    final rightPane = _buildDemandAndReconciliationPane(
      context: context,
      catalog: catalog,
      projections: projections,
    );

    if (widget.availableWidth >= 680) {
      return ShebaSplitPane(
        primary: leftPane,
        inspector: rightPane,
        inspectorWidth: _rightPaneWidth,
        minInspectorWidth: 320,
        maxInspectorWidth: 560,
        minPrimaryWidth: 320,
        onInspectorWidthChanged: (next) {
          setState(() => _rightPaneWidth = next);
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: Text('养成目标 (${state.servantTargets.length})'),
              selected: !_showCompactDemandPane,
              onSelected: (_) => setState(() => _showCompactDemandPane = false),
            ),
            ChoiceChip(
              label: Text('本轮需求 (${projections.length})'),
              selected: _showCompactDemandPane,
              onSelected: (_) => setState(() => _showCompactDemandPane = true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(child: _showCompactDemandPane ? rightPane : leftPane),
      ],
    );
  }

  Widget _buildTargetsAndBreakdownPane({
    required BuildContext context,
    required DataCatalog? catalog,
    required MaterialDevelopmentState state,
    required UpgradeCostBreakdown breakdown,
  }) {
    final colors = context.shebaColors;
    final materialEntries = breakdown.generalMaterials.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ShebaSurfacePanel(
      key: const Key('material_targets_pane'),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                '养成目标（${state.servantTargets.length} 项）',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              FilledButton.icon(
                key: const Key('material_apply_prefill_button'),
                onPressed: breakdown.generalMaterials.isEmpty
                    ? null
                    : () => unawaited(_handlePrefillRequested()),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(96, 32),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                icon: const Icon(Icons.playlist_add_check, size: 16),
                label: const Text('预填至本轮需求'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (state.servantTargets.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.field,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.edge),
              ),
              child: Text(
                '尚未添加从者养成目标。可在「图鉴」中选定从者实例后点击「创建养成计划」，或在右侧直接手填本轮素材需求。',
                style: TextStyle(fontSize: 13, color: colors.dim),
              ),
            )
          else
            for (final target in state.servantTargets)
              _ServantTargetCard(
                target: target,
                servantName:
                    catalog?.findServant(target.svtId)?.name ??
                        target.label ??
                        '从者 #${target.svtId.value}',
                onToggleEnabled: (enabled) =>
                    _controller.setServantTargetEnabled(target.targetId, enabled),
                onUpdate: _controller.upsertServantDevelopmentTarget,
                onDelete: () => _controller.removeServantTarget(target.targetId),
              ),
          const SizedBox(height: 14),
          Text(
            '消耗拆解汇总',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 8),
          if (breakdown.hasMissingCostData) ...[
            ShebaActionBanner(
              key: const Key('material_missing_cost_banner'),
              summary: '存在 ${breakdown.missingCosts.length} 项缺失升级成本表，未按免费处理',
              detail: breakdown.missingCosts
                  .map((m) => '${m.sourceKind.label}:${m.stageKey}')
                  .take(4)
                  .join(' · '),
              icon: Icons.warning_amber_rounded,
              accentColor: colors.warning,
            ),
            const SizedBox(height: 8),
          ],
          Container(
            key: const Key('material_breakdown_panel'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.field,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.edge),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    _CompactStat(
                      label: 'QP 消耗',
                      value: ShebaFormatters.formatPresence(
                        breakdown.qp,
                        ShebaFormatters.formatInt,
                      ),
                    ),
                    _CompactStat(
                      label: '从者硬币种类',
                      value: '${breakdown.servantCoins.length} 项',
                    ),
                    _CompactStat(
                      label: '通用与特殊素材',
                      value: '${materialEntries.length} 种',
                    ),
                  ],
                ),
                if (breakdown.servantCoins.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '从者硬币需求',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.dim,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final coin in breakdown.servantCoins.entries)
                        _TagChip(
                          label:
                              '${catalog?.findItem(coin.key)?.name ?? '硬币 #${coin.key.value}'} × ${ShebaFormatters.formatInt(coin.value)}',
                          fg: colors.accentText,
                          bg: colors.surface,
                        ),
                    ],
                  ),
                ],
                if (materialEntries.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '通用素材明细（点击展开来源溯源）',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.dim,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final entry in materialEntries) ...[
                    _MaterialBreakdownRow(
                      itemId: entry.key,
                      itemName: _resolveItemDisplayName(catalog, entry.key),
                      amount: entry.value,
                      expanded: _expandedProvenanceItemId == entry.key,
                      provenance: breakdown.provenanceForItem(entry.key),
                      onToggle: () => setState(() {
                        _expandedProvenanceItemId =
                            _expandedProvenanceItemId == entry.key
                                ? null
                                : entry.key;
                      }),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDemandAndReconciliationPane({
    required BuildContext context,
    required DataCatalog? catalog,
    required List<DemandProgressProjection> projections,
  }) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      key: const Key('material_demand_pane'),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Text(
            '手填本轮新增需求',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.field,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.edge),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 118,
                  height: 36,
                  child: TextField(
                    key: const Key('material_manual_item_field'),
                    controller: _manualItemIdController,
                    keyboardType: TextInputType.number,
                    style: TextStyle(fontSize: 13, color: colors.ink),
                    decoration: const InputDecoration(
                      hintText: '道具 ID',
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                ),
                SizedBox(
                  width: 118,
                  height: 36,
                  child: TextField(
                    key: const Key('material_manual_qty_field'),
                    controller: _manualQtyController,
                    keyboardType: TextInputType.number,
                    style: TextStyle(fontSize: 13, color: colors.ink),
                    decoration: const InputDecoration(
                      hintText: '本轮目标 Q',
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      key: const Key('material_manual_hard_checkbox'),
                      value: _manualHard,
                      onChanged: (v) =>
                          setState(() => _manualHard = v ?? false),
                    ),
                    Text(
                      '硬目标',
                      style: TextStyle(fontSize: 12, color: colors.ink),
                    ),
                  ],
                ),
                FilledButton(
                  key: const Key('material_add_manual_button'),
                  onPressed: _submitManualDemand,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(76, 34),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  ),
                  child: const Text('添加需求'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '本轮素材需求与库存对账（${projections.length} 项）',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 8),
          if (projections.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.field,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.edge),
              ),
              child: Text(
                '当前尚无本轮素材需求。可从左侧养成目标点击「预填至本轮需求」，或在上方手填新增目标。',
                style: TextStyle(fontSize: 13, color: colors.dim),
              ),
            )
          else
            for (final proj in projections)
              _DemandReconciliationCard(
                projection: proj,
                itemName: _resolveItemDisplayName(catalog, proj.line.itemId),
                onEdit: () => unawaited(
                  _openEditDemandDialog(
                    proj.line,
                    _resolveItemDisplayName(catalog, proj.line.itemId),
                  ),
                ),
                onToggleHard: (hard) => _controller.editDemandLine(
                  itemId: proj.line.itemId,
                  requested: proj.line.requested,
                  hard: hard,
                ),
                onDelete: () => _controller.removeDemandLine(proj.line.itemId),
              ),
        ],
      ),
    );
  }

  static String _resolveItemDisplayName(
    DataCatalog? catalog,
    DecimalId itemId,
  ) {
    final found = catalog?.findItem(itemId)?.name;
    if (found != null && found.isNotEmpty) {
      return found;
    }
    if (itemId == MaterialItemIds.grail) {
      return '圣杯';
    }
    if (itemId == MaterialItemIds.lantern) {
      return '迦勒底梦火';
    }
    if (itemId == MaterialItemIds.greatLantern) {
      return '大梦火';
    }
    return '道具 #${itemId.value}';
  }
}

final class _ServantTargetCard extends StatelessWidget {
  const _ServantTargetCard({
    required this.target,
    required this.servantName,
    required this.onToggleEnabled,
    required this.onUpdate,
    required this.onDelete,
  });

  final ServantDevelopmentTarget target;
  final String servantName;
  final ValueChanged<bool> onToggleEnabled;
  final bool Function(ServantDevelopmentTarget) onUpdate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final cur = target.current;
    final goal = target.target;

    return Container(
      key: Key('material_target_card_${target.targetId}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: target.enabled ? colors.edge : colors.edge.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  key: Key('material_target_enable_${target.targetId}'),
                  value: target.enabled,
                  onChanged: (v) => onToggleEnabled(v ?? false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  target.instanceId == null
                      ? servantName
                      : '$servantName · 实例 #${target.instanceId!.value}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: target.enabled ? colors.ink : colors.dim,
                  ),
                ),
              ),
              IconButton(
                key: Key('material_target_delete_${target.targetId}'),
                tooltip: '删除目标',
                onPressed: onDelete,
                iconSize: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.delete_outline, color: colors.dim),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _RangeStepper(
                label: '再临',
                currentVal: cur.ascension,
                targetVal: goal.ascension,
                maxVal: 4,
                onChanged: (next) => onUpdate(
                  target.copyWith(target: goal.copyWith(ascension: next)),
                ),
              ),
              for (var i = 0; i < 3; i++)
                _RangeStepper(
                  label: '技${i + 1}',
                  currentVal: cur.activeSkills[i],
                  targetVal: goal.activeSkills[i],
                  maxVal: 10,
                  onChanged: (next) {
                    final skills = List<int>.of(goal.activeSkills);
                    skills[i] = next;
                    onUpdate(
                      target.copyWith(target: goal.copyWith(activeSkills: skills)),
                    );
                  },
                ),
              _RangeStepper(
                label: '圣杯',
                currentVal: cur.grailCount,
                targetVal: goal.grailCount,
                maxVal: 20,
                onChanged: (next) => onUpdate(
                  target.copyWith(target: goal.copyWith(grailCount: next)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _RangeStepper extends StatelessWidget {
  const _RangeStepper({
    required this.label,
    required this.currentVal,
    required this.targetVal,
    required this.maxVal,
    required this.onChanged,
  });

  final String label;
  final int currentVal;
  final int targetVal;
  final int maxVal;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label $currentVal->',
          style: TextStyle(fontSize: 12, color: colors.dim),
        ),
        SizedBox(
          width: 24,
          height: 24,
          child: IconButton(
            padding: EdgeInsets.zero,
            iconSize: 15,
            onPressed:
                targetVal > currentVal ? () => onChanged(targetVal - 1) : null,
            icon: const Icon(Icons.remove),
          ),
        ),
        Text(
          '$targetVal',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: colors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        SizedBox(
          width: 24,
          height: 24,
          child: IconButton(
            padding: EdgeInsets.zero,
            iconSize: 15,
            onPressed:
                targetVal < maxVal ? () => onChanged(targetVal + 1) : null,
            icon: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}

final class _MaterialBreakdownRow extends StatelessWidget {
  const _MaterialBreakdownRow({
    required this.itemId,
    required this.itemName,
    required this.amount,
    required this.expanded,
    required this.provenance,
    required this.onToggle,
  });

  final DecimalId itemId;
  final String itemName;
  final int amount;
  final bool expanded;
  final List<CostProvenanceLine> provenance;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: Key('material_breakdown_item_${itemId.value}'),
          onTap: onToggle,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: Row(
              children: [
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: colors.dim,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    itemName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: colors.ink),
                  ),
                ),
                Text(
                  ShebaFormatters.formatInt(amount),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 2, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final p in provenance)
                  Text(
                    '${p.sourceKind.label} · ${p.stageDetail} (+${ShebaFormatters.formatInt(p.amount)})',
                    style: TextStyle(fontSize: 11, color: colors.dim),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

final class _DemandReconciliationCard extends StatelessWidget {
  const _DemandReconciliationCard({
    required this.projection,
    required this.itemName,
    required this.onEdit,
    required this.onToggleHard,
    required this.onDelete,
  });

  final DemandProgressProjection projection;
  final String itemName;
  final VoidCallback onEdit;
  final ValueChanged<bool> onToggleHard;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final line = projection.line;
    final deltaText = ShebaFormatters.formatPresence(
      projection.rawNetDelta,
      (v) => v > 0
          ? '+${ShebaFormatters.formatInt(v)}'
          : ShebaFormatters.formatInt(v),
    );

    return Container(
      key: Key('material_demand_row_${line.itemId.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: line.hard ? colors.accentText : colors.edge,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                itemName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              _TagChip(
                label: line.source.label,
                fg: colors.dim,
                bg: colors.surface,
              ),
              _TagChip(
                label: 'P${line.priority}',
                fg: colors.dim,
                bg: colors.surface,
              ),
              if (line.hard)
                _TagChip(
                  label: '硬目标',
                  fg: colors.accentText,
                  bg: colors.softAccent,
                ),
              if (line.excludedPreDeductedRewardIds.isNotEmpty)
                _TagChip(
                  label: '已排除预扣 ${line.excludedPreDeductedRewardIds.length} 项',
                  fg: colors.warning,
                  bg: colors.surface,
                ),
              TextButton(
                key: Key('material_edit_demand_${line.itemId.value}'),
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('编辑'),
              ),
              TextButton(
                key: Key('material_demand_hard_${line.itemId.value}'),
                onPressed: () => onToggleHard(!line.hard),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(line.hard ? '取消硬目标' : '设为硬目标'),
              ),
              IconButton(
                key: Key('material_demand_delete_${line.itemId.value}'),
                tooltip: '删除需求',
                onPressed: onDelete,
                iconSize: 17,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                icon: Icon(Icons.close, color: colors.dim),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _CompactStat(
                label: '本轮目标',
                value: ShebaFormatters.formatInt(line.requested),
                valueKey: Key('material_demand_requested_${line.itemId.value}'),
              ),
              _CompactStat(
                label: '基准库存',
                value: ShebaFormatters.formatPresence(
                  line.baseStock,
                  ShebaFormatters.formatInt,
                ),
              ),
              _CompactStat(
                label: '当前库存',
                value: ShebaFormatters.formatPresence(
                  projection.currentStock,
                  ShebaFormatters.formatInt,
                ),
              ),
              _CompactStat(
                label: '库存净变动',
                value: deltaText,
              ),
              _CompactStat(
                label: '剩余缺口',
                value: ShebaFormatters.formatInt(projection.remaining),
                highlight: projection.remaining > 0,
                valueKey: Key('material_demand_remaining_${line.itemId.value}'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _CompactStat extends StatelessWidget {
  const _CompactStat({
    required this.label,
    required this.value,
    this.highlight = false,
    this.valueKey,
  });

  final String label;
  final String value;
  final bool highlight;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: colors.dim)),
        const SizedBox(height: 2),
        Text(
          value,
          key: valueKey,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: highlight ? colors.accentText : colors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _TagChip extends StatelessWidget {
  const _TagChip({
    super.key,
    required this.label,
    required this.fg,
    required this.bg,
  });

  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

final class _EditedDemandResult {
  const _EditedDemandResult({
    required this.requested,
    required this.priority,
    required this.hard,
  });

  final int requested;
  final int priority;
  final bool hard;
}

final class _EditDemandDialog extends StatefulWidget {
  const _EditDemandDialog({
    required this.itemName,
    required this.initialRequested,
    required this.initialPriority,
    required this.initialHard,
  });

  final String itemName;
  final int initialRequested;
  final int initialPriority;
  final bool initialHard;

  @override
  State<_EditDemandDialog> createState() => _EditDemandDialogState();
}

final class _EditDemandDialogState extends State<_EditDemandDialog> {
  late final TextEditingController _qtyController;
  late int _priority;
  late bool _hard;

  @override
  void initState() {
    super.initState();
    _qtyController =
        TextEditingController(text: widget.initialRequested.toString());
    _priority = widget.initialPriority;
    _hard = widget.initialHard;
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('material_edit_demand_dialog'),
      title: Text('调整本轮需求：${widget.itemName}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('material_edit_qty_field'),
                controller: _qtyController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '本轮目标新增数量 (Q)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('优先级：'),
                  for (final p in const [1, 2, 3])
                    ChoiceChip(
                      label: Text('P$p'),
                      selected: _priority == p,
                      onSelected: (_) => setState(() => _priority = p),
                    ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _hard,
                title: const Text('设为硬目标'),
                onChanged: (v) => setState(() => _hard = v ?? false),
              ),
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
          key: const Key('material_save_demand_button'),
          onPressed: () {
            final parsed = int.tryParse(_qtyController.text.trim());
            Navigator.of(context).pop(
              _EditedDemandResult(
                requested: parsed ?? -1,
                priority: _priority,
                hard: _hard,
              ),
            );
          },
          child: const Text('保存修订'),
        ),
      ],
    );
  }
}
