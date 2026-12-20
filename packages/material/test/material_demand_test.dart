// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:test/test.dart';

DataCatalog _buildTestCatalog() {
  return DataCatalog(
    metadata: DataCatalogMetadata(
      catalogId: 'CN_2026.12.p202',
      region: Region.cn,
      dataVersion: '2026.12.p202',
      schemaVersion: 1,
      source: 'chaldea',
      fetchedAtUtc: DateTime.utc(2026, 12, 1),
      digest: 'digest_p202',
      status: CatalogVersionStatus.active,
      byteSize: 2048,
      fileDigests: const <String, String>{},
    ),
    servantsById: {
      // Mash (collectionNo == 1, rarity 4, base Lv.80, 80->90 free of grails).
      DecimalId('800100'): CatalogServant(
        svtId: DecimalId('800100'),
        collectionNo: 1,
        name: '玛修',
        classId: 8,
        rarity: 4,
        cost: 0,
        maxLevel: 80,
        releasedRegions: {Region.jp, Region.cn},
        coinItemId: DecimalId('90800100'),
      ),
      // 5★ Servant A needing 60 of item 6501.
      DecimalId('100100'): CatalogServant(
        svtId: DecimalId('100100'),
        collectionNo: 2,
        name: '合成五星甲',
        classId: 1,
        rarity: 5,
        cost: 16,
        maxLevel: 90,
        releasedRegions: {Region.jp, Region.cn},
        ascensionMaterials: {
          0: CatalogUpgradeStage(items: {DecimalId('7001'): 5}, qp: 100000),
          1: CatalogUpgradeStage(items: {DecimalId('6501'): 20}, qp: 300000),
        },
        skillMaterials: {
          1: CatalogUpgradeStage(items: {DecimalId('6501'): 40}, qp: 200000),
        },
        appendSkillMaterials: {
          1: CatalogUpgradeStage(items: {DecimalId('6502'): 10}, qp: 200000),
        },
        costumeMaterials: {
          DecimalId('100101'): CatalogUpgradeStage(
            items: {DecimalId('6502'): 5},
            qp: 3000000,
          ),
        },
        coinItemId: DecimalId('90100100'),
      ),
      // 5★ Servant B needing 30 of item 6501.
      DecimalId('100200'): CatalogServant(
        svtId: DecimalId('100200'),
        collectionNo: 3,
        name: '合成五星乙',
        classId: 5,
        rarity: 5,
        cost: 16,
        maxLevel: 90,
        releasedRegions: {Region.jp, Region.cn},
        skillMaterials: {
          1: CatalogUpgradeStage(items: {DecimalId('6501'): 30}, qp: 200000),
        },
        coinItemId: DecimalId('90100200'),
      ),
      // Servant C with deliberately missing stage 2 skill cost table.
      DecimalId('100300'): CatalogServant(
        svtId: DecimalId('100300'),
        collectionNo: 4,
        name: '缺表从者丙',
        classId: 2,
        rarity: 5,
        cost: 16,
        maxLevel: 90,
        releasedRegions: {Region.jp},
        skillMaterials: {
          1: CatalogUpgradeStage(items: {DecimalId('6501'): 10}, qp: 200000),
        },
      ),
    },
    classBoardsById: {
      DecimalId('1'): CatalogClassBoard(
        boardId: DecimalId('1'),
        name: 'Saber 星盘',
        classIds: const [1],
        squares: [
          CatalogClassBoardSquare(
            squareId: 101,
            lockItems: {DecimalId('51'): 1, DecimalId('1'): 1000000},
            enhanceItems: {DecimalId('50'): 40, DecimalId('6501'): 8},
          ),
        ],
      ),
    },
    itemsById: {
      DecimalId('1'): CatalogItem(itemId: DecimalId('1'), name: 'QP', category: 'special'),
      DecimalId('50'): CatalogItem(itemId: DecimalId('50'), name: '星光之砂', category: 'special'),
      DecimalId('51'): CatalogItem(itemId: DecimalId('51'), name: '新星火炬', category: 'special'),
      DecimalId('6501'): CatalogItem(itemId: DecimalId('6501'), name: '合成素材甲', category: 'material'),
      DecimalId('6502'): CatalogItem(itemId: DecimalId('6502'), name: '合成素材乙', category: 'material'),
      DecimalId('7001'): CatalogItem(itemId: DecimalId('7001'), name: '银棋甲', category: 'ascension'),
    },
    eventsById: const {},
    questsById: const {},
    eventFreeDropsByQuestId: const {},
  );
}

void main() {
  group('P2.02 UpgradeCostCalculator', () {
    test('calculates itemized ascension, skills, append, costume, Fou, grail, coins, QP, and class score with provenance', () {
      final catalog = _buildTestCatalog();
      final svtTarget = ServantDevelopmentTarget(
        targetId: 'tgt-svt-a',
        svtId: DecimalId('100100'),
        current: ServantUpgradeState(
          ascension: 0,
          activeSkills: const [1, 1, 1],
          appendSkills: const [0, 0, 0, 0, 0],
          grailCount: 0,
          fouHp3: 0,
          fouAtk3: 0,
          fouHp4: 0,
          fouAtk4: 0,
          fouHp5: 0,
          fouAtk5: 0,
          bondLimit: 10,
        ),
        target: ServantUpgradeState(
          ascension: 2,
          activeSkills: const [2, 1, 1],
          appendSkills: const [2, 1, 0, 0, 0],
          costumeIds: {DecimalId('100101')},
          grailCount: 8, // 5★: Lv.90 -> Lv.106 (5 grails to 100 + 3 grails above 100)
          fouHp3: 10,
          fouAtk3: 10,
          fouHp4: 5,
          fouAtk4: 5,
          fouHp5: 2,
          fouAtk5: 2,
          bondLimit: 12,
        ),
      );
      final boardTarget = ClassBoardTarget(
        targetId: 'tgt-board-1',
        boardId: DecimalId('1'),
        currentUnlockedSquareIds: const {},
        targetUnlockedSquareIds: const {101},
        currentEnhancedSquareIds: const {},
        targetEnhancedSquareIds: const {101},
      );

      final breakdown = UpgradeCostCalculator.aggregateAll(
        catalog: catalog,
        region: Region.cn,
        servantTargets: [svtTarget],
        classBoardTargets: [boardTarget],
      );

      expect(breakdown.hasMissingCostData, isFalse);
      // 6501: ascension(20) + activeSkill(40) + classBoard enhance(8) = 68.
      expect(breakdown.generalMaterials[DecimalId('6501')], equals(68));
      // 6502: appendSkill 1->2(10) + costume(5) = 15.
      expect(breakdown.generalMaterials[DecimalId('6502')], equals(15));
      expect(breakdown.generalMaterials[DecimalId('7001')], equals(5));
      expect(breakdown.generalMaterials[DecimalId('50')], equals(40));
      expect(breakdown.generalMaterials[DecimalId('51')], equals(1));
      expect(breakdown.generalMaterials[MaterialItemIds.grail], equals(8));
      expect(breakdown.generalMaterials[MaterialItemIds.hpFou3], equals(10));
      expect(breakdown.generalMaterials[MaterialItemIds.atkFou3], equals(10));
      expect(breakdown.generalMaterials[MaterialItemIds.hpFou4], equals(5));
      expect(breakdown.generalMaterials[MaterialItemIds.atkFou4], equals(5));
      expect(breakdown.generalMaterials[MaterialItemIds.hpFou5], equals(2));
      expect(breakdown.generalMaterials[MaterialItemIds.atkFou5], equals(2));
      expect(breakdown.generalMaterials[MaterialItemIds.lantern], equals(2));
      expect(breakdown.generalMaterials.containsKey(MaterialItemIds.qp), isFalse);

      // Coins separated: 2 newly unlocked appends (2 * 120 = 240) + Lv 100->106 ((6 ~/ 2) * 30 = 90) = 330.
      expect(breakdown.servantCoins[DecimalId('90100100')], equals(330));

      // QP separated: asc(100k+300k) + skill(200k) + append(200k) + costume(3M)
      // + grail 5★ steps 1..8 (9+10+11+12+13 + 3*15 = 100M)
      // + bondLimit 10->12 (10M+12M = 22M) + classBoard lock(1M) = 126,800,000.
      expect(breakdown.qp.valueOrNull, equals(126800000));

      // Provenance tracks every contributing source accurately.
      final prov6501 = breakdown.provenanceForItem(DecimalId('6501'));
      expect(prov6501, hasLength(3));
      expect(
        prov6501.map((p) => p.sourceKind),
        containsAll([
          UpgradeSourceKind.ascension,
          UpgradeSourceKind.activeSkill,
          UpgradeSourceKind.classScoreEnhance,
        ]),
      );
    });

    test('Mash (collectionNo == 1) grail 80->90 requires 0 grails and 0 QP; duplicate instance skips append-unlock coins & costumes', () {
      final catalog = _buildTestCatalog();
      final mash80to90 = ServantDevelopmentTarget(
        targetId: 'mash-90',
        svtId: DecimalId('800100'),
        current: ServantUpgradeState(grailCount: 0),
        target: ServantUpgradeState(grailCount: 2),
      );
      final mashBreakdown = UpgradeCostCalculator.calculateServant(
        catalog: catalog,
        region: Region.cn,
        target: mash80to90,
      );
      expect(mashBreakdown.generalMaterials[MaterialItemIds.grail], isNull);
      expect(mashBreakdown.qp.valueOrNull, equals(0));
      expect(mashBreakdown.servantCoins, isEmpty);

      // Mash 80 -> 100 (grailCount 0 -> 7) uses 7 - 2 = 5 grails (steps 3..7).
      final mash80to100 = ServantDevelopmentTarget(
        targetId: 'mash-100',
        svtId: DecimalId('800100'),
        current: ServantUpgradeState(grailCount: 0),
        target: ServantUpgradeState(grailCount: 7),
      );
      final mash100Breakdown = UpgradeCostCalculator.calculateServant(
        catalog: catalog,
        region: Region.cn,
        target: mash80to100,
      );
      expect(mash100Breakdown.generalMaterials[MaterialItemIds.grail], equals(5));
      expect(mash100Breakdown.qp.valueOrNull, equals(8000000 + 9000000 + 10000000 + 11000000 + 12000000));

      // Duplicate instance skips costume & append unlock coins, still counts Lv 100->120 coins.
      final dupTarget = ServantDevelopmentTarget(
        targetId: 'dup-a',
        svtId: DecimalId('100100'),
        current: ServantUpgradeState(
          appendSkills: const [0, 0, 0, 0, 0],
          grailCount: 5, // Lv.100
          isDuplicateInstance: true,
        ),
        target: ServantUpgradeState(
          appendSkills: const [1, 1, 0, 0, 0],
          costumeIds: {DecimalId('100101')},
          grailCount: 15, // Lv.120 -> 10 steps * 30 = 300 coins
          bondLimit: 12,
          isDuplicateInstance: true,
        ),
      );
      final dupBreakdown = UpgradeCostCalculator.calculateServant(
        catalog: catalog,
        region: Region.cn,
        target: dupTarget,
      );
      expect(dupBreakdown.servantCoins[DecimalId('90100100')], equals(300));
      expect(dupBreakdown.generalMaterials[DecimalId('6502')], isNull);
      expect(dupBreakdown.generalMaterials[MaterialItemIds.lantern], isNull);
    });

    test('rejects target < cur and marks missing cost tables as DataMissing (never free)', () {
      final catalog = _buildTestCatalog();

      expect(
        () => UpgradeCostCalculator.calculateServant(
          catalog: catalog,
          region: Region.cn,
          target: ServantDevelopmentTarget(
            targetId: 'bad-asc',
            svtId: DecimalId('100100'),
            current: ServantUpgradeState(ascension: 3),
            target: ServantUpgradeState(ascension: 2),
          ),
        ),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.invalidInput)
              .having((e) => e.causeCode, 'causeCode', 'material.target_below_current'),
        ),
      );

      // Servant C lacks skillMaterials[2] -> must NOT treat stage 2->3 as 0 cost!
      final missingBreakdown = UpgradeCostCalculator.calculateServant(
        catalog: catalog,
        region: Region.jp,
        target: ServantDevelopmentTarget(
          targetId: 'missing-stage',
          svtId: DecimalId('100300'),
          current: ServantUpgradeState(activeSkills: const [1, 1, 1]),
          target: ServantUpgradeState(activeSkills: const [3, 1, 1]),
        ),
      );
      expect(missingBreakdown.hasMissingCostData, isTrue);
      expect(missingBreakdown.missingCosts.single.stageKey, equals('skill1:2'));
      expect(missingBreakdown.qp.isMissing, isTrue);
      expect(missingBreakdown.totalForMaterial(DecimalId('6501')).isMissing, isTrue);
    });
  });

  group('P2.02 DemandBuilder & InventoryReconciler Acceptance Matrix', () {
    test('matrix #1: two targets needing 60 and 30 with stock 50 -> prefill 40; edit to 15 -> solver receives 15', () {
      final catalog = _buildTestCatalog();
      final targetA = ServantDevelopmentTarget(
        targetId: 't-a',
        svtId: DecimalId('100100'),
        current: ServantUpgradeState(ascension: 1, activeSkills: const [1, 1, 1]),
        target: ServantUpgradeState(ascension: 2, activeSkills: const [2, 1, 1]), // 20 + 40 = 60 of 6501
      );
      final targetB = ServantDevelopmentTarget(
        targetId: 't-b',
        svtId: DecimalId('100200'),
        current: ServantUpgradeState(activeSkills: const [1, 1, 1]),
        target: ServantUpgradeState(activeSkills: const [2, 1, 1]), // 30 of 6501
      );

      final breakdown = UpgradeCostCalculator.aggregateAll(
        catalog: catalog,
        region: Region.cn,
        servantTargets: [targetA, targetB],
      );
      expect(breakdown.generalMaterials[DecimalId('6501')], equals(90));

      final prefilled = DemandBuilder.buildFromDevelopment(
        breakdown: breakdown,
        currentStockByItemId: {
          DecimalId('6501'): const DataPresence<int>.present(50),
        },
        snapshotId: 'snap-1',
      );
      final line6501 = prefilled.singleWhere((l) => l.itemId == DecimalId('6501'));
      expect(line6501.requested, equals(40));
      expect(line6501.baseStock.valueOrNull, equals(50));

      // User edits 40 -> 15 -> solver gets 15 in revision 2.
      final edited = DemandBuilder.editRequested(
        previous: line6501,
        newRequested: 15,
        currentStock: const DataPresence<int>.present(50),
        snapshotId: 'snap-1',
      );
      expect(edited.requested, equals(15));
      expect(edited.revision, equals(2));
      expect(DemandBuilder.activeForOptimizer([edited]).single.requested, equals(15));
    });

    test('matrix #2 (S02): manual Q=100 with B=80, S=80->105->105 -> requested stays 100, remaining 100->75->75 without double delta', () {
      final manualLine = DemandBuilder.createManual(
        itemId: DecimalId('6501'),
        requested: 100,
        currentStock: const DataPresence<int>.present(80),
        snapshotId: 'snap-base',
      );
      // Manual 100 with stock 80 means first solve is still 100 (NOT 20).
      expect(manualLine.requested, equals(100));

      final p1 = InventoryReconciler.reconcileLine(
        line: manualLine,
        currentStock: const DataPresence<int>.present(80),
        currentSnapshotId: 'snap-base',
      );
      expect(p1.line.requested, equals(100));
      expect(p1.netGainProgress.valueOrNull, equals(0));
      expect(p1.remaining, equals(100));

      final p2 = InventoryReconciler.reconcileLine(
        line: manualLine,
        currentStock: const DataPresence<int>.present(105),
        currentSnapshotId: 'snap-sync-1',
      );
      expect(p2.line.requested, equals(100));
      expect(p2.netGainProgress.valueOrNull, equals(25));
      expect(p2.remaining, equals(75));

      // Re-syncing identical 105 never double-applies +25.
      final p3 = InventoryReconciler.reconcileLine(
        line: manualLine,
        currentStock: const DataPresence<int>.present(105),
        currentSnapshotId: 'snap-sync-2',
      );
      expect(p3.line.requested, equals(100));
      expect(p3.netGainProgress.valueOrNull, equals(25));
      expect(p3.remaining, equals(75));

      // Mid-round consumption drops stock to 70 -> progress falls back to 0 honestly.
      final pConsumed = InventoryReconciler.reconcileLine(
        line: manualLine,
        currentStock: const DataPresence<int>.present(70),
        currentSnapshotId: 'snap-sync-3',
      );
      expect(pConsumed.rawNetDelta.valueOrNull, equals(-10));
      expect(pConsumed.netGainProgress.valueOrNull, equals(0));
      expect(pConsumed.remaining, equals(100));
    });

    test('pre-deducted external confirmed income is recorded in excludedPreDeductedRewardIds and excluded during reconciliation', () {
      final catalog = _buildTestCatalog();
      final breakdown = UpgradeCostCalculator.calculateServant(
        catalog: catalog,
        region: Region.cn,
        target: ServantDevelopmentTarget(
          targetId: 't-ext',
          svtId: DecimalId('100100'),
          current: ServantUpgradeState(ascension: 1, activeSkills: const [1, 1, 1]),
          target: ServantUpgradeState(ascension: 2, activeSkills: const [2, 1, 1]), // 60 of 6501
        ),
      );
      final lines = DemandBuilder.buildFromDevelopment(
        breakdown: breakdown,
        currentStockByItemId: {
          DecimalId('6501'): const DataPresence<int>.present(20),
        },
        confirmedExternalIncomes: [
          PreDeductedIncomeEntry(
            rewardId: 'cn/8001/shop/1',
            itemId: DecimalId('6501'),
            amount: 10,
          ),
        ],
        snapshotId: 'snap-1',
      );
      final line = lines.single;
      // 60 - 20 stock - 10 confirmed shop = 30.
      expect(line.requested, equals(30));
      expect(line.excludedPreDeductedRewardIds, equals({'cn/8001/shop/1'}));

      // When that 10 later arrives in snapshot (stock 20 -> 30), excluding it
      // keeps farming net gain at 0 and remaining at 30.
      final reconciled = InventoryReconciler.reconcileLine(
        line: line,
        currentStock: const DataPresence<int>.present(30),
        currentSnapshotId: 'snap-2',
        confirmedPreDeductedIncomeInSnapshot: 10,
      );
      expect(reconciled.netGainProgress.valueOrNull, equals(0));
      expect(reconciled.remaining, equals(30));
    });

    test('matrix #3: target 100 with expected gain 145 -> expected 145, overflow 45, scored utility 100; untargeted item scores 0', () {
      final targeted = InventoryReconciler.evaluateExpectedGain(
        itemId: DecimalId('6501'),
        requested: 100,
        expectedGain: 145,
      );
      expect(targeted.expectedGain, equals(145));
      expect(targeted.overflow, equals(45));
      expect(targeted.scoredUtility, equals(100));

      final untargeted = InventoryReconciler.evaluateExpectedGain(
        itemId: DecimalId('6502'),
        requested: 0,
        expectedGain: 18,
      );
      expect(untargeted.expectedGain, equals(18));
      expect(untargeted.overflow, equals(18));
      expect(untargeted.scoredUtility, equals(0));
    });

    test('matrix #4: deleted/disabled targets and non-positive lines never resurrect; negative demand rejected', () {
      final catalog = _buildTestCatalog();
      final activeTarget = ServantDevelopmentTarget(
        targetId: 't-active',
        svtId: DecimalId('100200'),
        current: ServantUpgradeState(activeSkills: const [1, 1, 1]),
        target: ServantUpgradeState(activeSkills: const [2, 1, 1]), // 30
        enabled: true,
      );
      final disabledTarget = ServantDevelopmentTarget(
        targetId: 't-disabled',
        svtId: DecimalId('100100'),
        current: ServantUpgradeState(ascension: 1, activeSkills: const [1, 1, 1]),
        target: ServantUpgradeState(ascension: 2, activeSkills: const [2, 1, 1]), // 60
        enabled: false,
      );

      final breakdown = UpgradeCostCalculator.aggregateAll(
        catalog: catalog,
        region: Region.cn,
        servantTargets: [activeTarget, disabledTarget],
      );
      expect(breakdown.generalMaterials[DecimalId('6501')], equals(30));

      final active = DemandBuilder.activeForOptimizer([
        DemandLine(
          itemId: DecimalId('6501'),
          source: DemandSource.manual,
          requested: 25,
          baseStock: const DataPresence<int>.present(0),
          enabled: true,
        ),
        DemandLine(
          itemId: DecimalId('6502'),
          source: DemandSource.manual,
          requested: 0,
          baseStock: const DataPresence<int>.present(0),
          enabled: true,
        ),
        DemandLine(
          itemId: DecimalId('7001'),
          source: DemandSource.manual,
          requested: 10,
          baseStock: const DataPresence<int>.present(0),
          enabled: false,
        ),
      ]);
      expect(active.map((l) => l.itemId), equals([DecimalId('6501')]));

      expect(
        () => DemandBuilder.createManual(
          itemId: DecimalId('6501'),
          requested: -1,
          currentStock: const DataPresence<int>.present(0),
        ),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.invalidInput)
              .having((e) => e.causeCode, 'causeCode', 'material.negative_demand'),
        ),
      );
    });
  });
}
