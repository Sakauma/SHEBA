// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  // Deterministic 15-rank bond curve for unit tests.
  const List<int> curve5Star = <int>[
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

  final DecimalId castoriaId = DecimalId('504500');
  final DecimalId oberonId = DecimalId('2800100');
  final DecimalId melusineId = DecimalId('304800');
  final DecimalId arashId = DecimalId('201300');
  final DecimalId waverId = DecimalId('501900');
  final DecimalId habetrotId = DecimalId('404200');
  final DecimalId storageSvtId = DecimalId('100100');

  final DecimalId teaTimeCeId = DecimalId('9403560');
  final DecimalId lunchTimeCeId = DecimalId('9401760');
  final DecimalId eventDropCeId = DecimalId('9409990');
  final DecimalId blackGrailCeId = DecimalId('9400340');
  final DecimalId supportOnlyCeId = DecimalId('9408880');

  BondCatalog buildCatalog() => BondCatalog(
        dataVersion: 'cn-p302-test',
        servants: <BondServantCatalog>[
          BondServantCatalog(
            svtId: castoriaId,
            collectionNo: 284,
            name: '阿尔托莉雅·卡斯特',
            rarity: 5,
            cost: 16,
            classId: 5,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: oberonId,
            collectionNo: 316,
            name: '奥伯龙',
            rarity: 5,
            cost: 16,
            classId: 28,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: melusineId,
            collectionNo: 312,
            name: '美露莘',
            rarity: 5,
            cost: 16,
            classId: 3,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: arashId,
            collectionNo: 16,
            name: '阿拉什',
            rarity: 1,
            cost: 3,
            classId: 2,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: waverId,
            collectionNo: 37,
            name: '诸葛孔明',
            rarity: 5,
            cost: 16,
            classId: 5,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: habetrotId,
            collectionNo: 315,
            name: '哈贝特洛特',
            rarity: 4,
            cost: 12,
            classId: 4,
            growthThresholds: curve5Star,
          ),
          BondServantCatalog(
            svtId: storageSvtId,
            collectionNo: 2,
            name: '保管室阿尔托莉雅',
            rarity: 5,
            cost: 16,
            classId: 1,
            growthThresholds: curve5Star,
          ),
        ],
      );

  Map<DecimalId, CeRuleSpec> buildCeRules() => <DecimalId, CeRuleSpec>{
        teaTimeCeId: CeRuleSpec(
          ceId: teaTimeCeId,
          name: '迦勒底下午茶时间',
          cost: 12,
          bondRatePercentNonMlb: 1,
          bondRatePercentMlb: 5,
          mutualExclusionGroup: 'chaldea_teatime',
        ),
        lunchTimeCeId: CeRuleSpec(
          ceId: lunchTimeCeId,
          name: '迦勒底午餐时光',
          cost: 12,
          bondRatePercentNonMlb: 2,
          bondRatePercentMlb: 10,
          mutualExclusionGroup: 'chaldea_lunchtime',
        ),
        eventDropCeId: CeRuleSpec(
          ceId: eventDropCeId,
          name: '活动纯掉落加成礼装',
          cost: 12,
          bondRatePercentNonMlb: 0,
          bondRatePercentMlb: 0,
          isEventDropCe: true,
          dropBonusPerStackNonMlb: 1,
          dropBonusPerStackMlb: 2,
        ),
        blackGrailCeId: CeRuleSpec(
          ceId: blackGrailCeId,
          name: '黑之圣杯',
          cost: 12,
          bondRatePercentNonMlb: 0,
          bondRatePercentMlb: 0,
        ),
        supportOnlyCeId: CeRuleSpec(
          ceId: supportOnlyCeId,
          name: '助战专属下午茶',
          cost: 12,
          bondRatePercentMlb: 15,
          supportOnly: true,
        ),
      };

  BondAccountOverview buildOverview(
    BondCatalog catalog, {
    int castoriaPoints = 100000,
    int castoriaRank = 9,
    int castoriaExceed = 1,
    int oberonPoints = 69000,
    int oberonRank = 7,
    int melusinePoints = 44000,
    int melusineRank = 6,
    int arashPoints = 24000,
    int arashRank = 5,
    int waverPoints = 24500,
    int waverRank = 5,
    int habetrotPoints = 11500,
    int habetrotRank = 4,
  }) {
    final BondSessionService session = const BondSessionService();
    return session.resolveAccountBonds(
      catalog: catalog,
      account: BondAccountInput(
        accountKey: AccountKey('cn:10001'),
        region: Region.cn,
        snapshotId: 'snap-p302-1',
        servants: <BondAccountServantInput>[
          BondAccountServantInput(
            bondGroupId: castoriaId,
            svtId: castoriaId,
            points: DataPresence<int>.present(castoriaPoints),
            rank: DataPresence<int>.present(castoriaRank),
            exceedCount: DataPresence<int>.present(castoriaExceed),
          ),
          BondAccountServantInput(
            bondGroupId: oberonId,
            svtId: oberonId,
            points: DataPresence<int>.present(oberonPoints),
            rank: DataPresence<int>.present(oberonRank),
            exceedCount: const DataPresence<int>.present(0),
          ),
          BondAccountServantInput(
            bondGroupId: melusineId,
            svtId: melusineId,
            points: DataPresence<int>.present(melusinePoints),
            rank: DataPresence<int>.present(melusineRank),
            exceedCount: const DataPresence<int>.present(0),
          ),
          BondAccountServantInput(
            bondGroupId: arashId,
            svtId: arashId,
            points: DataPresence<int>.present(arashPoints),
            rank: DataPresence<int>.present(arashRank),
            exceedCount: const DataPresence<int>.present(0),
          ),
          BondAccountServantInput(
            bondGroupId: waverId,
            svtId: waverId,
            points: DataPresence<int>.present(waverPoints),
            rank: DataPresence<int>.present(waverRank),
            exceedCount: const DataPresence<int>.present(0),
          ),
          BondAccountServantInput(
            bondGroupId: habetrotId,
            svtId: habetrotId,
            points: DataPresence<int>.present(habetrotPoints),
            rank: DataPresence<int>.present(habetrotRank),
            exceedCount: const DataPresence<int>.present(0),
          ),
          BondAccountServantInput(
            bondGroupId: storageSvtId,
            svtId: storageSvtId,
            points: const DataPresence<int>.present(10000),
            rank: const DataPresence<int>.present(4),
            exceedCount: const DataPresence<int>.present(0),
            inStorage: true,
          ),
        ],
      ),
    );
  }

  final BondQuestContext defaultQuest = BondQuestContext(
    questId: 'quest_90pp_1',
    apCost: 40,
    baseBond: 1318,
    maxCost: 114,
  );

  final DateTime nowUtc = DateTime.utc(2026, 12, 20, 12, 0, 0);

  group('TeamTemplate & FormationValidator', () {
    test(
      'preserves locked frontline, Order-Change anchor, locked CE, and explicitEmpty slot order',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();
        final Map<DecimalId, BondCraftEssenceStockInput> stock =
            <DecimalId, BondCraftEssenceStockInput>{
          blackGrailCeId: BondCraftEssenceStockInput(
            ceId: blackGrailCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          lunchTimeCeId: BondCraftEssenceStockInput(
            ceId: lunchTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          teaTimeCeId: BondCraftEssenceStockInput(
            ceId: teaTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
        };

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_order_change',
          revision: 3,
          name: '换人奥伯龙队',
          questIds: <String>{defaultQuest.questId},
          maxPartyCost: 114,
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              lockServant: true,
              lockCe: true,
              servantId: melusineId,
              ceId: blackGrailCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 1,
              role: SlotRole.support,
              ceId: teaTimeCeId,
              ceMlb: true,
              supportSpec: SupportRequirementSpec(
                svtId: castoriaId,
                label: '术呆',
                minSkillLevels: const <int>[10, 10, 10],
                requiredCeId: teaTimeCeId,
                requireMlbCe: true,
              ),
            ),
            TeamSlotSpec(
              slotIndex: 2,
              role: SlotRole.fixedOwned,
              lockServant: true,
              servantId: castoriaId,
            ),
            TeamSlotSpec(
              slotIndex: 3,
              role: SlotRole.fixedOwned,
              lockServant: true,
              isOrderChangeAnchor: true,
              servantId: oberonId,
            ),
            TeamSlotSpec(
              slotIndex: 4,
              role: SlotRole.explicitEmpty,
            ),
            TeamSlotSpec(
              slotIndex: 5,
              role: SlotRole.adjustableBond,
            ),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult result = gen.generateCandidates(
          template: template,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: stock,
          runAtUtc: nowUtc,
        );

        expect(result.templateValidation.isValid, isTrue);
        expect(result.candidates, isNotEmpty);

        for (final CandidateSegment seg in result.candidates) {
          expect(seg.templateRevision, equals(3));
          expect(seg.members.length, equals(6));
          // Frontline fixed + support + fixed + Order-Change anchor untouched!
          expect(seg.members[0], equals(melusineId));
          expect(seg.members[1], isNull);
          expect(seg.members[2], equals(castoriaId));
          expect(seg.members[3], equals(oberonId));
          // explicitEmpty at index 4 MUST stay null and NOT shift slot 5!
          expect(seg.members[4], isNull);
          expect(seg.members[5], isNotNull);
          expect(
            seg.ceInstances.where((c) => c.slotIndex == 4),
            isEmpty,
            reason: 'explicitEmpty slot must never receive a CE',
          );
          // Locked Black Grail on slot 0 untouched!
          final CePlacement slot0Ce =
              seg.ceInstances.firstWhere((c) => c.slotIndex == 0);
          expect(slot0Ce.ceId, equals(blackGrailCeId));
          expect(slot0Ce.isMlb, isTrue);
          // Support requirement metadata preserved!
          expect(seg.support?.svtId, equals(castoriaId));
          expect(seg.support?.minSkillLevels, equals(const <int>[10, 10, 10]));
        }

        // Formal slot projection MUST return null for explicitEmpty (never blank bond slot!).
        expect(template.slots[4].toFormalEngineSlot(), isNull);
      },
    );

    test(
      'never turns unspecified combat slot with reservedCombatCost into adjustable bond slot',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();

        final TeamSlotSpec reservedSlot = TeamSlotSpec(
          slotIndex: 0,
          role: SlotRole.fixedOwned,
          lockServant: true,
          reservedCombatCost: 16,
        );
        expect(reservedSlot.toFormalEngineSlot(), isNull);

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_partial_combat',
          revision: 1,
          name: '预留战斗位模板',
          questIds: <String>{defaultQuest.questId},
          maxPartyCost: 60,
          slots: <TeamSlotSpec>[
            reservedSlot,
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(
              slotIndex: 2,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 3, role: SlotRole.adjustableBond),
            TeamSlotSpec(slotIndex: 4, role: SlotRole.explicitEmpty),
            TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult res = gen.generateCandidates(
          template: template,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc,
        );

        expect(res.hasValidCandidates, isTrue);
        for (final CandidateSegment seg in res.candidates) {
          // Slot 0 remains null (reserved combat) and cost includes reserved 16!
          expect(seg.members[0], isNull);
          expect(seg.cost, greaterThanOrEqualTo(32));
        }

        // Post-validator explicitly rejects filling a reserved combat slot!
        const FormationValidator validator = FormationValidator();
        final FormationValidationResult bad = validator.validateMaterializedTeam(
          template: template,
          policy: BondPlanningPolicy(),
          members: <DecimalId?>[
            arashId, // illegal fill on reserved combat slot!
            null,
            castoriaId,
            habetrotId,
            null,
            null,
          ],
          cePlacements: const <CePlacement>[],
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          quest: defaultQuest,
        );
        expect(bad.isValid, isFalse);
        expect(
          bad.errors.map((e) => e.code),
          contains('formation.reserved_combat_slot_filled'),
        );
      },
    );

    test(
      'surfaces required ∩ excluded, locked-vs-excluded, and slot capacity conflicts without silent override',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_conflict',
          revision: 1,
          name: '冲突测试模板',
          questIds: <String>{defaultQuest.questId},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
            TeamSlotSpec(slotIndex: 3, role: SlotRole.explicitEmpty),
            TeamSlotSpec(slotIndex: 4, role: SlotRole.explicitEmpty),
            TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
          ],
        );

        final BondPlanningPolicy conflictedPolicy = BondPlanningPolicy(
          requiredServants: <DecimalId>{arashId, waverId},
          excludedServants: <DecimalId>{arashId, castoriaId},
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult res = gen.generateCandidates(
          template: template,
          policy: conflictedPolicy,
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc,
        );

        expect(res.templateValidation.isValid, isFalse);
        expect(res.candidates, isEmpty);
        final Set<String> codes =
            res.templateValidation.errors.map((e) => e.code).toSet();
        expect(codes, contains('formation.policy_required_excluded_conflict'));
        expect(codes, contains('formation.locked_servant_excluded_conflict'));
        expect(codes, contains('formation.required_servants_exceed_slots'));
      },
    );

    test(
      'enforces instance-level CE multiset: rejects 1 owned MLB copy twice in same team, keeps support independent, allows same copy across sequential phases',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();
        final Map<DecimalId, BondCraftEssenceStockInput> oneCopyStock =
            <DecimalId, BondCraftEssenceStockInput>{
          teaTimeCeId: BondCraftEssenceStockInput(
            ceId: teaTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
        };

        // 1) Same team equips 1 owned MLB copy on TWO owned slots -> REJECTED!
        final TeamTemplate duplicateOwnedCeTemplate = TeamTemplate(
          templateId: 'tpl_dup_ce',
          revision: 1,
          name: '重复礼装测试',
          questIds: <String>{defaultQuest.questId},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
              lockCe: true,
              ceId: teaTimeCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 1,
              role: SlotRole.fixedOwned,
              servantId: oberonId,
              lockCe: true,
              ceId: teaTimeCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.support),
          ],
        );

        const FormationValidator validator = FormationValidator();
        final FormationValidationResult dupCheck = validator.validateTemplate(
          template: duplicateOwnedCeTemplate,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: oneCopyStock,
          quest: defaultQuest,
        );
        expect(dupCheck.isValid, isFalse);
        expect(
          dupCheck.errors.map((e) => e.code),
          contains('formation.ce_instance_insufficient'),
        );

        // 2) Owned slot + Support slot BOTH use MLB teaTime with only 1 owned copy -> ALLOWED!
        final TeamTemplate ownedPlusSupportTemplate = TeamTemplate(
          templateId: 'tpl_owned_plus_support',
          revision: 1,
          name: '自有加助战同礼装',
          questIds: <String>{defaultQuest.questId, 'quest_phase_2'},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
              lockCe: true,
              ceId: teaTimeCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 1,
              role: SlotRole.support,
              ceId: teaTimeCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 2,
              role: SlotRole.adjustableBond,
            ),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult phase1 = gen.generateCandidates(
          template: ownedPlusSupportTemplate,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: oneCopyStock,
          runAtUtc: nowUtc,
        );
        expect(phase1.hasValidCandidates, isTrue);

        // Ensure NO generated candidate duplicates the single owned teaTime copy!
        for (final CandidateSegment seg in phase1.candidates) {
          final int ownedTeaCount = seg.ceInstances
              .where((c) => !c.isSupport && c.ceId == teaTimeCeId && c.isMlb)
              .length;
          expect(ownedTeaCount, lessThanOrEqualTo(1));
        }

        // 3) Sequential Phase 2 reuses the SAME 1 owned copy -> ALLOWED!
        final SegmentApplicationResult afterPhase1 =
            CandidateSegmentGenerator.applySegmentRuns(
          segment: phase1.candidates.first,
          runs: 1,
          state: BondSimulationState.fromOverview(overview),
          catalog: catalog,
          executedAtUtc: nowUtc,
        );
        final CandidateGenerationResult phase2 = gen.generateCandidates(
          template: ownedPlusSupportTemplate,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: BondQuestContext(
            questId: 'quest_phase_2',
            apCost: 40,
            baseBond: 1318,
            maxCost: 114,
          ),
          ceRules: ceRules,
          ceStockById: oneCopyStock,
          runAtUtc: nowUtc.add(const Duration(minutes: 10)),
          currentState: afterPhase1.nextState,
        );
        expect(phase2.hasValidCandidates, isTrue);
        expect(
          phase2.candidates.first.ceInstances
              .any((c) => !c.isSupport && c.ceId == teaTimeCeId && c.isMlb),
          isTrue,
        );
      },
    );

    test(
      'enforces COST cap, mutual exclusion group, storage exclusion, and quest class restriction',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = <DecimalId, CeRuleSpec>{
          ...buildCeRules(),
          DecimalId('9403561'): CeRuleSpec(
            ceId: DecimalId('9403561'),
            name: '同系列互斥礼装',
            cost: 12,
            bondRatePercentMlb: 5,
            mutualExclusionGroup: 'chaldea_teatime',
          ),
        };
        final Map<DecimalId, BondCraftEssenceStockInput> stock =
            <DecimalId, BondCraftEssenceStockInput>{
          teaTimeCeId: BondCraftEssenceStockInput(
            ceId: teaTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          DecimalId('9403561'): BondCraftEssenceStockInput(
            ceId: DecimalId('9403561'),
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          supportOnlyCeId: BondCraftEssenceStockInput(
            ceId: supportOnlyCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
        };

        final TeamTemplate badTemplate = TeamTemplate(
          templateId: 'tpl_hard_rules',
          revision: 1,
          name: '硬约束测试',
          questIds: <String>{'quest_caster_only'},
          maxPartyCost: 40,
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
              lockCe: true,
              ceId: teaTimeCeId,
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 1,
              role: SlotRole.fixedOwned,
              servantId: storageSvtId, // in storage AND Saber (class 1 != 5)
              lockCe: true,
              ceId: DecimalId('9403561'), // mutual exclusion conflict!
              ceMlb: true,
            ),
            TeamSlotSpec(
              slotIndex: 2,
              role: SlotRole.fixedOwned,
              servantId: waverId,
              lockCe: true,
              ceId: supportOnlyCeId, // support-only CE on owned slot!
              ceMlb: true,
            ),
          ],
        );

        const FormationValidator validator = FormationValidator();
        final FormationValidationResult res = validator.validateTemplate(
          template: badTemplate,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: stock,
          quest: BondQuestContext(
            questId: 'quest_caster_only',
            apCost: 40,
            baseBond: 1000,
            maxCost: 114,
            allowedClassIds: const <int>[5],
          ),
        );

        expect(res.isValid, isFalse);
        final Set<String> codes = res.errors.map((e) => e.code).toSet();
        expect(codes, contains('formation.cost_exceeded'));
        expect(codes, contains('formation.ce_mutual_exclusion_conflict'));
        expect(codes, contains('formation.servant_in_storage'));
        expect(codes, contains('formation.quest_class_restricted'));
        expect(codes, contains('formation.support_only_ce_on_owned'));
      },
    );
  });

  group('CandidateSegmentGenerator, Tea Expiry & Pareto Tradeoffs', () {
    test(
      'preserves 0-bond event-drop CE alongside bond-bonus CE on Pareto frontier',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();
        final Map<DecimalId, BondCraftEssenceStockInput> stock =
            <DecimalId, BondCraftEssenceStockInput>{
          lunchTimeCeId: BondCraftEssenceStockInput(
            ceId: lunchTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          eventDropCeId: BondCraftEssenceStockInput(
            ceId: eventDropCeId,
            mlbCount: 2,
            nonMlbCount: 0,
          ),
        };

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_event_tradeoff',
          revision: 1,
          name: '活动加成与羁绊权衡',
          questIds: <String>{defaultQuest.questId},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
              lockCe: false,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult res = gen.generateCandidates(
          template: template,
          policy: BondPlanningPolicy(
            requiredServants: <DecimalId>{oberonId},
          ),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: stock,
          runAtUtc: nowUtc,
        );

        expect(res.hasValidCandidates, isTrue);
        // Must contain BOTH a high-bond candidate (Lunchtime) AND an event-drop
        // candidate (0-bond eventDropCeId) on the Pareto frontier!
        final bool hasHighBond = res.candidates.any(
          (c) => c.ceInstances.any((ce) => ce.ceId == lunchTimeCeId),
        );
        final bool hasEventDrop = res.candidates.any(
          (c) =>
              c.materialProfile.eventDropBonusPerStack >= 4 &&
              c.ceInstances.any((ce) => ce.ceId == eventDropCeId),
        );
        expect(hasHighBond, isTrue);
        expect(hasEventDrop, isTrue);
      },
    );

    test(
      'strictly excludes expired TeaBatch and suppresses tea when effective bond gain is 0',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_tea',
          revision: 1,
          name: '茶壶有效期测试',
          questIds: <String>{defaultQuest.questId},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
          ],
        );

        final TeaBatch expiredBatch = TeaBatch(
          batchId: 'tea_expired',
          quantity: 10,
          expiresAtUtc: nowUtc.subtract(const Duration(seconds: 1)),
        );
        final TeaBatch validBatch = TeaBatch(
          batchId: 'tea_valid',
          quantity: 3,
          expiresAtUtc: nowUtc.add(const Duration(hours: 24)),
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult res = gen.generateCandidates(
          template: template,
          policy: BondPlanningPolicy(requiredServants: <DecimalId>{oberonId}),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc,
          teaBatches: <TeaBatch>[expiredBatch, validBatch],
        );

        expect(res.hasValidCandidates, isTrue);
        // Expired tea MUST NEVER appear!
        expect(
          res.candidates.where((c) => c.teaBatchId == 'tea_expired'),
          isEmpty,
        );
        // Valid tea appears alongside no-tea option!
        final CandidateSegment teaSeg =
            res.candidates.firstWhere((c) => c.teaBatchId == 'tea_valid');
        final CandidateSegment noTeaSeg =
            res.candidates.firstWhere((c) => c.teaBatchId == null);
        expect(teaSeg.teaMultiplier, equals(2));
        expect(
          teaSeg.totalEffectiveBondPerRun,
          greaterThan(noTeaSeg.totalEffectiveBondPerRun),
        );

        // Applying teaSeg AFTER tea expires MUST fail with structured error!
        expect(
          () => CandidateSegmentGenerator.applySegmentRuns(
            segment: teaSeg,
            runs: 1,
            state: BondSimulationState.fromOverview(
              overview,
              teaBatches: <TeaBatch>[validBatch],
            ),
            catalog: catalog,
            executedAtUtc: nowUtc.add(const Duration(hours: 25)),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'bond.tea_expired_or_insufficient',
            ),
          ),
        );

        // When all deployed servants are capped (effective bond == 0), valid
        // tea MUST NOT be emitted!
        final BondAccountOverview cappedOverview = buildOverview(
          catalog,
          castoriaPoints: 240000,
          castoriaRank: 11,
          castoriaExceed: 1,
        );
        final TeamTemplate allCappedTemplate = TeamTemplate(
          templateId: 'tpl_all_capped',
          revision: 1,
          name: '全满羁绊队伍',
          questIds: <String>{defaultQuest.questId},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
          ],
        );
        final CandidateGenerationResult cappedRes = gen.generateCandidates(
          template: allCappedTemplate,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: cappedOverview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc,
          teaBatches: <TeaBatch>[validBatch],
        );
        expect(cappedRes.candidates, isNotEmpty);
        expect(
          cappedRes.candidates.where((c) => c.teaBatchId != null),
          isEmpty,
          reason: 'Zero effective bond must never consume tea batches',
        );
      },
    );

    test(
      'splits segment at next rank/cap boundary and guarantees cross-quest single-claim bond milestone',
      () {
        final BondCatalog catalog = buildCatalog();
        // Oberon is at 69,000 / 70,000 (1,000 points away from Lv.8 = +3 SQ for 5★!).
        final BondAccountOverview overview = buildOverview(
          catalog,
          oberonPoints: 69000,
          oberonRank: 7,
          castoriaPoints: 100000,
          castoriaRank: 9,
          castoriaExceed: 1,
        );
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();

        final TeamTemplate tpl = TeamTemplate(
          templateId: 'tpl_cross_quest',
          revision: 1,
          name: '跨本单次领奖测试',
          questIds: <String>{'quest_1', 'quest_2'},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: oberonId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final BondSimulationState initialState =
            BondSimulationState.fromOverview(overview);

        // Quest 1: baseBond = 1,318 -> Oberon crosses Lv.8 in 1 run!
        final CandidateGenerationResult q1 = gen.generateCandidates(
          template: tpl,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: BondQuestContext(
            questId: 'quest_1',
            apCost: 40,
            baseBond: 1318,
            maxCost: 114,
          ),
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc,
          currentState: initialState,
        );

        expect(q1.hasValidCandidates, isTrue);
        final CandidateSegment seg1 = q1.candidates.first;
        expect(seg1.nextBoundary.kind, equals(SegmentBoundaryKind.nextBondRank));
        expect(seg1.nextBoundary.runsUntilBoundary, equals(1));
        expect(seg1.nextBoundary.triggerServantId, equals(oberonId));
        expect(seg1.nextBoundary.triggerRank, equals(8));
        expect(seg1.projectedQuartzAtBoundary, equals(3));
        expect(
          seg1.crossedRewardIdsAtBoundary,
          equals(<String>['bond/2800100/8']),
        );

        // Execute 1 run in Quest 1 -> claims `bond/2800100/8` (+3 SQ).
        final SegmentApplicationResult afterQ1 =
            CandidateSegmentGenerator.applySegmentRuns(
          segment: seg1,
          runs: 1,
          state: initialState,
          catalog: catalog,
          executedAtUtc: nowUtc,
        );
        expect(afterQ1.quartzEarned, equals(3));
        expect(
          afterQ1.nextState.claimedRewardIds,
          contains('bond/2800100/8'),
        );
        expect(afterQ1.nextState.rankByGroup[oberonId], equals(8));

        // Quest 2 with updated state: Lv.8 MUST NOT trigger again; next boundary is Lv.9!
        final CandidateGenerationResult q2 = gen.generateCandidates(
          template: tpl,
          policy: BondPlanningPolicy(),
          catalog: catalog,
          overview: overview,
          quest: BondQuestContext(
            questId: 'quest_2',
            apCost: 40,
            baseBond: 1318,
            maxCost: 114,
          ),
          ceRules: ceRules,
          ceStockById: const <DecimalId, BondCraftEssenceStockInput>{},
          runAtUtc: nowUtc.add(const Duration(minutes: 5)),
          currentState: afterQ1.nextState,
        );
        final CandidateSegment seg2 = q2.candidates.first;
        expect(seg2.nextBoundary.triggerRank, equals(9));
        expect(
          seg2.crossedRewardIdsAtBoundary,
          isNot(contains('bond/2800100/8')),
        );

        // Even if someone replays a state with claimedRewardIds already containing
        // `bond/2800100/8` and old points, single-claim guard prevents double counting!
        final BondSimulationState preClaimedState = BondSimulationState(
          pointsByGroup: initialState.pointsByGroup,
          rankByGroup: initialState.rankByGroup,
          unlockedCapByGroup: initialState.unlockedCapByGroup,
          claimedRewardIds: const <String>{'bond/2800100/8'},
          teaBatches: const <TeaBatch>[],
        );
        final SegmentApplicationResult replay =
            CandidateSegmentGenerator.applySegmentRuns(
          segment: seg1,
          runs: 1,
          state: preClaimedState,
          catalog: catalog,
          executedAtUtc: nowUtc,
        );
        expect(replay.quartzEarned, equals(0));
        expect(replay.newlyClaimedRewards, isEmpty);
      },
    );
  });

  group('TeamSwitchReducer & Serialization', () {
    test(
      'accepts switch reduction within tolerance when hard constraints pass, rejects tolerance overflow or hard-constraint breach',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(catalog);
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();
        final Map<DecimalId, BondCraftEssenceStockInput> stock =
            <DecimalId, BondCraftEssenceStockInput>{
          teaTimeCeId: BondCraftEssenceStockInput(
            ceId: teaTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
        };

        final TeamTemplate template = TeamTemplate(
          templateId: 'tpl_switch',
          revision: 1,
          name: '降换队校验模板',
          questIds: <String>{defaultQuest.questId},
          maxPartyCost: 60,
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
          ],
        );

        CandidateSegment makeSeg({
          required String id,
          required DecimalId backline,
          required int effectiveBond,
          required List<CePlacement> ces,
          required int cost,
        }) =>
            CandidateSegment(
              segmentId: id,
              questRef: defaultQuest.questId,
              templateId: template.templateId,
              templateRevision: template.revision,
              members: <DecimalId?>[castoriaId, null, backline],
              ceInstances: ces,
              cost: cost,
              materialProfile: const CandidateMaterialProfile(),
              bondByGroup: <DecimalId, int>{backline: effectiveBond},
              overflowBondByGroup: const <DecimalId, int>{},
              nextBoundary: const SegmentBoundary(
                kind: SegmentBoundaryKind.runLimit,
                runsUntilBoundary: 10,
                description: '10 场',
              ),
              projectedQuartzAtBoundary: 0,
              crossedRewardIdsAtBoundary: const <String>[],
              constraints: const <String>['cost<=60'],
              provenance: 'test',
            );

        final CandidateSegment segA = makeSeg(
          id: 'sA',
          backline: arashId,
          effectiveBond: 1000,
          ces: const <CePlacement>[],
          cost: 19,
        );
        final CandidateSegment segB = makeSeg(
          id: 'sB',
          backline: habetrotId,
          effectiveBond: 1000,
          ces: const <CePlacement>[],
          cost: 28,
        );
        final CandidateSegment unifiedGood = makeSeg(
          id: 'sUnifiedGood',
          backline: arashId,
          effectiveBond: 990, // 1% loss
          ces: const <CePlacement>[],
          cost: 19,
        );
        // Hard-constraint violating proposal (duplicate owned teaTime when only 1 owned!).
        final CandidateSegment unifiedIllegalCe = makeSeg(
          id: 'sUnifiedIllegal',
          backline: arashId,
          effectiveBond: 1000, // 0% loss, but illegal CE multiset!
          ces: <CePlacement>[
            CePlacement(
              slotIndex: 0,
              ceId: teaTimeCeId,
              isMlb: true,
              isSupport: false,
            ),
            CePlacement(
              slotIndex: 2,
              ceId: teaTimeCeId,
              isMlb: true,
              isSupport: false,
            ),
          ],
          cost: 43,
        );

        const TeamSwitchReducer reducer = TeamSwitchReducer();
        expect(reducer.countSwitches(<CandidateSegment>[segA, segB]), equals(1));

        // 1) Tolerance = 2% -> 1% loss accepted!
        final okResult = reducer.verifyReducedSwitchCandidate(
          originalSequence: <CandidateSegment>[segA, segB],
          unifiedCandidate: unifiedGood,
          template: template,
          policy: BondPlanningPolicy(switchLossTolerance: 0.02),
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: stock,
          quest: defaultQuest,
        );
        expect(okResult.accepted, isTrue);
        expect(okResult.originalSwitches, equals(1));
        expect(okResult.reducedSwitches, equals(0));
        expect(okResult.relativeLoss, closeTo(0.01, 1e-9));

        // 2) Tolerance = 0.5% -> 1% loss rejected!
        final tightResult = reducer.verifyReducedSwitchCandidate(
          originalSequence: <CandidateSegment>[segA, segB],
          unifiedCandidate: unifiedGood,
          template: template,
          policy: BondPlanningPolicy(switchLossTolerance: 0.005),
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: stock,
          quest: defaultQuest,
        );
        expect(tightResult.accepted, isFalse);

        // 3) Hard-constraint breach rejected even with 0% loss and generous tolerance!
        final illegalResult = reducer.verifyReducedSwitchCandidate(
          originalSequence: <CandidateSegment>[segA, segB],
          unifiedCandidate: unifiedIllegalCe,
          template: template,
          policy: BondPlanningPolicy(switchLossTolerance: 0.10),
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: stock,
          quest: defaultQuest,
        );
        expect(illegalResult.accepted, isFalse);
        expect(illegalResult.hardValidation.isValid, isFalse);
        expect(
          illegalResult.hardValidation.errors.map((e) => e.code),
          contains('formation.ce_instance_insufficient'),
        );
      },
    );

    test(
      'packs feasible CE subset under tight COST budget and tracks locked-core overflow bond separately from effective bond',
      () {
        final BondCatalog catalog = buildCatalog();
        final BondAccountOverview overview = buildOverview(
          catalog,
          castoriaPoints: 100000,
          castoriaRank: 9,
          castoriaExceed: 1, // unlocked cap = 11
          oberonPoints: 68000,
          oberonRank: 7,
        );
        final Map<DecimalId, CeRuleSpec> ceRules = buildCeRules();
        final Map<DecimalId, BondCraftEssenceStockInput> stock =
            <DecimalId, BondCraftEssenceStockInput>{
          lunchTimeCeId: BondCraftEssenceStockInput(
            ceId: lunchTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
          teaTimeCeId: BondCraftEssenceStockInput(
            ceId: teaTimeCeId,
            mlbCount: 1,
            nonMlbCount: 0,
          ),
        };

        // Castoria (16) + Oberon (16) = 32 servant cost.
        // maxPartyCost = 44 -> remaining CE budget = 12 -> fits 1x12-cost CE
        // (Lunchtime 10%), NOT 2x12-cost CEs (24)!
        final TeamTemplate tightCostTemplate = TeamTemplate(
          templateId: 'tpl_tight_cost',
          revision: 1,
          name: '紧 COST 与核心溢出测试',
          questIds: <String>{defaultQuest.questId},
          maxPartyCost: 44,
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              lockServant: true,
              lockCe: false,
              servantId: castoriaId,
            ),
            TeamSlotSpec(slotIndex: 1, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
          ],
        );

        const CandidateSegmentGenerator gen = CandidateSegmentGenerator();
        final CandidateGenerationResult res = gen.generateCandidates(
          template: tightCostTemplate,
          policy: BondPlanningPolicy(
            requiredServants: <DecimalId>{oberonId},
            // Castoria already at Lv.9 == personal target, while unlocked cap is Lv.11!
            personalTargetRanks: <DecimalId, int>{castoriaId: 9},
          ),
          catalog: catalog,
          overview: overview,
          quest: defaultQuest,
          ceRules: ceRules,
          ceStockById: stock,
          runAtUtc: nowUtc,
        );

        expect(res.hasValidCandidates, isTrue);
        // Best bond candidate equips exactly 1 owned CE (Lunchtime, 12 cost -> total 44).
        final CandidateSegment best = res.candidates.first;
        expect(best.cost, equals(44));
        expect(
          best.ceInstances.where((c) => !c.isSupport).length,
          equals(1),
        );
        expect(best.ceInstances.first.ceId, equals(lunchTimeCeId));
        // Locked Castoria stays in slot 0; its excess bond goes to overflowBondByGroup!
        expect(best.members[0], equals(castoriaId));
        expect(best.bondByGroup.containsKey(castoriaId), isFalse);
        expect(best.overflowBondByGroup[castoriaId], greaterThan(0));
        expect(best.bondByGroup[oberonId], greaterThan(0));
      },
    );

    test('round-trips TeamTemplate and BondPlanningPolicy cleanly through JSON', () {
      final TeamTemplate orig = TeamTemplate(
        templateId: 'tpl_json',
        revision: 4,
        name: '周回配置',
        questIds: <String>{'q1', 'q2'},
        mysticCodeId: DecimalId('20'),
        maxPartyCost: 112,
        slots: <TeamSlotSpec>[
          TeamSlotSpec(
            slotIndex: 0,
            role: SlotRole.fixedOwned,
            lockServant: true,
            lockCe: true,
            isOrderChangeAnchor: true,
            servantId: castoriaId,
            ceId: teaTimeCeId,
            ceMlb: true,
          ),
          TeamSlotSpec(
            slotIndex: 1,
            role: SlotRole.support,
            supportSpec: SupportRequirementSpec(
              svtId: oberonId,
              label: '奥伯龙',
              minNpLevel: 1,
              minSkillLevels: const <int>[10, 10, 10],
              requiredCeId: teaTimeCeId,
              requireMlbCe: true,
            ),
          ),
          TeamSlotSpec(slotIndex: 2, role: SlotRole.explicitEmpty),
          TeamSlotSpec(slotIndex: 3, role: SlotRole.adjustableBond),
        ],
      );
      final TeamTemplate restored = TeamTemplate.fromJson(orig.toJson());
      expect(restored.templateId, equals(orig.templateId));
      expect(restored.revision, equals(4));
      expect(restored.questIds, equals(<String>{'q1', 'q2'}));
      expect(restored.mysticCodeId, equals(DecimalId('20')));
      expect(restored.slots[0].isOrderChangeAnchor, isTrue);
      expect(restored.slots[1].supportSpec, equals(orig.slots[1].supportSpec));
      expect(restored.slots[2].role, equals(SlotRole.explicitEmpty));

      final BondPlanningPolicy policy = BondPlanningPolicy(
        requiredServants: <DecimalId>{arashId},
        preferredServants: <DecimalId>{habetrotId},
        excludedServants: <DecimalId>{waverId},
        personalTargetRanks: <DecimalId, int>{arashId: 10},
        switchLossTolerance: 0.015,
      );
      final BondPlanningPolicy restoredPolicy =
          BondPlanningPolicy.fromJson(policy.toJson());
      expect(restoredPolicy.requiredServants, equals(<DecimalId>{arashId}));
      expect(restoredPolicy.preferredServants, equals(<DecimalId>{habetrotId}));
      expect(restoredPolicy.excludedServants, equals(<DecimalId>{waverId}));
      expect(restoredPolicy.personalTargetRanks[arashId], equals(10));
      expect(restoredPolicy.switchLossTolerance, closeTo(0.015, 1e-12));
    });
  });
}
