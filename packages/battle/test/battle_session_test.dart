// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

final class _FakeBattleEngine implements BattleEnginePort {
  _FakeBattleEngine({this.delay = Duration.zero});

  final Duration delay;
  final Set<int> knownSkillIds = const <int>{101};

  int activeConcurrentCount = 0;
  int maxObservedConcurrency = 0;
  final List<String> executionOrder = <String>[];

  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    activeConcurrentCount += 1;
    if (activeConcurrentCount > maxObservedConcurrency) {
      maxObservedConcurrency = activeConcurrentCount;
    }
    executionOrder.add(request.sessionId);
    try {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      final List<BattleTraceStep> steps = <BattleTraceStep>[
        for (int i = 0; i < request.scenario.actions.length; i++)
          BattleTraceStep(
            actionIndex: i,
            wave: 1,
            turn: 1,
            actionId: i < request.scenario.actionIds.length
                ? request.scenario.actionIds[i]
                : 'act-$i',
            onFieldAllies: <String?>[
              for (final BattleFormationSlot s in request.scenario.formation.take(3))
                s.servantId?.value,
            ],
            enemyHp: const <int>[0],
            allyNp: const <int>[10000],
            damageByTarget: const <int>[50000],
            waveChanged: false,
            isBattleWin: i == request.scenario.actions.length - 1,
          ),
      ];
      return BattleSessionResult(
        sessionId: request.sessionId,
        scenarioId: request.scenario.scenarioId,
        region: request.scenario.region,
        dataVersion: request.scenario.dataVersion,
        templateRevision: request.scenario.templateRevision,
        trace: steps,
        isVictory: steps.isNotEmpty && steps.last.isBattleWin,
        isVerifiedMinimumRoll: request.enforceMinimumRandomRoll &&
            request.ignoreCustomDamageSelections,
        exportedShareData: <String, Object?>{
          'scenarioId': request.scenario.scenarioId,
          'actionsCount': request.scenario.actions.length,
        },
      );
    } finally {
      activeConcurrentCount -= 1;
    }
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {
    final int? parsed = int.tryParse(skillId.value);
    if (parsed == null || !knownSkillIds.contains(parsed)) {
      throw ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '离线目录缺少技能 ${skillId.value}。',
        causeCode: 'battle.missing_skill',
      );
    }
  }
}

void main() {
  final RequestContext ctx = RequestContext(
    accountKey: AccountKey('cn:10001'),
    requestId: 1,
  );

  BattleScenario makeScenario({
    String scenarioId = 'sc-1',
    String enemyHash = 'enemy-sha256-abc',
    String dataVersion = '2026.p501.cn',
    List<BattleFormationSlot>? formation,
  }) =>
      BattleScenario(
        scenarioId: scenarioId,
        region: Region.cn,
        questId: DecimalId('94000001'),
        phase: 1,
        enemyHash: enemyHash,
        dataVersion: dataVersion,
        templateRevision: 2,
        formation: formation ??
            <BattleFormationSlot>[
              BattleFormationSlot(slotIndex: 0, servantId: DecimalId('504500')),
              BattleFormationSlot(slotIndex: 1, servantId: DecimalId('304800')),
              BattleFormationSlot(
                slotIndex: 2,
                servantId: DecimalId('2800100'),
                isSupport: true,
              ),
            ],
        actions: <Map<String, Object?>>[
          <String, Object?>{'type': 'skill', 'svt': 0, 'skill': 0},
          <String, Object?>{'type': 'attack'},
        ],
        actionIds: const <String>['w1-t1-s1', 'w1-t1-atk'],
      );

  group('P5.01 BattleScenario & BattleSessionCoordinator', () {
    test('deep-clones scenario immutably and rejects missing offline preconditions', () async {
      final _FakeBattleEngine engine = _FakeBattleEngine();
      final BattleSessionCoordinator coord =
          BattleSessionCoordinator(engine: engine);

      final BattleScenario orig = makeScenario();
      final BattleScenario cloned = orig.deepClone();
      expect(cloned.scenarioId, equals(orig.scenarioId));
      expect(cloned.formation.length, equals(3));
      expect(
        () => (cloned.actions as List<Object?>).add(<String, Object?>{}),
        throwsUnsupportedError,
      );

      // Missing enemyHash -> structured ShebaError(missingData)
      expect(
        () => coord.runSession(
          BattleSessionRequest(
            sessionId: 's-miss',
            context: ctx,
            scenario: makeScenario(enemyHash: ' '),
          ),
        ),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.missingData)
              .having((e) => e.causeCode, 'causeCode', 'battle.missing_enemy_hash'),
        ),
      );

      // Missing dataVersion -> structured ShebaError(missingData)
      expect(
        () => coord.runSession(
          BattleSessionRequest(
            sessionId: 's-ver',
            context: ctx,
            scenario: makeScenario(dataVersion: ''),
          ),
        ),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.missingData)
              .having((e) => e.causeCode, 'causeCode', 'battle.missing_data_version'),
        ),
      );

      // Missing skill probe -> structured ShebaError(missingData)
      await coord.verifySkillAvailable(DecimalId('101'));
      expect(
        () => coord.verifySkillAvailable(DecimalId('999999')),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.missingData)
              .having((e) => e.causeCode, 'causeCode', 'battle.missing_skill'),
        ),
      );
    });

    test('serializes concurrent sessions in strict FIFO queue with zero cross-session contamination', () async {
      final _FakeBattleEngine engine = _FakeBattleEngine(
        delay: const Duration(milliseconds: 25),
      );
      final BattleSessionCoordinator coord =
          BattleSessionCoordinator(engine: engine);

      final List<BattleSessionResult> results = await Future.wait<BattleSessionResult>(<Future<BattleSessionResult>>[
        coord.runSession(
          BattleSessionRequest(
            sessionId: 'tab-A',
            context: ctx,
            scenario: makeScenario(scenarioId: 'sc-A'),
          ),
        ),
        coord.runSession(
          BattleSessionRequest(
            sessionId: 'tab-B',
            context: ctx.nextRequest(requestId: 2),
            scenario: makeScenario(scenarioId: 'sc-B'),
          ),
        ),
      ]);

      expect(engine.maxObservedConcurrency, equals(1));
      expect(engine.executionOrder, equals(<String>['tab-A', 'tab-B']));
      expect(results[0].scenarioId, equals('sc-A'));
      expect(results[1].scenarioId, equals('sc-B'));
      expect(coord.completedSessions, equals(2));
      expect(coord.inFlightCount, equals(0));
      expect(diffBattleTraces(results[0].trace, results[1].trace), isNull);
    });

    test('diffBattleTraces pinpoints exact Wave, Turn, Action, and field mismatch', () {
      final BattleTraceStep stepA = BattleTraceStep(
        actionIndex: 0,
        wave: 2,
        turn: 2,
        actionId: 'w2-t2-atk',
        onFieldAllies: const <String?>['504500', '304800', '2800100'],
        enemyHp: const <int>[100, 0, 0],
        allyNp: const <int>[5000, 10000, 0],
        damageByTarget: const <int>[49900, 50000, 50000],
        waveChanged: false,
        isBattleWin: false,
      );
      final BattleTraceStep stepB = BattleTraceStep(
        actionIndex: 0,
        wave: 2,
        turn: 2,
        actionId: 'w2-t2-atk',
        onFieldAllies: const <String?>['504500', '304800', '2800100'],
        enemyHp: const <int>[0, 0, 0],
        allyNp: const <int>[5000, 10000, 0],
        damageByTarget: const <int>[50000, 50000, 50000],
        waveChanged: false,
        isBattleWin: false,
      );
      final BattleTraceMismatch? mismatch =
          diffBattleTraces(<BattleTraceStep>[stepA], <BattleTraceStep>[stepB]);
      expect(mismatch, isNotNull);
      expect(mismatch!.wave, equals(2));
      expect(mismatch.turn, equals(2));
      expect(mismatch.actionIndex, equals(0));
      expect(mismatch.field, equals('enemyHp'));
    });
  });
}
