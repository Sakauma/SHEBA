// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('does not truncate the first 24 servant combinations before COST validation; a later valid low-cost pair is still found', () {
    const curve = <int>[
      1000,
      2500,
      5000,
      8000,
      12000,
      25000,
      45000,
      70000,
      100000,
      140000,
      240000,
      360000,
      500000,
      660000,
      850000,
    ];
    final catalog = BondCatalog(
      dataVersion: 'synthetic.truncation',
      servants: <BondServantCatalog>[
        for (var id = 1; id <= 12; id++)
          BondServantCatalog(
            svtId: DecimalId('$id'),
            collectionNo: id,
            name: 'S$id',
            rarity: 5,
            // First 24 lexicographic pairs all include one of ids 1..3,
            // making every one exceed the 40 COST cap. Pair (4,5) is the
            // first COST-feasible combination and must not be truncated.
            cost: id <= 3 ? 50 : 3,
            classId: 1,
            growthThresholds: curve,
          ),
      ],
    );
    final overview = const BondSessionService().resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:p4101-trunc'),
        region: Region.cn,
        snapshotId: 'snap-trunc',
        servants: <BondAccountServantInput>[
          for (var id = 1; id <= 12; id++)
            BondAccountServantInput(
              bondGroupId: DecimalId('$id'),
              svtId: DecimalId('$id'),
              points: const DataPresence<int>.present(10000),
              rank: const DataPresence<int>.present(4),
              exceedCount: const DataPresence<int>.present(0),
            ),
        ],
      ),
    );
    final template = TeamTemplate(
      templateId: 'truncation_probe',
      revision: 1,
      name: '前后排两槽位',
      questIds: const <String>{'q'},
      maxPartyCost: 40,
      approved: true,
      slots: <TeamSlotSpec>[
        TeamSlotSpec(slotIndex: 0, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
      ],
    );
    final result = const CandidateSegmentGenerator().generateCandidates(
      template: template,
      policy: BondPlanningPolicy(),
      catalog: catalog,
      overview: overview,
      quest: BondQuestContext(
        questId: 'q',
        apCost: 40,
        baseBond: 1318,
        maxCost: 40,
      ),
      ceRules: const <DecimalId, CeRuleSpec>{},
      ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
      runAtUtc: DateTime.utc(2026, 12, 20),
      maxRunsInWindow: 10,
    );

    expect(result.templateValidation.isValid, isTrue);
    expect(result.candidates, isNotEmpty);
    final feasible = result.candidates.where(
      (c) => c.members.every(
        (id) => id != null && !['1', '2', '3'].contains(id.value),
      ),
    );
    expect(feasible, isNotEmpty);
    expect(
      feasible.any(
        (c) =>
            (c.members[0] == DecimalId('4') &&
                c.members[1] == DecimalId('5')) ||
            (c.members[0] == DecimalId('5') && c.members[1] == DecimalId('4')),
      ),
      isTrue,
    );
    expect(feasible.every((c) => c.cost <= 40), isTrue);
    expect(
      result.diagnostics.any((d) => d.code == 'formation.cost_exceeded'),
      isTrue,
    );
  });
}
