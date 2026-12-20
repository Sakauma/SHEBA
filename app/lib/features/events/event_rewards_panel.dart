// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import 'event_scope_state.dart';

/// Desktop Event Shop, Points, Lottery Box & Cashflow Return Inspector (`P2.04`).
///
/// Strictly separates confirmed snapshot baseline progress from predicted
/// run-triggered branches, exposes mutually exclusive shared-currency shop
/// branches, respects mid-box starting indices without re-paying earlier boxes,
/// and displays exact AP & apple gross/returned/net/ending conservation.
final class EventRewardsPanel extends StatefulWidget {
  const EventRewardsPanel({
    super.key,
    required this.controller,
    required this.catalog,
    required this.preview,
  });

  final WorkspaceController controller;
  final DataCatalog catalog;
  final EventRewardPreview preview;

  @override
  State<EventRewardsPanel> createState() => _EventRewardsPanelState();
}

final class _EventRewardsPanelState extends State<EventRewardsPanel> {
  late final TextEditingController _runsController;
  late final TextEditingController _apController;
  DecimalId? _syncedEventId;

  @override
  void initState() {
    super.initState();
    _runsController = TextEditingController();
    _apController = TextEditingController();
    _syncFieldsFromPreview(force: true);
  }

  @override
  void didUpdateWidget(covariant EventRewardsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preview.event.eventId != widget.preview.event.eventId ||
        oldWidget.preview.config.previewRuns !=
            widget.preview.config.previewRuns ||
        oldWidget.preview.config.previewStartingNaturalAp !=
            widget.preview.config.previewStartingNaturalAp) {
      _syncFieldsFromPreview(force: true);
    }
  }

  void _syncFieldsFromPreview({required bool force}) {
    if (!force && _syncedEventId == widget.preview.event.eventId) {
      return;
    }
    _syncedEventId = widget.preview.event.eventId;
    _runsController.text = widget.preview.config.previewRuns.toString();
    _apController.text =
        widget.preview.config.previewStartingNaturalAp.toString();
  }

  @override
  void dispose() {
    _runsController.dispose();
    _apController.dispose();
    super.dispose();
  }

  String _itemName(DecimalId itemId) =>
      widget.catalog.findItem(itemId)?.name ?? '道具 #${itemId.value}';

  Future<void> _openLotteryStartDialog(CatalogEventLottery lottery) async {
    final currentProgress =
        widget.preview.baselineState.lotteryStates[lottery.lotteryId];
    final initialBox = currentProgress?.currentBoxIndex ?? 1;
    final initialRem =
        currentProgress?.remainingDrawsInCurrentBox ?? lottery.drawsPerBox;

    final result = await showDialog<_LotteryStartDialogResult>(
      context: context,
      builder: (_) => _LotteryStartDialog(
        lotteryName: lottery.name,
        drawsPerBox: lottery.drawsPerBox,
        initialBoxIndex: initialBox,
        initialRemainingDraws: initialRem,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    widget.controller.setEventLotteryStart(
      eventId: widget.preview.event.eventId,
      lotteryId: lottery.lotteryId,
      boxIndex: result.boxIndex,
      remainingDraws: result.remainingDraws,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final preview = widget.preview;
    final event = preview.event;
    final cashflow = preview.cashflowResult;
    final finalState = cashflow.finalState;

    if (!event.hasRewardsCatalog) {
      return Container(
        key: const Key('event_rewards_empty_catalog'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.field,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.edge),
        ),
        child: Text(
          '当前活动目录未包含商店、点数、抽箱或任务奖励表，不凭空赠予整场收益。',
          style: TextStyle(fontSize: 13, color: colors.dim),
        ),
      );
    }

    return Column(
      key: const Key('event_rewards_panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Provenance separation header: confirmed baseline vs predicted branch.
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.field,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.edge),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _RewardBadge(
                label: preview.hasSnapshotCurrencyBaseline
                    ? '基准：已确认快照进度'
                    : '基准：待人工核对初始进度',
                fg: preview.hasSnapshotCurrencyBaseline
                    ? colors.accentText
                    : colors.warning,
                bg: colors.surface,
              ),
              _RewardBadge(
                label: '预测刷本分支（不写入账号快照）',
                fg: colors.ink,
                bg: colors.surface,
              ),
              _RewardBadge(
                label: '区服：${preview.region.displayName}',
                fg: colors.dim,
                bg: colors.surface,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 1. Strict Cashflow & AP/Apple Conservation section.
        _buildCashflowSection(context, preview, cashflow),
        const SizedBox(height: 10),

        // 2. Shop Exchange & Mutually Exclusive Branches section.
        if (event.shopEntries.isNotEmpty) ...[
          _buildShopSection(context, preview, finalState),
          const SizedBox(height: 10),
        ],

        // 3. Lottery Boxes section.
        if (event.lotteries.isNotEmpty) ...[
          _buildLotterySection(context, preview, finalState),
          const SizedBox(height: 10),
        ],

        // 4. Point Milestones & One-Time Missions section.
        if (event.pointMilestones.isNotEmpty || event.missions.isNotEmpty)
          _buildPointsAndMissionsSection(context, preview, finalState),
      ],
    );
  }

  Widget _buildCashflowSection(
    BuildContext context,
    EventRewardPreview preview,
    EventCashflowResult cashflow,
  ) {
    final colors = context.shebaColors;
    final quest = preview.selectedQuestProfile;

    return Container(
      key: const Key('event_rewards_cashflow_section'),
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
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '现金流重放与 AP / 苹果守恒',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              if (quest != null)
                _RewardBadge(
                  label: '${quest.questName} (${quest.apCost} AP/场)',
                  fg: colors.accentText,
                  bg: colors.surface,
                )
              else
                _RewardBadge(
                  label: '无合格可刷关卡（仅按基准余额结算）',
                  fg: colors.warning,
                  bg: colors.surface,
                ),
              _RewardBadge(
                key: const Key('cashflow_conservation_badge'),
                label: cashflow.isApConserved && cashflow.areApplesConserved
                    ? 'AP / 苹果守恒已校验'
                    : '守恒异常',
                fg: cashflow.isApConserved && cashflow.areApplesConserved
                    ? colors.success
                    : colors.warning,
                bg: colors.surface,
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
                width: 96,
                height: 34,
                child: TextField(
                  key: const Key('cashflow_runs_field'),
                  controller: _runsController,
                  keyboardType: TextInputType.number,
                  style: TextStyle(fontSize: 12, color: colors.ink),
                  decoration: const InputDecoration(
                    labelText: '模拟场次',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 108,
                height: 34,
                child: TextField(
                  key: const Key('cashflow_ap_field'),
                  controller: _apController,
                  keyboardType: TextInputType.number,
                  style: TextStyle(fontSize: 12, color: colors.ink),
                  decoration: const InputDecoration(
                    labelText: '初始自然 AP',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                  ),
                ),
              ),
              FilledButton(
                key: const Key('cashflow_apply_button'),
                onPressed: () {
                  final runs = int.tryParse(_runsController.text.trim());
                  final ap = int.tryParse(_apController.text.trim());
                  if (runs == null || runs < 0 || ap == null || ap < 0) {
                    return;
                  }
                  widget.controller.setEventCashflowParams(
                    eventId: preview.event.eventId,
                    previewRuns: runs,
                    startingNaturalAp: ap,
                  );
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size(76, 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                ),
                child: const Text('更新模拟'),
              ),
            ],
          ),
          if (cashflow.stoppedDueToInsufficientAp) ...[
            const SizedBox(height: 8),
            ShebaActionBanner(
              key: const Key('cashflow_insufficient_ap_banner'),
              summary:
                  '剩余 AP 与可用苹果不足：已完成 ${cashflow.completedRuns}/${cashflow.requestedRuns} 场，不借用未来返还启动',
              icon: Icons.block_outlined,
              accentColor: colors.warning,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _ConservationMetric(
                key: const Key('cashflow_completed_runs'),
                label: '完成场次',
                value: '${cashflow.completedRuns}/${cashflow.requestedRuns}',
              ),
              _ConservationMetric(
                label: '初始 AP',
                value: '${cashflow.startingNaturalAp}',
              ),
              _ConservationMetric(
                label: '吃果补给 AP',
                value: '+${cashflow.grossApFromApples}',
              ),
              _ConservationMetric(
                label: '毛消耗 AP',
                value: '${cashflow.totalApSpent}',
              ),
              _ConservationMetric(
                key: const Key('cashflow_ending_ap'),
                label: '结余 AP',
                value: '${cashflow.endingAp}',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final kind in AppleKind.values)
                if ((cashflow.startingApples[kind] ?? 0) > 0 ||
                    (cashflow.grossApplesSpent[kind] ?? 0) > 0 ||
                    (cashflow.returnedApples[kind] ?? 0) > 0 ||
                    (cashflow.endingApples[kind] ?? 0) > 0)
                  Container(
                    key: Key('cashflow_apple_${kind.code}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: colors.edge),
                    ),
                    child: Text(
                      '${kind.label}：毛耗 ${cashflow.grossApplesSpent[kind] ?? 0} · 返还 ${cashflow.returnedApples[kind] ?? 0} · 净耗 ${cashflow.netApplesConsumed[kind] ?? 0} · 结余 ${cashflow.endingApples[kind] ?? 0}',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShopSection(
    BuildContext context,
    EventRewardPreview preview,
    RewardState finalState,
  ) {
    final colors = context.shebaColors;
    final event = preview.event;
    final entriesById = <DecimalId, CatalogEventShopEntry>{
      for (final e in event.shopEntries) e.shopId: e,
    };

    return Container(
      key: const Key('event_rewards_shop_section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '商店整数兑换与共用货币互斥分支',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final currencyEntry in preview.shopBranchesByCurrency.entries)
            _buildCurrencyShopGroup(
              context: context,
              eventId: event.eventId,
              currencyId: currencyEntry.key,
              balance: finalState.currencyBalanceFor(currencyEntry.key),
              branches: currencyEntry.value,
              selectedIndex:
                  preview.activeShopBranchIndexByCurrency[currencyEntry.key] ??
                      0,
              entriesById: entriesById,
            ),
        ],
      ),
    );
  }

  Widget _buildCurrencyShopGroup({
    required BuildContext context,
    required DecimalId eventId,
    required DecimalId currencyId,
    required int balance,
    required List<ShopExchangeBranch> branches,
    required int selectedIndex,
    required Map<DecimalId, CatalogEventShopEntry> entriesById,
  }) {
    final colors = context.shebaColors;
    final activeBranch =
        branches.isEmpty ? null : branches[selectedIndex.clamp(0, branches.length - 1)];

    return Container(
      key: Key('shop_currency_group_${currencyId.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(6),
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
                '货币：${_itemName(currencyId)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              _RewardBadge(
                label: '可用余额 ${ShebaFormatters.formatInt(balance)}',
                fg: colors.accentText,
                bg: colors.field,
              ),
              if (branches.length > 1)
                _RewardBadge(
                  key: Key('shop_mutex_badge_${currencyId.value}'),
                  label: '共用货币互斥（${branches.length} 组可行分支）',
                  fg: colors.warning,
                  bg: colors.field,
                ),
            ],
          ),
          if (branches.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < branches.length; i++)
                  ChoiceChip(
                    key: Key('shop_branch_chip_${currencyId.value}_$i'),
                    label: Text(
                      _formatBranchLabel(branches[i], entriesById, i + 1),
                    ),
                    selected: i == selectedIndex,
                    onSelected: (_) => widget.controller.selectEventShopBranch(
                      eventId: eventId,
                      currencyItemId: currencyId,
                      branchIndex: i,
                    ),
                  ),
              ],
            ),
          ],
          if (activeBranch != null) ...[
            const SizedBox(height: 8),
            Text(
              '当前分支：消耗 ${activeBranch.totalSpent} · 余额 ${activeBranch.remainingCurrency}',
              key: Key('shop_branch_summary_${currencyId.value}'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            for (final buyEntry in activeBranch.purchaseCountsByShopId.entries)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '• ${entriesById[buyEntry.key]?.name ?? '#${buyEntry.key.value}'}'
                  '（单价 ${entriesById[buyEntry.key]?.unitPrice ?? 0}，限兑 ${entriesById[buyEntry.key]?.limitNum ?? 0}）'
                  '：本分支兑 ${buyEntry.value} 件',
                  style: TextStyle(
                    fontSize: 12,
                    color: buyEntry.value > 0 ? colors.ink : colors.dim,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _formatBranchLabel(
    ShopExchangeBranch branch,
    Map<DecimalId, CatalogEventShopEntry> entriesById,
    int ordinal,
  ) {
    final parts = <String>[];
    for (final e in branch.purchaseCountsByShopId.entries) {
      if (e.value > 0) {
        final name = entriesById[e.key]?.name ?? '#${e.key.value}';
        parts.add('$name×${e.value}');
      }
    }
    final summary = parts.isEmpty ? '不兑换' : parts.join('+');
    return '分支$ordinal：$summary (余${branch.remainingCurrency})';
  }

  Widget _buildLotterySection(
    BuildContext context,
    EventRewardPreview preview,
    RewardState finalState,
  ) {
    final colors = context.shebaColors;
    final event = preview.event;

    return Container(
      key: const Key('event_rewards_lottery_section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '抽箱进度（有限箱 / 重复箱与保守清箱规则）',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final lottery in event.lotteries)
            _buildSingleLotteryCard(
              context: context,
              lottery: lottery,
              baseline: preview.baselineState.lotteryStates[lottery.lotteryId],
              projected: finalState.lotteryStates[lottery.lotteryId],
              remainingTickets:
                  finalState.currencyBalanceFor(lottery.currencyItemId),
            ),
        ],
      ),
    );
  }

  Widget _buildSingleLotteryCard({
    required BuildContext context,
    required CatalogEventLottery lottery,
    required LotteryProgressState? baseline,
    required LotteryProgressState? projected,
    required int remainingTickets,
  }) {
    final colors = context.shebaColors;
    final startBox = baseline?.currentBoxIndex ?? 1;
    final startRem = baseline?.remainingDrawsInCurrentBox ?? lottery.drawsPerBox;
    final endBox = projected?.currentBoxIndex ?? startBox;
    final endRem = projected?.remainingDrawsInCurrentBox ?? startRem;

    return Container(
      key: Key('lottery_card_${lottery.lotteryId.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.edge),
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
                lottery.name,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              _RewardBadge(
                label: '每箱 ${lottery.boxCost} ${_itemName(lottery.currencyItemId)}',
                fg: colors.dim,
                bg: colors.field,
              ),
              if (!lottery.hasKnownIntraBoxDistribution)
                _RewardBadge(
                  label: '缺箱内分布：仅完整清箱计入返还',
                  fg: colors.warning,
                  bg: colors.field,
                ),
              TextButton(
                key: Key('lottery_edit_start_${lottery.lotteryId.value}'),
                onPressed: () => unawaited(_openLotteryStartDialog(lottery)),
                style: TextButton.styleFrom(
                  minimumSize: const Size(76, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('设置起始箱'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '起始状态：第 $startBox 箱（余 $startRem/${lottery.drawsPerBox} 抽）'
            ' → 预计推进至：第 $endBox 箱（余 $endRem/${lottery.drawsPerBox} 抽），剩余券 $remainingTickets',
            key: Key('lottery_progress_${lottery.lotteryId.value}'),
            style: TextStyle(
              fontSize: 12,
              color: colors.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (startBox > 1) ...[
            const SizedBox(height: 4),
            Text(
              '第 1${startBox > 2 ? '–${startBox - 1}' : ''} 箱已按快照前完成排除，不重复结算。',
              key: Key('lottery_prior_excluded_${lottery.lotteryId.value}'),
              style: TextStyle(fontSize: 11, color: colors.accentText),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPointsAndMissionsSection(
    BuildContext context,
    EventRewardPreview preview,
    RewardState finalState,
  ) {
    final colors = context.shebaColors;
    final event = preview.event;

    return Container(
      key: const Key('event_rewards_points_section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.field,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '积分档位与一次性任务（按唯一奖励 ID 防重）',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
          ),
          if (event.pointMilestones.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final milestone in event.pointMilestones)
              _buildPointMilestoneRow(
                context: context,
                event: event,
                region: preview.region,
                milestone: milestone,
                baseline: preview.baselineState,
                projected: finalState,
              ),
          ],
          if (event.missions.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final mission in event.missions)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      mission.name,
                      style: TextStyle(fontSize: 12, color: colors.ink),
                    ),
                    _RewardBadge(
                      label: finalState.completedMissionIds
                              .contains(mission.missionId)
                          ? '已领取（不可重复）'
                          : '未确认完成',
                      fg: finalState.completedMissionIds
                              .contains(mission.missionId)
                          ? colors.success
                          : colors.dim,
                      bg: colors.surface,
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildPointMilestoneRow({
    required BuildContext context,
    required CatalogEvent event,
    required Region region,
    required CatalogEventPointMilestone milestone,
    required RewardState baseline,
    required RewardState projected,
  }) {
    final colors = context.shebaColors;
    final inBaseline =
        baseline.claimedPointThresholds[milestone.pointItemId]
                ?.contains(milestone.threshold) ??
            false;
    final inProjected =
        projected.claimedPointThresholds[milestone.pointItemId]
                ?.contains(milestone.threshold) ??
            false;
    final statusLabel = inBaseline
        ? '已领（快照基准）'
        : inProjected
            ? '本分支预计触发'
            : '未达门槛';
    final statusColor = inBaseline
        ? colors.dim
        : inProjected
            ? colors.success
            : colors.warning;
    final rewardSummary = milestone.rewardItems.entries
        .map((e) => '${_itemName(e.key)}×${e.value}')
        .join('、');

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${ShebaFormatters.formatInt(milestone.threshold)} 点',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            rewardSummary,
            style: TextStyle(fontSize: 12, color: colors.dim),
          ),
          _RewardBadge(
            key: Key('point_milestone_status_${milestone.threshold}'),
            label: statusLabel,
            fg: statusColor,
            bg: colors.surface,
          ),
        ],
      ),
    );
  }
}

final class _LotteryStartDialogResult {
  const _LotteryStartDialogResult({
    required this.boxIndex,
    required this.remainingDraws,
  });

  final int boxIndex;
  final int remainingDraws;
}

final class _LotteryStartDialog extends StatefulWidget {
  const _LotteryStartDialog({
    required this.lotteryName,
    required this.drawsPerBox,
    required this.initialBoxIndex,
    required this.initialRemainingDraws,
  });

  final String lotteryName;
  final int drawsPerBox;
  final int initialBoxIndex;
  final int initialRemainingDraws;

  @override
  State<_LotteryStartDialog> createState() => _LotteryStartDialogState();
}

final class _LotteryStartDialogState extends State<_LotteryStartDialog> {
  late final TextEditingController _boxController;
  late final TextEditingController _remController;

  @override
  void initState() {
    super.initState();
    _boxController =
        TextEditingController(text: widget.initialBoxIndex.toString());
    _remController =
        TextEditingController(text: widget.initialRemainingDraws.toString());
  }

  @override
  void dispose() {
    _boxController.dispose();
    _remController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('lottery_start_dialog'),
      title: Text('设置起始箱进度：${widget.lotteryName}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '起始箱之前的所有箱次将按已完成排除，不重复结算。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('lottery_start_box_field'),
                controller: _boxController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '当前所在箱数（1 起）',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('lottery_start_rem_field'),
                controller: _remController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '当前箱剩余抽数（0–${widget.drawsPerBox}）',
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
          key: const Key('lottery_start_save_button'),
          onPressed: () {
            final box = int.tryParse(_boxController.text.trim());
            final rem = int.tryParse(_remController.text.trim());
            if (box == null ||
                box < 1 ||
                rem == null ||
                rem < 0 ||
                rem > widget.drawsPerBox) {
              return;
            }
            Navigator.of(context).pop(
              _LotteryStartDialogResult(boxIndex: box, remainingDraws: rem),
            );
          },
          child: const Text('保存进度'),
        ),
      ],
    );
  }
}

final class _ConservationMetric extends StatelessWidget {
  const _ConservationMetric({
    super.key,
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

final class _RewardBadge extends StatelessWidget {
  const _RewardBadge({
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
