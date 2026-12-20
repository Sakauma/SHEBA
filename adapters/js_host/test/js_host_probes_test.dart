// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_bond_js/sheba_adapter_bond_js.dart';
import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_adapter_js_host/sheba_adapter_js_host.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

Map<String, Object?> _readJson(String relativePath) {
  final File file = File(relativePath);
  if (!file.existsSync()) {
    fail('Missing fixture file: ${file.absolute.path}');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

Map<String, Object?> _deepClone(Map<String, Object?> src) =>
    jsonDecode(jsonEncode(src)) as Map<String, Object?>;

/// Runs the unmodified original JS source in Node for live cross-engine
/// field-for-field comparison against embedded QuickJS.
Future<Map<String, Object?>> _runNodeReference(
  String probe,
  Map<String, Object?> payload,
) async {
  final Directory tempDir = Directory.systemTemp.createTempSync('sheba_p05_');
  try {
    final File payloadFile = File('${tempDir.path}/payload.json');
    payloadFile.writeAsStringSync(jsonEncode(payload));
    final ProcessResult res = await Process.run(
      'node',
      <String>['tool/node_reference.cjs', probe, payloadFile.path],
      runInShell: false,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode != 0) {
      fail('Node reference ($probe) failed (exit ${res.exitCode}): ${res.stderr}');
    }
    return jsonDecode('${res.stdout}') as Map<String, Object?>;
  } finally {
    tempDir.deleteSync(recursive: true);
  }
}

Future<String> _runNodeReferenceError(
  String probe,
  Map<String, Object?> payload,
) async {
  final Directory tempDir = Directory.systemTemp.createTempSync('sheba_p05_');
  try {
    final File payloadFile = File('${tempDir.path}/payload.json');
    payloadFile.writeAsStringSync(jsonEncode(payload));
    final ProcessResult res = await Process.run(
      'node',
      <String>['tool/node_reference.cjs', probe, payloadFile.path],
      runInShell: false,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode == 0) {
      fail('Expected Node reference ($probe) to fail, got stdout: ${res.stdout}');
    }
    return '${res.stderr}';
  } finally {
    tempDir.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P0.05 embedded Windows x64 QuickJS host & three domain probes', () {
    test(
      'Probe 1 (sheba.js): winter fixture matches Node field-for-field via Flutter rootBundle',
      () async {
        final Map<String, Object?> winter =
            _readJson('../../packages/optimizer/fixtures/winter.json');
        final Map<String, Object?> requestPayload = <String, Object?>{
          'input': winter,
          'options': <String, Object?>{'mode': 'balanced'},
        };

        final Map<String, Object?> nodeResult =
            await _runNodeReference('optimizer', requestPayload);

        final JsOptimizerClient client = JsOptimizerClient();
        addTearDown(client.dispose);
        await client.initialize(bundle: rootBundle);

        final Map<String, Object?> qjsResult = await client.solve(
          input: winter,
          options: const <String, Object?>{'mode': 'balanced'},
        );

        // Full structural field-for-field equality with Node.
        expect(qjsResult, equals(nodeResult));

        // Explicit P0.05 acceptance assertions on winter fixture.
        expect(qjsResult['status'], 'optimal');
        final Map<String, Object?> plan = Map<String, Object?>.from(
          qjsResult['plan']! as Map<Object?, Object?>,
        );
        expect(plan['runs'], 5);
        expect(plan['stones'], 3);
        expect(plan['switches'], 1);
        final Map<String, Object?> returned = Map<String, Object?>.from(
          plan['returned']! as Map<Object?, Object?>,
        );
        expect(returned, <String, Object?>{'gold': 0, 'blue': 1});
        final Map<String, Object?> materials = Map<String, Object?>.from(
          plan['materials']! as Map<Object?, Object?>,
        );
        expect(materials, <String, Object?>{'X': 4000, 'Y': 2000});
        // Step 0 triggers ribbon box1 reward returning blue apple=1 & item Y=1000.
        final List<Object?> steps = plan['steps']! as List<Object?>;
        final Map<String, Object?> step0After = Map<String, Object?>.from(
          (steps.first! as Map<Object?, Object?>)['after']!
              as Map<Object?, Object?>,
        );
        expect(step0After['returned'], <String, Object?>{'gold': 0, 'blue': 1});
        expect(step0After['materials'], <String, Object?>{'X': 2000, 'Y': 1000});
        final Map<String, Object?> bond = Map<String, Object?>.from(
          plan['bond']! as Map<Object?, Object?>,
        );
        expect(bond, <String, Object?>{'A': 400, 'B': 200});
        expect(plan['totalBond'], 600);
      },
    );

    test(
      'Probe 2 (bond/engine.js): crossing, claimed, shortfall & disabled dreamfire match Node',
      () async {
        final Map<String, Object?> fixture = _readJson(
          '../../tests/fixtures/bond/synthetic_quartz_threshold.json',
        );
        final Map<String, Object?> catalog = Map<String, Object?>.from(
          fixture['catalog']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> cases = Map<String, Object?>.from(
          fixture['cases']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> crossCase = Map<String, Object?>.from(
          cases['crossThreshold']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> claimedCase = Map<String, Object?>.from(
          cases['alreadyClaimed']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> shortfallCase = Map<String, Object?>.from(
          cases['shortfallPoints']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> baseConfig = Map<String, Object?>.from(
          crossCase['config']! as Map<Object?, Object?>,
        );

        // Enforce 1 locked slot (servant 701) + 1 adjustable slot right at threshold.
        final Map<String, Object?> config = _deepClone(baseConfig);
        config['formations'] = <Object?>[
          <Object?>[
            <String, Object?>{'servant': 701, 'allowFixed15': false},
            <String, Object?>{'allowFixed15': false},
          ],
        ];
        config['autoLanterns'] = 0;
        config['manualLanterns'] = <Object?>[];

        final JsBondClient client = JsBondClient();
        addTearDown(client.dispose);
        await client.initialize(bundle: rootBundle);

        for (final MapEntry<String, Map<String, Object?>> entry
            in <String, Map<String, Object?>>{
          'crossThreshold': crossCase,
          'alreadyClaimed': claimedCase,
          'shortfallPoints': shortfallCase,
        }.entries) {
          final Map<String, Object?> account = Map<String, Object?>.from(
            entry.value['account']! as Map<Object?, Object?>,
          );
          final Map<String, Object?> expected = Map<String, Object?>.from(
            entry.value['expected']! as Map<Object?, Object?>,
          );

          final Map<String, Object?> nodeOut = await _runNodeReference(
            'bond',
            <String, Object?>{
              'catalog': catalog,
              'account': account,
              'config': config,
            },
          );
          final Map<String, Object?> qjsOut = await client.planRaw(
            catalog: catalog,
            account: account,
            config: config,
          );

          // Exact field-for-field equivalence between Node & Windows QuickJS.
          expect(qjsOut, equals(nodeOut), reason: 'Bond case ${entry.key}');

          final BondPlanResult typed = JsBondClient.toBondPlanResult(qjsOut);
          typed.assertFormalNoUnconfirmedUnlocks();
          expect(typed.quartz, expected['quartz'], reason: entry.key);
          expect(typed.feedsCount, 0, reason: entry.key);
          expect(typed.runs, 1, reason: entry.key);
          expect(typed.totalBond, 24, reason: entry.key);
          expect(typed.proven, isTrue, reason: entry.key);
          final List<Object?> steps = qjsOut['steps']! as List<Object?>;
          final Map<String, Object?> step0 = Map<String, Object?>.from(
            steps.first! as Map<Object?, Object?>,
          );
          expect(step0['members'], const <int>[701, 702], reason: entry.key);
        }

        // Negative guards: speculative dreamfire configs MUST be rejected in formal mode.
        final Map<String, Object?> autoLanternCfg = _deepClone(config);
        autoLanternCfg['autoLanterns'] = 1;
        final Map<String, Object?> manualLanternCfg = _deepClone(config);
        manualLanternCfg['manualLanterns'] = <int>[702];
        final Map<String, Object?> lanternsModeCfg = _deepClone(config);
        lanternsModeCfg['mode'] = 'lanterns';
        final Map<String, Object?> catchUpCfg = _deepClone(config);
        catchUpCfg['lanternCatchUpIds'] = <int>[702];
        final Map<String, Object?> allowFixed15Cfg = _deepClone(config);
        allowFixed15Cfg['formations'] = <Object?>[
          <Object?>[
            <String, Object?>{'servant': 701, 'allowFixed15': true},
            <String, Object?>{'allowFixed15': false},
          ],
        ];
        final Map<String, Object?> legacySlotsFixed15Cfg = _deepClone(config);
        legacySlotsFixed15Cfg.remove('formations');
        legacySlotsFixed15Cfg['slots'] = <Object?>[
          <String, Object?>{'servant': 701, 'allowFixed15': true},
        ];
        for (final Map<String, Object?> forbiddenCfg in <Map<String, Object?>>[
          autoLanternCfg,
          manualLanternCfg,
          lanternsModeCfg,
          catchUpCfg,
          allowFixed15Cfg,
          legacySlotsFixed15Cfg,
        ]) {
          await expectLater(
            () => client.planRaw(
              catalog: catalog,
              account: Map<String, Object?>.from(
                crossCase['account']! as Map<Object?, Object?>,
              ),
              config: forbiddenCfg,
            ),
            throwsA(
              isA<ShebaError>()
                  .having(
                    (ShebaError e) => e.kind,
                    'kind',
                    ShebaFailureKind.inputConflict,
                  )
                  .having(
                    (ShebaError e) => e.causeCode,
                    'causeCode',
                    'bond.formal_dreamfire_forbidden',
                  ),
            ),
          );
        }

        // P3.01 regression: already-unlocked Lv11 servant (`maxRank: 11`,
        // `result['lanterns'] == 1`, `result['feeds'] == []`) MUST succeed in
        // formal mode and match Node field-for-field (+30 SQ on Lv11 crossing)!
        final Map<String, Object?> alreadyUnlockedAccount = <String, Object?>{
          'servants': <Object?>[
            <String, Object?>{
              'id': 701,
              'points': 737,
              'rank': 6,
              'maxRank': 10,
              'ascension': 4,
              'grand': false,
            },
            <String, Object?>{
              'id': 702,
              'points': 1315,
              'rank': 10,
              'maxRank': 11,
              'ascension': 4,
              'grand': false,
            },
          ],
          'inventory': const <Object?>[],
        };
        final Map<String, Object?> unlockedCfg = _deepClone(config);
        unlockedCfg['level'] = 15;
        final Map<String, Object?> unlockedNodeOut = await _runNodeReference(
          'bond',
          <String, Object?>{
            'catalog': catalog,
            'account': alreadyUnlockedAccount,
            'config': unlockedCfg,
          },
        );
        final Map<String, Object?> unlockedQjsOut = await client.planRaw(
          catalog: catalog,
          account: alreadyUnlockedAccount,
          config: unlockedCfg,
          enforceFormalNoDreamfire: true,
        );
        expect(unlockedQjsOut, equals(unlockedNodeOut));
        expect(unlockedQjsOut['lanterns'], equals(1));
        expect(unlockedQjsOut['quartz'], equals(30));
        expect(
          (unlockedQjsOut['feeds'] as List<Object?>?) ?? const <Object?>[],
          isEmpty,
        );
      },
    );

    test(
      'Probe 3 (converter/convert.js): 3W3T, 3W4T (2+1+1), and missing actions match Node',
      () async {
        final Map<String, Object?> fixture = _readJson(
          '../../tests/fixtures/converter/synthetic_3wave_team.json',
        );
        final Map<String, Object?> mappingData = Map<String, Object?>.from(
          fixture['mappingData']! as Map<Object?, Object?>,
        );
        final List<List<int>> waveSlots =
            (fixture['waveSlots']! as List<Object?>)
                .map(
                  (Object? row) => (row! as List<Object?>)
                      .map((Object? e) => (e! as num).toInt())
                      .toList(growable: false),
                )
                .toList(growable: false);
        final Map<String, Object?> team3W3T = Map<String, Object?>.from(
          fixture['team3Wave3Turn']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> team3W4T = Map<String, Object?>.from(
          fixture['team3Wave4Turn']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> teamMissing = Map<String, Object?>.from(
          fixture['teamMissingActions']! as Map<Object?, Object?>,
        );
        final Map<String, Object?> expected3W3T = Map<String, Object?>.from(
          fixture['expected3Wave3Turn']! as Map<Object?, Object?>,
        );

        final JsConverterClient client = JsConverterClient();
        addTearDown(client.dispose);
        await client.initialize(bundle: rootBundle);

        // Case 1: 3-wave / 3-turn
        final Map<String, Object?> node3W3T = await _runNodeReference(
          'converter',
          <String, Object?>{
            'mappingData': mappingData,
            'team': team3W3T,
            'options': <String, Object?>{
              'server': 'CH',
              'waveTurns': const <int>[1, 1, 1],
              '__waveSlots': waveSlots,
              'emitStrategy': true,
            },
          },
        );
        final Map<String, Object?> qjs3W3T = await client.convertTeamRaw(
          mappingData: mappingData,
          team: team3W3T,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: waveSlots,
        );
        expect(qjs3W3T, equals(node3W3T));
        final Map<String, Object?> json3W3T = Map<String, Object?>.from(
          qjs3W3T['json']! as Map<Object?, Object?>,
        );
        expect(json3W3T['master_equip'], expected3W3T['master_equip']);
        expect(json3W3T['assistIdx'], expected3W3T['assistIdx']);
        expect(
          <Object?>[
            json3W3T['round1_turns'],
            json3W3T['round2_turns'],
            json3W3T['round3_turns'],
          ],
          expected3W3T['roundTurns'],
        );
        expect(
          <Object?>[
            json3W3T['round1_turn0_np'],
            json3W3T['round2_turn0_np'],
            json3W3T['round3_turn0_np'],
          ],
          expected3W3T['nps'],
        );
        expect(
          <Object?>[
            json3W3T['round1_turn0_skill'],
            json3W3T['round2_turn0_skill'],
            json3W3T['round3_turn0_skill'],
          ],
          expected3W3T['skills'],
        );

        // Case 2: 3-wave / 4-turn (2+1+1)
        final Map<String, Object?> node3W4T = await _runNodeReference(
          'converter',
          <String, Object?>{
            'mappingData': mappingData,
            'team': team3W4T,
            'options': <String, Object?>{
              'server': 'CH',
              'waveTurns': const <int>[2, 1, 1],
              '__waveSlots': waveSlots,
              'emitStrategy': true,
            },
          },
        );
        final Map<String, Object?> qjs3W4T = await client.convertTeamRaw(
          mappingData: mappingData,
          team: team3W4T,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[2, 1, 1],
          waveSlots: waveSlots,
        );
        expect(qjs3W4T, equals(node3W4T));
        final Map<String, Object?> json3W4T = Map<String, Object?>.from(
          qjs3W4T['json']! as Map<Object?, Object?>,
        );
        expect(
          <Object?>[
            json3W4T['round1_turns'],
            json3W4T['round2_turns'],
            json3W4T['round3_turns'],
          ],
          const <int>[2, 1, 1],
        );
        expect(json3W4T['round1_turn0_np'], const <int>[1]);
        expect(json3W4T['round1_turn1_np'], isEmpty);
        expect(json3W4T['round1_turn1_strategy'], isNotNull);
        expect(json3W4T['round2_turn0_np'], const <int>[2]);
        expect(json3W4T['round3_turn0_np'], const <int>[3, 2]);

        // Case 3: Missing actions -> structured ShebaError (and matches Node rejection)
        await expectLater(
          () => client.convertTeamRaw(
            mappingData: mappingData,
            team: teamMissing,
            server: ScriptServerCode.ch,
            waveTurns: const <int>[1, 1, 1],
            waveSlots: waveSlots,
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
                  'converter.empty_actions',
                ),
          ),
        );

        // Verify raw QuickJS convertTeam AND Node both reject empty actions with matching message.
        final String nodeMissingErr = await _runNodeReferenceError(
          'converter',
          <String, Object?>{
            'mappingData': mappingData,
            'team': teamMissing,
            'options': <String, Object?>{'server': 'CH'},
          },
        );
        expect(nodeMissingErr, contains('actions'));

        final QuickJsHost rawHost = QuickJsHost();
        addTearDown(rawHost.dispose);
        await rawHost.loadFixedAsset(TrustedJsAssets.converter, bundle: rootBundle);
        await expectLater(
          () => rawHost.callJSON(
            'convertTeam',
            <String, Object?>{
              'mappingData': mappingData,
              'team': teamMissing,
              'options': <String, Object?>{'server': 'CH'},
            },
          ),
          throwsA(
            isA<ShebaError>()
                .having(
                  (ShebaError e) => e.causeCode,
                  'causeCode',
                  'js_host.js_exception',
                )
                .having(
                  (ShebaError e) => e.diagnosticDetail,
                  'diagnosticDetail',
                  contains('actions'),
                ),
          ),
        );
      },
    );

    test(
      'Host robustness: SHA-256 tamper rejection, unknown fn error, 6x zero-residue runs, dispose',
      () async {
        // 1. Tampered asset fails SHA-256 verification before touching QuickJS.
        final QuickJsHost tamperHost = QuickJsHost();
        addTearDown(tamperHost.dispose);
        await expectLater(
          () => tamperHost.loadFixedAsset(
            TrustedJsAssets.optimizer,
            assetLoader: (_) async => '// tampered payload\n',
          ),
          throwsA(
            isA<ShebaError>()
                .having(
                  (ShebaError e) => e.kind,
                  'kind',
                  ShebaFailureKind.versionMismatch,
                )
                .having(
                  (ShebaError e) => e.causeCode,
                  'causeCode',
                  'js_host.digest_mismatch',
                ),
          ),
        );

        // 2. Untrusted asset descriptor rejected.
        const TrustedJsAsset bogusAsset = TrustedJsAsset(
          id: 'untrusted_script',
          assetKey: 'packages/sheba_adapter_js_host/assets/bundles/bogus.js',
          expectedSha256:
              '0000000000000000000000000000000000000000000000000000000000000000',
          expectedBytes: 10,
          license: 'MIT',
          sourceCommit: '0000000000000000000000000000000000000000',
        );
        await expectLater(
          () => tamperHost.loadFixedAsset(
            bogusAsset,
            assetLoader: (_) async => '1+1',
          ),
          throwsA(
            isA<ShebaError>().having(
              (ShebaError e) => e.causeCode,
              'causeCode',
              'js_host.untrusted_asset',
            ),
          ),
        );

        // 3. Unknown function & user-input injection safety (never eval'd!).
        final QuickJsHost host = QuickJsHost();
        await host.loadFixedAsset(TrustedJsAssets.optimizer, bundle: rootBundle);
        await expectLater(
          () => host.callJSON(
            'nonexistent_fn',
            const <String, Object?>{'evil': 'process.exit(1); throw 999'},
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
                  'js_host.js_exception',
                ),
          ),
        );

        // 4. 6 consecutive runs on the same worker isolate with zero state residue.
        final Map<String, Object?> winter =
            _readJson('../../packages/optimizer/fixtures/winter.json');
        String? baselineJson;
        for (int i = 0; i < 6; i++) {
          final Map<String, Object?> out = await host.callJSON(
            'solve',
            <String, Object?>{
              'input': winter,
              'options': const <String, Object?>{'mode': 'balanced'},
            },
          );
          final String encoded = jsonEncode(out);
          if (baselineJson == null) {
            baselineJson = encoded;
          } else {
            expect(encoded, baselineJson, reason: 'State residue on run #$i');
          }
        }

        // 5. Clean dispose() + subsequent calls fail with ShebaFailureKind.userCanceled.
        await host.dispose();
        await host.dispose(); // idempotent
        expect(host.isDisposed, isTrue);
        await expectLater(
          () => host.callJSON('solve', const <String, Object?>{}),
          throwsA(
            isA<ShebaError>()
                .having(
                  (ShebaError e) => e.kind,
                  'kind',
                  ShebaFailureKind.userCanceled,
                )
                .having(
                  (ShebaError e) => e.causeCode,
                  'causeCode',
                  'js_host.disposed',
                ),
          ),
        );
      },
    );
  });
}
