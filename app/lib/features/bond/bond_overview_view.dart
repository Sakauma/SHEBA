// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../../shell/workspace_models.dart';
import 'bond_template_state.dart';

enum _BondViewTab {
  overview('羁绊总览'),
  formation('编队与候选');

  const _BondViewTab(this.label);
  final String label;
}

enum _BondListFilter {
  all('全部'),
  eligible('可继续刷'),
  capped('已达上限'),
  excluded('待补充与排除');

  const _BondListFilter(this.label);
  final String label;
}

/// Desktop P3.01 Verified Unlocked Bond Caps & Reward Threshold View.
///
/// Displays per-servant shared bond, verified unlocked cap (`Lv10..15` or
/// Mash `Lv5+exceed`), `DataMissing` exclusions (`待补充`), next confirmed
/// SQ/apple/coin reward threshold & remaining points, and a strictly separated
/// read-only `梦火建议（不计入正式预算）` panel.
final class BondOverviewView extends StatefulWidget {
  const BondOverviewView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<BondOverviewView> createState() => _BondOverviewViewState();
}

final class _BondOverviewViewState extends State<BondOverviewView> {
  final TextEditingController _searchController = TextEditingController();
  _BondViewTab _activeTab = _BondViewTab.overview;
  _BondListFilter _filter = _BondListFilter.all;
  bool _showAdvisory = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ResolvedServantBond> _filteredServants(BondAccountOverview overview) {
    final String query = _searchController.text.trim().toLowerCase();
    return overview.servants
        .where((ResolvedServantBond s) {
          final bool matchesFilter = switch (_filter) {
            _BondListFilter.all => true,
            _BondListFilter.eligible => s.isEligibleForFormalPlanning,
            _BondListFilter.capped => s.isCapped,
            _BondListFilter.excluded =>
              !s.isEligibleForFormalPlanning && !s.isCapped,
          };
          if (!matchesFilter) {
            return false;
          }
          if (query.isEmpty) {
            return true;
          }
          return s.name.toLowerCase().contains(query) ||
              s.svtId.value.contains(query);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final WorkspaceController controller = widget.controller;
    final account = controller.activeAccount;
    final BondAccountOverview? overview = controller.activeBondOverview;
    final BondDreamfireRecommendation? advisory = controller.activeBondAdvisory;

    if (account == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ShebaSurfacePanel(
              key: const Key('bond_empty_account_state'),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '尚未载入账号',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '请先在账号档案中登记并导入本地快照，以核验已解锁羁绊上限与可领奖励门槛。',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.dim),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('bond_go_accounts_button'),
                    onPressed: () =>
                        controller.selectRoute(ShellRoute.accounts),
                    child: const Text('前往账号档案'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (overview == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ShebaSurfacePanel(
              key: const Key('bond_empty_snapshot_state'),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '羁绊总览 · ${account.alias}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '当前账号尚未导入包含共享羁绊与资料版本的快照。',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.dim),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () =>
                        controller.selectRoute(ShellRoute.accounts),
                    child: const Text('前往账号档案导入'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final List<ResolvedServantBond> filtered = _filteredServants(overview);

    return Padding(
      key: const Key('bond_overview_view'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Confirmed Summary Bar (strictly formal unlocked values only)
          ShebaSurfacePanel(
            key: const Key('bond_summary_bar'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '羁绊与奖励门槛 · ${account.alias}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    _TagChip(
                      label: account.region.displayName,
                      color: colors.accentText,
                      borderColor: colors.edge,
                    ),
                    _TagChip(
                      label: '资料 ${overview.dataVersion}',
                      color: colors.dim,
                      borderColor: colors.edge,
                    ),
                    for (final _BondViewTab tab in _BondViewTab.values)
                      ChoiceChip(
                        key: Key('bond_tab_${tab.name}'),
                        label: Text(tab.label),
                        selected: _activeTab == tab,
                        onSelected: (_) => setState(() => _activeTab = tab),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    _MetricReadout(
                      valueKey: const Key('bond_formal_unlocked_sq'),
                      label: '已解锁待领羁绊石（正式）',
                      value:
                          '${ShebaFormatters.formatInt(overview.totalConfirmedUnlockedRemainingQuartz)} 石',
                      accent: true,
                    ),
                    _MetricReadout(
                      valueKey: const Key('bond_eligible_count'),
                      label: '可继续刷',
                      value: '${overview.eligibleServants.length}',
                    ),
                    _MetricReadout(
                      valueKey: const Key('bond_capped_count'),
                      label: '已达上限',
                      value: '${overview.cappedServants.length}',
                    ),
                    _MetricReadout(
                      valueKey: const Key('bond_excluded_count'),
                      label: '待补充/排除',
                      value: '${overview.excludedServants.length}',
                    ),
                    _MetricReadout(
                      valueKey: const Key('bond_dreamfire_stock_badge'),
                      label: '梦火库存（未自动解锁）',
                      value: overview.dreamfireStock.isPresent
                          ? '${ShebaFormatters.formatInt(overview.dreamfireStock.valueOrNull!)} 枚'
                          : ShebaFormatters.missingLabel,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (_activeTab == _BondViewTab.formation)
            Expanded(
              child: _BondFormationWorkbench(
                controller: controller,
                overview: overview,
              ),
            )
          else ...[
            // 2. Filter & Search Bar
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final _BondListFilter f in _BondListFilter.values)
                  ChoiceChip(
                    key: Key('bond_filter_${f.name}'),
                    label: Text(f.label),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                SizedBox(
                  width: widget.availableWidth < 700 ? 200 : 240,
                  child: TextField(
                    key: const Key('bond_search_field'),
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索从者名或 ID',
                      prefixIcon: Icon(Icons.search, size: 18),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('bond_toggle_advisory_button'),
                  onPressed: () =>
                      setState(() => _showAdvisory = !_showAdvisory),
                  icon: Icon(
                    _showAdvisory
                        ? Icons.expand_less_outlined
                        : Icons.local_fire_department_outlined,
                    size: 16,
                  ),
                  label: Text(_showAdvisory ? '收起梦火建议' : '查看梦火建议（不计入预算）'),
                ),
              ],
            ),

            // 3. Strictly Separated Read-Only Dreamfire Advisory Panel
            if (_showAdvisory && advisory != null) ...[
              const SizedBox(height: 12),
              ShebaSurfacePanel(
                key: const Key('bond_dreamfire_advisory_panel'),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '梦火建议（不计入正式预算）',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: colors.warning,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        Text(
                          '编号 ${advisory.recommendationId} · 仅作参考，新快照确认上限提升后方计入正式预算',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.dim),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (advisory.suggestions.isEmpty)
                      Text(
                        '当前没有已满级或临近 Lv.10–14 上限的梦火候选。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.dim),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final DreamfireSuggestionEntry item
                              in advisory.suggestions)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '• ${item.name}（Lv.${item.fromUnlockedRank} → 假想 Lv.${item.toSuggestedRank}，需 ${item.dreamfiresNeeded} 梦火，解锁后新增 ${item.potentialQuartzIfUnlocked} 石潜力）',
                                key: Key(
                                  'bond_advisory_item_${item.svtId.value}',
                                ),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            // 4. Virtualized Shared-Bond Servant List
            Expanded(
              child: ShebaSurfacePanel(
                padding: const EdgeInsets.all(12),
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          '当前筛选条件下无从者记录。',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.dim),
                        ),
                      )
                    : ListView.separated(
                        key: const Key('bond_servant_list'),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: colors.edge),
                        itemBuilder: (BuildContext context, int index) {
                          final ResolvedServantBond item = filtered[index];
                          return _BondServantRow(item: item);
                        },
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// P3.02 Desktop TeamTemplate, Servant Policy, CE Multiset Diagnostics &
/// Pareto-Undominated CandidateSegment Preview Workbench.
final class _BondFormationWorkbench extends StatelessWidget {
  const _BondFormationWorkbench({
    required this.controller,
    required this.overview,
  });

  final WorkspaceController controller;
  final BondAccountOverview overview;

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final BondTemplateState state = controller.activeBondTemplateState;
    final TeamTemplate template = state.template;
    final BondPlanningPolicy policy = state.policy;
    final CandidateGenerationResult? candidateResult =
        controller.activeBondCandidateResult;
    final Map<DecimalId, CeRuleSpec> ceRules = controller.activeBondCeRules;
    final Map<DecimalId, BondCraftEssenceStockInput> ceStockById =
        controller.activeBondCeStockById;

    final Map<DecimalId, String> servantNames = <DecimalId, String>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s.name,
    };

    final List<CeRuleSpec> sortedCeRules = ceRules.values.toList()
      ..sort((CeRuleSpec a, CeRuleSpec b) => a.ceId.compareTo(b.ceId));

    final List<FormationValidationIssue> errors =
        candidateResult?.templateValidation.errors ??
        const <FormationValidationIssue>[];
    final List<CandidateSegment> candidates =
        candidateResult?.candidates ?? const <CandidateSegment>[];
    final bool candidateTruncated = candidateResult?.truncated == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (candidateTruncated) ...[
          ShebaSurfacePanel(
            key: const Key('bond_candidate_truncated_notice'),
            padding: const EdgeInsets.all(12),
            child: Text(
              '编队候选达到显式资源上限（${candidateResult?.truncationReason ?? 'resource_limit'}），当前只列出部分可行候选，不表示已证明最优或不可行。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 8),
        ],
        // Pinned Explicit Hard-Constraint & Policy Conflict Banner (zero silent override)
        if (errors.isNotEmpty) ...[
          Container(
            key: const Key('bond_formation_conflicts_banner'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.danger, width: 1.5),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 108),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '检测到 ${errors.length} 项编队与策略硬约束冲突（已停止生成候选）',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: colors.danger,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (int i = 0; i < errors.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          '• [${errors[i].code}] ${errors[i].summary}',
                          key: Key('bond_conflict_item_${errors[i].code}_$i'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.danger),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Expanded(
          child: ListView(
            key: const Key('bond_formation_view'),
            children: [
              // 1. Template Controls & COST / Switch-Tolerance Summary
              ShebaSurfacePanel(
                key: const Key('bond_template_controls_panel'),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '编队模板 · ${template.name}',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        _TagChip(
                          label: '版本 r${template.revision}',
                          color: colors.accentText,
                          borderColor: colors.edge,
                        ),
                        for (final item in state.templates)
                          ChoiceChip(
                            key: Key('bond_template_select_${item.templateId}'),
                            label: Text(item.name),
                            selected: item.templateId == template.templateId,
                            onSelected: (_) => controller.setActiveBondTemplate(
                              item.templateId,
                            ),
                          ),
                        OutlinedButton(
                          key: const Key('bond_template_add_button'),
                          onPressed: () =>
                              controller.duplicateActiveBondTemplate(),
                          child: const Text('复制模板'),
                        ),
                        if (candidateResult != null)
                          _TagChip(
                            label:
                                '锁定 COST ${candidateResult.templateValidation.totalCost}/${candidateResult.templateValidation.maxPartyCost}',
                            color: candidateResult.templateValidation.isValid
                                ? colors.ink
                                : colors.danger,
                            borderColor: colors.edge,
                          ),
                        OutlinedButton(
                          key: const Key('bond_template_reset_button'),
                          onPressed: controller.resetBondTemplateState,
                          child: const Text('重置模板'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '队伍 COST 上限：',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.dim),
                        ),
                        for (final int cap in const <int>[44, 80, 112, 114])
                          ChoiceChip(
                            key: Key('bond_cost_cap_$cap'),
                            label: Text('$cap'),
                            selected: template.maxPartyCost == cap,
                            onSelected: (_) =>
                                controller.updateBondTemplateMaxCost(cap),
                          ),
                        const SizedBox(width: 8),
                        Text(
                          '基础羁绊：',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.dim),
                        ),
                        for (final int baseBond in const <int>[915, 1318, 1800])
                          ChoiceChip(
                            key: Key('bond_base_bond_$baseBond'),
                            label: Text('$baseBond'),
                            selected: state.previewBaseBond == baseBond,
                            onSelected: (_) => controller
                                .updateBondPreviewQuest(baseBond: baseBond),
                          ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          key: const Key('bond_template_approved_chip'),
                          label: Text(template.approved ? '模板已认可' : '认可此模板'),
                          selected: template.approved,
                          onSelected: (approved) =>
                              controller.setBondTemplateApproved(approved),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '降换队损失容差：',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.dim),
                        ),
                        for (final double tol in const <double>[
                          0.0,
                          0.01,
                          0.03,
                        ])
                          ChoiceChip(
                            key: Key('bond_switch_tol_${(tol * 100).round()}'),
                            label: Text('${(tol * 100).round()}%'),
                            selected:
                                (policy.switchLossTolerance - tol).abs() < 1e-6,
                            onSelected: (_) =>
                                controller.updateBondSwitchLossTolerance(tol),
                          ),
                      ],
                    ),
                    if (controller
                        .activeEventDropResolution
                        .eligibleQuestProfiles
                        .isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Divider(height: 1, color: colors.edge),
                      const SizedBox(height: 8),
                      Text(
                        '关卡模板许可',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '勾选表示该关卡可使用此已认可模板；重叠时间窗由求解器联合比较所有合法组合。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      for (final quest
                          in controller
                              .activeEventDropResolution
                              .eligibleQuestProfiles) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${quest.questName}（${quest.questId.value}）',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            for (final item in state.templates)
                              Builder(
                                builder: (context) {
                                  final rawAllowed =
                                      controller
                                          .activeEventScopeState
                                          .approvedTemplatesByQuestId[quest
                                          .questId];
                                  final explicit = rawAllowed != null;
                                  final selected =
                                      item.approved &&
                                      (explicit
                                          ? rawAllowed.contains(item.templateId) ||
                                                rawAllowed.contains(
                                                  '${item.templateId}@${item.revision}',
                                                )
                                          : true);
                                  return FilterChip(
                                    key: Key(
                                      'quest_template_${quest.questId.value}_${item.templateId}',
                                    ),
                                    label: Text(item.name),
                                    selected: selected,
                                    onSelected: item.approved ? (_) {
                                      final next = <String>{
                                        for (final candidate in state.templates)
                                          if (candidate.approved &&
                                              (explicit
                                                  ? rawAllowed.contains(
                                                        candidate.templateId,
                                                      ) ||
                                                        rawAllowed.contains(
                                                          '${candidate.templateId}@${candidate.revision}',
                                                        )
                                                  : true))
                                            candidate.templateId,
                                      };
                                      if (next.contains(item.templateId)) {
                                        next.remove(item.templateId);
                                      } else {
                                        next.add(item.templateId);
                                      }
                                      controller.setQuestApprovedTemplates(
                                        quest.questId,
                                        next,
                                      );
                                    } : null,
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // 2. 6-Slot Ordered TeamTemplate Editor
              ShebaSurfacePanel(
                key: const Key('bond_template_slots_panel'),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '6 槽位顺序编队（锁定前排/换人锚点、可调羁绊位与明确留空）',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    for (int i = 0; i < template.slots.length; i++)
                      _SlotEditorRow(
                        slot: template.slots[i],
                        servants: overview.servants,
                        ceRules: sortedCeRules,
                        ceStockById: ceStockById,
                        onChanged: (TeamSlotSpec updated) =>
                            controller.updateBondTemplateSlot(i, updated),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // 3. Servant Policy Toggles (required / preferred / excluded — no silent override)
              ShebaSurfacePanel(
                key: const Key('bond_policy_panel'),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '从者策略（指定参战 / 优先 / 排除）',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    for (final ResolvedServantBond s in overview.servants)
                      Padding(
                        key: Key('bond_policy_row_${s.svtId.value}'),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 150,
                              child: Text(
                                '${s.name} (Lv.${s.rank.valueOrNull ?? '?'})',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            FilterChip(
                              key: Key('bond_policy_req_${s.svtId.value}'),
                              label: const Text('指定'),
                              selected: policy.requiredServants.contains(
                                s.svtId,
                              ),
                              onSelected: (_) =>
                                  controller.toggleBondServantRequired(s.svtId),
                            ),
                            FilterChip(
                              key: Key('bond_policy_pref_${s.svtId.value}'),
                              label: const Text('优先'),
                              selected: policy.preferredServants.contains(
                                s.svtId,
                              ),
                              onSelected: (_) => controller
                                  .toggleBondServantPreferred(s.svtId),
                            ),
                            FilterChip(
                              key: Key('bond_policy_excl_${s.svtId.value}'),
                              label: const Text('排除'),
                              selected: policy.excludedServants.contains(
                                s.svtId,
                              ),
                              onSelected: (_) =>
                                  controller.toggleBondServantExcluded(s.svtId),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // 4. Pareto-Undominated CandidateSegment Preview
              ShebaSurfacePanel(
                key: const Key('bond_candidate_list'),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pareto 非支配候选段（${candidates.length} 套）',
                      key: const Key('bond_candidate_count_header'),
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    if (errors.isNotEmpty)
                      Text(
                        '存在硬约束冲突，解除上方冲突后将自动刷新候选段。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.danger),
                      )
                    else if (candidates.isEmpty)
                      Text(
                        '当前 COST 或槽位条件下暂无可行候选段。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.dim),
                      )
                    else
                      for (int idx = 0; idx < candidates.length; idx++)
                        _CandidateSegmentCard(
                          index: idx,
                          segment: candidates[idx],
                          template: template,
                          servantNames: servantNames,
                          ceRules: ceRules,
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

final class _SlotEditorRow extends StatelessWidget {
  const _SlotEditorRow({
    required this.slot,
    required this.servants,
    required this.ceRules,
    required this.ceStockById,
    required this.onChanged,
  });

  final TeamSlotSpec slot;
  final List<ResolvedServantBond> servants;
  final List<CeRuleSpec> ceRules;
  final Map<DecimalId, BondCraftEssenceStockInput> ceStockById;
  final ValueChanged<TeamSlotSpec> onChanged;

  void _handleRoleChange(SlotRole nextRole) {
    switch (nextRole) {
      case SlotRole.explicitEmpty:
        onChanged(
          TeamSlotSpec(
            slotIndex: slot.slotIndex,
            role: SlotRole.explicitEmpty,
            lockServant: true,
            lockCe: false,
          ),
        );
        break;
      case SlotRole.support:
        onChanged(
          TeamSlotSpec(
            slotIndex: slot.slotIndex,
            role: SlotRole.support,
            lockServant: false,
            lockCe: false,
            ceId: slot.ceId,
            ceMlb: slot.ceMlb,
          ),
        );
        break;
      case SlotRole.adjustableBond:
        onChanged(
          TeamSlotSpec(
            slotIndex: slot.slotIndex,
            role: SlotRole.adjustableBond,
            lockServant: false,
            lockCe: slot.lockCe,
            ceId: slot.ceId,
            ceMlb: slot.ceMlb,
          ),
        );
        break;
      case SlotRole.fixedOwned:
        onChanged(
          TeamSlotSpec(
            slotIndex: slot.slotIndex,
            role: SlotRole.fixedOwned,
            lockServant: true,
            lockCe: slot.lockCe,
            isOrderChangeAnchor: slot.isOrderChangeAnchor,
            servantId: slot.servantId,
            ceId: slot.ceId,
            ceMlb: slot.ceMlb,
          ),
        );
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final int idx = slot.slotIndex;
    final bool validServantInList =
        slot.servantId == null ||
        servants.any((ResolvedServantBond s) => s.svtId == slot.servantId);
    final bool validCeInList =
        slot.ceId == null || ceRules.any((CeRuleSpec c) => c.ceId == slot.ceId);

    return Container(
      key: Key('bond_slot_card_$idx'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 56,
            child: Text(
              '第 ${idx + 1} 位',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          SizedBox(
            width: 124,
            child: DropdownButton<SlotRole>(
              key: Key('bond_slot_role_$idx'),
              value: slot.role,
              isExpanded: true,
              isDense: true,
              underline: const SizedBox.shrink(),
              items: <DropdownMenuItem<SlotRole>>[
                for (final SlotRole r in SlotRole.values)
                  DropdownMenuItem<SlotRole>(
                    value: r,
                    child: Text(r.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (SlotRole? next) {
                if (next != null) _handleRoleChange(next);
              },
            ),
          ),
          if (slot.role == SlotRole.fixedOwned) ...[
            SizedBox(
              width: 170,
              child: DropdownButton<DecimalId?>(
                key: Key('bond_slot_servant_$idx'),
                value: validServantInList ? slot.servantId : null,
                isExpanded: true,
                isDense: true,
                underline: const SizedBox.shrink(),
                items: <DropdownMenuItem<DecimalId?>>[
                  const DropdownMenuItem<DecimalId?>(
                    value: null,
                    child: Text('预留战斗位', overflow: TextOverflow.ellipsis),
                  ),
                  for (final ResolvedServantBond s in servants)
                    DropdownMenuItem<DecimalId?>(
                      value: s.svtId,
                      child: Text(
                        '${s.name} (C${s.cost})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (DecimalId? id) => onChanged(
                  slot.copyWith(
                    servantId: id,
                    clearServantId: id == null,
                    lockServant: true,
                  ),
                ),
              ),
            ),
            FilterChip(
              key: Key('bond_slot_anchor_$idx'),
              label: const Text('换人锚点'),
              selected: slot.isOrderChangeAnchor,
              onSelected: (bool v) => onChanged(
                slot.copyWith(isOrderChangeAnchor: v, lockServant: true),
              ),
            ),
          ],
          if (slot.role != SlotRole.explicitEmpty && ceRules.isNotEmpty) ...[
            SizedBox(
              width: 185,
              child: DropdownButton<DecimalId?>(
                key: Key('bond_slot_ce_$idx'),
                value: validCeInList ? slot.ceId : null,
                isExpanded: true,
                isDense: true,
                underline: const SizedBox.shrink(),
                items: <DropdownMenuItem<DecimalId?>>[
                  const DropdownMenuItem<DecimalId?>(
                    value: null,
                    child: Text('不指定礼装', overflow: TextOverflow.ellipsis),
                  ),
                  for (final CeRuleSpec rule in ceRules)
                    DropdownMenuItem<DecimalId?>(
                      value: rule.ceId,
                      child: Text(
                        '${rule.name} (${ceStockById[rule.ceId]?.mlbCount ?? 0}满/${ceStockById[rule.ceId]?.nonMlbCount ?? 0}未)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (DecimalId? id) => onChanged(
                  slot.copyWith(
                    ceId: id,
                    clearCeId: id == null,
                    lockCe: id != null && slot.role != SlotRole.support,
                  ),
                ),
              ),
            ),
            if (slot.ceId != null)
              FilterChip(
                key: Key('bond_slot_ce_mlb_$idx'),
                label: const Text('满破'),
                selected: slot.ceMlb,
                onSelected: (bool v) => onChanged(slot.copyWith(ceMlb: v)),
              ),
            if (slot.ceId != null && slot.role != SlotRole.support)
              FilterChip(
                key: Key('bond_slot_ce_lock_$idx'),
                label: const Text('锁定礼装'),
                selected: slot.lockCe,
                onSelected: (bool v) => onChanged(slot.copyWith(lockCe: v)),
              ),
          ],
        ],
      ),
    );
  }
}

final class _CandidateSegmentCard extends StatelessWidget {
  const _CandidateSegmentCard({
    required this.index,
    required this.segment,
    required this.template,
    required this.servantNames,
    required this.ceRules,
  });

  final int index;
  final CandidateSegment segment;
  final TeamTemplate template;
  final Map<DecimalId, String> servantNames;
  final Map<DecimalId, CeRuleSpec> ceRules;

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final List<String> slotLabels = <String>[];
    for (int i = 0; i < segment.members.length; i++) {
      final DecimalId? svtId = segment.members[i];
      final SlotRole role = i < template.slots.length
          ? template.slots[i].role
          : SlotRole.adjustableBond;
      if (role == SlotRole.support) {
        slotLabels.add('${i + 1}:助战');
      } else if (role == SlotRole.explicitEmpty) {
        slotLabels.add('${i + 1}:明确留空');
      } else if (svtId == null) {
        slotLabels.add('${i + 1}:预留');
      } else {
        slotLabels.add('${i + 1}:${servantNames[svtId] ?? svtId.value}');
      }
    }

    final List<String> ceLabels = <String>[
      for (final CePlacement c in segment.ceInstances)
        '位${c.slotIndex + 1}:${ceRules[c.ceId]?.name ?? c.ceId.value}(${c.isMlb ? '满破' : '未满破'}${c.isSupport ? '/助战' : ''})',
    ];

    return Container(
      key: Key('bond_candidate_card_$index'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                '候选 #${index + 1}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.accentText,
                ),
              ),
              Text(
                'COST ${segment.cost}',
                style: ShebaTypography.numeric(colors, fontSize: 12),
              ),
              Text(
                '有效羁绊 +${ShebaFormatters.formatInt(segment.totalEffectiveBondPerRun)}/场',
                style: ShebaTypography.numeric(colors, fontSize: 12),
              ),
              if (segment.materialProfile.eventDropBonusPerStack > 0)
                Text(
                  '掉落 +${segment.materialProfile.eventDropBonusPerStack}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.accentText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              Text(
                '边界羁绊石 +${segment.projectedQuartzAtBoundary} 石',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.accentText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            slotLabels.join(' · '),
            key: Key('bond_candidate_members_$index'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (ceLabels.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '礼装：${ceLabels.join(' / ')}',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.dim),
            ),
          ],
          const SizedBox(height: 2),
          Text(
            '下一边界：${segment.nextBoundary.description}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.dim),
          ),
        ],
      ),
    );
  }
}

final class _BondServantRow extends StatelessWidget {
  const _BondServantRow({required this.item});

  final ResolvedServantBond item;

  String _formatRewardSummary(ProjectedBondRewardEvent ev) {
    final List<String> parts = <String>[];
    if (ev.freeStone > 0) parts.add('+${ev.freeStone} 石');
    if (ev.goldApples > 0) parts.add('+${ev.goldApples} 金苹果');
    if (ev.silverApples > 0) parts.add('+${ev.silverApples} 银苹果');
    if (ev.bronzeApples > 0) parts.add('+${ev.bronzeApples} 铜苹果');
    if (ev.servantCoins > 0) parts.add('+${ev.servantCoins} 币');
    return '下一门槛 Lv.${ev.targetRank}（${parts.join(' / ')}）· 还差 ${ShebaFormatters.formatInt(ev.remainingPoints)} 点';
  }

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final String rankText = item.rank.isPresent
        ? 'Lv.${item.rank.valueOrNull}'
        : ShebaFormatters.missingLabel;
    final String capText = item.unlockedMaxRank.isPresent
        ? '上限 Lv.${item.unlockedMaxRank.valueOrNull}'
        : '上限 ${ShebaFormatters.missingLabel}';
    final String pointsText = item.points.isPresent
        ? '${ShebaFormatters.formatInt(item.points.valueOrNull!)} 点'
        : ShebaFormatters.missingLabel;

    final ProjectedBondRewardEvent? nextReward = item.nextUnlockedReward;

    return Padding(
      key: Key('bond_servant_row_${item.svtId.value}'),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                item.name,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                '${item.rarity}★ · ID ${item.svtId.value}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.dim),
              ),
              _TagChip(
                label: '$rankText / $capText',
                color: item.isCapped
                    ? colors.warning
                    : item.hasMissingData
                    ? colors.danger
                    : colors.accentText,
                borderColor: colors.edge,
              ),
              if (item.instanceCount > 1)
                _TagChip(
                  label: '共享羁绊（${item.instanceCount} 实例）',
                  color: colors.dim,
                  borderColor: colors.edge,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                '点数：$pointsText',
                style: ShebaTypography.numeric(colors, fontSize: 12),
              ),
              if (item.exclusionReason != null)
                Text(
                  item.exclusionReason!,
                  key: Key('bond_servant_exclusion_${item.svtId.value}'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: item.hasMissingData ? colors.danger : colors.warning,
                  ),
                )
              else if (nextReward != null)
                Text(
                  _formatRewardSummary(nextReward),
                  key: Key('bond_servant_next_${item.svtId.value}'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.ink),
                ),
              if (item.remainingUnlockedQuartz > 0)
                Text(
                  '已解锁剩余 ${item.remainingUnlockedQuartz} 石',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.accentText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _MetricReadout extends StatelessWidget {
  const _MetricReadout({
    required this.label,
    required this.value,
    this.valueKey,
    this.accent = false,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.dim),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          key: valueKey,
          style: ShebaTypography.numeric(
            colors,
            fontSize: accent ? 17 : 14,
            fontWeight: FontWeight.w700,
          ).copyWith(color: accent ? colors.accentText : colors.ink),
        ),
      ],
    );
  }
}

final class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.label,
    required this.color,
    required this.borderColor,
  });

  final String label;
  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
