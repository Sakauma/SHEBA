// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';

/// Machine-readable per-action export audit record (`03-MODULES.md` § P6.02 #4).
final class ExportAuditEntry {
  const ExportAuditEntry({
    required this.actionId,
    required this.targetPaths,
    required this.expected,
    required this.actual,
    required this.issueCode,
    required this.blocking,
    required this.summary,
  });

  final String actionId;
  final List<String> targetPaths;
  final Object? expected;
  final Object? actual;
  final String issueCode;
  final bool blocking;
  final String summary;

  ScriptAuditIssue toContractIssue() => ScriptAuditIssue(
        actionId: actionId,
        targetPath: targetPaths.isEmpty ? 'root' : targetPaths.first,
        issueCode: issueCode,
        summary: summary,
        blocking: blocking,
      );
}

/// Independent post-conversion semantic auditor (`03-MODULES.md` § P6.02 #4).
///
/// Upstream `warnings` are treated strictly as hints; this engine independently
/// verifies wave/turn counts, action coverage, mapped targets (`master_equip`,
/// `assistIdx`), unknown actions, and build compatibility (`> 992`) before
/// certifying lossless export.
abstract final class ExportAuditEngine {
  static List<ExportAuditEntry> audit({
    required Map<String, Object?> sourceTeamPayload,
    required Map<String, Object?> draftJson,
    required List<int> waveTurns,
    required List<String> actionIds,
    required List<String> upstreamWarnings,
    int? sourceBuild,
    bool isShebaAuthored = false,
  }) {
    final List<ExportAuditEntry> entries = <ExportAuditEntry>[];

    // 1. Check raw actions for empty or unknown action types.
    final List<Object?> rawActions =
        (sourceTeamPayload['actions'] as List<Object?>?) ?? const <Object?>[];
    if (rawActions.isEmpty) {
      entries.add(
        const ExportAuditEntry(
          actionId: 'timeline',
          targetPaths: <String>['actions'],
          expected: '>= 1 action',
          actual: 0,
          issueCode: 'empty_actions',
          blocking: true,
          summary: '空打法无法导出为可执行脚本，请至少配置一个攻击回合。',
        ),
      );
    }

    int attackTurns = 0;
    for (int i = 0; i < rawActions.length; i++) {
      final Object? raw = rawActions[i];
      final String actId = i < actionIds.length ? actionIds[i] : 'act_$i';
      if (raw is! Map<Object?, Object?>) {
        entries.add(
          ExportAuditEntry(
            actionId: actId,
            targetPaths: <String>['actions[$i]'],
            expected: 'skill|attack',
            actual: raw.runtimeType.toString(),
            issueCode: 'unknown_action',
            blocking: true,
            summary: '动作 $actId 结构无法识别，已阻止无损导出。',
          ),
        );
        continue;
      }
      final String? type = raw['type'] as String?;
      if (type == 'attack') {
        attackTurns++;
        final Object? attacks = raw['attacks'];
        if (attacks is! List<Object?> || attacks.isEmpty) {
          entries.add(
            ExportAuditEntry(
              actionId: actId,
              targetPaths: <String>['actions[$i].attacks'],
              expected: '>= 1 attack card',
              actual: 0,
              issueCode: 'empty_attack_cards',
              blocking: true,
              summary: '攻击动作 $actId 未指定任何宝具或指令卡。',
            ),
          );
        }
      } else if (type != 'skill') {
        entries.add(
          ExportAuditEntry(
            actionId: actId,
            targetPaths: <String>['actions[$i].type'],
            expected: 'skill|attack',
            actual: type,
            issueCode: 'unknown_action',
            blocking: true,
            summary: '未知动作类型 "$type"（$actId），无法无损转换。',
          ),
        );
      }
    }

    // 2. Verify waveTurns sum & roundR_turns / roundR_turnT_{skill,np} presence.
    final int assignedTurns =
        waveTurns.fold<int>(0, (int sum, int n) => sum + n);
    if (assignedTurns != attackTurns) {
      entries.add(
        ExportAuditEntry(
          actionId: 'wave_turns',
          targetPaths: const <String>['round1_turns', 'round2_turns', 'round3_turns'],
          expected: attackTurns,
          actual: assignedTurns,
          issueCode: 'turn_count_mismatch',
          blocking: true,
          summary: '分面回合总和 ($assignedTurns) 与实际攻击回合数 ($attackTurns) 不一致。',
        ),
      );
    }

    for (int w = 0; w < waveTurns.length; w++) {
      final int r = w + 1;
      final String turnsKey = 'round${r}_turns';
      final Object? actualTurns = draftJson[turnsKey];
      if (actualTurns != waveTurns[w]) {
        entries.add(
          ExportAuditEntry(
            actionId: 'wave_$r',
            targetPaths: <String>[turnsKey],
            expected: waveTurns[w],
            actual: actualTurns,
            issueCode: 'dropped_turn',
            blocking: true,
            summary: '第 $r 面回合数未对齐：期望 ${waveTurns[w]}，导出 $actualTurns。',
          ),
        );
      }
      for (int t = 0; t < waveTurns[w]; t++) {
        final String npKey = 'round${r}_turn${t}_np';
        final String skillKey = 'round${r}_turn${t}_skill';
        if (!draftJson.containsKey(npKey) && !draftJson.containsKey(skillKey)) {
          entries.add(
            ExportAuditEntry(
              actionId: 'w${w}_t$t',
              targetPaths: <String>[npKey, skillKey],
              expected: 'present',
              actual: 'missing',
              issueCode: 'missing_turn_fields',
              blocking: true,
              summary: '第 $r 面第 ${t + 1} 回合缺少导出字段 $npKey / $skillKey。',
            ),
          );
        }
      }
    }

    // 3. Check master_equip & support assistIdx mapping when team declares them.
    final Object? rawTeam = sourceTeamPayload['team'] ?? sourceTeamPayload['formation'];
    if (rawTeam is Map<Object?, Object?>) {
      if (rawTeam['mysticCode'] is Map<Object?, Object?> &&
          draftJson['master_equip'] == null) {
        entries.add(
          const ExportAuditEntry(
            actionId: 'mystic_code',
            targetPaths: <String>['master_equip'],
            expected: 'mapped SN',
            actual: null,
            issueCode: 'unmapped_master_equip',
            blocking: true,
            summary: '御主礼装未能映射到有效 master_equip 编号。',
          ),
        );
      }
      bool hasSupport = false;
      final Object? onField = rawTeam['onFieldSvts'];
      if (onField is List<Object?>) {
        for (final Object? s in onField) {
          if (s is Map<Object?, Object?> &&
              s['supportType'] is String &&
              s['supportType'] != 'none') {
            hasSupport = true;
          }
        }
      }
      if (hasSupport && draftJson['assistIdx'] == null) {
        entries.add(
          const ExportAuditEntry(
            actionId: 'support_slot',
            targetPaths: <String>['assistIdx'],
            expected: '0..5',
            actual: null,
            issueCode: 'unmapped_assist_idx',
            blocking: true,
            summary: '阵容包含助战位，但导出缺少 assistIdx 映射。',
          ),
        );
      }
    }

    // 4. Build compatibility review flag (`appBuild > 992` or self-authored).
    if (sourceBuild != null &&
        sourceBuild > ConverterUpstreamPin.maxVerifiedBuild) {
      entries.add(
        ExportAuditEntry(
          actionId: 'app_build',
          targetPaths: const <String>['appBuild'],
          expected: '<= ${ConverterUpstreamPin.maxVerifiedBuild}',
          actual: sourceBuild,
          issueCode: 'build_above_verified',
          blocking: false,
          summary:
              '源构建号 $sourceBuild 高于已验证上限 ${ConverterUpstreamPin.maxVerifiedBuild}，进入兼容性复核。',
        ),
      );
    } else if (isShebaAuthored) {
      entries.add(
        const ExportAuditEntry(
          actionId: 'sheba_compat',
          targetPaths: <String>['shebaCompatibilityTag'],
          expected: 'sheba-timeline-v1',
          actual: 'sheba-timeline-v1',
          issueCode: 'sheba_authored_review',
          blocking: false,
          summary: '示巴自建时间线保留独立兼容标识（未伪造 Chaldea 构建号）。',
        ),
      );
    }

    // 5. Surface upstream warnings as audit clues (unmapped target warnings block).
    for (int i = 0; i < upstreamWarnings.length; i++) {
      final String w = upstreamWarnings[i];
      final bool isMissingMap = w.contains('未找到') ||
          w.toLowerCase().contains('missing') ||
          w.toLowerCase().contains('unmapped') ||
          w.toLowerCase().contains('unknown');
      entries.add(
        ExportAuditEntry(
          actionId: 'upstream_warn_$i',
          targetPaths: const <String>['warnings'],
          expected: 'no warning',
          actual: w,
          issueCode: isMissingMap ? 'unmapped_target_warning' : 'upstream_warning',
          blocking: isMissingMap,
          summary: w,
        ),
      );
    }

    return List<ExportAuditEntry>.unmodifiable(entries);
  }
}
