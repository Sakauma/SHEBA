// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_models.dart';
import 'planner_models.dart';

/// Top action strip for the active planner workspace tab:
/// - Disables `采用方案` & `导出` whenever computing or `plan == null`.
/// - Displays truthful cashflow metrics (gross / returned / net apple AP,
///   swaps, bond stones) and comparison panel toggle.
final class PlannerActionStrip extends StatelessWidget {
  const PlannerActionStrip({
    super.key,
    required this.isComputing,
    required this.payload,
    required this.isAdopted,
    required this.adoptedSteps,
    required this.comparisonVisible,
    required this.onAdoptPlan,
    required this.onToggleComparison,
  });

  final bool isComputing;
  final PlannerSolverPayload? payload;
  final bool isAdopted;
  final Set<int> adoptedSteps;
  final bool comparisonVisible;
  final VoidCallback onAdoptPlan;
  final VoidCallback onToggleComparison;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final canAdopt = !isComputing && (payload?.canAdopt ?? false);
    final hasPlan = payload?.hasPlan ?? false;

    return ShebaSurfacePanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (isComputing)
                    const Text(
                      '计算中…',
                      key: Key('planner_computing_label'),
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  if (hasPlan) ...[
                    _MetricPill(
                      label: '毛苹果 AP',
                      value: ShebaFormatters.formatInt(payload!.grossAppleAp),
                      colors: colors,
                    ),
                    _MetricPill(
                      label: '返还 AP',
                      value: ShebaFormatters.formatInt(
                        payload!.returnedAppleAp,
                      ),
                      colors: colors,
                    ),
                    _MetricPill(
                      label: '净苹果 AP',
                      value: ShebaFormatters.formatInt(payload!.netAppleAp),
                      colors: colors,
                    ),
                    _MetricPill(
                      label: '换队',
                      value: '${payload!.swaps} 次',
                      colors: colors,
                    ),
                    _MetricPill(
                      label: '羁绊石',
                      value: '${payload!.stones} 石',
                      colors: colors,
                    ),
                  ],
                  if (isAdopted)
                    Text(
                      '已采用方案',
                      key: const Key('planner_adopted_badge'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.success,
                      ),
                    )
                  else if (adoptedSteps.isNotEmpty)
                    Text(
                      '已采用 ${adoptedSteps.length} 段',
                      key: const Key('planner_adopted_steps_badge'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.success,
                      ),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('planner_compare_toggle'),
                    onPressed: onToggleComparison,
                    child: Text(comparisonVisible ? '收起对比' : '方案对比'),
                  ),
                  OutlinedButton(
                    key: const Key('planner_export_button'),
                    onPressed: canAdopt ? onAdoptPlan : null,
                    child: const Text('导出'),
                  ),
                  FilledButton(
                    key: const Key('planner_adopt_button'),
                    onPressed: canAdopt ? onAdoptPlan : null,
                    child: const Text('采用'),
                  ),
                ],
              ),
            ],
          ),
          if (hasPlan) ...[
            const SizedBox(height: 6),
            Text(
              '苹果使用：${AppleKind.values.map((k) => '${k.label}×${payload!.applesUsed[k.code] ?? 0}').join('，')}',
              key: const Key('planner_apples_used_by_kind'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

final class _MetricPill extends StatelessWidget {
  const _MetricPill({
    required this.label,
    required this.value,
    required this.colors,
  });

  final String label;
  final String value;
  final ShebaColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label ', style: TextStyle(fontSize: 12, color: colors.dim)),
          Text(
            value,
            style: ShebaTypography.numeric(
              colors,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders the `beforeSwitchReduction` delta when `switchLoss > 0` actually
/// reduces team switches.
final class PlannerSwitchDeltaCard extends StatelessWidget {
  const PlannerSwitchDeltaCard({super.key, required this.delta});

  final PlannerSwitchDelta delta;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      key: const Key('planner_switch_delta_card'),
      padding: const EdgeInsets.all(14),
      child: Wrap(
        spacing: 14,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('减少换队对比', style: Theme.of(context).textTheme.titleSmall),
          Text(
            '换队 ${delta.previousSwaps} → ${delta.reducedSwaps} 次（减少 ${delta.swapsSaved} 次）',
            style: ShebaTypography.numeric(
              colors,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            '羁绊 ${delta.previousTotalBond} → ${delta.reducedTotalBond}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            '羁绊石 ${delta.previousStones} → ${delta.reducedStones}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Renders conflict diagnostics when `plan == null`:
/// - Distinguishes proven `infeasible` from premature search cap `unknown`.
/// - Displays `closest` strictly as a non-adoptable gap hint.
/// - Displays [ConflictExplainer] theoretical AP lower bound, deficit, and
///   counterfactual unblocking suggestions without mutating user locks.
final class PlannerConflictPanel extends StatelessWidget {
  const PlannerConflictPanel({super.key, required this.payload});

  final PlannerSolverPayload payload;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final analysis = payload.conflictAnalysis;
    final isUnknown = payload.solverStatus == 'unknown';

    return ShebaSurfacePanel(
      key: const Key('planner_conflict_panel'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isUnknown ? Icons.hourglass_bottom : Icons.error_outline,
                size: 18,
                color: isUnknown ? colors.warning : colors.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isUnknown ? '搜索达到上限（未知是否有解，不可采用）' : '硬目标与约束冲突（可证明不可行，已禁用采用）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: isUnknown ? colors.warning : colors.danger,
                  ),
                ),
              ),
            ],
          ),
          if (payload.closestRuns != null) ...[
            const SizedBox(height: 10),
            Container(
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
                    '最接近差距提示（不可采用）',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '最接近路径：${payload.closestRuns} 场 · ${payload.closestUsedAp ?? 0} AP',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (payload.closestMissingByItem.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '仍缺：${payload.closestMissingByItem.entries.map((e) => '${payload.itemNames[e.key] ?? e.key} ${ShebaFormatters.formatDecimal(e.value)}').join('，')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (analysis != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _MetricPill(
                  label: '理论 AP 下界',
                  value: ShebaFormatters.formatInt(
                    analysis.theoreticalMinApRequired,
                  ),
                  colors: colors,
                ),
                _MetricPill(
                  label: '可用 AP 上界',
                  value: ShebaFormatters.formatInt(
                    analysis.maxAvailableApUpper,
                  ),
                  colors: colors,
                ),
                _MetricPill(
                  label: '理论 AP 缺口',
                  value: ShebaFormatters.formatInt(
                    analysis.theoreticalApDeficit,
                  ),
                  colors: colors,
                ),
              ],
            ),
            if (analysis.suggestions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '单约束反事实放宽建议（不会自动修改您的锁定约束）',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              for (final s in analysis.suggestions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        s.producesFeasiblePlan
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        size: 16,
                        color: s.producesFeasiblePlan
                            ? colors.success
                            : colors.dim,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          s.producesFeasiblePlan && s.counterfactualRuns != null
                              ? '${s.summary}（可解：${s.counterfactualRuns} 场）'
                              : s.summary,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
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

/// Detailed per-step execution breakdown derived from `after` deltas:
/// shows gross/returned/net apple AP, exact byproducts, verified bond-stone
/// threshold dates, and per-step `采用此段` button.
final class PlannerStepDetailList extends StatelessWidget {
  const PlannerStepDetailList({
    super.key,
    required this.steps,
    required this.isComputing,
    required this.adoptedSteps,
    required this.onAdoptStep,
    this.itemNames = const <String, String>{},
  });

  final List<PlannerStepBreakdown> steps;
  final bool isComputing;
  final Set<int> adoptedSteps;
  final ValueChanged<int> onAdoptStep;
  final Map<String, String> itemNames;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    if (steps.isEmpty) {
      return const SizedBox.shrink();
    }
    return ShebaSurfacePanel(
      key: const Key('planner_step_detail_list'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('分段差额、副产物与羁绊门槛', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          for (var i = 0; i < steps.length; i++) ...[
            _StepDetailTile(
              step: steps[i],
              isComputing: isComputing,
              isAdopted: adoptedSteps.contains(steps[i].stepIndex),
              colors: colors,
              itemNames: itemNames,
              onAdopt: () => onAdoptStep(steps[i].stepIndex),
            ),
            if (i < steps.length - 1) Divider(height: 16, color: colors.edge),
          ],
        ],
      ),
    );
  }
}

final class _StepDetailTile extends StatelessWidget {
  const _StepDetailTile({
    required this.step,
    required this.isComputing,
    required this.isAdopted,
    required this.colors,
    required this.onAdopt,
    required this.itemNames,
  });

  final PlannerStepBreakdown step;
  final bool isComputing;
  final bool isAdopted;
  final ShebaColors colors;
  final VoidCallback onAdopt;
  final Map<String, String> itemNames;

  @override
  Widget build(BuildContext context) {
    final byproductText = step.byproductDeltas.entries
        .map((e) => '${e.key} +${ShebaFormatters.formatDecimal(e.value)}')
        .join('，');
    final milestoneText = step.crossedStones
        .map((m) {
          final dateStr = m.estimatedDateUtc == null
              ? m.windowId
              : m.estimatedDateUtc!.toIso8601String().substring(0, 10);
          return '${m.personName} +${m.stones}石（$dateStr）';
        })
        .join('，');
    final appleText = AppleKind.values
        .map((k) => '${k.label}×${step.applesUsedDelta[k.code] ?? 0}')
        .join('，');
    final returnedAppleText = AppleKind.values
        .where((k) => (step.applesReturnedDelta[k.code] ?? 0) > 0)
        .map((k) => '${k.label}×${step.applesReturnedDelta[k.code] ?? 0}')
        .join('，');
    final materialDropText = step.materialDeltas.entries
        .map(
          (e) =>
              '${itemNames[e.key] ?? e.key} +${ShebaFormatters.formatDecimal(e.value)}',
        )
        .join('，');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '第 ${step.stepIndex + 1} 段 · ${step.windowId} · ${step.questName} · ${step.teamName}${step.tea ? '（茶壶）' : ''} × ${step.runs} 场',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            OutlinedButton(
              key: Key('planner_adopt_step_${step.stepIndex}'),
              onPressed: isComputing ? null : onAdopt,
              child: Text(isAdopted ? '已采用此段' : '采用此段'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '消耗 ${step.apDelta} AP · 毛苹果 ${step.grossAppleApDelta} · 返还 ${step.returnedAppleApDelta} · 净苹果 ${step.netAppleApDelta} · 羁绊 +${step.totalBondDelta}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 2),
        Text(
          '苹果消耗：$appleText${returnedAppleText.isEmpty ? '' : ' · 返还：$returnedAppleText'}',
          key: Key('planner_step_apples_${step.stepIndex}'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (materialDropText.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            '预计掉落：$materialDropText',
            key: Key('planner_step_drops_${step.stepIndex}'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (byproductText.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            '副产物：$byproductText',
            style: TextStyle(fontSize: 12, color: colors.dim),
          ),
        ],
        if (milestoneText.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            '已解锁羁绊门槛：$milestoneText',
            style: TextStyle(fontSize: 12, color: colors.success),
          ),
        ],
      ],
    );
  }
}

/// Side-by-side plan comparison panel (compare active solved plan against
/// another mode or another open tab in the same account).
final class PlannerComparisonPanel extends StatelessWidget {
  const PlannerComparisonPanel({
    super.key,
    required this.activeSnapshot,
    required this.comparisonSnapshot,
    required this.selectedComparisonMode,
    required this.otherTabs,
    required this.selectedTabKey,
    required this.isLoadingComparison,
    required this.onSelectMode,
    required this.onSelectTab,
  });

  final PlannerComparisonSnapshot? activeSnapshot;
  final PlannerComparisonSnapshot? comparisonSnapshot;
  final PlannerPreferenceMode? selectedComparisonMode;
  final List<WorkspaceTab> otherTabs;
  final WorkspaceTabKey? selectedTabKey;
  final bool isLoadingComparison;
  final ValueChanged<PlannerPreferenceMode> onSelectMode;
  final ValueChanged<WorkspaceTabKey> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      key: const Key('planner_comparison_panel'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('方案对比', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('对比模式：', style: Theme.of(context).textTheme.bodySmall),
              for (final mode in PlannerPreferenceMode.values)
                ChoiceChip(
                  key: Key('compare_mode_${mode.code}'),
                  label: Text(mode.label),
                  selected: selectedComparisonMode == mode,
                  onSelected: (_) => onSelectMode(mode),
                ),
              if (otherTabs.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text('或对比标签：', style: Theme.of(context).textTheme.bodySmall),
                for (final tab in otherTabs)
                  ChoiceChip(
                    key: Key('compare_tab_${tab.key.instanceUuid}'),
                    label: Text(tab.title),
                    selected: selectedTabKey == tab.key,
                    onSelected: (_) => onSelectTab(tab.key),
                  ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (isLoadingComparison)
            Text('正在计算对比方案…', style: Theme.of(context).textTheme.bodySmall)
          else if (activeSnapshot == null || comparisonSnapshot == null)
            Text(
              '选择上方模式或另一打开标签即可并排对比关键指标。',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 20,
                headingRowHeight: 34,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 36,
                columns: [
                  const DataColumn(label: Text('指标')),
                  DataColumn(label: Text('当前：${activeSnapshot!.label}')),
                  DataColumn(label: Text('对比：${comparisonSnapshot!.label}')),
                ],
                rows: [
                  _row(
                    '状态',
                    activeSnapshot!.solverStatus,
                    comparisonSnapshot!.solverStatus,
                    colors,
                  ),
                  _row(
                    '总场次',
                    '${activeSnapshot!.runs}',
                    '${comparisonSnapshot!.runs}',
                    colors,
                  ),
                  _row(
                    '消耗 AP',
                    '${activeSnapshot!.usedAp}',
                    '${comparisonSnapshot!.usedAp}',
                    colors,
                  ),
                  _row(
                    '毛苹果 AP',
                    '${activeSnapshot!.grossAppleAp}',
                    '${comparisonSnapshot!.grossAppleAp}',
                    colors,
                  ),
                  _row(
                    '净苹果 AP',
                    '${activeSnapshot!.netAppleAp}',
                    '${comparisonSnapshot!.netAppleAp}',
                    colors,
                  ),
                  _row(
                    '换队次数',
                    '${activeSnapshot!.swaps}',
                    '${comparisonSnapshot!.swaps}',
                    colors,
                  ),
                  _row(
                    '素材满足率',
                    '${(activeSnapshot!.materialRate * 100).round()}%',
                    '${(comparisonSnapshot!.materialRate * 100).round()}%',
                    colors,
                  ),
                  _row(
                    '总羁绊',
                    '${activeSnapshot!.totalBond}',
                    '${comparisonSnapshot!.totalBond}',
                    colors,
                  ),
                  _row(
                    '羁绊石',
                    '${activeSnapshot!.stones}',
                    '${comparisonSnapshot!.stones}',
                    colors,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  DataRow _row(String metric, String left, String right, ShebaColors colors) {
    return DataRow(
      cells: [
        DataCell(Text(metric)),
        DataCell(Text(left, style: ShebaTypography.numeric(colors))),
        DataCell(Text(right, style: ShebaTypography.numeric(colors))),
      ],
    );
  }
}

/// Execution progress logging, snapshot replanning, template invalidation, and
/// read-only script attachment indicator (`docs/handoff/02-OPTIMIZER.md` § P4.07).
final class PlannerExecutionReplanPanel extends StatelessWidget {
  const PlannerExecutionReplanPanel({
    super.key,
    required this.isComputing,
    required this.planRevision,
    required this.completedRuns,
    required this.canRevert,
    required this.lastReplan,
    required this.invalidationNotice,
    required this.scriptAttachments,
    required this.onRecordProgress,
    required this.onRevertProgress,
    required this.onReplanSnapshot,
  });

  final bool isComputing;
  final int planRevision;
  final int completedRuns;
  final bool canRevert;
  final ReplanCompilationResult? lastReplan;
  final TemplateInvalidationNotice? invalidationNotice;
  final List<PlanScriptAttachment> scriptAttachments;
  final VoidCallback onRecordProgress;
  final VoidCallback onRevertProgress;
  final VoidCallback onReplanSnapshot;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return ShebaSurfacePanel(
      key: const Key('planner_execution_replan_panel'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '执行进度与快照重排',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  _MetricPill(
                    label: '修订',
                    value: 'v$planRevision',
                    colors: colors,
                  ),
                  _MetricPill(
                    label: '已完成',
                    value: '$completedRuns 场',
                    colors: colors,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('planner_record_progress_button'),
                    onPressed: isComputing ? null : onRecordProgress,
                    child: const Text('记录执行进度'),
                  ),
                  OutlinedButton(
                    key: const Key('planner_revert_progress_button'),
                    onPressed: (!isComputing && canRevert)
                        ? onRevertProgress
                        : null,
                    child: const Text('撤销进度'),
                  ),
                  FilledButton.tonal(
                    key: const Key('planner_replan_snapshot_button'),
                    onPressed: isComputing ? null : onReplanSnapshot,
                    child: const Text('按最新快照重排'),
                  ),
                ],
              ),
            ],
          ),
          if (lastReplan != null) ...[
            const SizedBox(height: 8),
            Text(
              '重排修订 v${lastReplan!.planRevision}'
              '${lastReplan!.snapshotId == null ? '' : ' · 快照 ${lastReplan!.snapshotId}'}'
              '${lastReplan!.remainingByTargetId.isEmpty ? '' : ' · 剩余需求 ${lastReplan!.remainingByTargetId.entries.map((e) => '${e.key} ${e.value}').join('，')}'}',
              key: const Key('planner_replan_summary_text'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (invalidationNotice != null &&
              invalidationNotice!.requiresBattleReverification) ...[
            const SizedBox(height: 6),
            Text(
              '前排模板已变更（${invalidationNotice!.changedTeamIds.join('，')}），需复核关联时间线：${invalidationNotice!.invalidatedTimelineIds.join('，')}',
              key: const Key('planner_template_invalidation_text'),
              style: TextStyle(fontSize: 12, color: colors.warning),
            ),
          ],
          if (scriptAttachments.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final att in scriptAttachments)
                  Text(
                    '只读导出附件：${att.fileName}（模板 v${att.boundTemplateRevision}）',
                    style: TextStyle(fontSize: 12, color: colors.dim),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
