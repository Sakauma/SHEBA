// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';
import 'package:sheba_script/sheba_script.dart';

import '../../design/sheba_components.dart';
import '../../design/sheba_theme.dart';
import '../../shell/workspace_controller.dart';
import 'script_editor_state.dart';

/// Desktop `BB 脚本无损编辑` sub-panel (`03-MODULES.md` § P6.03), embedded
/// inside the `战斗` workspace view. Strictly export-only (never launches any
/// external BBChannel executable).
final class ScriptEditorPanel extends StatefulWidget {
  const ScriptEditorPanel({
    super.key,
    required this.controller,
    required this.availableWidth,
  });

  final WorkspaceController controller;
  final double availableWidth;

  @override
  State<ScriptEditorPanel> createState() => _ScriptEditorPanelState();
}

final class _ScriptEditorPanelState extends State<ScriptEditorPanel> {
  final TextEditingController _importController = TextEditingController();
  final TextEditingController _exportPathController = TextEditingController();

  @override
  void dispose() {
    _importController.dispose();
    _exportPathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ShebaColors colors = context.shebaColors;
    final ScriptEditorAccountState state =
        widget.controller.activeScriptEditorState;
    final activeRegion = widget.controller.activeAccount?.region;
    final BbCompatibilityRecord? compat = activeRegion == null
        ? null
        : state.compatibilityLedger.getOrDefault(
            activeRegion,
            ScriptEditorAccountState.defaultBbVersion,
          );
    final BbScriptDocument? doc = state.document;
    final BbTurnStrategyView? r1t0 = doc == null
        ? null
        : BbStrategyPatcher.readTurnStrategy(doc, round: 1, turn: 0);
    final List<BbTemplateDiffItem> tplPreview = doc == null
        ? const <BbTemplateDiffItem>[]
        : BbTemplateEngine.previewRebind(
            doc: doc,
            template: ScriptEditorAccountState.defaultTurnTemplate,
            targetRound: 1,
            targetTurn: 0,
          );

    return ListView(
      children: <Widget>[
        Container(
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
                '导入现有 BB JSON 脚本（保留原字节、键顺序与未知扩展字段，拒绝重复键）',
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
                      key: const Key('script_import_input'),
                      controller: _importController,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '粘贴 BB JSON 脚本内容（如 3.87 兼容档）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('script_import_btn'),
                    onPressed: () {
                      final ok = widget.controller
                          .loadBbScriptJson(_importController.text);
                      if (ok) {
                        _importController.clear();
                      }
                    },
                    icon: const Icon(Icons.file_open_outlined, size: 16),
                    label: const Text('加载脚本'),
                  ),
                ],
              ),
              if (state.lastError != null) ...<Widget>[
                const SizedBox(height: 8),
                ShebaActionBanner(
                  key: const Key('script_import_error'),
                  summary: state.lastError!.summary,
                  detail: state.lastError!.nextAction,
                  icon: Icons.error_outline,
                  accentColor: colors.danger,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (doc == null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.edge),
            ),
            child: Text(
              '当前账号尚未加载 BB 脚本，请在上方粘贴 JSON 以查看高级策略、未知扩展保留与无损往返校验。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          Container(
            key: const Key('script_doc_panel'),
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
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '兼容档：${doc.compatProfileVersion}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      doc.isModified ? '状态：已补丁修改' : '状态：原样未改（字节恒等）',
                      key: const Key('script_modified_badge'),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: doc.isModified
                                ? colors.warning
                                : colors.success,
                          ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('script_verify_rt_btn'),
                      onPressed: widget.controller.verifyActiveScriptRoundTrip,
                      icon: const Icon(Icons.verified_outlined, size: 16),
                      label: const Text('2x 无损往返校验'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '保留的未知顶层扩展键 (${doc.unknownRootKeys.length}): '
                  '${doc.unknownRootKeys.isEmpty ? "无" : doc.unknownRootKeys.join(", ")}',
                  key: const Key('script_unknown_keys'),
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: colors.dim),
                ),
                if (state.lastRoundTripReport != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    state.lastRoundTripReport!.passed
                        ? '2x 无损往返校验通过（保留未知键 ${state.lastRoundTripReport!.preservedUnknownKeyCount} 项）'
                        : '往返校验发现 ${state.lastRoundTripReport!.issues.length} 处差异',
                    key: const Key('script_rt_status'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: state.lastRoundTripReport!.passed
                              ? colors.success
                              : colors.danger,
                        ),
                  ),
                ],
                if (r1t0 != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    '第 1 面第 1 回合高级策略 (round1_turn0_strategy)',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'card1=${r1t0.card1?.cards ?? "未设"} · '
                    'card2=${r1t0.card2?.cards ?? "未设"} · '
                    'card3=${r1t0.card3?.cards ?? "未设"} · '
                    'breakpoint=${r1t0.breakpoint ?? "未设"} · '
                    'colorFirst=${r1t0.colorFirst ?? "未设"} · '
                    'specialKeys=${r1t0.specialKeys ?? "未设"}',
                    key: const Key('script_r1t0_summary'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (r1t0.unknownFields.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      '策略内保留未知字段: ${r1t0.unknownFields.keys.join(", ")}',
                      key: const Key('script_r1t0_unknown'),
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: colors.dim),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      OutlinedButton(
                        key: const Key('script_toggle_color_first'),
                        onPressed:
                            widget.controller.toggleActiveScriptColorFirst,
                        child: Text(
                          '切换 colorFirst (当前: ${r1t0.colorFirst ?? false})',
                        ),
                      ),
                      OutlinedButton(
                        key: const Key('script_apply_template_btn'),
                        onPressed:
                            widget.controller.applyDefaultScriptTurnTemplate,
                        child: Text(
                          '应用模板：${ScriptEditorAccountState.defaultTurnTemplate.name} (${tplPreview.length} 项变更)',
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  '导出 BB 脚本（只导出到用户选定目录，不启动或挂载外部工具）',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('script_export_path_input'),
                        controller: _exportPathController,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '输入导出文件路径（严禁指向 BBChannel 程序或配置目录）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const Key('script_export_btn'),
                      onPressed: () => widget.controller.exportActiveBbScript(
                        targetPath: _exportPathController.text,
                      ),
                      icon: const Icon(Icons.save_alt_outlined, size: 16),
                      label: const Text('原子导出并重读复核'),
                    ),
                  ],
                ),
                if (state.lastExportResult != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '已原子导出 ${state.lastExportResult!.bytesWritten} B 至 '
                    '${state.lastExportResult!.targetPath} · 重读复核：'
                    '${state.lastExportResult!.rereadVerified ? "100% 通过" : "未通过"}',
                    key: const Key('script_export_result_badge'),
                    style: Theme.of(context)
                        .textTheme
                        .labelMedium
                        ?.copyWith(color: colors.success),
                  ),
                ],
                if (compat != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('script_compat_panel'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.canvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.edge),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '四轨版本兼容状态（${compat.region.displayName} · BB ${compat.bbVersion}）',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '自动轨 — 合成解析: ${compat.syntheticParse.label} · '
                          '2x 无损往返: ${compat.losslessRoundTrip.label}',
                          key: const Key('script_compat_auto_row'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          '用户外部轨 — 外部导入确认: ${compat.userImportConfirmation.label} · '
                          '真实运行反馈: ${compat.realRunFeedback.label}',
                          key: const Key('script_compat_user_row'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: <Widget>[
                            OutlinedButton(
                              key: const Key('script_user_import_confirm_btn'),
                              onPressed: () => widget.controller
                                  .recordUserBbCompatibilityConfirmation(
                                importConfirmed: true,
                                realRunConfirmed: compat.realRunFeedback ==
                                    BbCompatTrackStatus.passed,
                              ),
                              child: const Text('标记我已完成外部导入确认'),
                            ),
                            OutlinedButton(
                              key: const Key('script_user_run_confirm_btn'),
                              onPressed: () => widget.controller
                                  .recordUserBbCompatibilityConfirmation(
                                importConfirmed:
                                    compat.userImportConfirmation ==
                                        BbCompatTrackStatus.passed,
                                realRunConfirmed: true,
                              ),
                              child: const Text('标记我已完成真实运行反馈'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
