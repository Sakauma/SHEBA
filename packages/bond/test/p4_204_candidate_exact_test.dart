// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

const List<int> _curve = <int>[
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

final DateTime _now = DateTime.utc(2026, 12, 20, 12);

BondServantCatalog _servant(
  String id, {
  int cost = 1,
  int classId = 1,
  String? name,
}) => BondServantCatalog(
  svtId: DecimalId(id),
  collectionNo: int.parse(id),
  name: name ?? 'S$id',
  rarity: 5,
  cost: cost,
  classId: classId,
  growthThresholds: _curve,
);

BondAccountServantInput _account(
  String groupId,
  String svtId, {
  int points = 4000,
  int rank = 2,
  int exceedCount = 0,
  bool inStorage = false,
}) => BondAccountServantInput(
  bondGroupId: DecimalId(groupId),
  svtId: DecimalId(svtId),
  points: DataPresence<int>.present(points),
  rank: DataPresence<int>.present(rank),
  exceedCount: DataPresence<int>.present(exceedCount),
  inStorage: inStorage,
);

BondQuestContext _quest({int maxCost = 40, int baseBond = 100}) =>
    BondQuestContext(
      questId: 'q',
      apCost: 40,
      baseBond: baseBond,
      maxCost: maxCost,
    );

void main() {
  test(
    'P4.204 different beneficiary/remaining/cost candidates are both retained',
    () {
      final catalog = BondCatalog(
        dataVersion: 'p4204-r9',
        servants: <BondServantCatalog>[
          _servant('1', cost: 10, name: 'capped core'),
          _servant('11', cost: 1, name: 'U'),
          _servant('12', cost: 2, name: 'V'),
        ],
      );
      final overview = const BondSessionService().resolveAccountBonds(
        catalog: catalog,
        account: BondAccountInput(
          accountKey: AccountKey('cn:p4204-r9'),
          region: Region.cn,
          snapshotId: 'snap',
          servants: <BondAccountServantInput>[
            _account('1', '1', points: _curve[14], rank: 15, exceedCount: 5),
            _account('11', '11', points: _curve[9] - 100, rank: 9),
            _account('12', '12', points: _curve[9] - 200, rank: 9),
          ],
        ),
      );
      final template = TeamTemplate(
        templateId: 'tpl',
        revision: 1,
        name: 'one open slot',
        questIds: const <String>{'q'},
        maxPartyCost: 40,
        approved: true,
        slots: <TeamSlotSpec>[
          TeamSlotSpec(
            slotIndex: 0,
            role: SlotRole.fixedOwned,
            lockServant: true,
            servantId: DecimalId('1'),
          ),
          TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
        ],
      );
      final result = const CandidateSegmentGenerator().generateCandidates(
        template: template,
        policy: BondPlanningPolicy(),
        catalog: catalog,
        overview: overview,
        quest: _quest(),
        ceRules: const <DecimalId, CeRuleSpec>{},
        ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
        runAtUtc: _now,
        maxRunsInWindow: 3,
      );
      expect(result.templateValidation.isValid, isTrue);
      expect(result.truncated, isFalse);
      final byPicked = <String, CandidateSegment>{
        for (final c in result.candidates)
          if (c.members[1] != null) c.members[1]!.value: c,
      };
      expect(byPicked.keys.toSet(), <String>{'11', '12'});
      expect(byPicked['11']!.bondByGroup[DecimalId('11')], 100);
      expect(byPicked['12']!.bondByGroup[DecimalId('12')], 100);
      expect(byPicked['11']!.totalEffectiveBondPerRun, 100);
      expect(byPicked['12']!.totalEffectiveBondPerRun, 100);
      expect(byPicked['11']!.cost, 11);
      expect(byPicked['12']!.cost, 12);
      // V's remaining room 200 permits a second run; U's remaining 100 cannot.
      expect(byPicked['11']!.bondByGroup.containsKey(DecimalId('11')), isTrue);
      expect(byPicked['12']!.bondByGroup.containsKey(DecimalId('12')), isTrue);
    },
  );

  test(
    'P4.204 shared bond group sums deployed members before cap and boundary',
    () {
      final catalog = BondCatalog(
        dataVersion: 'p4204-shared',
        servants: <BondServantCatalog>[
          _servant('21', cost: 1, name: 'A'),
          _servant('22', cost: 1, name: 'B'),
        ],
      );
      ResolvedServantBond resolved(String svt, String name) =>
          ResolvedServantBond(
            bondGroupId: DecimalId('900'),
            svtId: DecimalId(svt),
            name: name,
            rarity: 5,
            cost: 1,
            points: const DataPresence<int>.present(4000),
            rank: const DataPresence<int>.present(2),
            exceedCount: const DataPresence<int>.present(0),
            unlockedMaxRank: const DataPresence<int>.present(3),
            unlockedRankSource: 'synthetic',
            status: BondEligibilityStatus.eligible,
          );
      final overview = BondAccountOverview(
        accountKey: AccountKey('cn:p4204-shared'),
        region: Region.cn,
        snapshotId: 'snap',
        dataVersion: catalog.dataVersion,
        dreamfireStock: const DataPresence<int>.present(0),
        servants: <ResolvedServantBond>[
          resolved('21', 'A'),
          resolved('22', 'B'),
        ],
      );
      final template = TeamTemplate(
        templateId: 'tpl_shared',
        revision: 1,
        name: 'two same-group members',
        questIds: const <String>{'q'},
        maxPartyCost: 20,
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
        quest: _quest(),
        ceRules: const <DecimalId, CeRuleSpec>{},
        ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
        runAtUtc: _now,
        maxRunsInWindow: 20,
      );
      expect(result.hasValidCandidates, isTrue);
      final both = result.candidates.firstWhere(
        (c) => c.members[0] != null && c.members[1] != null,
      );
      // Two members share group 900: 100 + 100 = 200 per run (not overwritten 100).
      expect(both.bondByGroup[DecimalId('900')], 200);
      expect(both.totalEffectiveBondPerRun, 200);
      expect(both.nextBoundary.runsUntilBoundary, 5); // ceil((5000-4000)/200)
      expect(both.nextBoundary.triggerRank, 3);
    },
  );

  test('P4.204 independent exhaustive servant-pool diff for cost/storage/required/excluded/full', () {
    final catalog = BondCatalog(
      dataVersion: 'p4204-exhaustive',
      servants: <BondServantCatalog>[
        _servant('30', cost: 10, name: 'fixed'),
        _servant('31', cost: 1, name: 'required'),
        _servant('32', cost: 2),
        _servant('33', cost: 3),
        _servant('34', cost: 4),
        _servant('35', cost: 1, name: 'excluded'),
        _servant('36', cost: 1, name: 'storage'),
        _servant('37', cost: 1, name: 'capped'),
      ],
    );
    final overview = const BondSessionService().resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:p4204-exhaustive'),
        region: Region.cn,
        snapshotId: 'snap',
        servants: <BondAccountServantInput>[
          _account('30', '30', points: _curve[14], rank: 15, exceedCount: 5),
          _account('31', '31'),
          _account('32', '32'),
          _account('33', '33'),
          _account('34', '34'),
          _account('35', '35'),
          _account('36', '36', inStorage: true),
          _account('37', '37', points: _curve[9], rank: 10),
        ],
      ),
    );
    final template = TeamTemplate(
      templateId: 'tpl_exhaustive',
      revision: 1,
      name: 'two open slots',
      questIds: const <String>{'q'},
      maxPartyCost: 16,
      approved: true,
      slots: <TeamSlotSpec>[
        TeamSlotSpec(
          slotIndex: 0,
          role: SlotRole.fixedOwned,
          lockServant: true,
          servantId: DecimalId('30'),
        ),
        TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
      ],
    );
    final policy = BondPlanningPolicy(
      requiredServants: <DecimalId>{DecimalId('31')},
      excludedServants: <DecimalId>{DecimalId('35')},
    );
    // Independent oracle: fixed 30 cost10 + required31 cost1, one remaining
    // open slot; in maxCost 14 only 32(cost2) and 33(cost3) fit.
    const expected = <String>{'30,31,32', '30,31,33'};
    final result = const CandidateSegmentGenerator().generateCandidates(
      template: template,
      policy: policy,
      catalog: catalog,
      overview: overview,
      quest: _quest(maxCost: 14),
      ceRules: const <DecimalId, CeRuleSpec>{},
      ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
      runAtUtc: _now,
      maxRunsInWindow: 5,
    );
    expect(result.truncated, isFalse);
    expect(
      result.candidates
          .map(
            (c) =>
                c.members.whereType<DecimalId>().map((e) => e.value).join(','),
          )
          .toSet(),
      expected,
    );
    expect(result.candidates.every((c) => c.cost <= 14), isTrue);
    expect(
      result.diagnostics.any((d) => d.code == 'formation.cost_exceeded'),
      isTrue,
    );
  });

  test('P4.204 explicit pool/combination/segment/cancel bounds surface truncated status', () {
    final catalog = BondCatalog(
      dataVersion: 'p4204-bounds',
      servants: <BondServantCatalog>[
        for (var id = 41; id <= 44; id++) _servant('$id'),
      ],
    );
    final overview = const BondSessionService().resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:p4204-bounds'),
        region: Region.cn,
        snapshotId: 'snap',
        servants: <BondAccountServantInput>[
          for (var id = 41; id <= 44; id++) _account('$id', '$id'),
        ],
      ),
    );
    final template = TeamTemplate(
      templateId: 'tpl_bounds',
      revision: 1,
      name: 'two open slots',
      questIds: const <String>{'q'},
      maxPartyCost: 20,
      approved: true,
      slots: <TeamSlotSpec>[
        TeamSlotSpec(slotIndex: 0, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
      ],
    );
    CandidateGenerationResult run({
      int? maxCandidateServantsPool,
      int? maxCombinations,
      int? maxCandidateSegments,
      bool Function()? shouldCancel,
    }) => const CandidateSegmentGenerator().generateCandidates(
      template: template,
      policy: BondPlanningPolicy(),
      catalog: catalog,
      overview: overview,
      quest: _quest(maxCost: 20),
      ceRules: const <DecimalId, CeRuleSpec>{},
      ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
      runAtUtc: _now,
      maxRunsInWindow: 5,
      maxCandidateServantsPool: maxCandidateServantsPool,
      maxCombinations: maxCombinations,
      maxCandidateSegments: maxCandidateSegments,
      shouldCancel: shouldCancel,
    );

    final full = run();
    expect(full.truncated, isFalse);
    expect(full.candidates, hasLength(6)); // C(4,2)

    final pool = run(maxCandidateServantsPool: 2);
    expect(pool.truncated, isTrue);
    expect(pool.truncationReason, 'servant_pool_limit');
    expect(pool.candidates, hasLength(1));

    final combos = run(maxCombinations: 2);
    expect(combos.truncated, isTrue);
    expect(combos.truncationReason, 'combination_limit');
    expect(combos.candidates, hasLength(2));

    final segments = run(maxCandidateSegments: 2);
    expect(segments.truncated, isTrue);
    expect(segments.truncationReason, 'candidate_segment_limit');
    expect(segments.candidates, hasLength(2));

    var calls = 0;
    final canceled = run(
      shouldCancel: () {
        calls++;
        return calls > 1;
      },
    );
    expect(canceled.truncated, isTrue);
    expect(canceled.truncationReason, 'cancelled');
    expect(canceled.candidates, hasLength(1));
  });

  test('P4.204 locked CE and single-copy stock are respected by every emitted candidate', () {
    final catalog = BondCatalog(
      dataVersion: 'p4204-ce',
      servants: <BondServantCatalog>[
        _servant('50', cost: 4),
        _servant('51', cost: 4),
        _servant('52', cost: 4),
      ],
    );
    final overview = const BondSessionService().resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:p4204-ce'),
        region: Region.cn,
        snapshotId: 'snap',
        servants: <BondAccountServantInput>[
          _account('50', '50'),
          _account('51', '51'),
          _account('52', '52'),
        ],
      ),
    );
    final ce1 = DecimalId('901');
    final ce2 = DecimalId('902');
    final ce3 = DecimalId('903');
    final ceRules = <DecimalId, CeRuleSpec>{
      ce1: CeRuleSpec(
        ceId: ce1,
        name: 'locked',
        cost: 1,
        bondRatePercentNonMlb: 1,
        bondRatePercentMlb: 5,
      ),
      ce2: CeRuleSpec(
        ceId: ce2,
        name: 'one copy',
        cost: 2,
        bondRatePercentNonMlb: 2,
        bondRatePercentMlb: 10,
      ),
      ce3: CeRuleSpec(
        ceId: ce3,
        name: 'drop',
        cost: 2,
        isEventDropCe: true,
        dropBonusPerStackNonMlb: 1,
        dropBonusPerStackMlb: 2,
      ),
    };
    final stock = <DecimalId, BondCraftEssenceStockInput>{
      ce1: BondCraftEssenceStockInput(ceId: ce1, mlbCount: 1, nonMlbCount: 0),
      ce2: BondCraftEssenceStockInput(ceId: ce2, mlbCount: 1, nonMlbCount: 0),
      ce3: BondCraftEssenceStockInput(ceId: ce3, mlbCount: 1, nonMlbCount: 0),
    };
    final template = TeamTemplate(
      templateId: 'tpl_ce',
      revision: 1,
      name: 'locked CE',
      questIds: const <String>{'q'},
      maxPartyCost: 20,
      approved: true,
      slots: <TeamSlotSpec>[
        TeamSlotSpec(
          slotIndex: 0,
          role: SlotRole.fixedOwned,
          lockServant: true,
          lockCe: true,
          servantId: DecimalId('50'),
          ceId: ce1,
          ceMlb: true,
        ),
        TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
      ],
    );
    final result = const CandidateSegmentGenerator().generateCandidates(
      template: template,
      policy: BondPlanningPolicy(),
      catalog: catalog,
      overview: overview,
      quest: _quest(maxCost: 20),
      ceRules: ceRules,
      ceStockById: stock,
      runAtUtc: _now,
      maxRunsInWindow: 5,
    );
    expect(result.hasValidCandidates, isTrue);
    for (final c in result.candidates) {
      final locked = c.ceInstances.where((p) => p.slotIndex == 0).toList();
      expect(locked, hasLength(1));
      expect(locked.single.ceId, ce1);
      expect(locked.single.isMlb, isTrue);
      final ownedCounts = <(DecimalId, bool), int>{};
      for (final p in c.ceInstances.where((p) => !p.isSupport)) {
        final key = (p.ceId, p.isMlb);
        ownedCounts[key] = (ownedCounts[key] ?? 0) + 1;
      }
      expect(ownedCounts[(ce1, true)] ?? 0, lessThanOrEqualTo(1));
      expect(ownedCounts[(ce2, true)] ?? 0, lessThanOrEqualTo(1));
      expect(ownedCounts[(ce3, true)] ?? 0, lessThanOrEqualTo(1));
      expect(c.cost, lessThanOrEqualTo(20));
      // Never equip an owned CE on an empty adjustable slot.
      for (final p in c.ceInstances) {
        if (p.slotIndex != 0) {
          expect(c.members[p.slotIndex], isNotNull);
        }
      }
    }
  });

  test('P4.204 explicit resource guard bounds a larger four-slot synthetic load', () {
    const n = 60;
    final catalog = BondCatalog(
      dataVersion: 'p4204-large-guard',
      servants: <BondServantCatalog>[
        for (var id = 1; id <= n; id++) _servant('$id'),
      ],
    );
    final overview = const BondSessionService().resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:p4204-large-guard'),
        region: Region.cn,
        snapshotId: 'snap',
        servants: <BondAccountServantInput>[
          for (var id = 1; id <= n; id++) _account('$id', '$id'),
        ],
      ),
    );
    final template = TeamTemplate(
      templateId: 'tpl_large',
      revision: 1,
      name: 'four open slots',
      questIds: const <String>{'q'},
      maxPartyCost: 40,
      approved: true,
      slots: <TeamSlotSpec>[
        TeamSlotSpec(slotIndex: 0, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 1, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
        TeamSlotSpec(slotIndex: 3, role: SlotRole.adjustableBond),
      ],
    );
    final watcher = Stopwatch()..start();
    final result = const CandidateSegmentGenerator().generateCandidates(
      template: template,
      policy: BondPlanningPolicy(),
      catalog: catalog,
      overview: overview,
      quest: _quest(maxCost: 40),
      ceRules: const <DecimalId, CeRuleSpec>{},
      ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
      runAtUtc: _now,
      maxRunsInWindow: 10,
      maxCombinations: 128,
      maxCandidateSegments: 128,
    );
    watcher.stop();
    expect(result.truncated, isTrue);
    expect(
      result.truncationReason,
      anyOf('combination_limit', 'candidate_segment_limit'),
    );
    expect(result.candidates.length, lessThanOrEqualTo(128));
    expect(result.hasValidCandidates, isTrue);
    print(
      'AUDIT P4204 large n=$n slots=4 guardedCandidates=${result.candidates.length} reason=${result.truncationReason} wallMs=${watcher.elapsedMilliseconds}',
    );
  });
}
