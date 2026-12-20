// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart' as contracts;
import 'package:tuple/tuple.dart';

import 'contract.dart';
import 'ports/session_context.dart';
import 'upstream/app/battle/interactions/_delegate.dart';
import 'upstream/app/battle/models/battle.dart';
import 'upstream/app/battle/utils/battle_logger.dart';
import 'upstream/app/loaders/gamedata_loader.dart';
import 'upstream/models/gamedata/gamedata.dart';
import 'upstream/models/share_data/battle.dart';

/// Read-only catalog view over a loaded Chaldea [GameData] instance.
final class LaplaceCatalogAdapter implements BattleCatalogPort {
  LaplaceCatalogAdapter({
    required GameData gameData,
    required this.dataVersion,
  }) : _catalog = gameData;

  final GameData _catalog;

  @override
  final contracts.DataVersion dataVersion;

  @override
  bool hasSkill(contracts.DecimalId skillId) {
    final int? id = int.tryParse(skillId.value);
    return id != null && _catalog.baseSkills.containsKey(id);
  }

  @override
  bool hasServant(contracts.DecimalId servantId) {
    final int? id = int.tryParse(servantId.value);
    return id != null && _catalog.servantsById.containsKey(id);
  }

  @override
  bool hasQuestPhase(contracts.DecimalId questId, int phase) {
    final int? id = int.tryParse(questId.value);
    return id != null && _catalog.getQuestPhase(id, phase) != null;
  }
}

/// Strict headless [BattleDelegate] backed by [BattleDecisionPort].
///
/// Unlike Chaldea's UI replay delegate, missing decisions throw structured
/// [contracts.ShebaError] rather than silently skipping or opening dialogs.
/// When [ignoreCustomDamageSelections] is true, recorded damage overrides are
/// never injected so minimum roll (`900`) is enforced uniformly.
final class LaplaceReplayDelegate extends BattleDelegate {
  LaplaceReplayDelegate({
    required BattleDecisionPort decisionPort,
    bool ignoreCustomDamageSelections = true,
    int finalChapterRaidClearCount = 0,
  }) {
    replaceMember = (
      List<BattleServantData?> onFieldSvts,
      List<BattleServantData?> backupSvts,
    ) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      final (int onFieldIndex, int backupIndex) =
          await decisionPort.nextReplaceMember(
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
      if (onFieldIndex < 0 ||
          backupIndex < 0 ||
          onFieldIndex >= onFieldSvts.length ||
          backupIndex >= backupSvts.length) {
        throw LaplaceErrors.missingDecision(
          kind: BattleDecisionKind.replaceMember,
          wave: ctx.currentWave,
          turn: ctx.currentTurn,
          actionIndex: ctx.currentActionIndex,
        );
      }
      final BattleServantData? onFieldSelection = onFieldSvts[onFieldIndex];
      final BattleServantData? backupSelection = backupSvts[backupIndex];
      if (onFieldSelection == null || backupSelection == null) {
        throw LaplaceErrors.missingDecision(
          kind: BattleDecisionKind.replaceMember,
          wave: ctx.currentWave,
          turn: ctx.currentTurn,
          actionIndex: ctx.currentActionIndex,
        );
      }
      return Tuple2<BattleServantData, BattleServantData>(
        onFieldSelection,
        backupSelection,
      );
    };

    actWeight = (BattleServantData? actor) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      return decisionPort.nextSelection(
        kind: BattleDecisionKind.actWeight,
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
    };

    skillActSelect = (BattleServantData? actor) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      return decisionPort.nextSelection(
        kind: BattleDecisionKind.skillActSelect,
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
    };

    tdTypeChange = (BattleServantData? actor, List<int> validTypes) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      return decisionPort.nextSelection(
        kind: BattleDecisionKind.tdTypeChange,
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
    };

    ptRandom = (List<BattleServantData> targets) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      final int idx = await decisionPort.nextSelection(
        kind: BattleDecisionKind.ptRandom,
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
      if (idx < 0 || idx >= targets.length) {
        throw LaplaceErrors.missingDecision(
          kind: BattleDecisionKind.ptRandom,
          wave: ctx.currentWave,
          turn: ctx.currentTurn,
          actionIndex: ctx.currentActionIndex,
        );
      }
      return targets[idx];
    };

    canActivate = (bool curResult) async {
      final LaplaceSessionContext ctx = LaplaceSessionContext.current;
      final int selected = await decisionPort.nextSelection(
        kind: BattleDecisionKind.canActivate,
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        actionIndex: ctx.currentActionIndex,
      );
      return selected != 0;
    };

    // Never attach a damageRandom override when minimum-roll enforcement is on.
    damageRandom = ignoreCustomDamageSelections
        ? null
        : (int curRandom) async => LaplaceUpstreamPin.attackRateRandomMin;

    this.finalChapterRaidClearCount = finalChapterRaidClearCount;
  }
}

/// Self-contained JSON scenario bundle consumed by [LaplaceBattleEngine].
final class LaplaceReplayScenario {
  const LaplaceReplayScenario({
    required this.scenarioId,
    required this.dataVersion,
    required this.questId,
    required this.phase,
    required this.gameDataJson,
    required this.formationJson,
    required this.actionsJson,
    required this.actionIds,
    this.delegateJson,
    this.isMasterFemale = false,
  });

  factory LaplaceReplayScenario.fromJson(Map<String, Object?> json) {
    final List<Object?> rawActions = json['actions']! as List<Object?>;
    final List<Map<String, dynamic>> actionsJson = rawActions
        .map((Object? e) => Map<String, dynamic>.from(e! as Map<Object?, Object?>))
        .toList(growable: false);

    final List<Object?>? rawActionIds = json['actionIds'] as List<Object?>?;
    final List<String> actionIds = rawActionIds != null
        ? rawActionIds.map((Object? e) => e! as String).toList(growable: false)
        : List<String>.generate(actionsJson.length, (int i) => 'action-$i');

    final Object? rawDelegate = json['delegate'];
    return LaplaceReplayScenario(
      scenarioId: json['scenarioId']! as String,
      dataVersion: json['dataVersion']! as String,
      questId: (json['questId']! as num).toInt(),
      phase: (json['phase']! as num).toInt(),
      gameDataJson: Map<String, dynamic>.from(
        json['gameData']! as Map<Object?, Object?>,
      ),
      formationJson: Map<String, dynamic>.from(
        json['formation']! as Map<Object?, Object?>,
      ),
      actionsJson: actionsJson,
      actionIds: actionIds,
      delegateJson: rawDelegate == null
          ? null
          : Map<String, dynamic>.from(rawDelegate as Map<Object?, Object?>),
      isMasterFemale: (json['isMasterFemale'] as bool?) ?? false,
    );
  }

  final String scenarioId;
  final String dataVersion;
  final int questId;
  final int phase;
  final Map<String, dynamic> gameDataJson;
  final Map<String, dynamic> formationJson;
  final List<Map<String, dynamic>> actionsJson;
  final List<String> actionIds;
  final Map<String, dynamic>? delegateJson;
  final bool isMasterFemale;

  LaplaceSimulationRequest buildRequest({
    required contracts.RequestContext context,
    contracts.Region region = contracts.Region.jp,
  }) {
    return LaplaceSimulationRequest(
      context: context,
      region: region,
      questId: contracts.DecimalId('$questId'),
      phase: phase,
      dataVersion: dataVersion,
      actionIds: actionIds,
    );
  }
}

/// Real Chaldea Laplace replay engine wrapped behind SHEBA's headless ports.
final class LaplaceBattleEngine implements LaplaceBattlePort {
  LaplaceBattleEngine({
    required this.scenario,
    BattleResourcePort? resourcePort,
    BattleDecisionPort? decisionPort,
    BattleLoggerPort? loggerPort,
  })  : _resourcePort = resourcePort ?? const OfflineStrictResourcePort(),
        _explicitDecisionPort = decisionPort,
        _loggerPort = loggerPort ?? MemoryBattleLoggerPort();

  final LaplaceReplayScenario scenario;
  final BattleResourcePort _resourcePort;
  final BattleDecisionPort? _explicitDecisionPort;
  final BattleLoggerPort _loggerPort;

  BattleLoggerPort get loggerPort => _loggerPort;

  /// Loads a read-only [BattleCatalogPort] view for this scenario's catalog.
  LaplaceCatalogAdapter loadCatalog({
    contracts.Region region = contracts.Region.jp,
  }) {
    final GameData gameData = _deserializeGameData();
    return LaplaceCatalogAdapter(
      gameData: gameData,
      dataVersion: contracts.DataVersion(
        region: region,
        version: scenario.dataVersion,
        schemaVersion: 1,
        source: 'chaldea-synthetic',
        fetchedAtUtc: DateTime.utc(2026, 1, 1),
      ),
    );
  }

  GameData _deserializeGameData() {
    final Map<String, dynamic> rawCopy = _deepCloneMap(scenario.gameDataJson);
    return GameDataLoader.instance.withTempData<GameData>(
      rawCopy,
      () => GameData.fromJson(rawCopy),
    );
  }

  BattleDecisionPort _createDecisionPort() {
    if (_explicitDecisionPort != null) {
      return _explicitDecisionPort;
    }
    final Map<String, dynamic>? raw = scenario.delegateJson;
    if (raw == null) {
      return QueueBattleDecisionPort();
    }
    final BattleReplayDelegateData parsed =
        BattleReplayDelegateData.fromJson(_deepCloneMap(raw));
    final List<(int, int)> replacePairs = <(int, int)>[
      for (final List<int> pair in parsed.replaceMemberIndexes)
        if (pair.length >= 2) (pair[0], pair[1]),
    ];
    final Map<BattleDecisionKind, List<int>> selections =
        <BattleDecisionKind, List<int>>{
      if (parsed.actWeightSelections.isNotEmpty)
        BattleDecisionKind.actWeight: <int>[
          for (final int? v in parsed.actWeightSelections) ?v,
        ],
      if (parsed.skillActSelectSelections.isNotEmpty)
        BattleDecisionKind.skillActSelect: <int>[
          for (final int? v in parsed.skillActSelectSelections) ?v,
        ],
      if (parsed.tdTypeChanges.isNotEmpty)
        BattleDecisionKind.tdTypeChange: List<int>.of(parsed.tdTypeChanges),
      if (parsed.ptRandomIndexes.isNotEmpty)
        BattleDecisionKind.ptRandom: <int>[
          for (final int? v in parsed.ptRandomIndexes) ?v,
        ],
      if (parsed.canActivateDecisions.isNotEmpty)
        BattleDecisionKind.canActivate: <int>[
          for (final bool v in parsed.canActivateDecisions) v ? 1 : 0,
        ],
    };
    return QueueBattleDecisionPort(
      replaceMemberQueue: replacePairs,
      selectionQueues: selections,
    );
  }

  @override
  Future<List<LaplaceTraceStep>> simulate(
    LaplaceSimulationRequest request,
  ) async {
    final GameData gameData = _deserializeGameData();
    final BattleDecisionPort decisionPort = _createDecisionPort();
    final LaplaceSessionContext session = LaplaceSessionContext(
      gameData: gameData,
      resourcePort: _resourcePort,
      decisionPort: decisionPort,
      loggerPort: _loggerPort,
      ignoreCustomDamageSelections: request.ignoreCustomDamageSelections,
      isMasterFemale: scenario.isMasterFemale,
    );

    return session.run<Future<List<LaplaceTraceStep>>>(() async {
      final int questId = int.parse(request.questId.value);
      final QuestPhase? questPhase =
          gameData.getQuestPhase(questId, request.phase);
      if (questPhase == null) {
        throw LaplaceErrors.missingResource(
          kind: MissingBattleResourceKind.commonRelease,
          resourceId: request.questId,
        );
      }

      final BattleTeamFormation formation = BattleTeamFormation.fromJson(
        _deepCloneMap(scenario.formationJson),
      );
      final List<PlayerSvtData> playerSvts = <PlayerSvtData>[
        for (final SvtSaveData? saved in formation.svts)
          saved == null
              ? PlayerSvtData.base()
              : await PlayerSvtData.fromStoredData(saved),
      ];
      final MysticCodeData mysticCodeData = MysticCodeData()
        ..loadStoredData(formation.mysticCode);

      final BattleData battleData = BattleData(
        delegate: LaplaceReplayDelegate(
          decisionPort: decisionPort,
          ignoreCustomDamageSelections: request.ignoreCustomDamageSelections,
        ),
      );
      battleData.options
        ..random = LaplaceUpstreamPin.attackRateRandomMin
        ..threshold = 1000
        ..tailoredExecution = false
        ..manualAllySkillTarget = false
        ..simulateAi = false
        ..simulateEnemy = false;

      await battleData.recordError<void>(
        save: false,
        action: 'battle_init',
        task: () => battleData.init(questPhase, playerSvts, mysticCodeData),
      );

      final List<LaplaceTraceStep> trace = <LaplaceTraceStep>[];
      final List<BattleRecordData> actions = <BattleRecordData>[
        for (final Map<String, dynamic> rawAction in scenario.actionsJson)
          BattleRecordData.fromJson(_deepCloneMap(rawAction)),
      ];

      for (int i = 0; i < actions.length; i++) {
        final BattleRecordData action = actions[i];
        final String actionId =
            i < request.actionIds.length ? request.actionIds[i] : 'action-$i';

        final int waveBefore = battleData.waveCount;
        final int turnBefore = battleData.totalTurnCount;
        session
          ..currentWave = waveBefore
          ..currentTurn = turnBefore
          ..currentActionIndex = i;

        final List<int> prevAllyNp = _captureAllyNp(battleData);
        final int recordsBefore = battleData.recorder.records.length;

        battleData.playerTargetIndex = action.options.playerTarget;
        battleData.enemyTargetIndex = action.options.enemyTarget;
        battleData.updateTargetedIndex();

        // Enforce minimum damage roll (900) on EVERY action regardless of
        // any recorded random/tailoredExecution flags in the replay payload.
        battleData.options.random = LaplaceUpstreamPin.attackRateRandomMin;
        battleData.options.threshold = action.options.threshold;
        battleData.options.tailoredExecution = action.options.tailoredExecution;

        if (action.type == BattleRecordDataType.skill) {
          final int? skillIndex = action.skill;
          if (skillIndex != null) {
            if (action.svt == null) {
              await battleData.activateMysticCodeSkill(skillIndex);
            } else {
              await battleData.activateSvtSkill(action.svt!, skillIndex);
            }
          }
        } else if (action.type == BattleRecordDataType.attack) {
          final List<CombatAction> combatActions = <CombatAction>[];
          for (final BattleAttackRecordData attackRecord
              in action.attacks ?? const <BattleAttackRecordData>[]) {
            if (attackRecord.svt < 0 ||
                attackRecord.svt >= battleData.onFieldAllyServants.length) {
              continue;
            }
            final BattleServantData? svt =
                battleData.onFieldAllyServants[attackRecord.svt];
            if (svt == null) continue;
            CommandCardData? card;
            if (attackRecord.isTD) {
              card = svt.getNPCard();
            } else if (attackRecord.card != null) {
              final List<CommandCardData> cards = svt.getCards();
              if (attackRecord.card! >= 0 &&
                  attackRecord.card! < cards.length) {
                card = cards[attackRecord.card!];
              }
            }
            if (card == null) continue;
            card.critical = attackRecord.critical;
            combatActions.add(CombatAction(svt, card));
          }
          await battleData.playerTurn(combatActions);
        }

        final List<BattleRecord> newRecords =
            battleData.recorder.records.sublist(recordsBefore);
        final List<int> damageByTarget = _extractDamageByTarget(
          newRecords,
          slotCount: battleData.enemyOnFieldCount,
        );
        final List<int> curAllyNp = _captureAllyNp(battleData);
        final List<int> npDelta = <int>[
          for (int slot = 0; slot < curAllyNp.length; slot++)
            curAllyNp[slot] - (slot < prevAllyNp.length ? prevAllyNp[slot] : 0),
        ];

        trace.add(
          LaplaceTraceStep(
            actionIndex: i,
            wave: battleData.waveCount,
            turn: battleData.totalTurnCount,
            actionId: actionId,
            onFieldAllies: <String?>[
              for (final BattleServantData? s in battleData.onFieldAllyServants)
                s == null ? null : '${s.niceSvt?.id ?? s.svtId}',
            ],
            backupAllies: <String?>[
              for (final BattleServantData? s in battleData.backupAllyServants)
                s == null ? null : '${s.niceSvt?.id ?? s.svtId}',
            ],
            enemyTargetIndex: battleData.enemyTargetIndex,
            playerTargetIndex: battleData.playerTargetIndex,
            allyHp: <int>[
              for (final BattleServantData? s in battleData.onFieldAllyServants)
                s?.hp ?? 0,
            ],
            enemyHp: <int>[
              for (final BattleServantData? e in battleData.onFieldEnemies)
                e?.hp ?? 0,
            ],
            allyNp: curAllyNp,
            npDelta: npDelta,
            damageByTarget: damageByTarget,
            criticalStarsX100: (battleData.criticalStars * 100).round(),
            buffCounts: <int>[
              for (final BattleServantData? s in battleData.onFieldAllyServants)
                s?.battleBuff.validBuffs.length ?? 0,
            ],
            waveChanged: battleData.waveCount != waveBefore,
            isBattleWin: battleData.isBattleWin,
          ),
        );
      }

      return trace;
    });
  }

  /// Exercises Chaldea's real `BattleData.loadSkill(skillId)` path inside an
  /// isolated session, verifying missing-skill lookup fails with structured
  /// [contracts.ShebaError] without network or UI modal fallback.
  Future<void> probeLoadSkill(int skillId) async {
    final GameData gameData = _deserializeGameData();
    final LaplaceSessionContext session = LaplaceSessionContext(
      gameData: gameData,
      resourcePort: _resourcePort,
      decisionPort: _createDecisionPort(),
      loggerPort: _loggerPort,
    );
    await session.run<Future<void>>(() async {
      final BattleData battleData = BattleData();
      await battleData.loadSkill(skillId);
    });
  }

  static List<int> _captureAllyNp(BattleData battleData) => <int>[
        for (final BattleServantData? s in battleData.onFieldAllyServants)
          s?.np ?? 0,
      ];

  static List<int> _extractDamageByTarget(
    List<BattleRecord> newRecords, {
    required int slotCount,
  }) {
    final List<int> totals = List<int>.filled(slotCount, 0);
    for (final BattleRecord record in newRecords) {
      if (record is BattleAttackRecord) {
        for (final AttackResultDetail detail in record.targets) {
          final int slot = detail.target.fieldIndex;
          if (slot >= 0 && slot < totals.length) {
            totals[slot] += detail.result.totalDamage;
          }
        }
      }
    }
    return totals;
  }

  static Map<String, dynamic> _deepCloneMap(Map<String, dynamic> src) {
    return <String, dynamic>{
      for (final MapEntry<String, dynamic> e in src.entries)
        e.key: _deepCloneValue(e.value),
    };
  }

  static dynamic _deepCloneValue(dynamic v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final MapEntry<dynamic, dynamic> e in v.entries)
          '${e.key}': _deepCloneValue(e.value),
      };
    }
    if (v is List) {
      return <dynamic>[for (final dynamic item in v) _deepCloneValue(item)];
    }
    return v;
  }
}
