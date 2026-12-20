// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../../shell/workspace_models.dart';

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
  _BondListFilter _filter = _BondListFilter.all;
  bool _showAdvisory = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ResolvedServantBond> _filteredServants(BondAccountOverview overview) {
    final String query = _searchController.text.trim().toLowerCase();
    return overview.servants.where((ResolvedServantBond s) {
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
    }).toList(growable: false);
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
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.dim,
                        ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('bond_go_accounts_button'),
                    onPressed: () => controller.selectRoute(ShellRoute.accounts),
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
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.dim,
                        ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => controller.selectRoute(ShellRoute.accounts),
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
                onPressed: () => setState(() => _showAdvisory = !_showAdvisory),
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
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: colors.warning,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      Text(
                        '编号 ${advisory.recommendationId} · 仅作参考，新快照确认上限提升后方计入正式预算',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.dim,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (advisory.suggestions.isEmpty)
                    Text(
                      '当前没有已满级或临近 Lv.10–14 上限的梦火候选。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.dim,
                          ),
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
                              key: Key('bond_advisory_item_${item.svtId.value}'),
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
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.dim,
                            ),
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
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              Text(
                '${item.rarity}★ · ID ${item.svtId.value}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.dim,
                    ),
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
                        color: item.hasMissingData
                            ? colors.danger
                            : colors.warning,
                      ),
                )
              else if (nextReward != null)
                Text(
                  _formatRewardSummary(nextReward),
                  key: Key('bond_servant_next_${item.svtId.value}'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.ink,
                      ),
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
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.dim,
              ),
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
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
