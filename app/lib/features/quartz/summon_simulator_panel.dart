// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_formatters.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';

/// Desktop P3.04 Seeded Multi-Banner Gacha Simulator & Monte Carlo Panel.
///
/// Strictly clones the active P3.03 timeline read-only:
/// - Never mutates real account snapshots or main P3.03 budgets during reruns.
/// - Clearly separates official published single-pull rates from Monte Carlo
///   empirical frequencies.
/// - Adopting simulated spend requires explicit user confirmation and writes a
///   new Layer-3 budget revision.
final class SummonSimulatorPanel extends StatefulWidget {
  const SummonSimulatorPanel({
    super.key,
    required this.controller,
    required this.timeline,
  });

  final WorkspaceController controller;
  final BannerTimelineResult timeline;

  @override
  State<SummonSimulatorPanel> createState() => _SummonSimulatorPanelState();
}

final class _SummonSimulatorPanelState extends State<SummonSimulatorPanel> {
  late final TextEditingController _seedController;

  @override
  void initState() {
    super.initState();
    _seedController = TextEditingController(
      text: '${widget.controller.summonSimSeed}',
    );
  }

  @override
  void dispose() {
    _seedController.dispose();
    super.dispose();
  }

  int _parsedSeed() =>
      int.tryParse(_seedController.text.trim()) ??
      widget.controller.summonSimSeed;

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final WorkspaceController controller = widget.controller;
    final List<BannerSettlement> settlements = widget.timeline.settlements;
    final SummonReplayResult? replay = controller.lastSummonReplay;
    final SummonMonteCarloSummary? mc = controller.lastSummonMonteCarlo;

    if (settlements.isEmpty) {
      return ShebaSurfacePanel(
        key: const Key('summon_empty_banners_panel'),
        padding: const EdgeInsets.all(20),
        child: Text(
          '当前尚无卡池预算可供模拟。请先在「攒石台账」中添加至少 1 个卡池预算。',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: colors.dim),
        ),
      );
    }

    return ListView(
      key: const Key('summon_simulator_view'),
      children: [
        // 1. Seed, Trial Count & Action Bar
        ShebaSurfacePanel(
          key: const Key('summon_controls_panel'),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 150,
                    child: TextField(
                      key: const Key('summon_seed_field'),
                      controller: _seedController,
                      onChanged: (String v) {
                        final int? parsed = int.tryParse(v.trim());
                        if (parsed != null) {
                          controller.setSummonSimSeed(parsed);
                        }
                      },
                      decoration: const InputDecoration(
                        labelText: '固定随机种子',
                        isDense: true,
                      ),
                    ),
                  ),
                  for (final int trials in const <int>[100, 200])
                    ChoiceChip(
                      key: Key('summon_trials_$trials'),
                      label: Text('$trials 次试验'),
                      selected: controller.summonSimTrials == trials,
                      onSelected: (_) => controller.setSummonSimTrials(trials),
                    ),
                  FilledButton.icon(
                    key: const Key('summon_run_replay_button'),
                    onPressed: () =>
                        controller.runSummonReplay(seed: _parsedSeed()),
                    icon: const Icon(Icons.play_arrow, size: 16),
                    label: const Text('运行单次复现'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('summon_run_mc_button'),
                    onPressed: () => controller.runSummonMonteCarlo(
                      baseSeed: _parsedSeed(),
                    ),
                    icon: const Icon(Icons.bar_chart_outlined, size: 16),
                    label: Text('运行 ${controller.summonSimTrials} 次蒙特卡洛'),
                  ),
                  if (replay != null || mc != null)
                    TextButton(
                      key: const Key('summon_clear_button'),
                      onPressed: controller.clearSummonSimulation,
                      child: const Text('清除模拟结果'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // Per-banner target copy stop conditions
              for (final BannerSettlement s in settlements)
                Padding(
                  key: Key('summon_config_row_${s.banner.bannerId}'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${s.banner.name}（${s.banner.paidOnly ? '付费石限定 15 付费石' : '标准 0.8% UP / 330 保底'}）',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      for (final int copies in const <int>[1, 2, 5])
                        ChoiceChip(
                          key: Key('summon_target_${s.banner.bannerId}_$copies'),
                          label: Text('$copies 宝停抽'),
                          selected:
                              controller.summonTargetCopiesFor(s.banner.bannerId) ==
                                  copies,
                          onSelected: (_) => controller.setSummonTargetCopies(
                            s.banner.bannerId,
                            copies,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),

        // 2. Deterministic Single-Run Replay Result
        if (replay != null) ...[
          const SizedBox(height: 12),
          ShebaSurfacePanel(
            key: const Key('summon_replay_panel'),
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
                      '单次复现结果（仅模拟，未修改主账本）',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.accentText,
                          ),
                    ),
                    Text(
                      '种子 ${replay.seed} · 算法 ${replay.algorithmVersion}',
                      key: const Key('summon_replay_meta'),
                      style: ShebaTypography.numeric(colors, fontSize: 12),
                    ),
                    FilledButton(
                      key: const Key('summon_adopt_replay_button'),
                      onPressed: () =>
                          controller.adoptSummonReplayIntoNewBudgetRevision(
                        userConfirmed: true,
                      ),
                      child: const Text('确认写入新预算版本'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final BannerSimOutcome out in replay.bannerOutcomes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '• ${out.bannerId} [${out.poolRuleVersion}]：总抽 ${out.totalPulls}（赠 ${out.bonusPulls}）· 消耗 免费石 ${out.freeStoneSpent} / 付费石 ${out.paidStoneSpent} / 呼符 ${out.ticketsSpent} · 命中 ${out.targetCopiesObtained} 宝（保底 ${out.pityTriggeredCount}）· ${out.stopReason.label} · 模拟结余 ${out.closingFreeStone} 石 / ${out.closingTickets} 符',
                      key: Key('summon_replay_banner_${out.bannerId}'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],

        // 3. Monte Carlo Percentile Summary (Strictly Separate from Official Single-Pull Rate)
        if (mc != null) ...[
          const SizedBox(height: 12),
          ShebaSurfacePanel(
            key: const Key('summon_mc_panel'),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '蒙特卡洛分位汇总（${mc.trials} 次独立试验 · 起始种子 ${mc.baseSeed}）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                for (final BannerMonteCarloStats st in mc.bannerStats)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '• ${st.bannerId}：官方单抽概率 ${(st.officialSinglePullTargetRate * 100).toStringAsFixed(2)}% | 模拟目标达成率 ${(st.simulatedTargetSuccessRate * 100).toStringAsFixed(1)}% · 抽数 P50=${st.p50TotalPulls} / P90=${st.p90TotalPulls} · 免费石消耗 P50=${ShebaFormatters.formatInt(st.p50FreeStoneSpent)} / P90=${ShebaFormatters.formatInt(st.p90FreeStoneSpent)} · 结余 P10=${st.p10ClosingFreeStone} / P50=${st.p50ClosingFreeStone} / P90=${st.p90ClosingFreeStone}',
                      key: Key('summon_mc_banner_${st.bannerId}'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
