// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_battle/sheba_battle.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import 'shared_teams_state.dart';

/// Desktop `共享配队检索与导入` panel (`03-MODULES.md` § P6.01), embedded
/// inside the `战斗` workspace view.
final class SharedTeamsPanel extends StatefulWidget {
  const SharedTeamsPanel({
    super.key,
    required this.controller,
    required this.availableWidth,
    required this.onCopiedToEditor,
  });

  final WorkspaceController controller;
  final double availableWidth;
  final VoidCallback onCopiedToEditor;

  @override
  State<SharedTeamsPanel> createState() => _SharedTeamsPanelState();
}

final class _SharedTeamsPanelState extends State<SharedTeamsPanel> {
  final TextEditingController _importController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _importController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final SharedTeamsAccountState state = widget.controller.activeSharedTeamsState;
    final List<SharedTeamRecord> filtered =
        widget.controller.filteredSharedTeams;
    final SharedTeamRecord? selected = state.selectedRecord;
    final TeamAccountDiffReport? diff =
        selected == null ? null : widget.controller.diffSharedTeamWithActiveAccount(selected);

    final Widget listPane = _buildListColumn(context, colors, state, filtered, selected);
    final Widget detailPane = _buildDetailColumn(context, colors, selected, diff);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildImportAndFilterBar(context, colors, state),
        const SizedBox(height: 10),
        Expanded(
          child: widget.availableWidth >= 900
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(flex: 2, child: ListView(children: <Widget>[listPane])),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: ListView(children: <Widget>[detailPane])),
                  ],
                )
              : ListView(
                  children: <Widget>[
                    listPane,
                    const SizedBox(height: 12),
                    detailPane,
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildImportAndFilterBar(
    BuildContext context,
    ShebaColors colors,
    SharedTeamsAccountState state,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            LocalSharedTeamProvider.kOnlineUnconfiguredNote,
            key: const Key('shared_teams_offline_notice'),
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: colors.dim),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('shared_team_import_input'),
                  controller: _importController,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '粘贴 BattleShare JSON、长链接 (?data=...)、G 前缀或 H4s 文本',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('shared_team_import_btn'),
                onPressed: () {
                  final ok = widget.controller
                      .importSharedTeamText(_importController.text);
                  if (ok) {
                    _importController.clear();
                  }
                },
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('导入原件'),
              ),
            ],
          ),
          if (state.lastImportError != null) ...<Widget>[
            const SizedBox(height: 8),
            ShebaActionBanner(
              key: const Key('shared_team_import_error'),
              summary: state.lastImportError!.summary,
              detail: state.lastImportError!.nextAction,
              icon: Icons.error_outline,
              accentColor: colors.danger,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('shared_team_search_input'),
                  controller: _searchController,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 16),
                    hintText: '按名称/标签/关卡检索本地配队',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: widget.controller.setSharedTeamSearchQuery,
                ),
              ),
              FilterChip(
                key: const Key('shared_team_filter_oc'),
                label: const Text('含换人'),
                selected: state.filterOrderChangeOnly,
                onSelected: widget.controller.setSharedTeamFilterOrderChange,
              ),
              FilterChip(
                key: const Key('shared_team_filter_actions'),
                label: const Text('仅含有动作'),
                selected: state.filterRequireActions,
                onSelected: widget.controller.setSharedTeamFilterRequireActions,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildListColumn(
    BuildContext context,
    ShebaColors colors,
    SharedTeamsAccountState state,
    List<SharedTeamRecord> filtered,
    SharedTeamRecord? selected,
  ) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '本地共享配队目录 (${filtered.length})',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          if (filtered.isEmpty)
            Text(
              '当前账号暂无匹配的本地共享配队，请先在上方粘贴并导入原件。',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final SharedTeamRecord rec in filtered)
              InkWell(
                key: Key('shared_team_item_${rec.recordId}'),
                onTap: () => widget.controller.selectSharedTeamRecord(rec.recordId),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: selected?.recordId == rec.recordId
                        ? colors.softAccent
                        : colors.canvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: selected?.recordId == rec.recordId
                          ? colors.accentText
                          : colors.edge,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        rec.name,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${rec.sourceFormat.label} · ${rec.compatibility.label} · '
                        '${rec.hasActions ? "${rec.actions.length} 步动作" : "仅阵容"}',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: colors.dim),
                      ),
                      Text(
                        '原件指纹: ${rec.contentFingerprint.substring(0, 16)}',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: colors.dim),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildDetailColumn(
    BuildContext context,
    ShebaColors colors,
    SharedTeamRecord? selected,
    TeamAccountDiffReport? diff,
  ) {
    if (selected == null || diff == null) {
      return Container(
        key: const Key('shared_team_diff_panel'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.edge),
        ),
        child: Text(
          '选择左侧共享配队后，在此查看「原配 / 我的账号」差异与另存为本地可编辑副本。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    return Container(
      key: const Key('shared_team_diff_panel'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '原配 / 我的账号 差异对照 · ${selected.name}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              FilledButton.icon(
                key: const Key('shared_team_copy_editable_btn'),
                onPressed: () {
                  final ok = widget.controller
                      .copySelectedSharedTeamToBattleEditor();
                  if (ok) {
                    widget.onCopiedToEditor();
                  }
                },
                icon: const Icon(Icons.edit_note_outlined, size: 16),
                label: const Text('另存为可编辑副本'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '原件 SHA-256: ${selected.contentFingerprint}',
            key: const Key('shared_team_original_hash'),
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: colors.dim),
          ),
          const SizedBox(height: 6),
          Text(
            '未持有从者 ${diff.missingServantCount} · 练度差 ${diff.upgradeGapCount} · 缺礼装 ${diff.missingCeCount}（仅对照提示，不自动替换原配）',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final TeamSlotDiff slot in diff.slots)
            Container(
              key: Key('shared_team_diff_slot_${slot.slotIndex}'),
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colors.canvas,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: colors.edge),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '站位 ${slot.slotIndex + 1} · ${slot.status.label} '
                    '${slot.requiredServantId != null ? "(原配从者 #${slot.requiredServantId!.value} NP${slot.requiredNpLevel})" : ""}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    slot.notes.join('；'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
