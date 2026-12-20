// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import '../../shell/workspace_models.dart';
import 'quartz_plan_state.dart';
import 'quartz_snapshot_mapper.dart';
import 'summon_simulator_panel.dart';

enum _QuartzViewTab {
  ledger('攒石台账'),
  simulator('抽卡模拟');

  const _QuartzViewTab(this.label);
  final String label;
}

/// Desktop P3.03 Per-Banner Quartz Savings Ledger & Bidirectional Bond Linkage
/// Workspace (`ShellRoute.summon`, `召唤`).
///
/// Enforces:
/// - Strict integer currency separation (`免费圣晶石`, `付费圣晶石`, `呼符`, `圣晶片`).
/// - Server-time calendar rendering (`CN UTC+8 04:00`, `JP UTC+9 04:00`) independent
///   of host PC timezone.
/// - Four toggleable evidence layers (`已到账快照`, `已确认日程`, `条件达成`, `个人假设`).
/// - CN confirmed schedule vs JP-derived Future Sight (`未来视预测`) column
///   separation, and JP known/manual schedule clarity.
/// - Chronological multi-banner deduction & explicit user-confirmed reverse
///   bond shortfall linkage.
final class QuartzLedgerView extends StatefulWidget {
  const QuartzLedgerView({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<QuartzLedgerView> createState() => _QuartzLedgerViewState();
}

final class _QuartzLedgerViewState extends State<QuartzLedgerView> {
  _QuartzViewTab _activeTab = _QuartzViewTab.ledger;

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final WorkspaceController controller = widget.controller;
    final account = controller.activeAccount;
    final QuartzSnapshotBaseline? baseline = controller.activeQuartzBaseline;
    final BannerTimelineResult? timeline = controller.activeQuartzTimeline;
    final QuartzPlanState planState = controller.activeQuartzPlanState;
    final BondQuartzTargetRequest? pendingRequest =
        controller.pendingBondTargetRequest;
    final List<ProjectedBondRewardEvent> pendingCandidates =
        controller.pendingReverseBondCandidates;

    if (account == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ShebaSurfacePanel(
              key: const Key('quartz_empty_account_state'),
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
                    '请先在账号档案中登记并导入本地快照，以核算分币种圣晶石余额与逐池攒石预算。',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: colors.dim),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('quartz_go_accounts_button'),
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

    if (baseline == null || timeline == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ShebaSurfacePanel(
              key: const Key('quartz_empty_snapshot_state'),
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '召唤与攒石台账 · ${account.alias}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '当前账号尚未导入包含货币余额的本地快照。',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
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

    final List<BannerSettlement> confirmedSettlements = timeline.settlements
        .where((BannerSettlement s) => !s.banner.isFutureSightForecast)
        .toList(growable: false);
    final List<BannerSettlement> futureSightSettlements = timeline.settlements
        .where((BannerSettlement s) => s.banner.isFutureSightForecast)
        .toList(growable: false);

    return Padding(
      key: const Key('quartz_ledger_view'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Snapshot-Anchored Integer Currency Inventory Bar
          ShebaSurfacePanel(
            key: const Key('quartz_inventory_bar'),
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
                      '逐池攒石台账 · ${account.alias}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    _QuartzChip(
                      label:
                          '${account.region.displayName} ${RegionCalendar.timezoneLabel(account.region)} 04:00 切日',
                      color: colors.accentText,
                      borderColor: colors.edge,
                    ),
                    _QuartzChip(
                      label:
                          '快照 ${RegionCalendar.formatServerDateTime(account.region, baseline.snapshotAtUtc)}',
                      color: colors.dim,
                      borderColor: colors.edge,
                    ),
                    _QuartzChip(
                      label: '计划修订 r${planState.revision}',
                      color: colors.dim,
                      borderColor: colors.edge,
                    ),
                    for (final _QuartzViewTab tab in _QuartzViewTab.values)
                      ChoiceChip(
                        key: Key('quartz_tab_${tab.name}'),
                        label: Text(tab.label),
                        selected: _activeTab == tab,
                        onSelected: (_) => setState(() => _activeTab = tab),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    _CurrencyReadout(
                      valueKey: const Key('quartz_free_stone_readout'),
                      label: '免费圣晶石（快照）',
                      value: baseline.freeStonePresence.isPresent
                          ? '${ShebaFormatters.formatInt(baseline.inventory.freeStone)} 石'
                          : ShebaFormatters.missingLabel,
                      accent: true,
                    ),
                    _CurrencyReadout(
                      valueKey: const Key('quartz_paid_stone_readout'),
                      label: '付费圣晶石（快照）',
                      value: baseline.paidStonePresence.isPresent
                          ? '${ShebaFormatters.formatInt(baseline.inventory.paidStone)} 石'
                          : ShebaFormatters.missingLabel,
                    ),
                    _CurrencyReadout(
                      valueKey: const Key('quartz_ticket_readout'),
                      label: '呼符（快照）',
                      value: baseline.ticketPresence.isPresent
                          ? '${ShebaFormatters.formatInt(baseline.inventory.summonTicket)} 枚'
                          : ShebaFormatters.missingLabel,
                    ),
                    _CurrencyReadout(
                      valueKey: const Key('quartz_fragment_readout'),
                      label: '圣晶片（可整兑）',
                      value: baseline.fragmentPresence.isPresent
                          ? '${ShebaFormatters.formatInt(baseline.inventory.saintQuartzFragments)}（兑 ${baseline.inventory.exchangeableFragmentStone} 石）'
                          : ShebaFormatters.missingLabel,
                    ),
                    _CurrencyReadout(
                      valueKey: const Key('quartz_ending_free_readout'),
                      label: '末池后结余（免费石 / 呼符）',
                      value:
                          '${ShebaFormatters.formatInt(timeline.endingFreeStone)} 石 / ${ShebaFormatters.formatInt(timeline.endingTickets)} 符',
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          if (_activeTab == _QuartzViewTab.simulator)
            Expanded(
              child: SummonSimulatorPanel(
                controller: controller,
                timeline: timeline,
              ),
            )
          else ...[
          // 2. Four Evidence Layer Toggles + Add Actions
          Wrap(
            key: const Key('quartz_layer_toggles_bar'),
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const FilterChip(
                key: Key('quartz_toggle_snapshot'),
                label: Text('已到账快照'),
                selected: true,
                onSelected: null,
              ),
              FilterChip(
                key: const Key('quartz_toggle_confirmed'),
                label: const Text('已确认日程'),
                selected: planState.toggles.includeConfirmedSchedule,
                onSelected: (bool v) => controller.updateQuartzLayerToggles(
                  planState.toggles.copyWith(includeConfirmedSchedule: v),
                ),
              ),
              FilterChip(
                key: const Key('quartz_toggle_conditional'),
                label: const Text('条件达成（羁绊/活动）'),
                selected: planState.toggles.includeConditionalBondOrEvent,
                onSelected: (bool v) => controller.updateQuartzLayerToggles(
                  planState.toggles.copyWith(includeConditionalBondOrEvent: v),
                ),
              ),
              FilterChip(
                key: const Key('quartz_toggle_personal'),
                label: const Text('个人假设'),
                selected: planState.toggles.includePersonalAssumption,
                onSelected: (bool v) => controller.updateQuartzLayerToggles(
                  planState.toggles.copyWith(includePersonalAssumption: v),
                ),
              ),
              FilterChip(
                key: const Key('quartz_toggle_recurring'),
                label: const Text('展开常规登录/周常/月常'),
                selected: planState.includeRecurringSchedule,
                onSelected: controller.setQuartzIncludeRecurring,
              ),
              FilledButton.icon(
                key: const Key('quartz_add_banner_button'),
                onPressed: () => _showAddBannerDialog(
                  context: context,
                  region: account.region,
                  snapshotAtUtc: baseline.snapshotAtUtc,
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('添加卡池预算'),
              ),
              OutlinedButton.icon(
                key: const Key('quartz_add_entry_button'),
                onPressed: () => _showAddEntryDialog(
                  context: context,
                  accountKey: account.accountKey,
                  region: account.region,
                  snapshotAtUtc: baseline.snapshotAtUtc,
                  revision: planState.revision,
                ),
                icon: const Icon(Icons.playlist_add_outlined, size: 16),
                label: const Text('添加日程/假设收入'),
              ),
            ],
          ),

          // 3. Pending Reverse Bond Plan Explicit Adoption Prompt
          if (pendingRequest != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('quartz_pending_bond_adoption_banner'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.accentText, width: 1.5),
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
                        '反向羁绊补缺方案待确认 · 目标池 ${pendingRequest.bannerId}（缺口 ${pendingRequest.targetQuartzShortfall} 石）',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: colors.accentText,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      Text(
                        '截止 ${RegionCalendar.formatServerDateTime(account.region, pendingRequest.deadlineUtc)}',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: colors.dim),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (pendingCandidates.isEmpty)
                    Text(
                      '当前已解锁羁绊上限内暂无未计入的可领羁绊石候选。',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: colors.dim),
                    )
                  else
                    Text(
                      '可采纳 ${pendingCandidates.length} 项已确认解锁羁绊门槛，共 +${pendingCandidates.fold<int>(0, (s, e) => s + e.freeStone)} 石（采纳仅创建新计划版本，不改动快照期初余额）：${pendingCandidates.map((e) => '${e.rewardId}(+${e.freeStone})').join('、')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (pendingCandidates.isNotEmpty)
                        FilledButton(
                          key: const Key('quartz_confirm_adopt_bond_button'),
                          onPressed: () => controller.adoptPendingBondPlan(
                            userConfirmed: true,
                          ),
                          child: const Text('确认采纳为新计划版本'),
                        ),
                      OutlinedButton(
                        key: const Key('quartz_cancel_adopt_bond_button'),
                        onPressed: controller.dismissPendingBondPlan,
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 10),

          // 4. Multi-Banner Chronological Timeline (CN Confirmed vs Future Sight / JP Known)
          Expanded(
            child: ListView(
              key: const Key('quartz_banner_timeline_list'),
              children: [
                if (timeline.settlements.isEmpty)
                  ShebaSurfacePanel(
                    key: const Key('quartz_no_banners_panel'),
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      account.region == Region.cn
                          ? '尚未添加卡池预算。可添加「官方已确认」或「日服未来视预测」卡池，系统将按 UTC+8 04:00 切日逐池扣减结余。'
                          : '尚未添加卡池预算。日服仅排已知、常规或用户手填日程，系统将按 UTC+9 04:00 切日逐池扣减结余。',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: colors.dim),
                    ),
                  )
                else ...[
                  if (confirmedSettlements.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        account.region == Region.cn
                            ? '已确认与手填卡池日程（${confirmedSettlements.length}）'
                            : '日服已知与手填卡池日程（${confirmedSettlements.length}）',
                        key: const Key('quartz_confirmed_section_header'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    for (final BannerSettlement s in confirmedSettlements)
                      _BannerSettlementCard(
                        settlement: s,
                        region: account.region,
                        onReverseBond: s.freeStone.shortfall > 0
                            ? () => controller.requestReverseBondPlanForBanner(
                                  s.banner.bannerId,
                                )
                            : null,
                        onRemove: () =>
                            controller.removeQuartzBanner(s.banner.bannerId),
                      ),
                  ],
                  if (account.region == Region.cn &&
                      futureSightSettlements.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '日服未来视预测卡池（${futureSightSettlements.length} · 仅作排期预测）',
                        key: const Key('quartz_future_sight_section_header'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: colors.warning,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    for (final BannerSettlement s in futureSightSettlements)
                      _BannerSettlementCard(
                        settlement: s,
                        region: account.region,
                        onReverseBond: s.freeStone.shortfall > 0
                            ? () => controller.requestReverseBondPlanForBanner(
                                  s.banner.bannerId,
                                )
                            : null,
                        onRemove: () =>
                            controller.removeQuartzBanner(s.banner.bannerId),
                      ),
                  ],
                ],

                // 5. Ledger Entries & Bond Linkage Audit Panel
                if (timeline.ledger.entries.isNotEmpty ||
                    timeline.ledger.suppressedDuplicates.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ShebaSurfacePanel(
                    key: const Key('quartz_ledger_audit_panel'),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '账本明细与羁绊联动状态（${timeline.ledger.entries.length} 条 · 已去重 ${timeline.ledger.suppressedDuplicates.length} 条）',
                          style:
                              Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                        const SizedBox(height: 6),
                        for (final LedgerEntry e in timeline.ledger.entries)
                          Padding(
                            key: Key('quartz_ledger_entry_${e.sourceKey}'),
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  RegionCalendar.formatServerDateTime(
                                    account.region,
                                    e.availableAtUtc,
                                  ),
                                  style: ShebaTypography.numeric(
                                    colors,
                                    fontSize: 11,
                                  ),
                                ),
                                Text(
                                  '${e.label} (+${e.quantity} ${e.currency.label})',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                _QuartzChip(
                                  label: e.evidenceLayer.label,
                                  color: colors.dim,
                                  borderColor: colors.edge,
                                ),
                                _QuartzChip(
                                  label: e.status.label,
                                  color: e.status ==
                                          LedgerEntryStatus.invalidatedBySnapshot
                                      ? colors.danger
                                      : e.status ==
                                              LedgerEntryStatus.potentialOnly
                                          ? colors.warning
                                          : colors.accentText,
                                  borderColor: colors.edge,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          ],
        ],
      ),
    );
  }

  Future<void> _showAddBannerDialog({
    required BuildContext context,
    required Region region,
    required DateTime snapshotAtUtc,
  }) async {
    final WorkspaceController controller = widget.controller;
    final TextEditingController nameCtrl = TextEditingController();
    final TextEditingController daysCtrl = TextEditingController(text: '14');
    final TextEditingController freeCtrl = TextEditingController(text: '60');
    final TextEditingController paidCtrl = TextEditingController(text: '0');
    final TextEditingController ticketCtrl = TextEditingController(text: '0');
    bool paidOnly = false;
    ScheduleDateSource dateSource = ScheduleDateSource.confirmedOfficial;

    try {
      final BannerBudgetPlan? created = await showDialog<BannerBudgetPlan>(
        context: context,
        builder: (BuildContext dialogContext) {
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setDlgState) {
              return AlertDialog(
                key: const Key('quartz_add_banner_dialog'),
                title: const Text('添加卡池预算'),
                content: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          key: const Key('quartz_banner_name_field'),
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                            labelText: '卡池名称',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('quartz_banner_days_field'),
                          controller: daysCtrl,
                          decoration: const InputDecoration(
                            labelText: '距快照天数（服务器日期）',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: paidOnly,
                          title: const Text('付费石限定（福袋，仅核验付费石）'),
                          onChanged: (bool? v) {
                            setDlgState(() {
                              paidOnly = v ?? false;
                              if (paidOnly) {
                                freeCtrl.text = '0';
                                ticketCtrl.text = '0';
                                if (paidCtrl.text == '0') {
                                  paidCtrl.text = '15';
                                }
                              }
                            });
                          },
                        ),
                        if (!paidOnly) ...[
                          TextField(
                            key: const Key('quartz_banner_free_field'),
                            controller: freeCtrl,
                            decoration: const InputDecoration(
                              labelText: '计划免费圣晶石',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('quartz_banner_ticket_field'),
                            controller: ticketCtrl,
                            decoration: const InputDecoration(
                              labelText: '计划呼符',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        TextField(
                          key: const Key('quartz_banner_paid_field'),
                          controller: paidCtrl,
                          decoration: const InputDecoration(
                            labelText: '计划付费圣晶石',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('官方已确认'),
                              selected: dateSource ==
                                  ScheduleDateSource.confirmedOfficial,
                              onSelected: (_) => setDlgState(
                                () => dateSource =
                                    ScheduleDateSource.confirmedOfficial,
                              ),
                            ),
                            if (region == Region.cn)
                              ChoiceChip(
                                label: const Text('日服未来视预测'),
                                selected: dateSource ==
                                    ScheduleDateSource.estimatedFromJp,
                                onSelected: (_) => setDlgState(
                                  () => dateSource =
                                      ScheduleDateSource.estimatedFromJp,
                                ),
                              ),
                            ChoiceChip(
                              label: const Text('手填日程'),
                              selected: dateSource ==
                                  ScheduleDateSource.manualUserPlan,
                              onSelected: (_) => setDlgState(
                                () => dateSource =
                                    ScheduleDateSource.manualUserPlan,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    key: const Key('quartz_banner_save_button'),
                    onPressed: () {
                      final String name = nameCtrl.text.trim();
                      if (name.isEmpty) return;
                      final int days =
                          (int.tryParse(daysCtrl.text.trim()) ?? 14)
                              .clamp(0, 1500);
                      final int freeSq = paidOnly
                          ? 0
                          : (int.tryParse(freeCtrl.text.trim()) ?? 0)
                              .clamp(0, 999999);
                      final int paidSq =
                          (int.tryParse(paidCtrl.text.trim()) ?? 0)
                              .clamp(0, 999999);
                      final int tickets = paidOnly
                          ? 0
                          : (int.tryParse(ticketCtrl.text.trim()) ?? 0)
                              .clamp(0, 999999);
                      Navigator.of(dialogContext).pop(
                        BannerBudgetPlan(
                          bannerId:
                              'banner_${DateTime.now().toUtc().microsecondsSinceEpoch}',
                          name: name,
                          region: region,
                          spendAtUtc: snapshotAtUtc.add(Duration(days: days)),
                          dateSource: dateSource,
                          plannedFreeStone: freeSq,
                          plannedPaidStone: paidSq,
                          plannedTickets: tickets,
                          paidOnly: paidOnly,
                        ),
                      );
                    },
                    child: const Text('保存'),
                  ),
                ],
              );
            },
          );
        },
      );
      if (created != null) {
        controller.upsertQuartzBanner(created);
      }
    } finally {
      nameCtrl.dispose();
      daysCtrl.dispose();
      freeCtrl.dispose();
      paidCtrl.dispose();
      ticketCtrl.dispose();
    }
  }

  Future<void> _showAddEntryDialog({
    required BuildContext context,
    required AccountKey accountKey,
    required Region region,
    required DateTime snapshotAtUtc,
    required int revision,
  }) async {
    final WorkspaceController controller = widget.controller;
    final TextEditingController labelCtrl = TextEditingController();
    final TextEditingController daysCtrl = TextEditingController(text: '7');
    final TextEditingController qtyCtrl = TextEditingController(text: '10');
    QuartzCurrency currency = QuartzCurrency.freeStone;
    LedgerEvidenceLayer layer = LedgerEvidenceLayer.confirmedSchedule;

    try {
      final LedgerEntry? created = await showDialog<LedgerEntry>(
        context: context,
        builder: (BuildContext dialogContext) {
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setDlgState) {
              return AlertDialog(
                key: const Key('quartz_add_entry_dialog'),
                title: const Text('添加日程 / 假设收入'),
                content: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: labelCtrl,
                          decoration: const InputDecoration(
                            labelText: '来源说明',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: daysCtrl,
                          decoration: const InputDecoration(
                            labelText: '距快照天数',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: qtyCtrl,
                          decoration: const InputDecoration(
                            labelText: '整数数量',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final QuartzCurrency c in const <QuartzCurrency>[
                              QuartzCurrency.freeStone,
                              QuartzCurrency.paidStone,
                              QuartzCurrency.summonTicket,
                            ])
                              ChoiceChip(
                                label: Text(c.label),
                                selected: currency == c,
                                onSelected: (_) =>
                                    setDlgState(() => currency = c),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final LedgerEvidenceLayer l
                                in const <LedgerEvidenceLayer>[
                              LedgerEvidenceLayer.confirmedSchedule,
                              LedgerEvidenceLayer.conditionalBondOrEvent,
                              LedgerEvidenceLayer.personalAssumption,
                            ])
                              ChoiceChip(
                                label: Text(l.label),
                                selected: layer == l,
                                onSelected: (_) =>
                                    setDlgState(() => layer = l),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () {
                      final String label = labelCtrl.text.trim();
                      if (label.isEmpty) return;
                      final int days =
                          (int.tryParse(daysCtrl.text.trim()) ?? 7)
                              .clamp(0, 1500);
                      final int qty =
                          (int.tryParse(qtyCtrl.text.trim()) ?? 0)
                              .clamp(0, 999999);
                      Navigator.of(dialogContext).pop(
                        LedgerEntry(
                          sourceKey:
                              '${region.code}/custom/${DateTime.now().toUtc().microsecondsSinceEpoch}',
                          availableAtUtc:
                              snapshotAtUtc.add(Duration(days: days)),
                          currency: currency,
                          quantity: qty,
                          evidenceLayer: layer,
                          status: LedgerEntryStatus.active,
                          accountKey: accountKey,
                          scenarioId: 'quartz_rev_$revision',
                          label: label,
                          dateSource: layer ==
                                  LedgerEvidenceLayer.personalAssumption
                              ? ScheduleDateSource.manualUserPlan
                              : ScheduleDateSource.confirmedOfficial,
                        ),
                      );
                    },
                    child: const Text('保存'),
                  ),
                ],
              );
            },
          );
        },
      );
      if (created != null) {
        controller.upsertQuartzCustomEntry(created);
      }
    } finally {
      labelCtrl.dispose();
      daysCtrl.dispose();
      qtyCtrl.dispose();
    }
  }
}

final class _BannerSettlementCard extends StatelessWidget {
  const _BannerSettlementCard({
    required this.settlement,
    required this.region,
    required this.onReverseBond,
    required this.onRemove,
  });

  final BannerSettlement settlement;
  final Region region;
  final VoidCallback? onReverseBond;
  final VoidCallback onRemove;

  String _formatLine(String title, BannerCurrencyLine line, String unit) =>
      '$title：期初 ${line.opening} + 新增 ${line.addedBeforeBanner} = 可用 ${line.available}$unit · 计划 ${line.plannedSpend} / 可执行 ${line.executableSpend} / 缺口 ${line.shortfall} / 结余 ${line.closing}$unit';

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final BannerBudgetPlan b = settlement.banner;

    return Container(
      key: Key('quartz_banner_card_${b.bannerId}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: settlement.hasAnyShortfall ? colors.warning : colors.edge,
        ),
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
                b.name,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              Text(
                RegionCalendar.formatServerDateTime(region, b.spendAtUtc),
                style: ShebaTypography.numeric(colors, fontSize: 12),
              ),
              _QuartzChip(
                key: b.isFutureSightForecast
                    ? Key('quartz_future_sight_badge_${b.bannerId}')
                    : null,
                label: b.dateSource.label,
                color: b.isFutureSightForecast
                    ? colors.warning
                    : colors.accentText,
                borderColor: colors.edge,
              ),
              if (b.paidOnly)
                _QuartzChip(
                  label: '付费石限定',
                  color: colors.danger,
                  borderColor: colors.danger,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _formatLine('免费石', settlement.freeStone, '石'),
            key: Key('quartz_banner_free_${b.bannerId}'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (b.paidOnly || settlement.paidStone.plannedSpend > 0)
            Text(
              _formatLine('付费石', settlement.paidStone, '石'),
              key: Key('quartz_banner_paid_${b.bannerId}'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (settlement.summonTicket.plannedSpend > 0 ||
              settlement.summonTicket.addedBeforeBanner > 0)
            Text(
              _formatLine('呼符', settlement.summonTicket, '枚'),
              key: Key('quartz_banner_ticket_${b.bannerId}'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 4),
          Text(
            '分层对比（免费石可用）：已确认 ${settlement.confirmedOnlyFreeStoneAvailable} · 含条件 ${settlement.withConditionalFreeStoneAvailable} · 含假设 ${settlement.withForecastFreeStoneAvailable}',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: colors.dim),
          ),
          if (settlement.invalidatedEntries.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '快照已过线作废（不重复计入）：${settlement.invalidatedEntries.map((e) => e.sourceKey).join('、')}',
                key: Key('quartz_banner_invalidated_${b.bannerId}'),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: colors.danger),
              ),
            ),
          if (settlement.potentialOnlyEntries.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '仅列潜力（未计入本池）：${settlement.potentialOnlyEntries.map((e) => '${e.label}(+${e.quantity})').join('、')}',
                key: Key('quartz_banner_potential_${b.bannerId}'),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: colors.warning),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (onReverseBond != null)
                OutlinedButton.icon(
                  key: Key('quartz_reverse_bond_${b.bannerId}'),
                  onPressed: onReverseBond,
                  icon: const Icon(Icons.link, size: 15),
                  label: Text('反向求羁绊补缺口 (${settlement.freeStone.shortfall} 石)'),
                ),
              TextButton(
                key: Key('quartz_remove_banner_${b.bannerId}'),
                onPressed: onRemove,
                child: const Text('移除'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _CurrencyReadout extends StatelessWidget {
  const _CurrencyReadout({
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
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: colors.dim),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          key: valueKey,
          style: ShebaTypography.numeric(
            colors,
            fontSize: accent ? 16 : 13,
            fontWeight: FontWeight.w700,
          ).copyWith(color: accent ? colors.accentText : colors.ink),
        ),
      ],
    );
  }
}

final class _QuartzChip extends StatelessWidget {
  const _QuartzChip({
    super.key,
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
