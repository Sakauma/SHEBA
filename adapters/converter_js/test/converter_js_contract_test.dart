// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('converter_js contract', () {
    test('pins exact chaldea2bb commit and verified build ceiling', () {
      expect(ConverterUpstreamPin.sourceId, 'converter');
      expect(ConverterUpstreamPin.repo, 'NOBU1999/chaldea2bb');
      expect(
        ConverterUpstreamPin.commit,
        'adf46057c70ab4410991b45a135e602aa33c527f',
      );
      expect(ConverterUpstreamPin.license, 'MIT');
      expect(ConverterUpstreamPin.anchor, 'app/resources/js/convert.js');
      expect(ConverterUpstreamPin.maxVerifiedBuild, 992);
      expect(ConverterUpstreamPin.maxWaves, 3);
    });

    test('validates waveTurns sum, 2+1+1 split, and empty actions rejection', () {
      final ctx = RequestContext(
        accountKey: AccountKey('acct-synthetic-cn'),
        requestId: 1,
      );

      final fourTurn = ScriptConvertRequest(
        context: ctx,
        server: ScriptServerCode.ch,
        waveTurns: const <int>[2, 1, 1],
        waveSlots: const <List<int>>[
          <int>[1, 2, 3],
          <int>[1, 2, 3],
          <int>[1, 2, 3],
        ],
        attackTurnCount: 4,
        sourceBuild: 992,
      );
      expect(fourTurn.requiresCompatibilityReview, isFalse);

      final unverifiedBuild = ScriptConvertRequest(
        context: ctx,
        server: ScriptServerCode.jp,
        waveTurns: const <int>[1, 1, 1],
        waveSlots: const <List<int>>[
          <int>[1, 2, 3],
          <int>[1, 2, 3],
          <int>[1, 2, 3],
        ],
        attackTurnCount: 3,
        sourceBuild: 1005,
      );
      expect(unverifiedBuild.requiresCompatibilityReview, isTrue);

      expect(
        () => ScriptConvertRequest(
          context: ctx,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: const <List<int>>[
            <int>[1, 2, 3],
          ],
          attackTurnCount: 0,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'converter.empty_actions',
          ),
        ),
      );

      expect(
        () => ScriptConvertRequest(
          context: ctx,
          server: ScriptServerCode.ch,
          waveTurns: const <int>[1, 1, 1],
          waveSlots: const <List<int>>[
            <int>[1, 2, 3],
            <int>[1, 2, 3],
            <int>[1, 2, 3],
          ],
          attackTurnCount: 4,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'converter.wave_turn_mismatch',
          ),
        ),
      );
    });
  });
}
