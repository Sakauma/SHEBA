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
    throw StateError('Network access is strictly forbidden during P5.02 offline verification');
  }
}

Map<String, Object?> _deepCloneJsonMap(Map<Object?, Object?> src) =>
    <String, Object?>{
      for (final MapEntry<Object?, Object?> e in src.entries)
        '${e.key}': _deepCloneJsonValue(e.value),
    };

Object? _deepCloneJsonValue(Object? v) {
  if (v is Map<Object?, Object?>) return _deepCloneJsonMap(v);
  if (v is List<Object?>) {
    return <Object?>[for (final Object? x in v) _deepCloneJsonValue(x)];
  }
  return v;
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

  group('P5.02 Real Laplace Minimum-Roll & Turn-by-Turn Verification', () {
    test(
      'clamps tampered high-roll/damageSelections to 900 without mutating original, detects min-roll kill failure on boosted boss HP, matches standalone NP vs full battle hit-1, and pauses cleanly on missing replaceMember',
      () async {
        await HttpOverrides.runZoned<Future<void>>(
          () async {
            final String root = repoRoot();
            final Map<String, Object?> baseJson = Map<String, Object?>.from(
              jsonDecode(
                File('$root/tests/fixtures/laplace/synthetic_3wave_scenario.json')
                    .readAsStringSync(),
              ) as Map<Object?, Object?>,
            );
            final Map<String, Object?> goldenJson = Map<String, Object?>.from(
              jsonDecode(
                File('$root/tests/fixtures/laplace/golden_3wave_min_roll.json')
                    .readAsStringSync(),
              ) as Map<Object?, Object?>,
            );
            final List<BattleTraceStep> expectedSteps = <BattleTraceStep>[
              for (final Object? raw in goldenJson['steps']! as List<Object?>)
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

            final RequestContext ctx = RequestContext(
              accountKey: AccountKey('jp:10001'),
              requestId: 1,
            );
            final LaplaceBattleEngineAdapter adapter =
                LaplaceBattleEngineAdapter();
            final BattleTurnVerifier verifier = BattleTurnVerifier(
              coordinator: BattleSessionCoordinator(engine: adapter),
            );

            // 1) Tamper actions with random=1099 & tailoredExecution=true and
            //    inject fake damageSelections=[999999] into delegate!
            final Map<String, Object?> tamperedJson = _deepCloneJsonMap(baseJson);
            for (final Object? rawAct in tamperedJson['actions']! as List<Object?>) {
              final Map<String, Object?> act = rawAct! as Map<String, Object?>;
              final Map<String, Object?> opts =
                  (act['options'] as Map<String, Object?>?) ?? <String, Object?>{};
              opts['random'] = 1099;
              opts['tailoredExecution'] = true;
              act['options'] = opts;
            }
            final Map<String, Object?> del =
                (tamperedJson['delegate'] as Map<String, Object?>?) ??
                    <String, Object?>{};
            del['damageSelections'] = <int>[999999];
            tamperedJson['delegate'] = del;

            final LaplaceReplayScenario tamperedReplay =
                LaplaceReplayScenario.fromJson(tamperedJson);
            final BattleScenario tamperedScenario = BattleScenario(
              scenarioId: tamperedReplay.scenarioId,
              region: Region.jp,
              questId: DecimalId('${tamperedReplay.questId}'),
              phase: tamperedReplay.phase,
              enemyHash: 'synthetic-3wave-hash',
              dataVersion: tamperedReplay.dataVersion,
              templateRevision: 1,
              formation: <BattleFormationSlot>[
                BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
              ],
              actionIds: tamperedReplay.actionIds,
              rawEnginePayload: tamperedJson,
            );

            final BattleVerificationReport tamperedReport =
                await verifier.verifyMinimumRoll(
              sessionId: 's1',
              context: ctx,
              scenario: tamperedScenario,
            );

            expect(tamperedReport.status, equals(BattleVerificationStatus.verifiedWin));
            expect(tamperedReport.minRollEnforced, isTrue);
            expect(tamperedReport.randomRollUsed, equals(900));
            expect(tamperedReport.clampedHighRollActionCount, equals(12));
            expect(tamperedReport.strippedCustomDamageSelections, isTrue);
            expect(diffBattleTraces(expectedSteps, tamperedReport.steps), isNull);

            // Original tamperedScenario payload remains 100% immutable!
            final Map<String, Object?> origFirstAct =
                (tamperedScenario.rawEnginePayload!['actions']! as List<Object?>)
                    .first! as Map<String, Object?>;
            expect(
              (origFirstAct['options']! as Map<String, Object?>)['random'],
              equals(1099),
            );

            // 2) Standalone NP (Wave 1 Turn 1 skills + Wave 1 NP only) == Full
            //    battle Wave 1 Turn 1 NP damage under identical preconditions!
            final int w1AttackIdx = tamperedReport.steps.indexWhere(
              (BattleTraceStep s) => s.damageByTarget.any((int d) => d > 0),
            );
            expect(w1AttackIdx, greaterThan(0));

            final Map<String, Object?> standaloneJson = _deepCloneJsonMap(baseJson);
            final List<Object?> prefixActions =
                (standaloneJson['actions']! as List<Object?>)
                    .sublist(0, w1AttackIdx + 1);
            standaloneJson['actions'] = prefixActions;
            standaloneJson['actionIds'] =
                (standaloneJson['actionIds']! as List<Object?>)
                    .sublist(0, w1AttackIdx + 1);

            final BattleScenario standaloneScenario = BattleScenario(
              scenarioId: 'standalone_w1_np',
              region: Region.jp,
              questId: DecimalId('${tamperedReplay.questId}'),
              phase: tamperedReplay.phase,
              enemyHash: 'synthetic-3wave-hash',
              dataVersion: tamperedReplay.dataVersion,
              templateRevision: 1,
              formation: <BattleFormationSlot>[
                BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
              ],
              actionIds: <String>[
                for (final Object? id in standaloneJson['actionIds']! as List<Object?>)
                  '$id',
              ],
              rawEnginePayload: standaloneJson,
            );

            final parity = await verifier.verifyStandaloneNpAgainstFullBattle(
              standaloneSessionId: 's2',
              fullBattleSessionId: 's3',
              context: ctx.nextRequest(requestId: 2),
              standaloneNpScenario: standaloneScenario,
              fullBattleScenario: tamperedScenario,
              standaloneAttackActionIndex: w1AttackIdx,
              fullBattleAttackActionIndex: w1AttackIdx,
              targetSlot: 0,
            );
            expect(parity.exactMatch, isTrue);
            expect(parity.standaloneDamage, equals(parity.fullBattleDamage));
            expect(parity.standaloneDamage, greaterThan(0));

            // 3) Measure exact full-chain 0.9x min-roll damage on Wave 3 boss
            //    (with non-dying 5,000,000 HP), then tune boss HP to
            //    exactMinDmg + 500 (survives 0.9x by 500 HP, would die at 1.1x!)
            //    and assert verifiedNotCleared + survivingEnemyHp.first == 500!
            Map<String, Object?> withBossHp(int hp) {
              final Map<String, Object?> copy = _deepCloneJsonMap(baseJson);
              final Map<String, Object?> gd =
                  copy['gameData']! as Map<String, Object?>;
              final Map<String, Object?> questPhases =
                  gd['questPhases']! as Map<String, Object?>;
              final Map<String, Object?> phaseObj =
                  questPhases.values.first! as Map<String, Object?>;
              final List<Object?> stages = phaseObj['stages']! as List<Object?>;
              final Map<String, Object?> finalStage =
                  stages.last! as Map<String, Object?>;
              final List<Object?> finalEnemies =
                  finalStage['enemies']! as List<Object?>;
              final Map<String, Object?> boss =
                  finalEnemies.first! as Map<String, Object?>;
              boss['hp'] = hp;
              return copy;
            }

            final BattleVerificationReport probeBossReport =
                await verifier.verifyMinimumRoll(
              sessionId: 's4a',
              context: ctx.nextRequest(requestId: 4),
              scenario: BattleScenario(
                scenarioId: 'probe_boss_chain_min_dmg',
                region: Region.jp,
                questId: DecimalId('${tamperedReplay.questId}'),
                phase: tamperedReplay.phase,
                enemyHash: 'probe-boss-hash',
                dataVersion: tamperedReplay.dataVersion,
                templateRevision: 1,
                formation: <BattleFormationSlot>[
                  BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
                ],
                actionIds: tamperedReplay.actionIds,
                rawEnginePayload: withBossHp(5000000),
              ),
            );
            final int fullChainMinDmg =
                5000000 - probeBossReport.survivingEnemyHp.first;
            expect(fullChainMinDmg, greaterThan(0));

            final BattleScenario tightHpScenario = BattleScenario(
              scenarioId: 'tight_hp_survives_min_roll',
              region: Region.jp,
              questId: DecimalId('${tamperedReplay.questId}'),
              phase: tamperedReplay.phase,
              enemyHash: 'tight-hp-hash',
              dataVersion: tamperedReplay.dataVersion,
              templateRevision: 1,
              formation: <BattleFormationSlot>[
                BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
              ],
              actionIds: tamperedReplay.actionIds,
              rawEnginePayload: withBossHp(fullChainMinDmg + 500),
            );
            final BattleVerificationReport tightReport =
                await verifier.verifyMinimumRoll(
              sessionId: 's4',
              context: ctx.nextRequest(requestId: 5),
              scenario: tightHpScenario,
            );
            expect(
              tightReport.status,
              equals(BattleVerificationStatus.verifiedNotCleared),
            );
            expect(tightReport.isBattleWin, isFalse);
            expect(tightReport.survivingEnemyHp.first, equals(500));

            // 4) Missing replaceMember decision -> structured pausedMissingDecision!
            final Map<String, Object?> missingDecJson = _deepCloneJsonMap(baseJson);
            missingDecJson['delegate'] = <String, Object?>{};
            final BattleScenario missingDecScenario = BattleScenario(
              scenarioId: 'missing_replace_decision',
              region: Region.jp,
              questId: DecimalId('${tamperedReplay.questId}'),
              phase: tamperedReplay.phase,
              enemyHash: 'synthetic-3wave-hash',
              dataVersion: tamperedReplay.dataVersion,
              templateRevision: 1,
              formation: <BattleFormationSlot>[
                BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
              ],
              actionIds: tamperedReplay.actionIds,
              rawEnginePayload: missingDecJson,
            );
            final BattleVerificationReport pausedReport =
                await verifier.verifyMinimumRoll(
              sessionId: 's5',
              context: ctx.nextRequest(requestId: 5),
              scenario: missingDecScenario,
            );
            expect(
              pausedReport.status,
              equals(BattleVerificationStatus.pausedMissingDecision),
            );
            expect(pausedReport.isBattleWin, isFalse);
            expect(pausedReport.missingDecisionActionIndex, isNotNull);
          },
          createHttpClient: _ThrowingHttpOverrides().createHttpClient,
        );
      },
    );
  });
}
