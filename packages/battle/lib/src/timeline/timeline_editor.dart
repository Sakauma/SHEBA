// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import '../replay.dart';
import '../scenario.dart';
import '../trace.dart';
import 'timeline_models.dart';

/// Staleness check result when a linked frontline template changes
/// (`03-MODULES.md` § P5.03 item 3).
final class TimelineStalenessNotice {
  const TimelineStalenessNotice({
    required this.isStale,
    required this.timelineTemplateRevision,
    required this.currentTemplateRevision,
    required this.frontlineChanged,
    required this.backlineOnlyChanged,
    required this.summary,
  });

  final bool isStale;
  final int timelineTemplateRevision;
  final int currentTemplateRevision;
  final bool frontlineChanged;
  final bool backlineOnlyChanged;
  final String summary;
}

/// Per-action integrity diagnostic (strictly separate from P6 BB format audit).
final class TimelineIntegrityIssue {
  const TimelineIntegrityIssue({
    required this.actionId,
    required this.code,
    required this.message,
  });

  final String actionId;
  final String code;
  final String message;
}

/// Stateful, immutable-snapshot editor for a [BattleTimeline]
/// (`03-MODULES.md` § P5.03):
/// - Supports insert, update, remove, reorder, duplicate, undo/redo, and
///   truncate-to-turn.
/// - Recomputes live front/backline servant identity bindings after every edit
///   so changing a Turn-1 Order Change immediately updates Turn-2+ targets.
/// - Tracks `formationOnly` -> `hasActions` -> `verifiedPath` capabilities.
/// - Supports independent [fork] instances so two tabs editing the same
///   template produce independent revisions.
final class BattleTimelineEditor {
  BattleTimelineEditor({
    required BattleTimeline initial,
    this.maxUndoDepth = 50,
  }) {
    final ({BattleTimeline resolved, List<TimelineActionBinding> bindings})
        init = initial.resolveBindings();
    _current = init.resolved;
    _bindings = init.bindings;
  }

  final int maxUndoDepth;
  late BattleTimeline _current;
  late List<TimelineActionBinding> _bindings;
  final List<BattleTimeline> _undoStack = <BattleTimeline>[];
  final List<BattleTimeline> _redoStack = <BattleTimeline>[];
  final Map<String, BattleVerificationReport> _verificationCache =
      <String, BattleVerificationReport>{};
  BattleVerificationReport? _lastVerification;

  BattleTimeline get current => _current;
  List<TimelineActionBinding> get bindings => _bindings;
  BattleTimelineCapability get capability => _current.capability;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  BattleVerificationReport? get lastVerification => _lastVerification;

  /// Creates a completely independent editor copy with its own timeline ID,
  /// revision counter, and undo/redo history (for dual-tab editing of the same
  /// template).
  BattleTimelineEditor fork({required String newTimelineId}) {
    return BattleTimelineEditor(
      initial: _current.copyWith(timelineId: newTimelineId),
      maxUndoDepth: maxUndoDepth,
    );
  }

  void insertAction({
    required int waveIndex,
    required int turnIndex,
    int? insertAt,
    required TimelineAction action,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) {
        final List<TimelineAction> next =
            List<TimelineAction>.of(turn.orderedActions);
        final int pos =
            insertAt == null ? next.length : insertAt.clamp(0, next.length);
        next.insert(pos, action);
        return turn.copyWith(orderedActions: next);
      },
    );
  }

  void updateAction({
    required int waveIndex,
    required int turnIndex,
    required String actionId,
    required TimelineAction updated,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) {
        final List<TimelineAction> next = <TimelineAction>[
          for (final TimelineAction a in turn.orderedActions)
            a.actionId == actionId ? updated : a,
        ];
        return turn.copyWith(orderedActions: next);
      },
    );
  }

  void removeAction({
    required int waveIndex,
    required int turnIndex,
    required String actionId,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) {
        final List<TimelineAction> next = <TimelineAction>[
          for (final TimelineAction a in turn.orderedActions)
            if (a.actionId != actionId) a,
        ];
        return turn.copyWith(orderedActions: next);
      },
    );
  }

  void reorderAction({
    required int waveIndex,
    required int turnIndex,
    required int oldIndex,
    required int newIndex,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) {
        final List<TimelineAction> next =
            List<TimelineAction>.of(turn.orderedActions);
        if (oldIndex < 0 ||
            oldIndex >= next.length ||
            newIndex < 0 ||
            newIndex >= next.length ||
            oldIndex == newIndex) {
          return turn;
        }
        final TimelineAction moved = next.removeAt(oldIndex);
        next.insert(newIndex, moved);
        return turn.copyWith(orderedActions: next);
      },
    );
  }

  void duplicateAction({
    required int waveIndex,
    required int turnIndex,
    required String actionId,
    required String newActionId,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) {
        final int idx =
            turn.orderedActions.indexWhere((TimelineAction a) => a.actionId == actionId);
        if (idx < 0) return turn;
        final List<TimelineAction> next =
            List<TimelineAction>.of(turn.orderedActions);
        next.insert(idx + 1, next[idx].copyWith(actionId: newActionId));
        return turn.copyWith(orderedActions: next);
      },
    );
  }

  void setTurnAttacks({
    required int waveIndex,
    required int turnIndex,
    required List<TimelineAttackCard> attacks,
    int? enemyTargetSlot,
  }) {
    _commitWaveTurnEdit(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      transform: (TimelineTurn turn) => turn.copyWith(
        orderedAttacks: attacks,
        attackEnemyTargetSlot: enemyTargetSlot ?? turn.attackEnemyTargetSlot,
      ),
    );
  }

  /// Rewinds the timeline to the specified `(waveIndex, turnIndex)` inclusive,
  /// dropping any subsequent waves/turns ("回到指定回合").
  void truncateToTurn({
    required int waveIndex,
    required int turnIndex,
  }) {
    if (waveIndex < 0 || waveIndex >= _current.waves.length) {
      throw RangeError.range(
        waveIndex,
        0,
        _current.waves.length - 1,
        'waveIndex',
      );
    }
    final List<TimelineWave> nextWaves = <TimelineWave>[];
    for (int w = 0; w <= waveIndex; w++) {
      final TimelineWave wave = _current.waves[w];
      if (w < waveIndex) {
        nextWaves.add(wave);
      } else {
        if (turnIndex < 0 || turnIndex >= wave.turns.length) {
          throw RangeError.range(
            turnIndex,
            0,
            wave.turns.length - 1,
            'turnIndex',
          );
        }
        nextWaves.add(
          wave.copyWith(turns: wave.turns.sublist(0, turnIndex + 1)),
        );
      }
    }
    _commitNextTimeline(_current.copyWith(waves: nextWaves));
  }

  bool undo() {
    if (_undoStack.isEmpty) return false;
    _redoStack.add(_current);
    final BattleTimeline prev = _undoStack.removeLast();
    final ({BattleTimeline resolved, List<TimelineActionBinding> bindings})
        res = prev.resolveBindings();
    _current = res.resolved;
    _bindings = res.bindings;
    return true;
  }

  bool redo() {
    if (_redoStack.isEmpty) return false;
    _undoStack.add(_current);
    final BattleTimeline next = _redoStack.removeLast();
    final ({BattleTimeline resolved, List<TimelineActionBinding> bindings})
        res = next.resolveBindings();
    _current = res.resolved;
    _bindings = res.bindings;
    return true;
  }

  /// Separate per-action integrity validation (distinct from P6 BB format
  /// auditing).
  List<TimelineIntegrityIssue> checkIntegrity() {
    final List<TimelineIntegrityIssue> issues = <TimelineIntegrityIssue>[];
    final Set<String> seenActionIds = <String>{};

    for (final TimelineActionBinding b in _bindings) {
      if (!seenActionIds.add(b.actionId)) {
        issues.add(
          TimelineIntegrityIssue(
            actionId: b.actionId,
            code: 'duplicate_action_id',
            message: '动作 ID ${b.actionId} 重复，无法唯一追踪导出与回放映射。',
          ),
        );
      }
      if (!b.isAttackTurn && b.resolvedActorInstanceId == null) {
        final TimelineAction? action = _findAction(b.actionId);
        if (action != null &&
            action.source == BattleActionSource.servantSkill) {
          issues.add(
            TimelineIntegrityIssue(
              actionId: b.actionId,
              code: 'empty_actor_slot',
              message:
                  '第 ${b.waveIndex + 1} 面动作 ${b.actionId} 指向空前排站位 ${(action.actorSlot ?? 0) + 1}。',
            ),
          );
        }
      }
    }
    return List<TimelineIntegrityIssue>.unmodifiable(issues);
  }

  /// Checks whether a linked template update invalidates this timeline.
  /// Compares affected frontline/CE fingerprint first so unaffected backline
  /// edits do not trigger false staleness alerts (`03-MODULES.md` § P5.03 #3).
  TimelineStalenessNotice checkTemplateStaleness({
    required int currentTemplateRevision,
    required String currentFrontlineFingerprint,
    String? currentBacklineFingerprint,
    String? baselineBacklineFingerprint,
  }) {
    final bool frontlineChanged =
        currentFrontlineFingerprint != _current.formationFingerprint;
    final bool revIncreased =
        currentTemplateRevision > _current.templateRevision;
    final bool backlineOnly = !frontlineChanged &&
        revIncreased &&
        currentBacklineFingerprint != null &&
        baselineBacklineFingerprint != null &&
        currentBacklineFingerprint != baselineBacklineFingerprint;

    if (frontlineChanged) {
      return TimelineStalenessNotice(
        isStale: true,
        timelineTemplateRevision: _current.templateRevision,
        currentTemplateRevision: currentTemplateRevision,
        frontlineChanged: true,
        backlineOnlyChanged: false,
        summary:
            '关联编队模板已更新至修订 r$currentTemplateRevision（前排或战斗礼装变更），旧回放已保留，请重验并另存为新版本。',
      );
    }
    if (backlineOnly) {
      return TimelineStalenessNotice(
        isStale: false,
        timelineTemplateRevision: _current.templateRevision,
        currentTemplateRevision: currentTemplateRevision,
        frontlineChanged: false,
        backlineOnlyChanged: true,
        summary: '关联模板仅调整了未参战后排，当前时间线前排与礼装未受影响。',
      );
    }
    return TimelineStalenessNotice(
      isStale: false,
      timelineTemplateRevision: _current.templateRevision,
      currentTemplateRevision: currentTemplateRevision,
      frontlineChanged: false,
      backlineOnlyChanged: false,
      summary: '时间线与模板修订 r${_current.templateRevision} 一致。',
    );
  }

  /// Adopts a newer template revision as a new timeline revision (keeping
  /// previous revision in undo history) and resets `verifiedPath` -> `hasActions`
  /// until re-verified.
  void adoptTemplateRevision({
    required int newTemplateRevision,
    required String newFormationFingerprint,
    TimelineLineupState? newInitialLineup,
  }) {
    _commitNextTimeline(
      _current.copyWith(
        templateRevision: newTemplateRevision,
        formationFingerprint: newFormationFingerprint,
        initialLineup: newInitialLineup ?? _current.initialLineup,
        capability: _current.hasAnyOperations
            ? BattleTimelineCapability.hasActions
            : BattleTimelineCapability.formationOnly,
        clearLastVerifiedRevision: true,
      ),
    );
  }

  /// Runs or hits cache for minimum-roll (`random = 900`) verification on the
  /// current timeline via [BattleTurnVerifier].
  Future<BattleVerificationReport> verifyCurrent({
    required BattleTurnVerifier verifier,
    required BattleScenario baseScenario,
    required String sessionId,
    required RequestContext context,
    bool bypassCache = false,
  }) async {
    final String cacheKey = _current.computeCacheKey(
      region: baseScenario.region,
      dataVersion: baseScenario.dataVersion,
    );
    if (!bypassCache && _verificationCache.containsKey(cacheKey)) {
      final BattleVerificationReport cached = _verificationCache[cacheKey]!;
      _applyVerificationResult(cached);
      return cached;
    }

    final BattleScenario projected = _current.projectToScenario(baseScenario);
    final BattleVerificationReport report = await verifier.verifyMinimumRoll(
      sessionId: sessionId,
      context: context,
      scenario: projected,
    );
    _verificationCache[cacheKey] = report;
    _applyVerificationResult(report);
    return report;
  }

  void _applyVerificationResult(BattleVerificationReport report) {
    _lastVerification = report;
    if (report.status == BattleVerificationStatus.verifiedWin) {
      _current = _current.copyWith(
        capability: BattleTimelineCapability.verifiedPath,
        lastVerifiedRevision: _current.revision,
      );
    } else if (_current.hasAnyOperations &&
        _current.capability == BattleTimelineCapability.verifiedPath) {
      _current = _current.copyWith(
        capability: BattleTimelineCapability.hasActions,
        clearLastVerifiedRevision: true,
      );
    }
  }

  void _commitWaveTurnEdit({
    required int waveIndex,
    required int turnIndex,
    required TimelineTurn Function(TimelineTurn) transform,
  }) {
    if (waveIndex < 0 || waveIndex >= _current.waves.length) {
      throw RangeError.range(
        waveIndex,
        0,
        _current.waves.length - 1,
        'waveIndex',
      );
    }
    final TimelineWave wave = _current.waves[waveIndex];
    if (turnIndex < 0 || turnIndex >= wave.turns.length) {
      throw RangeError.range(
        turnIndex,
        0,
        wave.turns.length - 1,
        'turnIndex',
      );
    }
    final List<TimelineTurn> nextTurns = List<TimelineTurn>.of(wave.turns);
    nextTurns[turnIndex] = transform(nextTurns[turnIndex]);

    final List<TimelineWave> nextWaves = List<TimelineWave>.of(_current.waves);
    nextWaves[waveIndex] = wave.copyWith(turns: nextTurns);
    _commitNextTimeline(_current.copyWith(waves: nextWaves));
  }

  void _commitNextTimeline(BattleTimeline candidate) {
    _undoStack.add(_current);
    if (_undoStack.length > maxUndoDepth) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();

    final BattleTimelineCapability nextCapability = candidate.hasAnyOperations
        ? BattleTimelineCapability.hasActions
        : BattleTimelineCapability.formationOnly;
    final BattleTimeline bumped = candidate.copyWith(
      revision: _current.revision + 1,
      capability: nextCapability,
      clearLastVerifiedRevision: true,
    );
    final ({BattleTimeline resolved, List<TimelineActionBinding> bindings})
        res = bumped.resolveBindings();
    _current = res.resolved;
    _bindings = res.bindings;
  }

  TimelineAction? _findAction(String actionId) {
    for (final TimelineWave w in _current.waves) {
      for (final TimelineTurn t in w.turns) {
        for (final TimelineAction a in t.orderedActions) {
          if (a.actionId == actionId) return a;
        }
      }
    }
    return null;
  }
}
