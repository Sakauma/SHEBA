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
import 'event_rewards_panel.dart';
import 'event_scope_state.dart';

String _questUiKeyPart(DecimalId questId, int phase, String enemyVersion) {
  if (phase == 1 && enemyVersion == 'default') {
    return questId.value;
  }
  return '${questId.value}_p${phase}_$enemyVersion';
}

/// Desktop Event Selection & Verified Direct-Drop Inspection View (`P2.03`).
///
/// Enforces `eligible = userSelectedEvents ∩ validChaldeaStats ∩ openFarmingWindow`,
/// separates farmable windows from post-event exchange-only periods, retains
/// all drop categories (materials, currencies, points), computes lossless
/// rational CE bonuses (`+k` / `+p%`), and supports reversible user drop
/// corrections strictly on Chaldea-recorded quests.
final class EventDropsView extends StatefulWidget {
  const EventDropsView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<EventDropsView> createState() => _EventDropsViewState();
}

final class _EventDropsViewState extends State<EventDropsView> {
  final TextEditingController _bonusAmountController = TextEditingController();

  DecimalId? _focusedEventId;
  DecimalId? _selectedBonusItemId;
  DropBonusMode _selectedBonusMode = DropBonusMode.flatPerStack;
  double _detailPaneWidth = 440;
  bool _showCompactDetail = false;
  bool _showRewardsInspector = false;

  WorkspaceController get _controller => widget.controller;

  @override
  void dispose() {
    _bonusAmountController.dispose();
    super.dispose();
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

  Future<void> _openOverrideDialog({
    required QuestProfile profile,
    required EffectiveDropRate rate,
    required String itemName,
  }) async {
    final catalog = _controller.activeRosterCatalog;
    final questVariant = catalog?.findQuestVariant(
      questId: profile.questId,
      phase: profile.phase,
      enemyVersion: profile.enemyVersion,
    );
    final rawStat = questVariant == null
        ? null
        : catalog?.dropStatForQuest(questVariant);
    if (rawStat == null) {
      return;
    }
    final existingOverride = _controller.activeEventScopeState
        .overridesByQuestId[profile.questId]
        ?.cast<DropStatOverride?>()
        .firstWhere(
          (o) =>
              o?.itemId == rate.itemId &&
              (o?.phase == null ||
                  (o?.phase == profile.phase &&
                      o?.enemyVersion == profile.enemyVersion)),
          orElse: () => null,
        );

    final initialItems =
        existingOverride?.editedTotalItems ?? (rawStat.items[rate.itemId] ?? 0);
    final initialRuns = existingOverride?.editedRuns ?? rawStat.runs;
    final initialGroups = existingOverride?.editedTotalGroups.valueOrNull ??
        rawStat.groups[rate.itemId]?.valueOrNull;

    final result = await showDialog<_DropOverrideDialogResult>(
      context: context,
      builder: (_) => _DropOverrideDialog(
        questName: profile.questName,
        itemName: itemName,
        initialItems: initialItems,
        initialRuns: initialRuns,
        initialGroups: initialGroups,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    _controller.applyDropStatOverride(
      questId: profile.questId,
      itemId: rate.itemId,
      editedTotalItems: result.editedItems,
      editedRuns: result.editedRuns,
      phase: profile.phase,
      enemyVersion: profile.enemyVersion,
      editedTotalGroups: result.editedGroups == null
          ? const DataPresence<int>.missing(reason: 'missing_group_stack_count')
          : DataPresence<int>.present(result.editedGroups!),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final activeAccount = _controller.activeAccount;
    final region = _controller.activeRosterRegion;
    final catalog = _controller.activeRosterCatalog;
    final catalogMeta = _controller.activeRosterCatalogMetadata;
    final resolution = _controller.activeEventDropResolution;
    final scopeState = _controller.activeEventScopeState;
    final error = _controller.eventScopeError;
    final compact = widget.availableWidth < 900;

    final views = resolution.eventViews;
    EventCatalogView? focusedView;
    if (views.isNotEmpty) {
      focusedView = views.cast<EventCatalogView?>().firstWhere(
            (v) => v != null && v.event.eventId == _focusedEventId,
            orElse: () => views.first,
          );
    }

    return Padding(
      key: const Key('events_drops_view'),
      padding: EdgeInsets.all(compact ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ShebaSurfacePanel(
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
                      '活动与直接掉落',
                      style: TextStyle(
                        fontSize: compact ? 16 : 18,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    _EventTag(
                      key: const Key('events_region_badge'),
                      label: region.displayName,
                      fg: colors.accentText,
                      bg: colors.softAccent,
                    ),
                    _EventTag(
                      key: const Key('events_version_badge'),
                      label: catalogMeta == null
                          ? '尚未缓存资料'
                          : '资料版本：${catalogMeta.dataVersion}',
                      fg: catalogMeta == null ? colors.warning : colors.ink,
                      bg: colors.field,
                    ),
                    _EventTag(
                      key: const Key('events_account_badge'),
                      label: activeAccount == null
                          ? '未载入账号'
                          : '账号：${activeAccount.alias}',
                      fg: activeAccount == null ? colors.dim : colors.ink,
                      bg: colors.field,
                    ),
                    OutlinedButton.icon(
                      key: const Key('events_refresh_catalog_button'),
                      onPressed: _controller.isUpdatingCatalog
                          ? null
                          : () => unawaited(_controller.refreshRosterCatalog()),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(76, 30),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                      ),
                      icon: const Icon(Icons.sync, size: 15),
                      label: const Text('检查资料更新'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _InlineStat(
                      label: '已选活动',
                      value: '${scopeState.selectedEventIds.length} 项',
                    ),
                    _InlineStat(
                      label: '合格可刷关卡',
                      value: '${resolution.eligibleQuestProfiles.length} 关',
                    ),
                    if (scopeState.totalOverrideCount > 0)
                      _InlineStat(
                        label: '个人可逆修正',
                        value: '${scopeState.totalOverrideCount} 项',
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            ShebaActionBanner(
              key: const Key('events_error_banner'),
              summary: error.summary,
              detail: error.nextAction,
              icon: Icons.warning_amber_rounded,
              accentColor: colors.warning,
              primaryLabel: '关闭提示',
              onPrimaryPressed: _controller.clearEventScopeError,
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: activeAccount == null
                ? _buildNoAccountState(context)
                : views.isEmpty
                    ? _buildNoCatalogEventsState(context)
                    : _buildSplitBody(
                        context: context,
                        catalog: catalog!,
                        views: views,
                        focusedView: focusedView!,
                        scopeState: scopeState,
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoAccountState(BuildContext context) {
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
                '活动勾选、加成礼装与个人掉落修正按账号隔离保存。请先登记或导入账号。',
                style: TextStyle(fontSize: 13, color: colors.dim),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton(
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

  Widget _buildNoCatalogEventsState(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.event_busy_outlined, size: 32, color: colors.dim),
              const SizedBox(height: 10),
              Text(
                '当前区服尚无本地活动目录',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '请先更新当前区服的游戏资料包以加载 Chaldea 活动与掉落统计。',
                style: TextStyle(fontSize: 13, color: colors.dim),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _controller.isUpdatingCatalog
                    ? null
                    : () => unawaited(_controller.refreshRosterCatalog()),
                child: const Text('检查资料更新'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSplitBody({
    required BuildContext context,
    required DataCatalog catalog,
    required List<EventCatalogView> views,
    required EventCatalogView focusedView,
    required EventScopeState scopeState,
  }) {
    final listPane = _buildEventListPane(
      context: context,
      views: views,
      focusedEventId: focusedView.event.eventId,
      compactMode: widget.availableWidth < 680,
    );
    final detailPane = _buildEventDetailPane(
      context: context,
      catalog: catalog,
      view: focusedView,
      scopeState: scopeState,
      showBackToList: widget.availableWidth < 680,
    );

    if (widget.availableWidth >= 680) {
      return ShebaSplitPane(
        primary: listPane,
        inspector: detailPane,
        inspectorWidth: _detailPaneWidth,
        minInspectorWidth: 320,
        maxInspectorWidth: 580,
        minPrimaryWidth: 280,
        onInspectorWidthChanged: (next) =>
            setState(() => _detailPaneWidth = next),
      );
    }

    return _showCompactDetail ? detailPane : listPane;
  }

  Widget _buildEventListPane({
    required BuildContext context,
    required List<EventCatalogView> views,
    required DecimalId focusedEventId,
    required bool compactMode,
  }) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      key: const Key('events_list_pane'),
      child: ListView.builder(
        itemCount: views.length,
        itemBuilder: (context, index) {
          final view = views[index];
          final ev = view.event;
          final focused = ev.eventId == focusedEventId;

          return InkWell(
            key: Key('event_row_${ev.eventId.value}'),
            onTap: () => setState(() {
              _focusedEventId = ev.eventId;
              _selectedBonusItemId = null;
              if (compactMode) {
                _showCompactDetail = true;
              }
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: focused ? colors.softAccent : Colors.transparent,
                border: Border(bottom: BorderSide(color: colors.edge)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      key: Key('event_checkbox_${ev.eventId.value}'),
                      value: view.isSelected,
                      onChanged: view.canSelectForSolver
                          ? (checked) => _controller.setEventSelected(
                                ev.eventId,
                                checked ?? false,
                              )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ev.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: view.canSelectForSolver
                                ? colors.ink
                                : colors.dim,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (!view.hasAnyValidStats)
                              _EventTag(
                                label: '无掉落统计',
                                fg: colors.warning,
                                bg: colors.field,
                              ),
                            if (view.isExchangeOnlyAtCheckTime)
                              _EventTag(
                                label: '兑换期（不可刷本）',
                                fg: colors.warning,
                                bg: colors.field,
                              ),
                            if (view.window?.evidenceKind ==
                                TimeEvidenceKind.estimatedFromJp)
                              _EventTag(
                                label: '未来视推导',
                                fg: colors.dim,
                                bg: colors.field,
                              ),
                            if (view.eligibleProfiles.isNotEmpty)
                              _EventTag(
                                label: '合格 ${view.eligibleProfiles.length} 关',
                                fg: colors.accentText,
                                bg: colors.field,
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
        },
      ),
    );
  }

  Widget _buildEventDetailPane({
    required BuildContext context,
    required DataCatalog catalog,
    required EventCatalogView view,
    required EventScopeState scopeState,
    required bool showBackToList,
  }) {
    final colors = context.shebaColors;
    final ev = view.event;
    final eventBonuses = scopeState.bonusesByEventId[ev.eventId] ?? const [];

    // Collect all drop item IDs across eligible quests in this event for the
    // CE bonus selector.
    final dropItemIds = <DecimalId>{
      for (final profile in view.eligibleProfiles)
        ...profile.effectiveRatesByItem.keys,
    }.toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    final effectiveBonusItemId =
        (_selectedBonusItemId != null &&
                dropItemIds.contains(_selectedBonusItemId))
            ? _selectedBonusItemId
            : (dropItemIds.isNotEmpty ? dropItemIds.first : null);

    return ShebaSurfacePanel(
      key: const Key('events_detail_pane'),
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
                  label: const Text('返回活动列表'),
                ),
              ),
            ),
          Expanded(
            child: ListView(
              key: const Key('events_detail_list'),
              padding: const EdgeInsets.all(14),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      ev.name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    if (!view.hasAnyValidStats)
                      _EventTag(
                        label: '无掉落统计',
                        fg: colors.warning,
                        bg: colors.field,
                      ),
                    if (view.isExchangeOnlyAtCheckTime)
                      _EventTag(
                        label: '兑换期（不可刷本）',
                        fg: colors.warning,
                        bg: colors.field,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('event_tab_drops'),
                      label: const Text('直接掉落'),
                      selected: !_showRewardsInspector,
                      onSelected: (_) =>
                          setState(() => _showRewardsInspector = false),
                    ),
                    ChoiceChip(
                      key: const Key('event_tab_rewards'),
                      label: const Text('商店·点数·抽箱与返还'),
                      selected: _showRewardsInspector,
                      onSelected: (_) =>
                          setState(() => _showRewardsInspector = true),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_showRewardsInspector) ...[
                  if (_controller.buildEventRewardPreview(ev.eventId)
                      case final preview?)
                    EventRewardsPanel(
                      controller: _controller,
                      catalog: catalog,
                      preview: preview,
                    ),
                ] else ...[
                if (view.isExchangeOnlyAtCheckTime) ...[
                  ShebaActionBanner(
                    summary: '当前处于活动结束后的商店兑换期，不可计入刷本次数',
                    icon: Icons.schedule_outlined,
                    accentColor: colors.warning,
                  ),
                  const SizedBox(height: 10),
                ],
                if (dropItemIds.isNotEmpty) ...[
                  Container(
                    key: const Key('event_bonus_panel'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.field,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.edge),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '活动礼装加成（每堆 +k / 积分 +p%）',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            DropdownButton<DecimalId>(
                              key: const Key('event_bonus_item_dropdown'),
                              value: effectiveBonusItemId,
                              isDense: true,
                              items: [
                                for (final id in dropItemIds)
                                  DropdownMenuItem<DecimalId>(
                                    value: id,
                                    child: Text(
                                      catalog.findItem(id)?.name ??
                                          '道具 #${id.value}',
                                    ),
                                  ),
                              ],
                              onChanged: (next) => setState(
                                () => _selectedBonusItemId = next,
                              ),
                            ),
                            ChoiceChip(
                              key: const Key('event_bonus_mode_flat'),
                              label: const Text('每堆 +k'),
                              selected:
                                  _selectedBonusMode == DropBonusMode.flatPerStack,
                              onSelected: (_) => setState(
                                () => _selectedBonusMode =
                                    DropBonusMode.flatPerStack,
                              ),
                            ),
                            ChoiceChip(
                              key: const Key('event_bonus_mode_percent'),
                              label: const Text('百分比 +p%'),
                              selected:
                                  _selectedBonusMode == DropBonusMode.percentTotal,
                              onSelected: (_) => setState(
                                () => _selectedBonusMode =
                                    DropBonusMode.percentTotal,
                              ),
                            ),
                            SizedBox(
                              width: 84,
                              height: 34,
                              child: TextField(
                                key: const Key('event_bonus_amount_field'),
                                controller: _bonusAmountController,
                                keyboardType: TextInputType.number,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: colors.ink,
                                ),
                                decoration: InputDecoration(
                                  hintText: _selectedBonusMode ==
                                          DropBonusMode.flatPerStack
                                      ? '+k'
                                      : '+p%',
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 6,
                                  ),
                                ),
                              ),
                            ),
                            FilledButton(
                              key: const Key('event_apply_bonus_button'),
                              onPressed: effectiveBonusItemId == null
                                  ? null
                                  : () {
                                      final parsed = int.tryParse(
                                        _bonusAmountController.text.trim(),
                                      );
                                      if (parsed == null || parsed < 0) {
                                        _showInlineSnack('加成数值必须为非负整数。');
                                        return;
                                      }
                                      _controller.upsertEventDropBonus(
                                        eventId: ev.eventId,
                                        bonus: ItemDropBonus(
                                          itemId: effectiveBonusItemId,
                                          mode: _selectedBonusMode,
                                          amount: parsed,
                                        ),
                                      );
                                      _bonusAmountController.clear();
                                    },
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(76, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                              ),
                              child: const Text('应用加成'),
                            ),
                          ],
                        ),
                        if (eventBonuses.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final bonus in eventBonuses)
                                InputChip(
                                  key: Key(
                                    'event_bonus_chip_${bonus.itemId.value}_${bonus.mode.code}',
                                  ),
                                  label: Text(
                                    '${catalog.findItem(bonus.itemId)?.name ?? '#${bonus.itemId.value}'} ${bonus.mode == DropBonusMode.flatPerStack ? '+${bonus.amount}/堆' : '+${bonus.amount}%'}',
                                  ),
                                  onDeleted: () =>
                                      _controller.removeEventDropBonus(
                                    eventId: ev.eventId,
                                    itemId: bonus.itemId,
                                    mode: bonus.mode,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                for (final inspection in view.quests)
                  if (inspection.profile != null)
                    _EligibleQuestCard(
                      profile: inspection.profile!,
                      catalog: catalog,
                      onEditRate: (rate, name) => unawaited(
                        _openOverrideDialog(
                          profile: inspection.profile!,
                          rate: rate,
                          itemName: name,
                        ),
                      ),
                      onRevertRate: (itemId) =>
                          _controller.revertDropStatOverride(
                        questId: inspection.profile!.questId,
                        itemId: itemId,
                        phase: inspection.profile!.phase,
                        enemyVersion: inspection.profile!.enemyVersion,
                      ),
                    )
                  else
                    _ExcludedQuestCard(inspection: inspection),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _EligibleQuestCard extends StatelessWidget {
  const _EligibleQuestCard({
    required this.profile,
    required this.catalog,
    required this.onEditRate,
    required this.onRevertRate,
  });

  final QuestProfile profile;
  final DataCatalog catalog;
  final void Function(EffectiveDropRate rate, String itemName) onEditRate;
  final ValueChanged<DecimalId> onRevertRate;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final prov = profile.dropStatProvenance;
    final questKey = _questUiKeyPart(
      profile.questId,
      profile.phase,
      profile.enemyVersion,
    );
    final sampleRegionLabel = prov.sampleRegion == null
        ? '未知样本区服'
        : '样本：${prov.sampleRegion!.displayName}';

    return Container(
      key: Key('event_quest_card_$questKey'),
      margin: const EdgeInsets.only(bottom: 10),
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
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                profile.questName,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              _EventTag(
                label: '${profile.apCost} AP',
                fg: colors.accentText,
                bg: colors.surface,
              ),
              _EventTag(
                label: '样本量 ${ShebaFormatters.formatInt(prov.runs)}',
                fg: prov.isSmallSample ? colors.warning : colors.ink,
                bg: colors.surface,
              ),
              _EventTag(
                label: sampleRegionLabel,
                fg: colors.dim,
                bg: colors.surface,
              ),
              if (prov.isSmallSample)
                _EventTag(
                  label: '小样本',
                  fg: colors.warning,
                  bg: colors.surface,
                ),
              if (prov.hasUserOverrides)
                _EventTag(
                  label: '已修正',
                  fg: colors.accentText,
                  bg: colors.softAccent,
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final rate in profile.effectiveRatesByItem.values)
            _DropRateRow(
              questKey: questKey,
              rate: rate,
              itemName:
                  catalog.findItem(rate.itemId)?.name ?? '道具 #${rate.itemId.value}',
              onEdit: () => onEditRate(
                rate,
                catalog.findItem(rate.itemId)?.name ?? '道具 #${rate.itemId.value}',
              ),
              onRevert: () => onRevertRate(rate.itemId),
            ),
        ],
      ),
    );
  }
}

final class _DropRateRow extends StatelessWidget {
  const _DropRateRow({
    required this.questKey,
    required this.rate,
    required this.itemName,
    required this.onEdit,
    required this.onRevert,
  });

  final String questKey;
  final EffectiveDropRate rate;
  final String itemName;
  final VoidCallback onEdit;
  final VoidCallback onRevert;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final baseText = ShebaFormatters.formatDecimal(
      rate.basePerRun.toDisplayDouble(),
      maxFractionDigits: 2,
    );
    final groupsText = ShebaFormatters.formatPresence(
      rate.groupsPerRun,
      (q) => ShebaFormatters.formatDecimal(
        q.toDisplayDouble(),
        maxFractionDigits: 2,
      ),
    );
    final effectiveText = ShebaFormatters.formatDecimal(
      rate.effectivePerRun.toDisplayDouble(),
      maxFractionDigits: 2,
    );

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                itemName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
              Text(
                '基础 $baseText/场',
                style: TextStyle(
                  fontSize: 12,
                  color: colors.dim,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '堆数 $groupsText/场',
                style: TextStyle(
                  fontSize: 12,
                  color: colors.dim,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '期望 $effectiveText/场',
                key: Key(
                  'quest_drop_effective_${questKey}_${rate.itemId.value}',
                ),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.accentText,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              TextButton(
                key: Key(
                  'quest_drop_edit_${questKey}_${rate.itemId.value}',
                ),
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('修正'),
              ),
              if (rate.isUserOverridden)
                TextButton(
                  key: Key(
                    'quest_drop_revert_${questKey}_${rate.itemId.value}',
                  ),
                  onPressed: onRevert,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(64, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('恢复原值'),
                ),
            ],
          ),
          if (rate.flatBonusDisabledMissingGroups) ...[
            const SizedBox(height: 4),
            Text(
              '缺少堆数统计，+k 每堆固定加成已停用（未将件数当堆数）。',
              style: TextStyle(fontSize: 11, color: colors.warning),
            ),
          ],
        ],
      ),
    );
  }
}

final class _ExcludedQuestCard extends StatelessWidget {
  const _ExcludedQuestCard({required this.inspection});

  final EventQuestInspection inspection;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final reasonLabel = switch (inspection.exclusionReason) {
      EventExclusionReason.notSelected => '未勾选所属活动',
      EventExclusionReason.noValidChaldeaStats => '无掉落统计',
      EventExclusionReason.futureSightWithoutStats => '未来视无掉落统计',
      EventExclusionReason.outsideFarmingWindow => '不在可刷本窗口内',
      EventExclusionReason.notRepeatableQuest => '非可重复关卡',
      EventExclusionReason.invalidApCost => '体力配置无效',
      null => '未纳入候选',
    };

    return Container(
      key: Key(
        'event_excluded_quest_${_questUiKeyPart(
          inspection.quest.questId,
          inspection.quest.phase,
          inspection.quest.enemyVersion,
        )}',
      ),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            inspection.quest.name,
            style: TextStyle(fontSize: 13, color: colors.dim),
          ),
          _EventTag(
            label: reasonLabel,
            fg: colors.warning,
            bg: colors.surface,
          ),
        ],
      ),
    );
  }
}

final class _DropOverrideDialogResult {
  const _DropOverrideDialogResult({
    required this.editedItems,
    required this.editedRuns,
    required this.editedGroups,
  });

  final int editedItems;
  final int editedRuns;
  final int? editedGroups;
}

final class _DropOverrideDialog extends StatefulWidget {
  const _DropOverrideDialog({
    required this.questName,
    required this.itemName,
    required this.initialItems,
    required this.initialRuns,
    required this.initialGroups,
  });

  final String questName;
  final String itemName;
  final int initialItems;
  final int initialRuns;
  final int? initialGroups;

  @override
  State<_DropOverrideDialog> createState() => _DropOverrideDialogState();
}

final class _DropOverrideDialogState extends State<_DropOverrideDialog> {
  late final TextEditingController _itemsController;
  late final TextEditingController _runsController;
  late final TextEditingController _groupsController;

  @override
  void initState() {
    super.initState();
    _itemsController =
        TextEditingController(text: widget.initialItems.toString());
    _runsController =
        TextEditingController(text: widget.initialRuns.toString());
    _groupsController = TextEditingController(
      text: widget.initialGroups?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _itemsController.dispose();
    _runsController.dispose();
    _groupsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('event_drop_override_dialog'),
      title: Text('修正掉落统计：${widget.itemName}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '关卡：${widget.questName}（可随时一键恢复 Chaldea 原值）',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('override_items_field'),
                controller: _itemsController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '总掉落件数',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('override_runs_field'),
                controller: _runsController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '样本总场次',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('override_groups_field'),
                controller: _groupsController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '总掉落堆数（留空保持缺失）',
                  isDense: true,
                ),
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
          key: const Key('override_save_button'),
          onPressed: () {
            final items = int.tryParse(_itemsController.text.trim());
            final runs = int.tryParse(_runsController.text.trim());
            final rawGroups = _groupsController.text.trim();
            final groups = rawGroups.isEmpty ? null : int.tryParse(rawGroups);
            if (items == null || items < 0 || runs == null || runs <= 0) {
              return;
            }
            if (rawGroups.isNotEmpty && (groups == null || groups < 0)) {
              return;
            }
            Navigator.of(context).pop(
              _DropOverrideDialogResult(
                editedItems: items,
                editedRuns: runs,
                editedGroups: groups,
              ),
            );
          },
          child: const Text('保存修正'),
        ),
      ],
    );
  }
}

final class _InlineStat extends StatelessWidget {
  const _InlineStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: TextStyle(fontSize: 12, color: colors.dim)),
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

final class _EventTag extends StatelessWidget {
  const _EventTag({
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
