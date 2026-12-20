// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_bond_js/sheba_adapter_bond_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('P3.01 BondFormalConfigSanitizer', () {
    test('builds whitelisted formal config and rejects all dreamfire triggers', () {
      final Map<String, Object?> safe =
          BondFormalConfigSanitizer.buildWhitelistedFormalConfig(
        quest: const <String, Object?>{'ap': 35, 'bond': 12},
        level: 15,
        maxCost: 20,
        optimizeQuartz: true,
        runLimit: 1,
        formations: <List<Map<String, Object?>>>[
          <Map<String, Object?>>[
            <String, Object?>{'servant': 701, 'allowFixed15': true},
            <String, Object?>{},
          ],
        ],
      );

      // Forces allowFixed15: false on every slot and strips legacy slots.
      expect(safe['mode'], equals('runs'));
      expect(safe['autoLanterns'], equals(0));
      expect(safe['manualLanterns'], isEmpty);
      expect(safe['lanternCatchUpIds'], isEmpty);
      expect(safe['finishLanterns'], isTrue);
      expect(safe.containsKey('slots'), isFalse);
      expect(BondFormalConfigSanitizer.hasAllowFixed15(safe), isFalse);

      // Rejects mode=lanterns, autoLanterns, manualLanterns, lanternCatchUpIds,
      // and allowFixed15 inside BOTH formations and legacy slots!
      final List<Map<String, Object?>> forbidden = <Map<String, Object?>>[
        <String, Object?>{'mode': 'lanterns'},
        <String, Object?>{'mode': 'runs', 'autoLanterns': 1},
        <String, Object?>{
          'mode': 'runs',
          'manualLanterns': <Object?>[
            <String, Object?>{'id': 702, 'maxLevel': 11},
          ],
        },
        <String, Object?>{
          'mode': 'runs',
          'lanternCatchUpIds': <int>[702],
        },
        <String, Object?>{
          'mode': 'runs',
          'formations': <Object?>[
            <Object?>[
              <String, Object?>{'servant': 702, 'allowFixed15': true},
            ],
          ],
        },
        <String, Object?>{
          'mode': 'runs',
          'slots': <Object?>[
            <String, Object?>{'servant': 702, 'allowFixed15': true},
          ],
        },
      ];

      for (final Map<String, Object?> cfg in forbidden) {
        expect(
          () => BondFormalConfigSanitizer.assertFormalConfig(cfg),
          throwsA(
            isA<ShebaError>().having(
              (ShebaError e) => e.causeCode,
              'causeCode',
              'bond.formal_dreamfire_forbidden',
            ),
          ),
        );
      }
    });

    test(
      'assertFormalResultNoFeeds allows already-unlocked lanterns > 0 when feeds is empty, and rejects non-empty feeds',
      () {
        // Real snapshot already had exceedCount >= 1 -> upstream sets lanterns=2, feeds=[]!
        expect(
          () => BondFormalConfigSanitizer.assertFormalResultNoFeeds(
            const <String, Object?>{
              'runs': 1,
              'lanterns': 2,
              'feeds': <Object?>[],
            },
          ),
          returnsNormally,
        );

        // Speculative dreamfire feed emitted -> MUST throw bond.unconfirmed_unlock!
        expect(
          () => BondFormalConfigSanitizer.assertFormalResultNoFeeds(
            const <String, Object?>{
              'runs': 1,
              'lanterns': 1,
              'feeds': <Object?>[
                <String, Object?>{'id': 702, 'level': 11},
              ],
            },
          ),
          throwsA(
            isA<ShebaError>().having(
              (ShebaError e) => e.causeCode,
              'causeCode',
              'bond.unconfirmed_unlock',
            ),
          ),
        );
      },
    );
  });
}
