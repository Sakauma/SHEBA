// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'ports.dart';
import 'scenario.dart';

/// Serialized, offline-strict session coordinator over [BattleEnginePort]
/// (`03-MODULES.md` § P5.01 items 2–4).
///
/// Guarantees:
/// - Single FIFO execution queue isolating concurrent/interleaved desktop tabs
///   so global engine state is never shared across sessions.
/// - Deep-copied [BattleScenario] per run so Layer-2 snapshots & caller inputs
///   are strictly immutable.
/// - Explicit production precondition & trace validation (never relying on Dart
///   `assert` statements or silent network fallback).
final class BattleSessionCoordinator {
  BattleSessionCoordinator({required this.engine});

  final BattleEnginePort engine;
  Future<void> _queueTail = Future<void>.value();
  int _completedSessions = 0;
  int _inFlightCount = 0;

  int get completedSessions => _completedSessions;
  int get inFlightCount => _inFlightCount;

  /// Executes [request] inside the serialized single execution queue.
  Future<BattleSessionResult> runSession(BattleSessionRequest request) {
    final Completer<BattleSessionResult> completer =
        Completer<BattleSessionResult>();

    // Deep-copy scenario immediately at enqueue time so caller mutations
    // while queued cannot affect the executing session.
    final BattleScenario isolatedScenario = request.scenario.deepClone();
    final BattleSessionRequest isolatedRequest = BattleSessionRequest(
      sessionId: request.sessionId,
      context: request.context,
      scenario: isolatedScenario,
      enforceMinimumRandomRoll: request.enforceMinimumRandomRoll,
      ignoreCustomDamageSelections: request.ignoreCustomDamageSelections,
      offlineOnly: request.offlineOnly,
    );

    _queueTail = _queueTail.then((_) async {
      _inFlightCount += 1;
      try {
        _validatePreconditions(isolatedRequest);
        final BattleSessionResult result =
            await engine.executeSession(isolatedRequest);
        _validateResult(isolatedRequest, result);
        _completedSessions += 1;
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _inFlightCount -= 1;
      }
    });

    return completer.future;
  }

  /// Probing skill availability through the same serialized offline queue.
  Future<void> verifySkillAvailable(DecimalId skillId) {
    final Completer<void> completer = Completer<void>();
    _queueTail = _queueTail.then((_) async {
      _inFlightCount += 1;
      try {
        await engine.verifySkillAvailable(skillId);
        completer.complete();
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _inFlightCount -= 1;
      }
    });
    return completer.future;
  }

  void _validatePreconditions(BattleSessionRequest request) {
    if (!request.offlineOnly) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '战斗模拟必须严格在离线边界内执行，禁止隐式网络回退。',
        causeCode: 'battle.network_fallback_forbidden',
      );
    }
    final BattleScenario sc = request.scenario;
    if (sc.dataVersion.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '缺少固定游戏资料版本号，无法执行战斗模拟。',
        causeCode: 'battle.missing_data_version',
      );
    }
    if (sc.enemyHash.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '缺少敌人配置哈希（enemyHash），请先确认关卡敌人版本。',
        causeCode: 'battle.missing_enemy_hash',
      );
    }
    if (sc.formation.isEmpty && sc.rawEnginePayload == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '缺少已选阵容配置，战斗引擎不会现场推断编队。',
        causeCode: 'battle.empty_formation',
      );
    }
  }

  void _validateResult(
    BattleSessionRequest request,
    BattleSessionResult result,
  ) {
    if (result.sessionId != request.sessionId) {
      throw ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary:
            '战斗会话返回 ID 不匹配（期望 ${request.sessionId}，实际 ${result.sessionId}）。',
        causeCode: 'battle.session_id_mismatch',
      );
    }
    if (request.scenario.actions.isNotEmpty && result.trace.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '输入包含动作但战斗引擎返回空轨迹，拒绝标为已验证。',
        causeCode: 'battle.empty_trace_for_non_empty_actions',
      );
    }
    for (int i = 0; i < result.trace.length; i++) {
      if (result.trace[i].actionIndex != i) {
        throw ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '战斗轨迹动作序号不连续（索引 $i 实际为 ${result.trace[i].actionIndex}）。',
          causeCode: 'battle.non_monotonic_trace',
        );
      }
    }
  }
}
