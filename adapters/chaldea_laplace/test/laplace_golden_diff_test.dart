// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_chaldea_laplace/sheba_adapter_chaldea_laplace.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

final class _CountingOfflineHttpOverrides extends HttpOverrides {
  int outboundAttempts = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    outboundAttempts += 1;
    throw StateError(
      'Strict offline Laplace test forbids outbound HTTP requests.',
    );
  }
}

Map<String, Object?> _loadJsonFile(String relativePath) {
  final File file = File(relativePath);
  if (!file.existsSync()) {
    fail('Expected fixture file missing: ${file.absolute.path}');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

Map<String, Object?> _deepCopyMap(Map<String, Object?> src) {
  return jsonDecode(jsonEncode(src)) as Map<String, Object?>;
}

Future<T> _runStrictlyOffline<T>(Future<T> Function() body) async {
  final _CountingOfflineHttpOverrides overrides =
      _CountingOfflineHttpOverrides();
  try {
    return await HttpOverrides.runZoned<Future<T>>(
      body,
      createHttpClient: overrides.createHttpClient,
    );
  } finally {
    expect(
      overrides.outboundAttempts,
      0,
      reason: 'Laplace replay must never attempt outbound HTTP requests.',
    );
  }
}

void main() {
  const String scenarioPath =
      '../../tests/fixtures/laplace/synthetic_3wave_scenario.json';
  const String goldenPath =
      '../../tests/fixtures/laplace/golden_3wave_min_roll.json';

  final RequestContext syntheticCtx = RequestContext(
    accountKey: AccountKey('acct-synthetic-jp'),
    requestId: 1,
  );

  group('P0.04 Chaldea Laplace differential probe', () {
    test(
      'matches unmodified upstream Chaldea 980ee5c golden trace with 0 diff offline',
      () async {
        final Map<String, Object?> rawScenario = _loadJsonFile(scenarioPath);
        final Map<String, Object?> rawGolden = _loadJsonFile(goldenPath);

        expect(rawGolden['upstreamCommit'], LaplaceUpstreamPin.commit);
        expect(rawGolden['randomRoll'], LaplaceUpstreamPin.attackRateRandomMin);
        expect(
          rawGolden['generator'],
          'unmodified_upstream_chaldea_980ee5c_test',
        );

        final List<LaplaceTraceStep> expectedSteps =
            (rawGolden['steps']! as List<Object?>)
                .map(
                  (Object? e) =>
                      LaplaceTraceStep.fromJson(e! as Map<String, Object?>),
                )
                .toList(growable: false);

        final LaplaceReplayScenario scenario =
            LaplaceReplayScenario.fromJson(rawScenario);
        final MemoryBattleLoggerPort loggerPort = MemoryBattleLoggerPort();
        final LaplaceBattleEngine engine = LaplaceBattleEngine(
          scenario: scenario,
          loggerPort: loggerPort,
        );

        final LaplaceCatalogAdapter catalog = engine.loadCatalog();
        expect(catalog.dataVersion.version, 'synthetic-laplace-v1');
        expect(catalog.hasServant(DecimalId('100101')), isTrue);
        expect(catalog.hasServant(DecimalId('999999')), isFalse);
        expect(catalog.hasSkill(DecimalId('300101')), isTrue);
        expect(catalog.hasSkill(DecimalId('999999')), isFalse);
        expect(catalog.hasQuestPhase(DecimalId('91001'), 1), isTrue);
        expect(catalog.hasQuestPhase(DecimalId('91001'), 2), isFalse);

        final List<LaplaceTraceStep> actualSteps = await _runStrictlyOffline(
          () => engine.simulate(scenario.buildRequest(context: syntheticCtx)),
        );

        final LaplaceTraceMismatch? diff =
            diffLaplaceTraces(expectedSteps, actualSteps);
        expect(diff, isNull, reason: diff?.toString());

        // Explicit behavioral assertions across all 3 waves.
        expect(actualSteps.length, 12);
        // Wave 1 AoE Arts NP wipe + wave transition + full refund.
        expect(actualSteps[3].waveChanged, isTrue);
        expect(actualSteps[3].wave, 2);
        expect(actualSteps[3].damageByTarget, const <int>[78496, 78496, 78496]);
        expect(actualSteps[3].allyNp[0], 10000);
        // Wave 2 AoE NP + follow-up face-card finish on mid-boss.
        expect(actualSteps[6].waveChanged, isTrue);
        expect(actualSteps[6].wave, 3);
        expect(actualSteps[6].damageByTarget, const <int>[113034, 145587, 0]);
        // Wave 3 Order Change swaps Support A (100201) out for Support B (100401).
        expect(
          actualSteps[7].onFieldAllies,
          const <String?>['100101', '100401', '100301'],
        );
        expect(
          actualSteps[7].backupAllies,
          const <String?>['100201', null, null],
        );
        // Wave 3 OC+1 NP chain clears boss and wins battle.
        expect(actualSteps.last.isBattleWin, isTrue);
        expect(actualSteps.last.enemyHp, const <int>[0, 0, 0]);
        expect(
          actualSteps.last.damageByTarget,
          const <int>[252309, 394909, 0],
        );
      },
    );

    test(
      'enforces random=900 and ignores recorded random=1099 and damageSelections',
      () async {
        final Map<String, Object?> rawScenario =
            _deepCopyMap(_loadJsonFile(scenarioPath));
        final Map<String, Object?> rawGolden = _loadJsonFile(goldenPath);
        final List<LaplaceTraceStep> expectedSteps =
            (rawGolden['steps']! as List<Object?>)
                .map(
                  (Object? e) =>
                      LaplaceTraceStep.fromJson(e! as Map<String, Object?>),
                )
                .toList(growable: false);

        // Tamper every action to request max roll (1099) + tailoredExecution
        // and inject recorded custom damageSelections into delegate payload.
        final List<Object?> actions = rawScenario['actions']! as List<Object?>;
        for (final Object? entry in actions) {
          final Map<String, Object?> actionMap = entry! as Map<String, Object?>;
          final Map<String, Object?> opts =
              actionMap['options']! as Map<String, Object?>;
          opts['random'] = 1099;
          opts['tailoredExecution'] = true;
        }
        final Map<String, Object?> delegateMap =
            rawScenario['delegate']! as Map<String, Object?>;
        delegateMap['damageSelections'] = <int>[1099, 1085, 1099, 1099];

        final LaplaceReplayScenario tamperedScenario =
            LaplaceReplayScenario.fromJson(rawScenario);
        final LaplaceBattleEngine engine =
            LaplaceBattleEngine(scenario: tamperedScenario);

        final List<LaplaceTraceStep> actualSteps = await _runStrictlyOffline(
          () => engine.simulate(
            tamperedScenario.buildRequest(context: syntheticCtx),
          ),
        );

        final LaplaceTraceMismatch? diff =
            diffLaplaceTraces(expectedSteps, actualSteps);
        expect(
          diff,
          isNull,
          reason: 'Minimum roll (900) must override recorded random/damageSelections: $diff',
        );
      },
    );

    test(
      'differential comparator pinpoints exact Wave, Turn, Action, and field',
      () {
        final Map<String, Object?> rawGolden = _loadJsonFile(goldenPath);
        final List<LaplaceTraceStep> expected =
            (rawGolden['steps']! as List<Object?>)
                .map(
                  (Object? e) =>
                      LaplaceTraceStep.fromJson(e! as Map<String, Object?>),
                )
                .toList(growable: false);

        // Mutate damageByTarget on Action 3 (Wave 2, Turn 2 post-action state).
        final List<LaplaceTraceStep> mutatedDamage =
            List<LaplaceTraceStep>.of(expected);
        final Map<String, Object?> step3Json = expected[3].toJson();
        step3Json['damageByTarget'] = const <int>[78497, 78496, 78496];
        mutatedDamage[3] = LaplaceTraceStep.fromJson(step3Json);

        final LaplaceTraceMismatch? dmgMismatch =
            diffLaplaceTraces(expected, mutatedDamage);
        expect(dmgMismatch, isNotNull);
        expect(dmgMismatch!.wave, expected[3].wave);
        expect(dmgMismatch.turn, expected[3].turn);
        expect(dmgMismatch.actionIndex, 3);
        expect(dmgMismatch.field, 'damageByTarget');
        expect(
          dmgMismatch.toString(),
          startsWith(
            'Wave ${expected[3].wave}, Turn ${expected[3].turn}, Action 3, field damageByTarget:',
          ),
        );

        // Mutate trace length.
        final LaplaceTraceMismatch? lenMismatch =
            diffLaplaceTraces(expected, expected.sublist(0, expected.length - 1));
        expect(lenMismatch, isNotNull);
        expect(lenMismatch!.field, 'traceLength');
      },
    );

    test(
      'repeatability: identical outputs across repeated and concurrent isolated sessions',
      () async {
        final Map<String, Object?> rawScenario = _loadJsonFile(scenarioPath);
        final LaplaceReplayScenario scenarioA =
            LaplaceReplayScenario.fromJson(_deepCopyMap(rawScenario));

        // Build a concurrent session B with modified W1 enemy HP to verify
        // Zone-scoped context isolates `db.gameData` with zero cross-leakage.
        final Map<String, Object?> rawScenarioB = _deepCopyMap(rawScenario);
        final Map<String, Object?> gdB =
            rawScenarioB['gameData']! as Map<String, Object?>;
        final Map<String, Object?> qpMapB =
            gdB['questPhases']! as Map<String, Object?>;
        final Map<String, Object?> qpB =
            qpMapB['9100101']! as Map<String, Object?>;
        final List<Object?> stagesB = qpB['stages']! as List<Object?>;
        final Map<String, Object?> stage1B =
            stagesB[0]! as Map<String, Object?>;
        final List<Object?> enemies1B = stage1B['enemies']! as List<Object?>;
        (enemies1B[0]! as Map<String, Object?>)['hp'] = 25000;
        final LaplaceReplayScenario scenarioB =
            LaplaceReplayScenario.fromJson(rawScenarioB);

        final List<LaplaceTraceStep> run1 = await _runStrictlyOffline(
          () => LaplaceBattleEngine(scenario: scenarioA)
              .simulate(scenarioA.buildRequest(context: syntheticCtx)),
        );
        final List<LaplaceTraceStep> run2 = await _runStrictlyOffline(
          () => LaplaceBattleEngine(scenario: scenarioA)
              .simulate(scenarioA.buildRequest(context: syntheticCtx)),
        );

        expect(
          jsonEncode(run1.map((LaplaceTraceStep s) => s.toJson()).toList()),
          jsonEncode(run2.map((LaplaceTraceStep s) => s.toJson()).toList()),
        );

        // Concurrent interleaved run A vs modified B.
        final List<List<LaplaceTraceStep>> concurrent =
            await _runStrictlyOffline(
          () => Future.wait<List<LaplaceTraceStep>>(<Future<List<LaplaceTraceStep>>>[
            LaplaceBattleEngine(scenario: scenarioA)
                .simulate(scenarioA.buildRequest(context: syntheticCtx)),
            LaplaceBattleEngine(scenario: scenarioB)
                .simulate(scenarioB.buildRequest(context: syntheticCtx)),
          ]),
        );

        expect(diffLaplaceTraces(run1, concurrent[0]), isNull);
        expect(concurrent[0][0].enemyHp[0], 24000);
        expect(concurrent[1][0].enemyHp[0], 25000);
      },
    );

    test(
      'negative test 1: missing skill fails with ShebaFailureKind.missingData and zero network/dialog',
      () async {
        final LaplaceReplayScenario scenario =
            LaplaceReplayScenario.fromJson(_loadJsonFile(scenarioPath));
        final LaplaceBattleEngine engine =
            LaplaceBattleEngine(scenario: scenario);

        // Path A: direct BattleData.loadSkill(999999)
        await _runStrictlyOffline(() async {
          await expectLater(
            () => engine.probeLoadSkill(999999),
            throwsA(
              isA<ShebaError>()
                  .having(
                    (ShebaError e) => e.kind,
                    'kind',
                    ShebaFailureKind.missingData,
                  )
                  .having(
                    (ShebaError e) => e.causeCode,
                    'causeCode',
                    'laplace.missing_skill',
                  ),
            ),
          );
        });

        // Path B: hidden quest overwriteEquip.toMysticCode() -> AtlasApi.skill
        final Map<String, Object?> rawOverwrite =
            _deepCopyMap(_loadJsonFile(scenarioPath));
        final Map<String, Object?> gd =
            rawOverwrite['gameData']! as Map<String, Object?>;
        final Map<String, Object?> qpMap =
            gd['questPhases']! as Map<String, Object?>;
        final Map<String, Object?> qp =
            qpMap['9100101']! as Map<String, Object?>;
        qp['extraDetail'] = <String, Object?>{
          'overwriteEquipSkills': <String, Object?>{
            'skills': <Object?>[
              <String, Object?>{'id': 999999, 'lv': 10, 'condId': 0},
            ],
          },
        };
        final LaplaceReplayScenario overwriteScenario =
            LaplaceReplayScenario.fromJson(rawOverwrite);

        await _runStrictlyOffline(() async {
          await expectLater(
            () => LaplaceBattleEngine(scenario: overwriteScenario)
                .simulate(overwriteScenario.buildRequest(context: syntheticCtx)),
            throwsA(
              isA<ShebaError>()
                  .having(
                    (ShebaError e) => e.kind,
                    'kind',
                    ShebaFailureKind.missingData,
                  )
                  .having(
                    (ShebaError e) => e.causeCode,
                    'causeCode',
                    'laplace.missing_skill',
                  ),
            ),
          );
        });
      },
    );

    test(
      'negative test 2: missing user decision (replaceMember) fails with ShebaError and zero dialog/fallback',
      () async {
        final Map<String, Object?> rawMissingDecision =
            _deepCopyMap(_loadJsonFile(scenarioPath));
        rawMissingDecision['delegate'] = <String, Object?>{
          'replaceMemberIndexes': <Object?>[],
        };
        final LaplaceReplayScenario missingDecisionScenario =
            LaplaceReplayScenario.fromJson(rawMissingDecision);

        await _runStrictlyOffline(() async {
          await expectLater(
            () => LaplaceBattleEngine(scenario: missingDecisionScenario)
                .simulate(
              missingDecisionScenario.buildRequest(context: syntheticCtx),
            ),
            throwsA(
              isA<ShebaError>()
                  .having(
                    (ShebaError e) => e.kind,
                    'kind',
                    ShebaFailureKind.invalidInput,
                  )
                  .having(
                    (ShebaError e) => e.causeCode,
                    'causeCode',
                    'laplace.missing_decision.replaceMember',
                  )
                  .having(
                    (ShebaError e) => e.diagnosticDetail,
                    'diagnosticDetail',
                    'actionIndex=7',
                  ),
            ),
          );
        });
      },
    );
  });
}
