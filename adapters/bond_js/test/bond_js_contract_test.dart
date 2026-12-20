// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_bond_js/sheba_adapter_bond_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('bond_js contract', () {
    test('pins exact fgo-bond-planner commit and QuickJS shim manifest', () {
      expect(BondUpstreamPin.sourceId, 'bond');
      expect(BondUpstreamPin.repo, 'Gulzar2000/fgo-bond-planner');
      expect(
        BondUpstreamPin.commit,
        '7be84bf5977e43b0c9098f4ea8078c4a6f413e87',
      );
      expect(BondUpstreamPin.license, 'AGPL-3.0');
      expect(BondUpstreamPin.anchor, 'engine.js');
      expect(
        BondUpstreamPin.requiredQuickJsShims,
        containsAll(<String>[
          'Array.prototype.at',
          'Array.prototype.findLastIndex',
          'Object.hasOwn',
        ]),
      );
    });

    test('blocks hypothetical dreamfire unlocks in formal mode', () {
      final ctx = RequestContext(
        accountKey: AccountKey('acct-synthetic-cn'),
        requestId: 1,
      );

      final formal = BondPlanRequest(
        context: ctx,
        mode: BondPlanMode.formal,
        optimizeQuartz: true,
        runLimit: 1,
        questAp: 35,
        questBond: 12,
        maxCost: 20,
      );
      expect(formal.autoLanterns, 0);
      expect(formal.allowFixed15, isFalse);

      expect(
        () => BondPlanRequest(
          context: ctx,
          mode: BondPlanMode.formal,
          optimizeQuartz: true,
          runLimit: 1,
          questAp: 35,
          questBond: 12,
          maxCost: 20,
          autoLanterns: 1,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'bond.formal_dreamfire_forbidden',
          ),
        ),
      );

      final badResult = BondPlanResult(
        runs: 1,
        totalBond: 12,
        quartz: 30,
        switches: 0,
        ap: 35,
        proven: false,
        feedsCount: 1,
        unsupported: const <String>[],
        missingThresholds: const <String>[],
      );
      expect(
        badResult.assertFormalNoUnconfirmedUnlocks,
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'bond.unconfirmed_unlock',
          ),
        ),
      );
    });
  });
}
