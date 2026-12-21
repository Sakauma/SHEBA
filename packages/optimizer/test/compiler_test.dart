// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

QuestProfile _makeQuest({
  required String eventId,
  required String questId,
  required String questName,
  required int apCost,
  required Map<DecimalId, RationalQuantity> rates,
  String source = 'chaldea',
  int runs = 120,
}) {
  return QuestProfile(
    region: Region.cn,
    eventId: DecimalId(eventId),
    eventName: 'Event $eventId',
    questId: DecimalId(questId),
    questName: questName,
    phase: 1,
    enemyVersion: 'default',
    window: CatalogEventWindow(
      region: Region.cn,
      evidenceKind: TimeEvidenceKind.confirmed,
      farmingStartUtc: DateTime.utc(2026, 12, 1),
      farmingEndUtc: DateTime.utc(2026, 12, 15),
    ),
    apCost: apCost,
    entryCap: const QuestEntryCap(
      hasNonApEntryCost: false,
      hasSharedRunCap: false,
    ),
    baseBond: 100,
    dropStatProvenance: DropStatProvenance(
      source: source,
      sampleRegion: Region.jp,
      runs: runs,
      isSmallSample: runs < 10,
      dataVersion: '2026.12.20-v1',
      ruleVersion: 'chaldea-drop-v1',
    ),
    effectiveRatesByItem: <DecimalId, EffectiveDropRate>{
      for (final MapEntry<DecimalId, RationalQuantity> e in rates.entries)
        e.key: EffectiveDropRate(
          itemId: e.key,
          itemCategory: 'material',
          basePerRun: e.value,
          groupsPerRun: const DataPresence<RationalQuantity>.missing(),
          flatBonusPerStack: 0,
          percentBonus: 0,
          effectivePerRun: e.value,
          flatBonusDisabledMissingGroups: false,
        ),
    },
  );
}

CandidateSegment _makeSegment({
  required String segmentId,
  required String questRef,
  required String templateId,
  required List<DecimalId?> members,
  required Map<DecimalId, int> bondByGroup,
  String? teaBatchId,
  int teaMultiplier = 1,
}) {
  return CandidateSegment(
    segmentId: segmentId,
    questRef: questRef,
    templateId: templateId,
    templateRevision: 1,
    members: members,
    ceInstances: const <CePlacement>[],
    cost: 48,
    materialProfile: const CandidateMaterialProfile(),
    bondByGroup: bondByGroup,
    overflowBondByGroup: const <DecimalId, int>{},
    teaBatchId: teaBatchId,
    teaMultiplier: teaMultiplier,
    nextBoundary: const SegmentBoundary(
      kind: SegmentBoundaryKind.runLimit,
      runsUntilBoundary: 10,
      description: 'test',
    ),
    projectedQuartzAtBoundary: 0,
    crossedRewardIdsAtBoundary: const <String>[],
    constraints: const <String>[],
    provenance: 'test',
  );
}

BondServantCatalog _makeBondCatalog({
  required String svtId,
  required int rarity,
  required List<int> growth,
}) {
  return BondServantCatalog(
    svtId: DecimalId(svtId),
    collectionNo: int.parse(svtId) % 1000,
    name: 'Servant $svtId',
    rarity: rarity,
    cost: 16,
    growthThresholds: growth,
  );
}

void main() {
  group('P4.01 Optimizer Compiler & Schema Pre-Validator', () {
    test(
      'compiles real P1-P3 domain inputs into canonical v1 JSON and solves identically via Node sheba.js',
      () async {
        final DecimalId itemX = DecimalId('6501');
        final DecimalId itemY = DecimalId('6502');
        final DecimalId byproductZ = DecimalId('6503');
        final DecimalId svtA = DecimalId('100100');
        final DecimalId svtB = DecimalId('100200');

        final Map<DecimalId, BondServantCatalog> bondCatalog =
            <DecimalId, BondServantCatalog>{
          // Lv6 at 1400 (current 1000 -> +400 delta, 3 SQ), Lv10 cap at 1600 (+600 remaining).
          svtA: _makeBondCatalog(
            svtId: '100100',
            rarity: 5,
            growth: <int>[
              100, 200, 300, 400, 1000, 1400, 1450, 1500, 1550, 1600,
            ],
          ),
          // Lv6 at 1300 (current 1000 -> +300 delta, 3 SQ), Lv10 cap at 1300 (+300 remaining).
          svtB: _makeBondCatalog(
            svtId: '100200',
            rarity: 5,
            growth: <int>[
              100, 200, 300, 400, 1000, 1300, 1300, 1300, 1300, 1300,
            ],
          ),
        };

        final QuestProfile q1 = _makeQuest(
          eventId: '9001',
          questId: '910101',
          questName: 'Winter F1',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemX: RationalQuantity(1, 1),
            byproductZ: RationalQuantity(1, 3),
          },
        );
        final QuestProfile q2 = _makeQuest(
          eventId: '9002',
          questId: '920101',
          questName: 'Final F2',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemX: RationalQuantity(1, 2),
            itemY: RationalQuantity(1, 2),
          },
          runs: 95,
        );

        final CandidateSegment segRed = _makeSegment(
          segmentId: 'seg-red',
          questRef: '910101',
          templateId: 'team-I',
          members: <DecimalId?>[svtA, null, null, null, null, null],
          bondByGroup: <DecimalId, int>{svtA: 100},
        );
        final CandidateSegment segRedTea = _makeSegment(
          segmentId: 'seg-red-tea',
          questRef: '910101',
          templateId: 'team-I',
          members: <DecimalId?>[svtA, null, null, null, null, null],
          bondByGroup: <DecimalId, int>{svtA: 200},
          teaBatchId: 'tea-w1',
          teaMultiplier: 2,
        );
        final CandidateSegment segBlue = _makeSegment(
          segmentId: 'seg-blue',
          questRef: '920101',
          templateId: 'team-II',
          members: <DecimalId?>[svtB, null, null, null, null, null],
          bondByGroup: <DecimalId, int>{svtB: 100},
        );

        // Tea toggle does NOT change formation setup fingerprint.
        expect(segRed.formationFingerprint, equals(segRedTea.formationFingerprint));

        final CompiledSolverBundle bundle = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-p401-test'),
            region: Region.cn,
            planRevision: 1,
            dataVersion: '2026.12.20-v1',
            baseSnapshotId: 'snap-1',
            selectedEventIds: <DecimalId>{DecimalId('9001'), DecimalId('9002')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemX,
                source: DemandSource.manual,
                requested: 4,
                baseStock: const DataPresence<int>.present(0),
                hard: true,
              ),
              DemandLine(
                itemId: itemY,
                source: DemandSource.manual,
                requested: 2,
                baseStock: const DataPresence<int>.present(0),
              ),
            ],
            bondCatalogBySvtId: bondCatalog,
            bondServants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svtA,
                svtId: svtA,
                points: const DataPresence<int>.present(1000),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
              BondAccountServantInput(
                bondGroupId: svtB,
                svtId: svtB,
                points: const DataPresence<int>.present(1000),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
            appleBudgets: <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: const AppleBudgetSpec(stock: 2, reserve: 1),
              AppleKind.cobalt: const AppleBudgetSpec(stock: 0),
            },
            appleApValues: AppleApValues(maxAp: 120),
            windows: const <CompilerWindowSpec>[
              CompilerWindowSpec(
                windowId: 'W1',
                naturalAp: 40,
                maxRuns: 3,
                teaCount: 1,
              ),
              CompilerWindowSpec(
                windowId: 'W2',
                naturalAp: 40,
                maxRuns: 4,
              ),
            ],
            tracks: const <SolverTrack>[SolverTrack(id: 'ribbon')],
            rewards: <SolverReward>[
              SolverReward(
                id: 'box1',
                track: 'ribbon',
                first: 2,
                items: <String, int>{itemY.value: 1},
                apples: <String, int>{AppleKind.cobalt.code: 1},
              ),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'red',
                windowId: 'W1',
                questProfile: q1,
                segment: segRed,
                approved: true,
                trackIncrements: const <String, int>{'ribbon': 1},
              ),
              CompilerQuestCandidate(
                choiceId: 'redTea',
                windowId: 'W1',
                questProfile: q1,
                segment: segRedTea,
                approved: true,
                trackIncrements: const <String, int>{'ribbon': 1},
              ),
              CompilerQuestCandidate(
                choiceId: 'blue',
                windowId: 'W2',
                questProfile: q2,
                segment: segBlue,
                approved: true,
                requireRoomGroupIds: <DecimalId>[svtB],
              ),
            ],
            locks: <SolverLock>[
              SolverLock(
                id: 'keepTwo',
                choices: const <String>['red', 'redTea'],
                min: 2,
              ),
            ],
          ),
        );

        // Exact LCM scale for itemX (denominators 1 & 2) is 2; itemY is 2.
        expect(bundle.scaleTable.allExact, isTrue);
        expect(bundle.scaleTable[itemX.value]!.scale, 2);
        expect(bundle.scaleTable[itemY.value]!.scale, 2);

        // Untargeted byproductZ stays off-solver.
        expect(
          bundle.request.targets.any((t) => t.id == byproductZ.value),
          isFalse,
        );
        expect(bundle.byproductsByItemId.containsKey(byproductZ), isTrue);

        // Feed compiled canonical JSON directly into Node `src/sheba.js`!
        final String payload = jsonEncode(<String, Object?>{
          'input': jsonDecode(bundle.canonicalJson),
          'options': SolverOptions(
            mode: SolverMode.material,
            beam: 0,
            stonesFirst: true,
          ).toJson(),
        });
        final Process child = await Process.start(
          'node',
          <String>[
            '-e',
            'const fs=require("node:fs");'
                'const api=require("./src/sheba.js");'
                'const input=fs.readFileSync(0,"utf8");'
                'process.stdout.write(api.solveJSON(input));',
          ],
          workingDirectory: Directory.current.path,
        );
        child.stdin.write(payload);
        await child.stdin.close();
        final String stdoutText =
            await child.stdout.transform(utf8.decoder).join();
        final String stderrText =
            await child.stderr.transform(utf8.decoder).join();
        final int exitCode = await child.exitCode;
        expect(exitCode, 0, reason: 'node stderr: $stderrText');

        final Map<String, Object?> solved =
            jsonDecode(stdoutText) as Map<String, Object?>;
        expect(solved['status'], equals('optimal'));
        final Map<String, Object?> plan =
            solved['plan']! as Map<String, Object?>;
        expect(plan['runs'], 5);
        expect(plan['usedAp'], 200);
        expect(plan['grossAppleAp'], 120);
        expect(plan['netAppleAp'], 80);
        expect(plan['stones'], 3);
        expect(plan['switches'], 1);
      },
    );

    test(
      'produces identical SHA-256 inputHash regardless of input map/list ordering',
      () {
        final DecimalId itemA = DecimalId('6501');
        final DecimalId itemB = DecimalId('6502');
        final QuestProfile q = _makeQuest(
          eventId: '9001',
          questId: '910101',
          questName: 'Q1',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemA: RationalQuantity(3, 4),
            itemB: RationalQuantity(5, 6),
          },
        );
        final CandidateSegment seg = _makeSegment(
          segmentId: 's1',
          questRef: '910101',
          templateId: 'T1',
          members: const <DecimalId?>[null, null, null, null, null, null],
          bondByGroup: const <DecimalId, int>{},
        );

        final CompiledSolverBundle b1 = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-hash'),
            region: Region.cn,
            planRevision: 1,
            dataVersion: 'v1',
            selectedEventIds: <DecimalId>{DecimalId('9002'), DecimalId('9001')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemB,
                source: DemandSource.manual,
                requested: 10,
                baseStock: const DataPresence<int>.present(0),
              ),
              DemandLine(
                itemId: itemA,
                source: DemandSource.manual,
                requested: 5,
                baseStock: const DataPresence<int>.present(0),
              ),
            ],
            bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
            bondServants: const <BondAccountServantInput>[],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.bronze: AppleBudgetSpec(stock: 5),
              AppleKind.golden: AppleBudgetSpec(stock: 2),
            },
            windows: const <CompilerWindowSpec>[
              CompilerWindowSpec(windowId: 'W1', naturalAp: 40, maxRuns: 5),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'c1',
                windowId: 'W1',
                questProfile: q,
                segment: seg,
                approved: true,
              ),
            ],
          ),
        );

        final CompiledSolverBundle b2 = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-hash'),
            region: Region.cn,
            planRevision: 1,
            dataVersion: 'v1',
            selectedEventIds: <DecimalId>{DecimalId('9001'), DecimalId('9002')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemA,
                source: DemandSource.manual,
                requested: 5,
                baseStock: const DataPresence<int>.present(0),
              ),
              DemandLine(
                itemId: itemB,
                source: DemandSource.manual,
                requested: 10,
                baseStock: const DataPresence<int>.present(0),
              ),
            ],
            bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
            bondServants: const <BondAccountServantInput>[],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: AppleBudgetSpec(stock: 2),
              AppleKind.bronze: AppleBudgetSpec(stock: 5),
            },
            windows: const <CompilerWindowSpec>[
              CompilerWindowSpec(windowId: 'W1', naturalAp: 40, maxRuns: 5),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'c1',
                windowId: 'W1',
                questProfile: q,
                segment: seg,
                approved: true,
              ),
            ],
          ),
        );

        expect(b1.inputHash, equals(b2.inputHash));
        expect(b1.canonicalJson, equals(b2.canonicalJson));
        expect(b1.inputHash.length, 64);
      },
    );

    test(
      'excludes 0-need targets, unselected/non-Chaldea/0-sample choices, DataMissing & capped bonds, duplicates, and rejects unapproved templates',
      () {
        final DecimalId itemNeed = DecimalId('6501');
        final DecimalId itemZero = DecimalId('6502');
        final DecimalId svtOk = DecimalId('100100');
        final DecimalId svtMissing = DecimalId('100200');
        final DecimalId svtCapped = DecimalId('100300');

        final List<int> curve = <int>[
          100, 200, 300, 400, 500, 600, 700, 800, 900, 1000,
          1500, 2000, 2500, 3000, 3500,
        ];
        final Map<DecimalId, BondServantCatalog> bondCatalog =
            <DecimalId, BondServantCatalog>{
          svtOk: _makeBondCatalog(svtId: '100100', rarity: 5, growth: curve),
          svtMissing:
              _makeBondCatalog(svtId: '100200', rarity: 5, growth: curve),
          svtCapped:
              _makeBondCatalog(svtId: '100300', rarity: 5, growth: curve),
        };

        final CandidateSegment seg = _makeSegment(
          segmentId: 's1',
          questRef: '910101',
          templateId: 'T1',
          members: <DecimalId?>[svtOk, svtMissing, svtCapped, null, null, null],
          bondByGroup: <DecimalId, int>{
            svtOk: 100,
            svtMissing: 100,
            svtCapped: 100,
          },
        );

        final QuestProfile validQ = _makeQuest(
          eventId: '9001',
          questId: '910101',
          questName: 'Valid',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemNeed: RationalQuantity(1, 1),
            itemZero: RationalQuantity(2, 1),
          },
        );
        final QuestProfile unselectedQ = _makeQuest(
          eventId: '9999',
          questId: '999901',
          questName: 'Unselected',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{itemNeed: RationalQuantity(5, 1)},
        );
        final QuestProfile manualSourceQ = _makeQuest(
          eventId: '9001',
          questId: '910102',
          questName: 'ManualSource',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{itemNeed: RationalQuantity(5, 1)},
          source: 'manual',
        );
        final QuestProfile zeroSampleQ = _makeQuest(
          eventId: '9001',
          questId: '910103',
          questName: 'ZeroSamples',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{itemNeed: RationalQuantity(5, 1)},
          runs: 0,
        );

        final CompiledSolverBundle bundle = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-filter'),
            region: Region.cn,
            planRevision: 2,
            dataVersion: 'v1',
            selectedEventIds: <DecimalId>{DecimalId('9001')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemNeed,
                source: DemandSource.manual,
                requested: 5,
                baseStock: const DataPresence<int>.present(0),
              ),
              DemandLine(
                itemId: itemZero,
                source: DemandSource.manual,
                requested: 5,
                baseStock: const DataPresence<int>.present(0),
              ),
            ],
            // S02 remaining need for itemZero is 0 -> excluded from targets!
            remainingNeedByItemId: <DecimalId, int>{itemZero: 0},
            bondCatalogBySvtId: bondCatalog,
            bondServants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svtOk,
                svtId: svtOk,
                points: const DataPresence<int>.present(500),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
              // Duplicate instance of svtOk must NOT create a second person!
              BondAccountServantInput(
                bondGroupId: svtOk,
                svtId: svtOk,
                points: const DataPresence<int>.present(500),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
              // Missing bond points -> excluded!
              BondAccountServantInput(
                bondGroupId: svtMissing,
                svtId: svtMissing,
                points: const DataPresence<int>.missing(),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
              // Capped at Lv.10 (exceedCount == 0): speculative dreamfire NEVER unlocks!
              BondAccountServantInput(
                bondGroupId: svtCapped,
                svtId: svtCapped,
                points: const DataPresence<int>.present(1000),
                rank: const DataPresence<int>.present(10),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{},
            windows: const <CompilerWindowSpec>[
              CompilerWindowSpec(windowId: 'W1', naturalAp: 80, maxRuns: 2),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'ok',
                windowId: 'W1',
                questProfile: validQ,
                segment: seg,
                approved: true,
              ),
              CompilerQuestCandidate(
                choiceId: 'unselected',
                windowId: 'W1',
                questProfile: unselectedQ,
                segment: seg,
                approved: true,
              ),
              CompilerQuestCandidate(
                choiceId: 'manual',
                windowId: 'W1',
                questProfile: manualSourceQ,
                segment: seg,
                approved: true,
              ),
              CompilerQuestCandidate(
                choiceId: 'zero',
                windowId: 'W1',
                questProfile: zeroSampleQ,
                segment: seg,
                approved: true,
              ),
            ],
          ),
        );

        expect(bundle.request.targets.map((t) => t.id), equals(<String>['6501']));
        expect(bundle.byproductsByItemId[itemZero]?.zeroDemandLine, isTrue);
        expect(bundle.request.choices.map((c) => c.id), equals(<String>['ok']));
        expect(
          bundle.skippedChoices.map((s) => s.reason),
          equals(<String>[
            'event_not_selected',
            'non_chaldea_source',
            'non_positive_samples',
          ]),
        );
        expect(bundle.request.people.map((p) => p.id), equals(<String>['100100']));
        expect(bundle.excludedBonds, hasLength(2));

        // Unapproved team throws immediately.
        expect(
          () => OptimizerInputBuilder.compile(
            OptimizerCompileInput(
              accountKey: AccountKey('acct-unapproved'),
              region: Region.cn,
              planRevision: 1,
              dataVersion: 'v1',
              selectedEventIds: <DecimalId>{DecimalId('9001')},
              demandLines: const <DemandLine>[],
              bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
              bondServants: const <BondAccountServantInput>[],
              appleBudgets: const <AppleKind, AppleBudgetSpec>{},
              windows: const <CompilerWindowSpec>[
                CompilerWindowSpec(windowId: 'W1', naturalAp: 40, maxRuns: 1),
              ],
              candidates: <CompilerQuestCandidate>[
                CompilerQuestCandidate(
                  choiceId: 'bad',
                  windowId: 'W1',
                  questProfile: validQ,
                  segment: seg,
                  approved: false,
                ),
              ],
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.unapproved_team',
            ),
          ),
        );
      },
    );

    test(
      'strict schema pre-validator rejects unknown fields, unsafe ints, duplicates, bad reserves, SQ refill, and overlapping/gapped bond intervals',
      () {
        Map<String, Object?> validBase() => <String, Object?>{
              'version': 1,
              'selectedEvents': <Object?>['e1'],
              'targets': <Object?>[
                <String, Object?>{'id': 'X', 'need': 10},
              ],
              'people': <Object?>[
                <String, Object?>{'id': 'P1', 'remaining': 100},
              ],
              'apples': <Object?>[
                <String, Object?>{'id': 'golden', 'ap': 140, 'stock': 2, 'reserve': 1},
              ],
              'windows': <Object?>[
                <String, Object?>{'id': 'W1', 'ap': 40, 'maxRuns': 2},
              ],
              'choices': <Object?>[
                <String, Object?>{
                  'id': 'C1',
                  'event': 'e1',
                  'window': 'W1',
                  'quest': 'Q1',
                  'team': 'T1',
                  'setup': 'S1',
                  'source': 'chaldea',
                  'samples': 100,
                  'approved': true,
                  'ap': 40,
                  'items': <String, Object?>{'X': 5},
                },
              ],
            };

        // Sanity: valid base passes.
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(validBase()),
          returnsNormally,
        );

        // 1. Unknown top-level field.
        final Map<String, Object?> unknownField = validBase()
          ..['unimplementedRule'] = true;
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(unknownField),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.unknown_schema_field',
            ),
          ),
        );

        // 2. Unsafe integer (> JS MAX_SAFE_INTEGER).
        final Map<String, Object?> unsafeInt = validBase();
        (unsafeInt['targets']! as List<Object?>)[0] = <String, Object?>{
          'id': 'X',
          'need': kJsMaxSafeInteger + 1,
        };
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(unsafeInt),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.unsafe_or_invalid_int',
            ),
          ),
        );

        // 3. Duplicate target ID.
        final Map<String, Object?> dupId = validBase();
        (dupId['targets']! as List<Object?>).add(<String, Object?>{
          'id': 'X',
          'need': 5,
        });
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(dupId),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.duplicate_id',
            ),
          ),
        );

        // 4. Reserve > stock and forbidden SQ refill.
        final Map<String, Object?> badReserve = validBase();
        (badReserve['apples']! as List<Object?>)[0] = <String, Object?>{
          'id': 'golden',
          'ap': 140,
          'stock': 1,
          'reserve': 2,
        };
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(badReserve),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.reserve_exceeds_stock',
            ),
          ),
        );

        final Map<String, Object?> sqRefill = validBase();
        (sqRefill['apples']! as List<Object?>)[0] = <String, Object?>{
          'id': 'sq',
          'ap': 140,
          'stock': 10,
        };
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(sqRefill),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.sq_refill_forbidden',
            ),
          ),
        );

        // 5. Overlapping minBond/beforeBond intervals.
        final Map<String, Object?> overlap = validBase();
        overlap['choices'] = <Object?>[
          <String, Object?>{
            'id': 'C1',
            'event': 'e1',
            'window': 'W1',
            'quest': 'Q1',
            'team': 'T1',
            'setup': 'S1',
            'source': 'chaldea',
            'samples': 100,
            'approved': true,
            'ap': 40,
            'minBond': <String, Object?>{'P1': 0},
            'beforeBond': <String, Object?>{'P1': 60},
          },
          <String, Object?>{
            'id': 'C2',
            'event': 'e1',
            'window': 'W1',
            'quest': 'Q1',
            'team': 'T1',
            'setup': 'S1',
            'source': 'chaldea',
            'samples': 100,
            'approved': true,
            'ap': 40,
            'minBond': <String, Object?>{'P1': 50},
          },
        ];
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(overlap),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.overlapping_bond_interval',
            ),
          ),
        );

        // 6. Gapped minBond/beforeBond intervals.
        final Map<String, Object?> gapped = validBase();
        gapped['choices'] = <Object?>[
          <String, Object?>{
            'id': 'C1',
            'event': 'e1',
            'window': 'W1',
            'quest': 'Q1',
            'team': 'T1',
            'setup': 'S1',
            'source': 'chaldea',
            'samples': 100,
            'approved': true,
            'ap': 40,
            'minBond': <String, Object?>{'P1': 0},
            'beforeBond': <String, Object?>{'P1': 40},
          },
          <String, Object?>{
            'id': 'C2',
            'event': 'e1',
            'window': 'W1',
            'quest': 'Q1',
            'team': 'T1',
            'setup': 'S1',
            'source': 'chaldea',
            'samples': 100,
            'approved': true,
            'ap': 40,
            'minBond': <String, Object?>{'P1': 50},
          },
        ];
        expect(
          () => SolverSchemaValidator.validateRawJsonMap(gapped),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.gapped_bond_interval',
            ),
          ),
        );
      },
    );
  });

  test('compiled bond stone milestones carry stable group+rank reward IDs through replan dedup without dropping other ranks', () {
    final itemX = DecimalId('6501');
    final svt = DecimalId('702');
    final growth = <int>[
      0,
      0,
      0,
      0,
      800,
      1008,
      1500,
      2000,
      3000,
      4000,
      5000,
      6000,
      7000,
      8000,
      9000,
    ];
    final q = _makeQuest(
      eventId: '9001',
      questId: '910101',
      questName: 'Stable reward quest',
      apCost: 40,
      rates: <DecimalId, RationalQuantity>{itemX: RationalQuantity(1, 1)},
    );
    final seg = _makeSegment(
      segmentId: 'seg-bond',
      questRef: '910101',
      templateId: 'team',
      members: <DecimalId?>[svt, null, null, null, null, null],
      bondByGroup: <DecimalId, int>{svt: 10},
    );
    final bundle = OptimizerInputBuilder.compile(
      OptimizerCompileInput(
        accountKey: AccountKey('cn:p4103-a09'),
        region: Region.cn,
        planRevision: 1,
        dataVersion: '2026.p4103',
        baseSnapshotId: 'snap-a09',
        selectedEventIds: const <DecimalId>{},
        demandLines: <DemandLine>[
          DemandLine(
            itemId: itemX,
            source: DemandSource.manual,
            requested: 5,
            baseStock: const DataPresence<int>.present(0),
            hard: true,
          ),
        ],
        bondCatalogBySvtId: <DecimalId, BondServantCatalog>{
          svt: _makeBondCatalog(svtId: '702', rarity: 5, growth: growth),
        },
        bondServants: <BondAccountServantInput>[
          BondAccountServantInput(
            bondGroupId: svt,
            svtId: svt,
            points: const DataPresence<int>.present(1000),
            rank: const DataPresence<int>.present(5),
            exceedCount: const DataPresence<int>.present(0),
            unlockedMaxRank: const DataPresence<int>.present(7),
          ),
        ],
        appleBudgets: const <AppleKind, AppleBudgetSpec>{},
        appleApValues: AppleApValues(maxAp: 120),
        windows: const <CompilerWindowSpec>[
          CompilerWindowSpec(windowId: 'W1', naturalAp: 40, maxRuns: 20),
        ],
        tracks: const <SolverTrack>[],
        rewards: const <SolverReward>[],
        candidates: <CompilerQuestCandidate>[
          CompilerQuestCandidate(
            choiceId: 'c',
            windowId: 'W1',
            questProfile: q,
            segment: seg,
            approved: true,
          ),
        ],
      ),
    );
    final person = bundle.request.people.single;
    expect(person.stones.map((s) => s.rewardId).toList(), <String>[
      'bond/702/6',
      'bond/702/7',
    ]);
    expect(person.stones.first.at, 8);
    expect(person.stones.first.amount, 3);

    final first = ExecutionReplanEngine.replan(
      accountKey: AccountKey('cn:p4103-a09'),
      planId: 'plan-a09',
      newPlanRevision: 2,
      baseRequest: bundle.request,
      materialBaselines: const <ReplanMaterialBaseline>[
        ReplanMaterialBaseline(
          targetId: '6501',
          requestedQuantity: 100,
          baselineStock: 80,
          hard: true,
        ),
      ],
      latestSnapshotStockByTargetId: const <String, int>{'6501': 105},
      claimedCanonicalRewardIds: const <String>{'bond/702/6'},
    );
    final second = ExecutionReplanEngine.replan(
      accountKey: AccountKey('cn:p4103-a09'),
      planId: 'plan-a09',
      newPlanRevision: 3,
      baseRequest: bundle.request,
      materialBaselines: const <ReplanMaterialBaseline>[
        ReplanMaterialBaseline(
          targetId: '6501',
          requestedQuantity: 100,
          baselineStock: 80,
          hard: true,
        ),
      ],
      latestSnapshotStockByTargetId: const <String, int>{'6501': 105},
      claimedCanonicalRewardIds: const <String>{'bond/702/6'},
    );
    for (final replanned in <ReplanCompilationResult>[first, second]) {
      expect(replanned.remainingByTargetId['6501'], 75);
      expect(replanned.deduplicatedRewardIds, contains('bond/702/6'));
      expect(replanned.deduplicatedRewardIds, isNot(contains('bond/702/7')));
      final kept = replanned.replannedRequest.people.single.stones;
      expect(kept.map((s) => s.rewardId).toList(), <String>['bond/702/7']);
    }
  });
}
