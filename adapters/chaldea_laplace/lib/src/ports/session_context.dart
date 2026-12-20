// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:sheba_contracts/sheba_contracts.dart';

import '../contract.dart';
import '../upstream/models/gamedata/gamedata.dart';

/// Offline-only default resource port that never touches the network and raises
/// structured [ShebaError] on any uncached resource lookup.
final class OfflineStrictResourcePort implements BattleResourcePort {
  const OfflineStrictResourcePort();

  @override
  bool get allowNetworkFallback => false;

  @override
  Future<Map<String, Object?>?> resolveResource({
    required MissingBattleResourceKind kind,
    required DecimalId resourceId,
  }) async {
    throw LaplaceErrors.missingResource(kind: kind, resourceId: resourceId);
  }
}

/// Queue-backed headless decision port that throws structured [ShebaError]
/// whenever a required interactive decision is missing.
final class QueueBattleDecisionPort implements BattleDecisionPort {
  QueueBattleDecisionPort({
    List<(int, int)> replaceMemberQueue = const <(int, int)>[],
    Map<BattleDecisionKind, List<int>> selectionQueues =
        const <BattleDecisionKind, List<int>>{},
  })  : _replaceMemberQueue = List<(int, int)>.of(replaceMemberQueue),
        _selectionQueues = <BattleDecisionKind, List<int>>{
          for (final MapEntry<BattleDecisionKind, List<int>> e
              in selectionQueues.entries)
            e.key: List<int>.of(e.value),
        };

  final List<(int, int)> _replaceMemberQueue;
  final Map<BattleDecisionKind, List<int>> _selectionQueues;

  @override
  Future<(int, int)> nextReplaceMember({
    required int wave,
    required int turn,
    required int actionIndex,
  }) async {
    if (_replaceMemberQueue.isEmpty) {
      throw LaplaceErrors.missingDecision(
        kind: BattleDecisionKind.replaceMember,
        wave: wave,
        turn: turn,
        actionIndex: actionIndex,
      );
    }
    return _replaceMemberQueue.removeAt(0);
  }

  @override
  Future<int> nextSelection({
    required BattleDecisionKind kind,
    required int wave,
    required int turn,
    required int actionIndex,
  }) async {
    final List<int>? queue = _selectionQueues[kind];
    if (queue == null || queue.isEmpty) {
      throw LaplaceErrors.missingDecision(
        kind: kind,
        wave: wave,
        turn: turn,
        actionIndex: actionIndex,
      );
    }
    return queue.removeAt(0);
  }
}

/// Capturing logger port storing structured events per isolated battle session.
final class MemoryBattleLoggerPort implements BattleLoggerPort {
  final List<({int wave, int turn, String category, String message})> events =
      <({int wave, int turn, String category, String message})>[];

  @override
  void recordEvent({
    required int wave,
    required int turn,
    required String category,
    required String message,
  }) {
    events.add((wave: wave, turn: turn, category: category, message: message));
  }
}

/// Per-session Zone-scoped runtime context isolating each Laplace replay from
/// global singletons.
final class LaplaceSessionContext {
  LaplaceSessionContext({
    required this.gameData,
    BattleResourcePort? resourcePort,
    BattleDecisionPort? decisionPort,
    BattleLoggerPort? loggerPort,
    this.ignoreCustomDamageSelections = true,
    this.isMasterFemale = false,
  })  : resourcePort = resourcePort ?? const OfflineStrictResourcePort(),
        decisionPort = decisionPort ?? QueueBattleDecisionPort(),
        loggerPort = loggerPort ?? MemoryBattleLoggerPort();

  static final Object _zoneKey = Object();
  static final LaplaceSessionContext _fallback =
      LaplaceSessionContext(gameData: GameData());

  final GameData gameData;
  final BattleResourcePort resourcePort;
  final BattleDecisionPort decisionPort;
  final BattleLoggerPort loggerPort;
  final bool ignoreCustomDamageSelections;
  final bool isMasterFemale;

  int currentWave = 1;
  int currentTurn = 1;
  int currentActionIndex = 0;

  static LaplaceSessionContext get current =>
      (Zone.current[_zoneKey] as LaplaceSessionContext?) ?? _fallback;

  R run<R>(R Function() body) {
    return runZoned<R>(
      body,
      zoneValues: <Object?, Object?>{_zoneKey: this},
    );
  }
}
