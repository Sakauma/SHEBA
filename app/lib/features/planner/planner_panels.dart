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

    String servantLabel(String? id, String? name) =>
        id == null ? '空位' : '${name ?? id}（#$id）';
    String ceLabel(String? id, String? name, bool mlb, bool support) {
      if (id == null) {
        return '无礼装';
      }
      return '${name ?? id}（#$id${mlb ? ' · 满破' : ''}${support ? ' · 助战' : ''}）';
    }

    final formation = step.formation;
    final formationLines = <String>[];
    if (formation != null) {
      formationLines.add(
        '实际配置：${formation.templateName}（r${formation.templateRevision}）',
      );
      if (step.stepIndex == 0) {
        var listedOpen = false;
        for (final s in formation.slots) {
          if (s.roleCode == 'fixed_owned') {
            continue;
          }
          listedOpen = true;
          final servant =
              '${servantLabel(s.servantId, s.servantName)}${s.ceId == null ? '' : ' · 礼装 ${ceLabel(s.ceId, s.ceName, s.ceIsMlb, s.ceIsSupport)}'}';
          formationLines.add(
            '位置 ${s.slotIndex + 1}（${s.roleLabel}）：$servant',
          );
        }
        if (!listedOpen) {
          formationLines.add('固定前排沿用模板配置（无开放位变更）');
        }
        for (final s in formation.slots) {
          if (s.roleCode != 'fixed_owned' || s.ceId == null) {
            continue;
          }
          formationLines.add(
            '礼装 · 位置 ${s.slotIndex + 1}（${s.roleLabel}）：${ceLabel(s.ceId, s.ceName, s.ceIsMlb, s.ceIsSupport)}',
          );
        }
      } else if (step.formationChanges.isEmpty) {
        formationLines.add('沿用上一步配置（无换人、无礼装变化）');
      } else {
        for (final c in step.formationChanges) {
          if (c.servantChanged) {
            formationLines.add(
              '换人 · 位置 ${c.slotIndex + 1}（${c.roleLabel}）：${servantLabel(c.previousServantId, c.previousServantName)} → ${servantLabel(c.servantId, c.servantName)}',
            );
          }
          if (c.ceChanged) {
            formationLines.add(
              '礼装变化 · 位置 ${c.slotIndex + 1}（${c.roleLabel}）：${ceLabel(c.previousCeId, c.previousCeName, c.previousCeIsMlb, c.previousCeIsSupport)} → ${ceLabel(c.ceId, c.ceName, c.ceIsMlb, c.ceIsSupport)}',
            );
          }
        }
      }
    }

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
        if (formationLines.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            formationLines.join('\n'),
            key: Key('planner_step_formation_${step.stepIndex}'),
            style: TextStyle(fontSize: 12, color: colors.dim),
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
final class PlannerProgressSubmission {
  const PlannerProgressSubmission({
    required this.operationId,
    required this.planRevision,
    required this.stepId,
    required this.teamId,
    required this.actualChoiceId,
    required this.runsDelta,
    required this.applicableLockIds,
  });

  final String operationId;
  final int planRevision;
  final String stepId;
  final String teamId;
  final String actualChoiceId;
  final int runsDelta;
  final List<String> applicableLockIds;
}

typedef PlannerProgressRecorder = Future<bool> Function(
  PlannerProgressSubmission submission,
);

/// Execution progress logging, snapshot replanning, template invalidation, and
/// read-only script attachment indicator (`docs/handoff/02-OPTIMIZER.md` § P4.07).
///
/// P4.206: the formal entry explicitly selects the actual plan revision, step,
/// team/choice, run count and covering locks; it never silently records every
/// operation against `step_0`. One new operation allocates a persisted-unique
/// operation id; an exception/retry keeps that same id so de-duplication stays
/// mandatory and a retry cannot double-count.
final class PlannerExecutionReplanPanel extends StatefulWidget {
  const PlannerExecutionReplanPanel({
    super.key,
    required this.isComputing,
    required this.planRevision,
    required this.completedRuns,
    required this.canRevert,
    required this.lastReplan,
    required this.invalidationNotice,
    required this.scriptAttachments,
    required this.steps,
    required this.userLocks,
    required this.onRecordProgress,
    required this.onRevertProgress,
    required this.onReplanSnapshot,
    required this.allocateOperationId,
  });

  final bool isComputing;
  final int planRevision;
  final int completedRuns;
  final bool canRevert;
  final ReplanCompilationResult? lastReplan;
  final TemplateInvalidationNotice? invalidationNotice;
  final List<PlanScriptAttachment> scriptAttachments;
  final List<PlannerStepBreakdown> steps;
  final List<RunLockSpec> userLocks;
  final PlannerProgressRecorder onRecordProgress;
  final VoidCallback onRevertProgress;
  final VoidCallback onReplanSnapshot;
  final String Function() allocateOperationId;

  @override
  State<PlannerExecutionReplanPanel> createState() =>
      _PlannerExecutionReplanPanelState();
}

final class _PlannerExecutionReplanPanelState
    extends State<PlannerExecutionReplanPanel> {
  late int _revision;
  int _stepIndex = 0;
  String _choiceId = '';
  late final TextEditingController _runsController;
  late final TextEditingController _stepTextController;
  late final TextEditingController _teamTextController;
  Set<String> _selectedLockIds = <String>{};
  String? _pendingOperationId;
  bool _submitting = false;
  String? _formMessage;

  @override
  void initState() {
    super.initState();
    _revision = widget.planRevision < 1 ? 1 : widget.planRevision;
    _runsController = TextEditingController(text: '1');
    _stepTextController = TextEditingController(text: 'step_0');
    _teamTextController = TextEditingController();
    _syncDefaults();
  }

  @override
  void didUpdateWidget(covariant PlannerExecutionReplanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.planRevision >= 1 &&
        oldWidget.planRevision != widget.planRevision &&
        _revision == oldWidget.planRevision) {
      _revision = widget.planRevision;
    }
    if (widget.planRevision >= 1 && _revision > widget.planRevision) {
      _revision = widget.planRevision;
    }
    if (oldWidget.steps != widget.steps) {
      if (widget.steps.isEmpty) {
        _stepIndex = 0;
        _choiceId = '';
      } else {
        if (_stepIndex < 0 || _stepIndex >= widget.steps.length) {
          _stepIndex = widget.steps.length - 1;
        }
        final choices = _choiceOptions();
        if (!choices.any((c) => c.choiceId == _choiceId)) {
          _choiceId = widget.steps[_stepIndex].choiceId;
        }
      }
      _selectedLockIds = _defaultLocksForChoice(_choiceId);
      _pendingOperationId = null;
    } else if (oldWidget.userLocks != widget.userLocks) {
      final valid = <String>{
        for (final lock in widget.userLocks) lock.lockId,
      };
      _selectedLockIds = <String>{
        for (final id in _selectedLockIds)
          if (valid.contains(id)) id,
      };
    }
  }

  @override
  void dispose() {
    _runsController.dispose();
    _stepTextController.dispose();
    _teamTextController.dispose();
    super.dispose();
  }

  List<({String choiceId, String teamId, String label})> _choiceOptions() {
    final byChoice = <String, ({String choiceId, String teamId, String label})>{};
    for (final step in widget.steps) {
      final choice = step.choiceId;
      if (choice.isEmpty || byChoice.containsKey(choice)) continue;
      final team = step.teamId.isNotEmpty ? step.teamId : step.teamName;
      byChoice[choice] = (
        choiceId: choice,
        teamId: team,
        label: '${step.teamName} · ${step.questName}',
      );
    }
    return byChoice.values.toList();
  }

  Set<String> _defaultLocksForChoice(String choiceId) => <String>{
    if (choiceId.isNotEmpty)
      for (final lock in widget.userLocks)
        if (lock.choiceIds.contains(choiceId)) lock.lockId,
  };

  void _syncDefaults() {
    if (widget.steps.isNotEmpty) {
      _stepIndex = _stepIndex.clamp(0, widget.steps.length - 1);
      final choices = _choiceOptions();
      _choiceId = choices.isEmpty ? '' : choices.first.choiceId;
      _selectedLockIds = _defaultLocksForChoice(_choiceId);
    } else {
      _selectedLockIds = _defaultLocksForChoice('');
    }
  }

  void _clearPendingForNewForm() {
    _pendingOperationId = null;
    _formMessage = null;
  }

  Future<void> _submit() async {
    if (_submitting || widget.isComputing) return;
    final runs = int.tryParse(_runsController.text.trim());
    if (runs == null || runs <= 0) {
      setState(() => _formMessage = '实际场次必须是正整数。');
      return;
    }
    if (_revision < 1) {
      setState(() => _formMessage = '实际计划修订必须不小于 1。');
      return;
    }
    final steps = widget.steps;
    final selectedStep = steps.isEmpty
        ? null
        : steps[_stepIndex.clamp(0, steps.length - 1)];
    final stepId = selectedStep != null
        ? 'step_${selectedStep.stepIndex}'
        : (_stepTextController.text.trim().isEmpty
              ? 'step_0'
              : _stepTextController.text.trim());
    final choices = _choiceOptions();
    final validChoice = choices.any((c) => c.choiceId == _choiceId)
        ? _choiceId
        : (selectedStep?.choiceId ?? '');
    final actualChoiceId = selectedStep != null
        ? validChoice
        : _teamTextController.text.trim();
    final teamId = selectedStep != null
        ? (choices
                      .where((c) => c.choiceId == validChoice)
                      .map((c) => c.teamId)
                      .firstOrNull ??
                  selectedStep.teamId)
        : actualChoiceId;
    final operationId =
        _pendingOperationId ??= widget.allocateOperationId();
    setState(() {
      _submitting = true;
      _formMessage = null;
    });
    try {
      final ok = await widget.onRecordProgress(
        PlannerProgressSubmission(
          operationId: operationId,
          planRevision: _revision,
          stepId: stepId,
          teamId: teamId,
          actualChoiceId: actualChoiceId,
          runsDelta: runs,
          applicableLockIds: _selectedLockIds.toList()..sort(),
        ),
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _pendingOperationId = null;
        _formMessage = ok
            ? '已记录 修订 v$_revision · $stepId · $actualChoiceId · $runs 场'
            : '该操作已记录（去重）或输入未通过校验。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        // Keep the same operation id: retry of this operation must dedupe even
        // if the previous attempt reached SQLite before the failure surfaced.
        _formMessage = '记录失败，可重试同一操作：$error';
      });
    }
  }

  Widget _labeled(String label, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 3),
        child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final steps = widget.steps;
    if (widget.planRevision >= 1 && _revision > widget.planRevision) {
      _revision = widget.planRevision;
    }
    if (steps.isNotEmpty && (_stepIndex < 0 || _stepIndex >= steps.length)) {
      _stepIndex = steps.length - 1;
    }
    final choices = _choiceOptions();
    final effectiveChoice = choices.any((c) => c.choiceId == _choiceId)
        ? _choiceId
        : (steps.isNotEmpty ? steps[_stepIndex].choiceId : '');
    if (effectiveChoice != _choiceId && steps.isNotEmpty) {
      _choiceId = effectiveChoice;
    }
    final revisionItems = <int>[
      for (var v = 1; v <= (widget.planRevision < 1 ? 1 : widget.planRevision); v++)
        v,
    ];
    final validLockIds = <String>{
      for (final lock in widget.userLocks) lock.lockId,
    };
    final effectiveLocks = _selectedLockIds.intersection(validLockIds);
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
                    value: 'v${widget.planRevision}',
                    colors: colors,
                  ),
                  _MetricPill(
                    label: '已完成',
                    value: '${widget.completedRuns} 场',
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
                    onPressed:
                        (widget.isComputing || _submitting) ? null : _submit,
                    child: const Text('记录执行进度'),
                  ),
                  OutlinedButton(
                    key: const Key('planner_revert_progress_button'),
                    onPressed: (!widget.isComputing && widget.canRevert)
                        ? widget.onRevertProgress
                        : null,
                    child: const Text('撤销进度'),
                  ),
                  FilledButton.tonal(
                    key: const Key('planner_replan_snapshot_button'),
                    onPressed: widget.isComputing
                        ? null
                        : widget.onReplanSnapshot,
                    child: const Text('按最新快照重排'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              _labeled(
                '实际计划修订',
                DropdownButton<int>(
                  key: const Key('planner_progress_revision_dropdown'),
                  value: revisionItems.contains(_revision) ? _revision : 1,
                  items: <DropdownMenuItem<int>>[
                    for (final v in revisionItems)
                      DropdownMenuItem<int>(value: v, child: Text('v$v')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _revision = v;
                      _clearPendingForNewForm();
                    });
                  },
                ),
              ),
              if (steps.isNotEmpty)
                _labeled(
                  '实际步骤',
                  DropdownButton<int>(
                    key: const Key('planner_progress_step_dropdown'),
                    value: _stepIndex.clamp(0, steps.length - 1),
                    items: <DropdownMenuItem<int>>[
                      for (var i = 0; i < steps.length; i++)
                        DropdownMenuItem<int>(
                          value: i,
                          child: Text(
                            '第${i + 1}步 · ${steps[i].questName} · ${steps[i].teamName}',
                          ),
                        ),
                    ],
                    onChanged: (i) {
                      if (i == null) return;
                      setState(() {
                        _stepIndex = i;
                        _choiceId = steps[i].choiceId;
                        _selectedLockIds = _defaultLocksForChoice(_choiceId);
                        _clearPendingForNewForm();
                      });
                    },
                  ),
                )
              else
                _labeled(
                  '实际步骤',
                  SizedBox(
                    width: 150,
                    child: TextField(
                      key: const Key('planner_progress_step_field'),
                      controller: _stepTextController,
                      decoration: const InputDecoration(isDense: true),
                      onChanged: (_) => setState(_clearPendingForNewForm),
                    ),
                  ),
                ),
              if (choices.isNotEmpty)
                _labeled(
                  '实际队伍',
                  DropdownButton<String>(
                    key: const Key('planner_progress_team_dropdown'),
                    value: choices.any((c) => c.choiceId == effectiveChoice)
                        ? effectiveChoice
                        : choices.first.choiceId,
                    items: <DropdownMenuItem<String>>[
                      for (final c in choices)
                        DropdownMenuItem<String>(
                          value: c.choiceId,
                          child: Text(c.label),
                        ),
                    ],
                    onChanged: (choice) {
                      if (choice == null) return;
                      setState(() {
                        _choiceId = choice;
                        _selectedLockIds = _defaultLocksForChoice(choice);
                        _clearPendingForNewForm();
                      });
                    },
                  ),
                )
              else
                _labeled(
                  '实际队伍',
                  SizedBox(
                    width: 150,
                    child: TextField(
                      key: const Key('planner_progress_team_field'),
                      controller: _teamTextController,
                      decoration: const InputDecoration(isDense: true),
                      onChanged: (_) => setState(_clearPendingForNewForm),
                    ),
                  ),
                ),
              _labeled(
                '实际场次',
                SizedBox(
                  width: 86,
                  child: TextField(
                    key: const Key('planner_progress_runs_field'),
                    controller: _runsController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(isDense: true),
                    onChanged: (_) => setState(_clearPendingForNewForm),
                  ),
                ),
              ),
            ],
          ),
          if (widget.userLocks.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '相应次数锁（当前队伍默认覆盖勾选，可显式调整）',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              children: <Widget>[
                for (final lock in widget.userLocks)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Checkbox(
                        key: Key('planner_progress_lock_${lock.lockId}'),
                        value: effectiveLocks.contains(lock.lockId),
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              _selectedLockIds.add(lock.lockId);
                            } else {
                              _selectedLockIds.remove(lock.lockId);
                            }
                            _clearPendingForNewForm();
                          });
                        },
                      ),
                      Text(
                        '${lock.lockId}（${lock.remainingMinRuns}/${lock.remainingMaxRuns}）',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
              ],
            ),
          ],
          if (_formMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              _formMessage!,
              key: const Key('planner_progress_form_message'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (widget.lastReplan != null) ...[
            const SizedBox(height: 8),
            Text(
              '重排修订 v${widget.lastReplan!.planRevision}'
              '${widget.lastReplan!.snapshotId == null ? '' : ' · 快照 ${widget.lastReplan!.snapshotId}'}'
              '${widget.lastReplan!.remainingByTargetId.isEmpty ? '' : ' · 剩余需求 ${widget.lastReplan!.remainingByTargetId.entries.map((e) => '${e.key} ${e.value}').join('，')}'}',
              key: const Key('planner_replan_summary_text'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (widget.invalidationNotice != null &&
              widget.invalidationNotice!.requiresBattleReverification) ...[
            const SizedBox(height: 6),
            Text(
              '前排模板已变更（${widget.invalidationNotice!.changedTeamIds.join('，')}），需复核关联时间线：${widget.invalidationNotice!.invalidatedTimelineIds.join('，')}',
              key: const Key('planner_template_invalidation_text'),
              style: TextStyle(fontSize: 12, color: colors.warning),
            ),
          ],
          if (widget.scriptAttachments.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final att in widget.scriptAttachments)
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
