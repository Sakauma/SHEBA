// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

final class _StubTurnEngine implements BattleEnginePort {
  _StubTurnEngine({
    this.throwMissingDecisionAtAction,
    this.traceToReturn = const <BattleTraceStep>[],
  });

  final int? throwMissingDecisionAtAction;
  final List<BattleTraceStep> traceToReturn;
  BattleSessionRequest? lastSeenRequest;

  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    lastSeenRequest = request;
    if (throwMissingDecisionAtAction != null) {
      throw ShebaError(
        kind: ShebaFailureKind.missingData,
        summary:
            'Missing replaceMember decision at action=$throwMissingDecisionAtAction.',
        causeCode: 'laplace.missing_decision.replaceMember',
      );
    }
    return BattleSessionResult(
      sessionId: request.sessionId,
      scenarioId: request.scenario.scenarioId,
      region: request.scenario.region,
      dataVersion: request.scenario.dataVersion,
      templateRevision: request.scenario.templateRevision,
      trace: traceToReturn,
      isVictory: traceToReturn.isNotEmpty && traceToReturn.last.isBattleWin,
      isVerifiedMinimumRoll: request.enforceMinimumRandomRoll &&
          request.ignoreCustomDamageSelections,
    );
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {}
}

void main() {
  final RequestContext ctx = RequestContext(
    accountKey: AccountKey('cn:10001'),
    requestId: 1,
  );

  group('P5.02 MinimumRollEnforcer & BattleTurnVerifier', () {
    test(
      'clamps tampered random=1099 and tailoredExecution, strips damageSelections, preserves valid branch decisions, and leaves original scenario immutable',
      () {
        final BattleScenario original = BattleScenario(
          scenarioId: 'tampered-1',
          region: Region.jp,
          questId: DecimalId('94000001'),
          phase: 1,
          enemyHash: 'enemy-hash-1',
          dataVersion: '2026.p502.jp',
          templateRevision: 1,
          formation: <BattleFormationSlot>[
            BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
          ],
          actions: <Map<String, Object?>>[
            <String, Object?>{
              'type': 'attack',
              'options': <String, Object?>{
                'random': 1099,
                'tailoredExecution': true,
              },
            },
            <String, Object?>{
              'type': 'skill',
              'options': <String, Object?>{
                'random': 900,
                'tailoredExecution': false,
              },
            },
          ],
          actionIds: const <String>['a0', 'a1'],
          delegateData: <String, Object?>{
            'damageSelections': <int>[999999],
            'replaceMemberIndexes': <List<int>>[
              <int>[0, 0],
            ],
            'actWeightSelections': <int>[1],
          },
        );

        final MinimumRollSanitizationResult sanitized =
            MinimumRollEnforcer.enforce(original);

        expect(sanitized.clampedActionCount, equals(1));
        expect(sanitized.strippedCustomDamageSelections, isTrue);
        expect(sanitized.preservedBranchDecisionCount, equals(2));

        // Working copy clamped strictly to random=900, tailoredExecution=false, no damageSelections.
        final Map<String, Object?> copyOpts0 =
            sanitized.workingCopy.actions[0]['options']! as Map<String, Object?>;
        expect(copyOpts0['random'], equals(900));
        expect(copyOpts0['tailoredExecution'], isFalse);
        expect(
          sanitized.workingCopy.delegateData!.containsKey('damageSelections'),
          isFalse,
        );
        expect(
          sanitized.workingCopy.delegateData!['replaceMemberIndexes'],
          isNotEmpty,
        );

        // Original scenario payload remains 100% immutable!
        final Map<String, Object?> origOpts0 =
            original.actions[0]['options']! as Map<String, Object?>;
        expect(origOpts0['random'], equals(1099));
        expect(origOpts0['tailoredExecution'], isTrue);
        expect(original.delegateData!['damageSelections'], equals(<int>[999999]));
      },
    );

    test(
      'aggregates per-turn trace summaries and pauses cleanly on missing branch decision with exact action index',
      () async {
        final List<BattleTraceStep> steps = <BattleTraceStep>[
          BattleTraceStep(
            actionIndex: 0,
            wave: 1,
            turn: 1,
            actionId: 'w1-s1',
            onFieldAllies: const <String?>['100101'],
            enemyHp: const <int>[50000],
            allyNp: const <int>[10000],
            npDelta: const <int>[5000],
            damageByTarget: const <int>[0],
            waveChanged: false,
            isBattleWin: false,
          ),
          BattleTraceStep(
            actionIndex: 1,
            wave: 1,
            turn: 1,
            actionId: 'w1-atk',
            onFieldAllies: const <String?>['100101'],
            enemyHp: const <int>[0],
            allyNp: const <int>[2000],
            npDelta: const <int>[-8000],
            damageByTarget: const <int>[55000],
            waveChanged: true,
            isBattleWin: false,
          ),
          BattleTraceStep(
            actionIndex: 2,
            wave: 2,
            turn: 2,
            actionId: 'w2-atk',
            onFieldAllies: const <String?>['100101'],
            enemyHp: const <int>[1200],
            allyNp: const <int>[0],
            npDelta: const <int>[-2000],
            damageByTarget: const <int>[48800],
            waveChanged: false,
            isBattleWin: false,
          ),
        ];

        final _StubTurnEngine okEngine = _StubTurnEngine(traceToReturn: steps);
        final BattleTurnVerifier verifier = BattleTurnVerifier(
          coordinator: BattleSessionCoordinator(engine: okEngine),
        );

        final BattleScenario scenario = BattleScenario(
          scenarioId: 'sc-turn',
          region: Region.cn,
          questId: DecimalId('94000001'),
          phase: 1,
          enemyHash: 'eh-1',
          dataVersion: '2026.p502.cn',
          templateRevision: 1,
          formation: <BattleFormationSlot>[
            BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
          ],
          actions: const <Map<String, Object?>>[
            <String, Object?>{'type': 'skill'},
            <String, Object?>{'type': 'attack'},
            <String, Object?>{'type': 'attack'},
          ],
          actionIds: const <String>['w1-s1', 'w1-atk', 'w2-atk'],
        );

        final BattleVerificationReport report = await verifier.verifyMinimumRoll(
          sessionId: 's1',
          context: ctx,
          scenario: scenario,
        );
        expect(report.minRollEnforced, isTrue);
        expect(report.randomRollUsed, equals(900));
        expect(report.status, equals(BattleVerificationStatus.verifiedNotCleared));
        expect(report.isBattleWin, isFalse);
        expect(report.survivingEnemyHp, equals(<int>[1200]));
        expect(report.turns.length, equals(2));
        expect(report.turns[0].waveCleared, isTrue);
        expect(report.turns[0].totalDamage, equals(55000));
        expect(report.turns[1].waveCleared, isFalse);
        expect(report.turns[1].remainingEnemyHp, equals(<int>[1200]));

        // Missing decision -> pausedMissingDecision with exact actionIndex = 7!
        final _StubTurnEngine pauseEngine =
            _StubTurnEngine(throwMissingDecisionAtAction: 7);
        final BattleTurnVerifier pauseVerifier = BattleTurnVerifier(
          coordinator: BattleSessionCoordinator(engine: pauseEngine),
        );
        final BattleVerificationReport paused =
            await pauseVerifier.verifyMinimumRoll(
          sessionId: 's2',
          context: ctx,
          scenario: scenario,
        );
        expect(paused.status, equals(BattleVerificationStatus.pausedMissingDecision));
        expect(paused.isBattleWin, isFalse);
        expect(paused.missingDecisionActionIndex, equals(7));
      },
    );
  });
}
