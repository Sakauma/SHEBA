// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_chaldea_laplace/sheba_adapter_chaldea_laplace.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('chaldea_laplace contract', () {
    test('pins exact Chaldea build commit and minimum random roll', () {
      expect(LaplaceUpstreamPin.sourceId, 'chaldea');
      expect(LaplaceUpstreamPin.repo, 'chaldea-center/chaldea');
      expect(
        LaplaceUpstreamPin.commit,
        '980ee5c7664f8707dce58c3dc35e417f298eb74d',
      );
      expect(LaplaceUpstreamPin.license, 'AGPL-3.0');
      expect(LaplaceUpstreamPin.anchor, 'pubspec.yaml');
      expect(LaplaceUpstreamPin.attackRateRandomMin, 900);
    });

    test('enforces minimum random roll and rejects custom damage injection', () {
      final ctx = RequestContext(
        accountKey: AccountKey('acct-synthetic-cn'),
        requestId: 1,
      );

      final valid = LaplaceSimulationRequest(
        context: ctx,
        region: Region.cn,
        questId: DecimalId('90000101'),
        phase: 1,
        dataVersion: 'synthetic-laplace-v1',
        actionIds: const ['a1', 'a2'],
      );
      expect(valid.randomRoll, 900);
      expect(valid.ignoreCustomDamageSelections, isTrue);

      expect(
        () => LaplaceSimulationRequest(
          context: ctx,
          region: Region.cn,
          questId: DecimalId('90000101'),
          phase: 1,
          dataVersion: 'synthetic-laplace-v1',
          actionIds: const ['a1'],
          randomRoll: 1099,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'laplace.non_minimum_random_roll',
          ),
        ),
      );

      expect(
        () => LaplaceSimulationRequest(
          context: ctx,
          region: Region.cn,
          questId: DecimalId('90000101'),
          phase: 1,
          dataVersion: 'synthetic-laplace-v1',
          actionIds: const ['a1'],
          ignoreCustomDamageSelections: false,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'laplace.custom_damage_forbidden',
          ),
        ),
      );
    });

    test('produces structured errors for missing resources and decisions', () {
      final missingSkill = LaplaceErrors.missingResource(
        kind: MissingBattleResourceKind.skill,
        resourceId: DecimalId('999999'),
      );
      expect(missingSkill.kind, ShebaFailureKind.missingData);
      expect(missingSkill.causeCode, 'laplace.missing_skill');

      final missingDecision = LaplaceErrors.missingDecision(
        kind: BattleDecisionKind.replaceMember,
        wave: 3,
        turn: 1,
        actionIndex: 8,
      );
      expect(missingDecision.kind, ShebaFailureKind.invalidInput);
      expect(
        missingDecision.causeCode,
        'laplace.missing_decision.replaceMember',
      );
    });
  });
}
