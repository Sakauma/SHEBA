// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_script/sheba_script.dart';
import 'package:test/test.dart';

/// Live Node `convert.js` engine implementation using the repo's pinned
/// `adapters/js_host/tool/node_reference.cjs` runner.
final class _NodeReferenceConverterEngine implements ScriptConvertEnginePort {
  const _NodeReferenceConverterEngine({required this.repoRoot});

  final String repoRoot;

  @override
  Future<Map<String, Object?>> convertTeamRaw({
    required Map<String, Object?> mappingData,
    required Map<String, Object?> team,
    required ScriptServerCode server,
    required List<int> waveTurns,
    required List<List<int>> waveSlots,
    bool emitStrategy = true,
  }) async {
    final Directory tmp = Directory.systemTemp.createTempSync('sheba_p602_');
    try {
      final File payloadFile = File('${tmp.path}${Platform.pathSeparator}in.json');
      payloadFile.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'mappingData': mappingData,
          'team': team,
          'options': <String, Object?>{
            'server': server.code,
            'waveTurns': waveTurns,
            '__waveSlots': waveSlots,
            'emitStrategy': emitStrategy,
          },
        }),
      );
      final ProcessResult res = await Process.run(
        'node',
        <String>[
          '$repoRoot${Platform.pathSeparator}adapters${Platform.pathSeparator}js_host${Platform.pathSeparator}tool${Platform.pathSeparator}node_reference.cjs',
          'converter',
          payloadFile.path,
        ],
        workingDirectory:
            '$repoRoot${Platform.pathSeparator}adapters${Platform.pathSeparator}js_host',
        runInShell: false,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      if (res.exitCode != 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'convert.js 转换失败',
          nextAction: '请检查输入时间线与映射表',
          diagnosticDetail: '${res.stderr}',
          causeCode: 'converter.node_error',
        );
      }
      return Map<String, Object?>.from(
        jsonDecode('${res.stdout}') as Map<Object?, Object?>,
      );
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }
}

String _locateRepoRoot() {
  Directory dir = Directory.current;
  for (int i = 0; i < 6; i++) {
    if (File(
      '${dir.path}${Platform.pathSeparator}tests${Platform.pathSeparator}fixtures${Platform.pathSeparator}converter${Platform.pathSeparator}synthetic_3wave_team.json',
    ).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Unable to locate repository root from ${Directory.current.path}');
}

void main() {
  final String root = _locateRepoRoot();
  final Map<String, Object?> fixture = Map<String, Object?>.from(
    jsonDecode(
      File('$root/tests/fixtures/converter/synthetic_3wave_team.json')
          .readAsStringSync(),
    ) as Map<Object?, Object?>,
  );
  final Map<String, Object?> mappingData = Map<String, Object?>.from(
    fixture['mappingData']! as Map<Object?, Object?>,
  );
  final List<List<int>> waveSlots = (fixture['waveSlots']! as List<Object?>)
      .map(
        (Object? row) => (row! as List<Object?>)
            .map((Object? e) => (e! as num).toInt())
            .toList(growable: false),
      )
      .toList(growable: false);

  final BbScriptConverter converter = BbScriptConverter(
    engine: _NodeReferenceConverterEngine(repoRoot: root),
  );
  final ConverterContextCache ctxCache = ConverterContextCache();
  final ConverterMappingContext cnContext = ctxCache.getOrCreate(
    region: Region.cn,
    mappingVersion: 'syn-v1',
    mappingData: mappingData,
  );
  final RequestContext reqCtx = RequestContext(
    accountKey: AccountKey('cn:10001'),
    requestId: 1,
  );

  test(
    'P6.02 4-servant (101-104) golden 3W3T & 3W4T (2+1+1) match exact expected BB JSON and pass lossless audit',
    () async {
      final Map<String, Object?> team3W3T = Map<String, Object?>.from(
        fixture['team3Wave3Turn']! as Map<Object?, Object?>,
      );
      final BbScriptConversionReport r3w3t = await converter.convertSharePayload(
        requestContext: reqCtx,
        mappingContext: cnContext,
        sharePayload: team3W3T,
        server: ScriptServerCode.ch,
        waveTurns: const <int>[1, 1, 1],
        waveSlots: waveSlots,
      );

      expect(r3w3t.canExportLosslessly, isTrue);
      expect(r3w3t.requiresCompatibilityReview, isFalse);
      expect(r3w3t.draftJson['master_equip'], equals(7));
      expect(r3w3t.draftJson['assistIdx'], equals(2));
      expect(
        <Object?>[
          r3w3t.draftJson['round1_turns'],
          r3w3t.draftJson['round2_turns'],
          r3w3t.draftJson['round3_turns'],
        ],
        equals(const <int>[1, 1, 1]),
      );
      expect(
        <Object?>[
          r3w3t.draftJson['round1_turn0_np'],
          r3w3t.draftJson['round2_turn0_np'],
          r3w3t.draftJson['round3_turn0_np'],
        ],
        equals(const <List<int>>[
          <int>[1],
          <int>[2],
          <int>[3, 2],
        ]),
      );
      expect(
        <Object?>[
          r3w3t.draftJson['round1_turn0_skill'],
          r3w3t.draftJson['round2_turn0_skill'],
          r3w3t.draftJson['round3_turn0_skill'],
        ],
        equals(const <Object?>[
          <Object?>[
            <int>[1, 3],
          ],
          <Object?>[
            5,
            <int>[13, 3],
          ],
          <Object?>[
            <int>[12, 2, 4],
            <int>[4, 1],
          ],
        ]),
      );

      // 3-wave 4-turn (2+1+1): all 4 attack turns preserved without dropping.
      final Map<String, Object?> team3W4T = Map<String, Object?>.from(
        fixture['team3Wave4Turn']! as Map<Object?, Object?>,
      );
      final BbScriptConversionReport r3w4t = await converter.convertSharePayload(
        requestContext: reqCtx.nextRequest(requestId: 2),
        mappingContext: cnContext,
        sharePayload: team3W4T,
        server: ScriptServerCode.ch,
        waveTurns: const <int>[2, 1, 1],
        waveSlots: waveSlots,
      );
      expect(r3w4t.canExportLosslessly, isTrue);
      expect(r3w4t.draftJson['round1_turns'], equals(2));
      expect(r3w4t.draftJson['round2_turns'], equals(1));
      expect(r3w4t.draftJson['round3_turns'], equals(1));
      expect(r3w4t.draftJson['round1_turn0_np'], equals(const <int>[1]));
      expect(r3w4t.draftJson['round1_turn1_np'], isEmpty);
      expect(r3w4t.draftJson['round2_turn0_np'], equals(const <int>[2]));
      expect(r3w4t.draftJson['round3_turn0_np'], equals(const <int>[3, 2]));
    },
  );

  test(
    'rejects empty actions, waveTurns mismatch, 4 waves, cross-region context; flags build > 992, unknown actions, and unmapped servants/MCs',
    () async {
      // 1. Empty actions rejected.
      final Map<String, Object?> teamEmpty = Map<String, Object?>.from(
        fixture['teamMissingActions']! as Map<Object?, Object?>,
      );
      await expectLater(
        () => converter.convertSharePayload(
          requestContext: reqCtx,
          mappingContext: cnContext,
          sharePayload: teamEmpty,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: waveSlots,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'converter.empty_actions',
          ),
        ),
      );

      // 2. sum(waveTurns) != attackTurnCount rejected (e.g. 3W4T with [1,1,1]).
      final Map<String, Object?> team3W4T = Map<String, Object?>.from(
        fixture['team3Wave4Turn']! as Map<Object?, Object?>,
      );
      await expectLater(
        () => converter.convertSharePayload(
          requestContext: reqCtx,
          mappingContext: cnContext,
          sharePayload: team3W4T,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: waveSlots,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'converter.wave_turn_mismatch',
          ),
        ),
      );

      // 3. 4 waves rejected (BB format maxWaves == 3).
      await expectLater(
        () => converter.convertSharePayload(
          requestContext: reqCtx,
          mappingContext: cnContext,
          sharePayload: team3W4T,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1, 1],
          waveSlots: waveSlots,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'converter.invalid_wave_turns',
          ),
        ),
      );

      // 4. Cross-region context rejected (CN mapping context vs JP server).
      final Map<String, Object?> team3W3T = Map<String, Object?>.from(
        fixture['team3Wave3Turn']! as Map<Object?, Object?>,
      );
      await expectLater(
        () => converter.convertSharePayload(
          requestContext: reqCtx,
          mappingContext: cnContext,
          sharePayload: team3W3T,
          server: ScriptServerCode.jp,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: waveSlots,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.cross_region_context',
          ),
        ),
      );

      // 5. appBuild > 992 triggers compatibility review flag.
      final Map<String, Object?> futureBuildTeam =
          Map<String, Object?>.of(team3W3T)..['appBuild'] = 1050;
      final BbScriptConversionReport futureReport =
          await converter.convertSharePayload(
        requestContext: reqCtx,
        mappingContext: cnContext,
        sharePayload: futureBuildTeam,
        server: ScriptServerCode.ch,
        waveTurns: const <int>[1, 1, 1],
        waveSlots: waveSlots,
      );
      expect(futureReport.requiresCompatibilityReview, isTrue);
      expect(
        futureReport.auditEntries
            .any((ExportAuditEntry e) => e.issueCode == 'build_above_verified'),
        isTrue,
      );

      // 6. Unknown action + unmapped servant blocks lossless export.
      final Map<String, Object?> badTeam =
          jsonDecode(jsonEncode(team3W3T)) as Map<String, Object?>;
      ((badTeam['team']! as Map<String, Object?>)['onFieldSvts']!
          as List<Object?>)[0] = <String, Object?>{
        'svtId': 999999,
        'supportType': 'none',
        'skillIds': <int>[3001, 3002, 3002],
        'tdId': 4001,
      };
      (badTeam['actions']! as List<Object?>).insert(
        0,
        <String, Object?>{'type': 'mystery_custom_op'},
      );
      final BbScriptConversionReport badReport =
          await converter.convertSharePayload(
        requestContext: reqCtx,
        mappingContext: cnContext,
        sharePayload: badTeam,
        server: ScriptServerCode.ch,
        waveTurns: const <int>[1, 1, 1],
        waveSlots: waveSlots,
      );
      expect(badReport.canExportLosslessly, isFalse);
      expect(
        badReport.auditEntries.any(
          (ExportAuditEntry e) =>
              e.issueCode == 'unknown_action' && e.blocking,
        ),
        isTrue,
      );
      expect(
        badReport.auditEntries.any(
          (ExportAuditEntry e) =>
              e.issueCode == 'unmapped_servant' && e.blocking,
        ),
        isTrue,
      );
    },
  );
}
