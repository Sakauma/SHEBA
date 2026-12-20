// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_chaldea_laplace/sheba_adapter_chaldea_laplace.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

final class _ThrowingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw StateError('Network access is strictly forbidden during P5.01 offline replay');
  }
}

void main() {
  String repoRoot() {
    Directory dir = Directory.current;
    for (int i = 0; i < 6; i++) {
      if (File('${dir.path}${Platform.pathSeparator}tests${Platform.pathSeparator}fixtures${Platform.pathSeparator}laplace${Platform.pathSeparator}golden_3wave_min_roll.json')
          .existsSync()) {
        return dir.path;
      }
      dir = dir.parent;
    }
    throw StateError('Unable to locate repository root from ${Directory.current.path}');
  }

  group('P5.01 LaplaceBattleEngineAdapter & BattleSessionCoordinator', () {
    test(
      'achieves exact 12-action per-action HP/NP/target/swap parity against P0.04 golden offline, isolates 2x concurrent sessions, and fails structured missingData on unknown skill',
      () async {
        await HttpOverrides.runZoned<Future<void>>(
          () async {
            final String root = repoRoot();
            final String scenarioRaw = File(
              '$root/tests/fixtures/laplace/synthetic_3wave_scenario.json',
            ).readAsStringSync();
            final String goldenRaw = File(
              '$root/tests/fixtures/laplace/golden_3wave_min_roll.json',
            ).readAsStringSync();

            final Map<String, Object?> scenarioJson = Map<String, Object?>.from(
              jsonDecode(scenarioRaw) as Map<Object?, Object?>,
            );
            final Map<String, Object?> goldenJson = Map<String, Object?>.from(
              jsonDecode(goldenRaw) as Map<Object?, Object?>,
            );

            final List<Object?> rawExpected =
                goldenJson['steps']! as List<Object?>;
            final List<BattleTraceStep> expectedTrace = <BattleTraceStep>[
              for (final Object? raw in rawExpected)
                () {
                  final LaplaceTraceStep s = LaplaceTraceStep.fromJson(
                    Map<String, Object?>.from(raw! as Map<Object?, Object?>),
                  );
                  return BattleTraceStep(
                    actionIndex: s.actionIndex,
                    wave: s.wave,
                    turn: s.turn,
                    actionId: s.actionId,
                    onFieldAllies: s.onFieldAllies,
                    backupAllies: s.backupAllies,
                    enemyTargetIndex: s.enemyTargetIndex,
                    playerTargetIndex: s.playerTargetIndex,
                    allyHp: s.allyHp,
                    enemyHp: s.enemyHp,
                    allyNp: s.allyNp,
                    npDelta: s.npDelta,
                    damageByTarget: s.damageByTarget,
                    criticalStarsX100: s.criticalStarsX100,
                    buffCounts: s.buffCounts,
                    waveChanged: s.waveChanged,
                    isBattleWin: s.isBattleWin,
                  );
                }(),
            ];

            final LaplaceReplayScenario replayScenario =
                LaplaceReplayScenario.fromJson(scenarioJson);
            final LaplaceBattleEngineAdapter adapter =
                LaplaceBattleEngineAdapter(defaultScenario: replayScenario);
            final BattleSessionCoordinator coordinator =
                BattleSessionCoordinator(engine: adapter);

            final BattleScenario battleScenario = BattleScenario(
              scenarioId: replayScenario.scenarioId,
              region: Region.jp,
              questId: DecimalId('${replayScenario.questId}'),
              phase: replayScenario.phase,
              enemyHash: 'synthetic-3wave-enemy-hash',
              dataVersion: replayScenario.dataVersion,
              templateRevision: 1,
              formation: <BattleFormationSlot>[
                BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100100')),
              ],
              actionIds: replayScenario.actionIds,
              rawEnginePayload: scenarioJson,
            );

            // Execute 2x concurrent sessions via single execution queue!
            final List<BattleSessionResult> results =
                await Future.wait<BattleSessionResult>(<Future<BattleSessionResult>>[
              coordinator.runSession(
                BattleSessionRequest(
                  sessionId: 's1',
                  context: RequestContext(
                    accountKey: AccountKey('jp:10001'),
                    requestId: 1,
                  ),
                  scenario: battleScenario,
                ),
              ),
              coordinator.runSession(
                BattleSessionRequest(
                  sessionId: 's2',
                  context: RequestContext(
                    accountKey: AccountKey('jp:10002'),
                    requestId: 2,
                  ),
                  scenario: battleScenario,
                ),
              ),
            ]);

            expect(results[0].isVictory, isTrue);
            expect(results[0].isVerifiedMinimumRoll, isTrue);
            expect(results[0].trace.length, equals(12));
            expect(results[0].exportedShareData, isNotNull);
            expect(
              diffBattleTraces(expectedTrace, results[0].trace),
              isNull,
              reason: 'Session 1 must match P0.04 golden with 0 field mismatches',
            );
            expect(
              diffBattleTraces(expectedTrace, results[1].trace),
              isNull,
              reason: 'Concurrent Session 2 must match P0.04 golden with 0 contamination',
            );

            // Missing skill lookup must fail offline with structured ShebaError(missingData).
            await expectLater(
              coordinator.verifySkillAvailable(DecimalId('99999999')),
              throwsA(
                isA<ShebaError>().having(
                  (e) => e.kind,
                  'kind',
                  ShebaFailureKind.missingData,
                ),
              ),
            );
          },
          createHttpClient: _ThrowingHttpOverrides().createHttpClient,
        );
      },
    );
  });
}
