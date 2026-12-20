// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sheba_battle/sheba_battle.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../script/script_editor_panel.dart';
import '../teams/shared_teams_panel.dart';
import 'battle_editor_state.dart';

enum _BattleSubTab { editor, sharedTeams, scriptEditor }

/// Desktop `战斗` workspace view (`ShellRoute.battle`, `03-MODULES.md` § P5.03, P6.01, P6.03).
final class BattleEditorView extends StatefulWidget {
  const BattleEditorView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<BattleEditorView> createState() => _BattleEditorViewState();
}

final class _BattleEditorViewState extends State<BattleEditorView> {
  _BattleSubTab _activeTab = _BattleSubTab.editor;

  WorkspaceController get controller => widget.controller;
  double get availableWidth => widget.availableWidth;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        final ShebaColors colors = context.shebaColors;
        final activeAccount = controller.activeAccount;

        if (activeAccount == null) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ShebaActionBanner(
                  summary: '请先创建或选择账号以进入战斗时间线编辑器',
                  detail: '战斗时间线与最低乱数验证结果按国服 / 日服账号独立保存，互不混用。',
                  icon: Icons.sports_martial_arts_outlined,
                  accentColor: colors.accentText,
                ),
              ),
            ),
          );
        }

        final BattleAccountState state = controller.activeBattleState;
        final BattleTimelineTabDraft? draft = state.activeDraft;

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildHeaderBar(context, state, draft),
              const SizedBox(height: 10),
              if (_activeTab == _BattleSubTab.sharedTeams)
                Expanded(
                  child: SharedTeamsPanel(
                    controller: controller,
                    availableWidth: availableWidth,
                    onCopiedToEditor: () =>
                        setState(() => _activeTab = _BattleSubTab.editor),
                  ),
                )
              else if (_activeTab == _BattleSubTab.scriptEditor)
                Expanded(
                  child: ScriptEditorPanel(
                    controller: controller,
                    availableWidth: availableWidth,
                  ),
                )
              else ...<Widget>[
                if (draft?.stalenessNotice?.isStale == true) ...<Widget>[
                  _buildStalenessBanner(context, draft!),
                  const SizedBox(height: 12),
                ],
                Expanded(
                  child: draft == null
                      ? _buildEmptyCasesView(context)
                      : _buildEditorSplit(context, state, draft),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeaderBar(
    BuildContext context,
    BattleAccountState state,
    BattleTimelineTabDraft? draft,
  ) {
    final ShebaColors colors = context.shebaColors;
    final activeAccount = controller.activeAccount!;
    final BattleTimeline? tl = draft?.timeline;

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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '战斗 · 共用时间线编辑器',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ChoiceChip(
                key: const Key('battle_tab_editor'),
                label: const Text('时间线编辑器'),
                selected: _activeTab == _BattleSubTab.editor,
                onSelected: (_) =>
                    setState(() => _activeTab = _BattleSubTab.editor),
              ),
              ChoiceChip(
                key: const Key('battle_tab_shared_teams'),
                label: const Text('共享配队检索与导入'),
                selected: _activeTab == _BattleSubTab.sharedTeams,
                onSelected: (_) =>
                    setState(() => _activeTab = _BattleSubTab.sharedTeams),
              ),
              ChoiceChip(
                key: const Key('battle_tab_script_editor'),
                label: const Text('BB 脚本无损编辑'),
                selected: _activeTab == _BattleSubTab.scriptEditor,
                onSelected: (_) =>
                    setState(() => _activeTab = _BattleSubTab.scriptEditor),
              ),
              _TagChip(
                key: const Key('battle_region_badge'),
                label:
                    '${activeAccount.alias} (${activeAccount.region.displayName})',
                color: colors.accentText,
              ),
              if (tl != null) ...<Widget>[
                _TagChip(
                  key: const Key('battle_capability_badge'),
                  label: tl.capability.label,
                  color: tl.capability == BattleTimelineCapability.verifiedPath
                      ? colors.success
                      : colors.accentText,
                ),
                _TagChip(
                  key: const Key('battle_revision_badge'),
                  label: '修订 r${tl.revision}',
                  color: colors.dim,
                ),
              ],
            ],
          ),
          if (state.cases.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  '可回放案例：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                for (final BattleWorkspaceCase c in state.cases)
                  ChoiceChip(
                    key: Key('battle_case_${c.caseId}'),
                    label: Text(c.title),
                    selected: draft?.caseId == c.caseId,
                    onSelected: (_) => controller.selectBattleCase(c.caseId),
                  ),
              ],
            ),
          ],
          if (state.drafts.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                for (int i = 0; i < state.drafts.length; i++)
                  ChoiceChip(
                    key: Key('battle_draft_tab_$i'),
                    label: Text(
                      '${state.drafts[i].title} (r${state.drafts[i].timeline.revision})',
                    ),
                    selected: i == state.activeDraftIndex,
                    onSelected: (_) => controller.selectBattleDraftTab(i),
                  ),
                OutlinedButton.icon(
                  key: const Key('battle_fork_draft_btn'),
                  onPressed: controller.forkActiveBattleDraft,
                  icon: const Icon(Icons.content_copy_outlined, size: 16),
                  label: const Text('复制独立草稿'),
                ),
                OutlinedButton.icon(
                  key: const Key('battle_undo_btn'),
                  onPressed: draft?.editor.canUndo == true
                      ? controller.undoBattleTimelineEdit
                      : null,
                  icon: const Icon(Icons.undo, size: 16),
                  label: const Text('撤销'),
                ),
                OutlinedButton.icon(
                  key: const Key('battle_redo_btn'),
                  onPressed: draft?.editor.canRedo == true
                      ? controller.redoBattleTimelineEdit
                      : null,
                  icon: const Icon(Icons.redo, size: 16),
                  label: const Text('重做'),
                ),
                FilledButton.icon(
                  key: const Key('battle_verify_btn'),
                  onPressed: (draft == null || draft.isVerifying)
                      ? null
                      : () => unawaited(
                            controller.verifyActiveBattleTimeline(),
                          ),
                  icon: const Icon(Icons.verified_outlined, size: 16),
                  label: Text(
                    draft?.isVerifying == true ? '验证中…' : '最低乱数验证',
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStalenessBanner(
    BuildContext context,
    BattleTimelineTabDraft draft,
  ) {
    final ShebaColors colors = context.shebaColors;
    final TimelineStalenessNotice notice = draft.stalenessNotice!;
    return Container(
      key: const Key('battle_staleness_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.warning),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.warning_amber_rounded, size: 18, color: colors.warning),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  notice.summary,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          OutlinedButton(
            key: const Key('battle_adopt_template_btn'),
            onPressed: controller.adoptLatestBattleTemplateRevision,
            child: const Text('采纳新模板修订并另存'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyCasesView(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ShebaActionBanner(
          summary: '当前账号尚未绑定离线可回放战斗案例',
          detail: '加载离线战斗资料或导入编队时间线后，即可在此编辑逐回合动作并执行最低乱数验证。',
          icon: Icons.timeline_outlined,
          accentColor: colors.accentText,
        ),
      ),
    );
  }

  Widget _buildEditorSplit(
    BuildContext context,
    BattleAccountState state,
    BattleTimelineTabDraft draft,
  ) {
    final bool wide = availableWidth >= 960;
    final Widget timelinePane = _buildTimelineList(context, state, draft);
    final Widget verifyPane = _buildVerificationPanel(context, draft);

    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(flex: 3, child: timelinePane),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: verifyPane),
        ],
      );
    }
    return ListView(
      children: <Widget>[
        _buildTimelineColumn(context, state, draft),
        const SizedBox(height: 12),
        _buildVerificationCard(context, draft),
      ],
    );
  }

  Widget _buildTimelineList(
    BuildContext context,
    BattleAccountState state,
    BattleTimelineTabDraft draft,
  ) {
    return ListView(
      children: <Widget>[
        _buildTimelineColumn(context, state, draft),
      ],
    );
  }

  Widget _buildTimelineColumn(
    BuildContext context,
    BattleAccountState state,
    BattleTimelineTabDraft draft,
  ) {
    final ShebaColors colors = context.shebaColors;
    final BattleTimeline tl = draft.timeline;
    final BattleWorkspaceCase? activeCase = state.caseById(draft.caseId);
    final Map<String, TimelineActionBinding> bindingById =
        <String, TimelineActionBinding>{
      for (final TimelineActionBinding b in draft.editor.bindings)
        b.actionId: b,
    };

    String servantLabel(String? instanceId, int? slotFallback) {
      if (instanceId != null) {
        for (final TimelineServantInstance? s in <TimelineServantInstance?>[
          ...tl.initialLineup.frontline,
          ...tl.initialLineup.backline,
        ]) {
          if (s != null && s.instanceId == instanceId) {
            return s.displayName;
          }
        }
      }
      if (slotFallback != null) {
        return activeCase?.servantNamesBySlot[slotFallback] ??
            '站位 ${slotFallback + 1}';
      }
      return '御主礼装';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int wIdx = 0; wIdx < tl.waves.length; wIdx++)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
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
                  '第 ${wIdx + 1} 面 (Wave ${wIdx + 1})',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                for (int tIdx = 0; tIdx < tl.waves[wIdx].turns.length; tIdx++)
                  _buildTurnSection(
                    context: context,
                    waveIndex: wIdx,
                    turnIndex: tIdx,
                    turn: tl.waves[wIdx].turns[tIdx],
                    bindingById: bindingById,
                    servantLabel: servantLabel,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTurnSection({
    required BuildContext context,
    required int waveIndex,
    required int turnIndex,
    required TimelineTurn turn,
    required Map<String, TimelineActionBinding> bindingById,
    required String Function(String? instanceId, int? slotFallback) servantLabel,
  }) {
    final ShebaColors colors = context.shebaColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.canvas,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '第 ${turnIndex + 1} 回合 · ${turn.turnId}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              OutlinedButton.icon(
                key: Key('battle_add_action_w${waveIndex}_t$turnIndex'),
                onPressed: () => controller.addDefaultBattleAction(
                  waveIndex: waveIndex,
                  turnIndex: turnIndex,
                ),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('添加技能动作'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (int aIdx = 0; aIdx < turn.orderedActions.length; aIdx++)
            _buildActionRow(
              context: context,
              waveIndex: waveIndex,
              turnIndex: turnIndex,
              actionIndex: aIdx,
              totalActions: turn.orderedActions.length,
              action: turn.orderedActions[aIdx],
              binding: bindingById[turn.orderedActions[aIdx].actionId],
              servantLabel: servantLabel,
            ),
          if (turn.orderedAttacks.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (int cIdx = 0; cIdx < turn.orderedAttacks.length; cIdx++)
                  _TagChip(
                    key: Key('battle_atk_w${waveIndex}_t${turnIndex}_c$cIdx'),
                    label:
                        '${cIdx + 1}: ${servantLabel(turn.orderedAttacks[cIdx].actorInstanceId, turn.orderedAttacks[cIdx].actorSlot)} '
                        '${turn.orderedAttacks[cIdx].isNp ? "宝具" : turn.orderedAttacks[cIdx].cardType.label}',
                    color: turn.orderedAttacks[cIdx].isNp
                        ? colors.accentText
                        : colors.dim,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionRow({
    required BuildContext context,
    required int waveIndex,
    required int turnIndex,
    required int actionIndex,
    required int totalActions,
    required TimelineAction action,
    required TimelineActionBinding? binding,
    required String Function(String? instanceId, int? slotFallback) servantLabel,
  }) {
    final ShebaColors colors = context.shebaColors;
    final String desc = action.isOrderChange
        ? '换人：前排 ${(action.orderChangeFrontIndex ?? 0) + 1} ↔ 后备 ${(action.orderChangeBackIndex ?? 0) + 1} '
            '(${servantLabel(action.actorInstanceId, action.orderChangeFrontIndex)} ↔ '
            '${servantLabel(action.allyTargetInstanceId, null)})'
        : '${action.source.label} · ${servantLabel(action.actorInstanceId, action.actorSlot)} '
            'S${action.skillIndex + 1} → 己方${action.allyTargetSlot + 1}';

    return Container(
      key: Key('battle_action_${action.actionId}'),
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.edge),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(desc, style: Theme.of(context).textTheme.bodySmall),
              if (binding != null)
                Text(
                  '${action.actionId} · BB: ${binding.bbExportField}',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: colors.dim),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (action.isOrderChange)
                TextButton(
                  key: Key('battle_act_oc_swap_${action.actionId}'),
                  onPressed: () => controller.cycleBattleOrderChangeBackSlot(
                    waveIndex: waveIndex,
                    turnIndex: turnIndex,
                    actionId: action.actionId,
                  ),
                  child: const Text('切换后备位'),
                ),
              IconButton(
                key: Key('battle_act_up_${action.actionId}'),
                tooltip: '上移',
                icon: const Icon(Icons.arrow_upward, size: 15),
                onPressed: actionIndex > 0
                    ? () => controller.reorderBattleAction(
                          waveIndex: waveIndex,
                          turnIndex: turnIndex,
                          oldIndex: actionIndex,
                          newIndex: actionIndex - 1,
                        )
                    : null,
              ),
              IconButton(
                key: Key('battle_act_down_${action.actionId}'),
                tooltip: '下移',
                icon: const Icon(Icons.arrow_downward, size: 15),
                onPressed: actionIndex < totalActions - 1
                    ? () => controller.reorderBattleAction(
                          waveIndex: waveIndex,
                          turnIndex: turnIndex,
                          oldIndex: actionIndex,
                          newIndex: actionIndex + 1,
                        )
                    : null,
              ),
              IconButton(
                key: Key('battle_act_del_${action.actionId}'),
                tooltip: '删除动作',
                icon: const Icon(Icons.delete_outline, size: 15),
                onPressed: () => controller.removeBattleAction(
                  waveIndex: waveIndex,
                  turnIndex: turnIndex,
                  actionId: action.actionId,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationPanel(
    BuildContext context,
    BattleTimelineTabDraft draft,
  ) {
    return ListView(
      children: <Widget>[
        _buildVerificationCard(context, draft),
      ],
    );
  }

  Widget _buildVerificationCard(
    BuildContext context,
    BattleTimelineTabDraft draft,
  ) {
    final ShebaColors colors = context.shebaColors;
    final BattleVerificationReport? report = draft.lastVerification;

    return Container(
      key: const Key('battle_verification_panel'),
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
            '最低乱数验证结果 (random = 900)',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          if (draft.verificationError != null)
            ShebaActionBanner(
              summary: draft.verificationError!.summary,
              detail: draft.verificationError!.nextAction,
              icon: Icons.error_outline,
              accentColor: colors.danger,
            )
          else if (report == null)
            Text(
              '尚未执行本次修订的最低乱数验证，点击上方「最低乱数验证」运行离线 Laplace 逐回合结算。',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else ...<Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                _TagChip(
                  key: const Key('battle_verify_status'),
                  label: report.status.label,
                  color: report.status == BattleVerificationStatus.verifiedWin
                      ? colors.success
                      : colors.warning,
                ),
                _TagChip(
                  label: '步数 ${report.steps.length}',
                  color: colors.dim,
                ),
                if (report.clampedHighRollActionCount > 0)
                  _TagChip(
                    label: '已压制高乱数 ${report.clampedHighRollActionCount} 处',
                    color: colors.warning,
                  ),
              ],
            ),
            if (report.pausedReason != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                report.pausedReason!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: colors.warning),
              ),
            ],
            const SizedBox(height: 10),
            for (int idx = 0; idx < report.turns.length; idx++) ...<Widget>[
              Builder(
                builder: (BuildContext context) {
                  final TurnTraceSummary turn = report.turns[idx];
                  return Container(
                    key: Key('battle_trace_${idx}_w${turn.wave}_t${turn.turn}'),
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
                          '第 ${turn.wave + 1} 面 · 第 ${turn.turn + 1} 回合 '
                          '${turn.isBattleWin ? "· 通关" : (turn.waveCleared ? "· 清面" : "· 未清面")}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '最低乱数总伤: ${turn.totalDamage} · 剩余敌血: ${turn.remainingEnemyHp.join("/")}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          'NP变化: ${turn.npDelta.map((int v) => "${(v / 100).toStringAsFixed(0)}%").join(" / ")} · 暴击星: ${(turn.endingCriticalStarsX100 / 100).toStringAsFixed(0)}',
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: colors.dim),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

final class _TagChip extends StatelessWidget {
  const _TagChip({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
