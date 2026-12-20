// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

/// Invokes the pinned upstream `Gulzar2000/fgo-bond-planner` `engine.js`
/// through `adapters/js_host/tool/node_reference.cjs` so pure-Dart P3.01 tests
/// exercise the real upstream JS kernel end-to-end.
final class _NodeBondTransport implements BondEngineTransportPort {
  _NodeBondTransport(this.repoRoot);

  final String repoRoot;
  final List<Map<String, Object?>> capturedConfigs = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> executePlan({
    required Map<String, Object?> catalogJson,
    required Map<String, Object?> accountJson,
    required Map<String, Object?> configJson,
    required bool formalNoDreamfire,
    Duration? timeout,
  }) async {
    capturedConfigs.add(configJson);
    final Directory tempDir = Directory.systemTemp.createTempSync('sheba_p301_');
    try {
      final File payloadFile = File('${tempDir.path}/payload.json');
      payloadFile.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'catalog': catalogJson,
          'account': accountJson,
          'config': configJson,
        }),
      );
      final ProcessResult res = await Process.run(
        'node',
        <String>[
          '$repoRoot/adapters/js_host/tool/node_reference.cjs',
          'bond',
          payloadFile.path,
        ],
        runInShell: false,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      if (res.exitCode != 0) {
        throw ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: 'Node bond reference failed: ${res.stderr}',
          causeCode: 'test.node_bond_failed',
        );
      }
      return jsonDecode('${res.stdout}') as Map<String, Object?>;
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  }
}

final class _FakeBondTransport implements BondEngineTransportPort {
  _FakeBondTransport(this._handler);

  final Future<Map<String, Object?>> Function(
    Map<String, Object?> catalogJson,
    Map<String, Object?> accountJson,
    Map<String, Object?> configJson,
    bool formalNoDreamfire,
  ) _handler;

  @override
  Future<Map<String, Object?>> executePlan({
    required Map<String, Object?> catalogJson,
    required Map<String, Object?> accountJson,
    required Map<String, Object?> configJson,
    required bool formalNoDreamfire,
    Duration? timeout,
  }) =>
      _handler(catalogJson, accountJson, configJson, formalNoDreamfire);
}

List<int> _syntheticGrowth16() =>
    List<int>.generate(16, (int index) => (index + 1) * 120);

BondCatalog _buildSyntheticCatalog() => BondCatalog(
      dataVersion: '2026.01.01-test',
      servants: <BondServantCatalog>[
        BondServantCatalog(
          svtId: DecimalId('701'),
          collectionNo: 701,
          name: 'Synthetic Servant 701',
          rarity: 5,
          cost: 4,
          growthThresholds: _syntheticGrowth16(),
        ),
        BondServantCatalog(
          svtId: DecimalId('702'),
          collectionNo: 702,
          name: 'Synthetic Servant 702',
          rarity: 5,
          cost: 4,
          growthThresholds: _syntheticGrowth16(),
        ),
        BondServantCatalog(
          svtId: BondConstants.mashSvtId,
          collectionNo: 1,
          name: 'Mash Kyrielight',
          rarity: 4,
          cost: 0,
          growthThresholds: _syntheticGrowth16(),
        ),
        BondServantCatalog(
          svtId: BondConstants.angraSvtId,
          collectionNo: 107,
          name: 'Angra Mainyu',
          rarity: 0,
          cost: 4,
          growthThresholds: _syntheticGrowth16(),
        ),
        BondServantCatalog(
          svtId: DecimalId('101'),
          collectionNo: 101,
          name: 'Synthetic 1-Star',
          rarity: 1,
          cost: 3,
          growthThresholds: _syntheticGrowth16(),
        ),
      ],
    );

void main() {
  final String repoRoot = Directory.current.parent.parent.path;
  const BondSessionService service = BondSessionService();

  group('P3.01 Verified Unlocked Bond Caps & Reward Thresholds', () {
    test(
      'synthetic 16-entry (n+1)*120 fixture: 701/702 selects 702 (+3 SQ) and post-snapshot 724 Lv6 never double-counts',
      () async {
        final BondCatalog catalog = _buildSyntheticCatalog();
        final _NodeBondTransport transport = _NodeBondTransport(repoRoot);
        final AccountKey accountKey = AccountKey('acct-p301-cn');
        final BondQuestContext quest = BondQuestContext(
          questId: 'q-synthetic-1',
          apCost: 35,
          baseBond: 12,
          maxCost: 20,
        );
        const List<List<BondFormationSlotSpec>> formations =
            <List<BondFormationSlotSpec>>[
          <BondFormationSlotSpec>[BondFormationSlotSpec()],
        ];

        // Snapshot 1: 701 at 737 (Lv6), 702 at 712 (Lv5); +12 crosses 720 -> +3 SQ.
        final BondAccountInput snap1 = BondAccountInput(
          accountKey: accountKey,
          region: Region.cn,
          snapshotId: 'snap-1',
          servants: <BondAccountServantInput>[
            BondAccountServantInput(
              bondGroupId: DecimalId('701'),
              svtId: DecimalId('701'),
              points: const DataPresence<int>.present(737),
              rank: const DataPresence<int>.present(6),
              exceedCount: const DataPresence<int>.present(0),
            ),
            BondAccountServantInput(
              bondGroupId: DecimalId('702'),
              svtId: DecimalId('702'),
              points: const DataPresence<int>.present(712),
              rank: const DataPresence<int>.present(5),
              exceedCount: const DataPresence<int>.present(0),
            ),
          ],
        );

        final BondFormalPlanOutput out1 = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 1),
          catalog: catalog,
          accountInput: snap1,
          quest: quest,
          formations: formations,
          transport: transport,
          optimizeQuartz: true,
          runLimit: 1,
        );

        expect(out1.runs, equals(1));
        expect(out1.apCost, equals(35));
        expect(out1.totalCrossedQuartz, equals(3));
        expect(out1.proven, isTrue);
        expect(out1.executedSteps, hasLength(1));
        expect(out1.executedSteps.single.memberIds, equals(<DecimalId>[DecimalId('702')]));
        expect(out1.crossedRewards, hasLength(1));
        expect(out1.crossedRewards.single.rewardId, equals('bond/702/6'));
        expect(out1.crossedRewards.single.freeStone, equals(3));
        expect(out1.crossedRewards.single.isConfirmedUnlocked, isTrue);

        // Snapshot 2: 702 is now at 724 points, Lv6 -> same 3 SQ MUST NOT be projected again!
        final BondAccountInput snap2 = BondAccountInput(
          accountKey: accountKey,
          region: Region.cn,
          snapshotId: 'snap-2',
          servants: <BondAccountServantInput>[
            BondAccountServantInput(
              bondGroupId: DecimalId('701'),
              svtId: DecimalId('701'),
              points: const DataPresence<int>.present(737),
              rank: const DataPresence<int>.present(6),
              exceedCount: const DataPresence<int>.present(0),
            ),
            BondAccountServantInput(
              bondGroupId: DecimalId('702'),
              svtId: DecimalId('702'),
              points: const DataPresence<int>.present(724),
              rank: const DataPresence<int>.present(6),
              exceedCount: const DataPresence<int>.present(0),
            ),
          ],
        );

        final BondFormalPlanOutput out2 = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 2),
          catalog: catalog,
          accountInput: snap2,
          quest: quest,
          formations: formations,
          transport: transport,
          optimizeQuartz: true,
          runLimit: 1,
        );

        expect(out2.totalCrossedQuartz, equals(0));
        expect(out2.crossedRewards, isEmpty);
      },
    );

    test(
      'capped Lv10 with dreamfire stock yields 0 formal gain, while isolated advisory recommendation does not mutate formal budget; already-unlocked exceedCount >= 1 earns +30 SQ formally',
      () async {
        final BondCatalog catalog = _buildSyntheticCatalog();
        final _NodeBondTransport transport = _NodeBondTransport(repoRoot);
        final AccountKey accountKey = AccountKey('acct-p301-cap');
        final BondQuestContext quest = BondQuestContext(
          questId: 'q-cap',
          apCost: 35,
          baseBond: 12,
          maxCost: 20,
        );
        const List<List<BondFormationSlotSpec>> formations =
            <List<BondFormationSlotSpec>>[
          <BondFormationSlotSpec>[BondFormationSlotSpec()],
        ];

        // 702 is capped at Lv10 (1200 pts, exceedCount=0) even though player owns 5 dreamfires!
        final BondAccountInput cappedAccount = BondAccountInput(
          accountKey: accountKey,
          region: Region.jp,
          snapshotId: 'snap-capped',
          dreamfireStock: const DataPresence<int>.present(5),
          servants: <BondAccountServantInput>[
            BondAccountServantInput(
              bondGroupId: DecimalId('702'),
              svtId: DecimalId('702'),
              points: const DataPresence<int>.present(1200),
              rank: const DataPresence<int>.present(10),
              exceedCount: const DataPresence<int>.present(0),
            ),
          ],
        );

        final BondAccountOverview overviewCapped = service.resolveAccountBonds(
          account: cappedAccount,
          catalog: catalog,
        );
        expect(overviewCapped.eligibleServants, isEmpty);
        expect(overviewCapped.cappedServants, hasLength(1));
        expect(overviewCapped.totalConfirmedUnlockedRemainingQuartz, equals(0));
        expect(overviewCapped.confirmedUnlockedRewards, isEmpty);
        // Locked Lv11..15 rewards stay visible ONLY as lockedPotentialRewards (`isConfirmedUnlocked == false`).
        expect(
          overviewCapped.cappedServants.single.lockedPotentialRewards,
          hasLength(5),
        );
        expect(
          overviewCapped.cappedServants.single.lockedPotentialRewards
              .every((e) => !e.isConfirmedUnlocked && e.freeStone == 30),
          isTrue,
        );

        // Formal plan with capped Lv10 produces ZERO runs, ZERO bond, ZERO SQ (fillOnly excluded!).
        final BondFormalPlanOutput formalCapped = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 1),
          catalog: catalog,
          accountInput: cappedAccount,
          quest: quest,
          formations: formations,
          transport: transport,
          optimizeQuartz: true,
          runLimit: 10,
          targetLevel: 15,
        );
        expect(formalCapped.runs, equals(0));
        expect(formalCapped.totalEffectiveBond, equals(0));
        expect(formalCapped.totalCrossedQuartz, equals(0));
        expect(formalCapped.crossedRewards, isEmpty);

        // Isolated advisory dreamfire recommendation runs on a copy under recommendationId.
        final BondDreamfireRecommendation advisory =
            await service.runDreamfireRecommendation(
          recommendationId: 'rec-dreamfire-1',
          catalog: catalog,
          accountInput: cappedAccount,
          quest: quest,
          formations: formations,
          transport: transport,
          dreamfireBudget: 1,
          runLimit: 10,
          targetLevel: 15,
        );
        expect(advisory.isAdvisoryOnly, isTrue);
        expect(advisory.recommendationId, equals('rec-dreamfire-1'));
        expect(advisory.incrementalQuartz, equals(30));
        expect(advisory.suggestions, hasLength(1));
        expect(advisory.suggestions.single.svtId, equals(DecimalId('702')));
        expect(advisory.suggestions.single.toSuggestedRank, equals(11));

        // Real snapshot refresh confirms exceedCount=1 (Lv11 unlocked, 1315/1320 pts):
        // Formal mode MUST permit already-unlocked Lv11 (result.lanterns==1, feeds==[]) and earn +30 SQ!
        final BondAccountInput unlockedSnap = BondAccountInput(
          accountKey: accountKey,
          region: Region.jp,
          snapshotId: 'snap-unlocked-11',
          dreamfireStock: const DataPresence<int>.present(4),
          servants: <BondAccountServantInput>[
            BondAccountServantInput(
              bondGroupId: DecimalId('702'),
              svtId: DecimalId('702'),
              points: const DataPresence<int>.present(1315),
              rank: const DataPresence<int>.present(10),
              exceedCount: const DataPresence<int>.present(1),
            ),
          ],
        );

        final BondFormalPlanOutput formalUnlocked = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 2),
          catalog: catalog,
          accountInput: unlockedSnap,
          quest: quest,
          formations: formations,
          transport: transport,
          optimizeQuartz: true,
          runLimit: 1,
          targetLevel: 15,
        );
        expect(formalUnlocked.runs, equals(1));
        expect(formalUnlocked.totalEffectiveBond, equals(5)); // truncated at 1320!
        expect(formalUnlocked.totalCrossedQuartz, equals(30));
        expect(formalUnlocked.crossedRewards.single.rewardId, equals('bond/702/11'));
        expect(formalUnlocked.crossedRewards.single.freeStone, equals(30));
        expect(formalUnlocked.crossedRewards.single.isConfirmedUnlocked, isTrue);
      },
    );

    test(
      'enforces DataMissing exclusion, Mash 5+exceed cap, Angra 0-star & 1-star apple rules, shared bondGroupId merge, fillOnly exclusion, unconfirmed feed rejection, personal target re-solve, and cancel guard',
      () async {
        final BondCatalog catalog = _buildSyntheticCatalog();
        final AccountKey accountKey = AccountKey('acct-p301-rules');

        final BondAccountOverview overview = service.resolveAccountBonds(
          account: BondAccountInput(
            accountKey: accountKey,
            region: Region.cn,
            snapshotId: 'snap-rules',
            servants: <BondAccountServantInput>[
              // Missing exact points -> MUST be excluded (never guess rank floor!).
              BondAccountServantInput(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                points: const DataPresence<int>.missing(reason: 'omitted'),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.present(0),
              ),
              // Duplicate owned instances of 702 sharing one bondGroupId -> merged ONCE!
              BondAccountServantInput(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                points: const DataPresence<int>.present(710),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                inStorage: true,
              ),
              BondAccountServantInput(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                points: const DataPresence<int>.present(710),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                inStorage: false,
              ),
              // Mash (800100): base cap 5 + exceed 2 = Lv7 (4-star SQ = 2 each for Lv6, Lv7).
              BondAccountServantInput(
                bondGroupId: BondConstants.mashSvtId,
                svtId: BondConstants.mashSvtId,
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(2),
              ),
              // Angra Mainyu (1100100): rarity 0 -> Lv6..9 = 2 SQ each.
              BondAccountServantInput(
                bondGroupId: BondConstants.angraSvtId,
                svtId: BondConstants.angraSvtId,
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
              // 1-star servant: Lv6=1 bronze, Lv7=1 silver, Lv8=1 gold, Lv9=1 SQ.
              BondAccountServantInput(
                bondGroupId: DecimalId('101'),
                svtId: DecimalId('101'),
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
          ),
          catalog: catalog,
        );

        final ResolvedServantBond svt701 =
            overview.servants.firstWhere((s) => s.svtId == DecimalId('701'));
        expect(svt701.status, equals(BondEligibilityStatus.excludedMissingPoints));
        expect(svt701.isEligibleForFormalPlanning, isFalse);
        expect(svt701.unlockedRewards, isEmpty);

        // 702 merged once with instanceCount == 2 and deployable (not inStorage).
        final List<ResolvedServantBond> all702 = overview.servants
            .where((s) => s.svtId == DecimalId('702'))
            .toList();
        expect(all702, hasLength(1));
        expect(all702.single.instanceCount, equals(2));
        expect(all702.single.inStorage, isFalse);

        // Mash cap = 5 + 2 = 7 (Lv6 = 2 SQ, Lv7 = 2 SQ -> total 4 SQ unlocked).
        final ResolvedServantBond mash = overview.servants
            .firstWhere((s) => s.svtId == BondConstants.mashSvtId);
        expect(mash.unlockedMaxRank, equals(const DataPresence<int>.present(7)));
        expect(mash.unlockedRankSource, equals('mash5+exceed'));
        expect(mash.remainingUnlockedQuartz, equals(4));

        // Angra Lv6..9 = 2 SQ * 4 = 8 SQ.
        final ResolvedServantBond angra = overview.servants
            .firstWhere((s) => s.svtId == BondConstants.angraSvtId);
        expect(angra.rarity, equals(0));
        expect(angra.remainingUnlockedQuartz, equals(8));

        // 1-star Lv6..9 = bronze(1), silver(1), gold(1), SQ(1).
        final ResolvedServantBond star1 =
            overview.servants.firstWhere((s) => s.svtId == DecimalId('101'));
        expect(star1.unlockedRewards[0].bronzeApples, equals(1));
        expect(star1.unlockedRewards[1].silverApples, equals(1));
        expect(star1.unlockedRewards[2].goldApples, equals(1));
        expect(star1.unlockedRewards[3].freeStone, equals(1));

        // Unconfirmed dreamfire feed returned by rogue engine -> MUST throw bond.unconfirmed_unlock.
        final _FakeBondTransport rogueTransport = _FakeBondTransport(
          (_, _, _, _) async => <String, Object?>{
            'runs': 1,
            'total': 12,
            'quartz': 30,
            'switches': 0,
            'ap': 35,
            'proven': true,
            'feeds': <Object?>[
              <String, Object?>{'id': 702, 'level': 11, 'afterRun': 0},
            ],
            'steps': const <Object?>[],
          },
        );
        await expectLater(
          () => service.runFormalPlan(
            context: RequestContext(accountKey: accountKey, requestId: 10),
            catalog: catalog,
            accountInput: BondAccountInput(
              accountKey: accountKey,
              region: Region.cn,
              snapshotId: 'snap-rogue',
              servants: <BondAccountServantInput>[
                BondAccountServantInput(
                  bondGroupId: DecimalId('702'),
                  svtId: DecimalId('702'),
                  points: const DataPresence<int>.present(712),
                  rank: const DataPresence<int>.present(5),
                  exceedCount: const DataPresence<int>.present(0),
                ),
              ],
            ),
            quest: BondQuestContext(
              questId: 'q1',
              apCost: 35,
              baseBond: 12,
              maxCost: 20,
            ),
            formations: const <List<BondFormationSlotSpec>>[
              <BondFormationSlotSpec>[BondFormationSlotSpec()],
            ],
            transport: rogueTransport,
            optimizeQuartz: true,
            runLimit: 1,
          ),
          throwsA(
            isA<ShebaError>().having(
              (ShebaError e) => e.causeCode,
              'causeCode',
              'bond.unconfirmed_unlock',
            ),
          ),
        );

        // fillOnly step with 0 runs MUST NOT count as executed run!
        final _FakeBondTransport fillOnlyTransport = _FakeBondTransport(
          (_, _, _, _) async => <String, Object?>{
            'runs': 0,
            'total': 0,
            'quartz': 0,
            'switches': 0,
            'ap': 0,
            'proven': true,
            'feeds': const <Object?>[],
            'steps': <Object?>[
              <String, Object?>{
                'runs': 0,
                'cost': 4,
                'members': <int>[702],
                'gains': const <Object?>[],
                'fillOnly': true,
              },
            ],
          },
        );
        final BondFormalPlanOutput fillOut = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 11),
          catalog: catalog,
          accountInput: BondAccountInput(
            accountKey: accountKey,
            region: Region.cn,
            snapshotId: 'snap-fill',
            servants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                points: const DataPresence<int>.present(712),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
          ),
          quest: BondQuestContext(
            questId: 'q1',
            apCost: 35,
            baseBond: 12,
            maxCost: 20,
          ),
          formations: const <List<BondFormationSlotSpec>>[
            <BondFormationSlotSpec>[BondFormationSlotSpec()],
          ],
          transport: fillOnlyTransport,
          optimizeQuartz: true,
          runLimit: 1,
        );
        expect(fillOut.runs, equals(0));
        expect(fillOut.executedSteps, isEmpty);
        expect(fillOut.referenceOnlySteps, hasLength(1));

        // Personal target truncation triggers constrained re-solve & degrades proven.
        int calls = 0;
        final _FakeBondTransport personalTargetTransport = _FakeBondTransport(
          (_, accountJson, _, _) async {
            calls++;
            final List<Object?> svts = accountJson['servants']! as List<Object?>;
            final int maxRank =
                ((svts.first! as Map<Object?, Object?>)['maxRank']! as num)
                    .toInt();
            final int gain = maxRank >= 10 ? 200 : 120;
            return <String, Object?>{
              'runs': 1,
              'total': gain,
              'quartz': 3,
              'switches': 0,
              'ap': 35,
              'proven': true,
              'feeds': const <Object?>[],
              'steps': <Object?>[
                <String, Object?>{
                  'runs': 1,
                  'cost': 4,
                  'members': <int>[702],
                  'gains': <Object?>[
                    <Object?>[702, gain],
                  ],
                },
              ],
            };
          },
        );
        final BondFormalPlanOutput reSolved = await service.runFormalPlan(
          context: RequestContext(accountKey: accountKey, requestId: 12),
          catalog: catalog,
          accountInput: BondAccountInput(
            accountKey: accountKey,
            region: Region.cn,
            snapshotId: 'snap-target',
            servants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                points: const DataPresence<int>.present(600),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                personalTargetRank: 6, // < unlocked Lv10 -> max gain 120!
              ),
            ],
          ),
          quest: BondQuestContext(
            questId: 'q1',
            apCost: 35,
            baseBond: 200,
            maxCost: 20,
          ),
          formations: const <List<BondFormationSlotSpec>>[
            <BondFormationSlotSpec>[BondFormationSlotSpec()],
          ],
          transport: personalTargetTransport,
          optimizeQuartz: true,
          runLimit: 1,
        );
        expect(calls, equals(2));
        expect(reSolved.wasConstrainedReSolve, isTrue);
        expect(reSolved.evidenceDegraded, isTrue);
        expect(reSolved.proven, isFalse);
        expect(reSolved.totalEffectiveBond, equals(120));

        // Canceled / superseded request discards late response cleanly.
        bool canceled = false;
        final _FakeBondTransport lateTransport = _FakeBondTransport(
          (_, _, _, _) async {
            canceled = true;
            return <String, Object?>{'runs': 1, 'total': 12, 'steps': const <Object?>[]};
          },
        );
        await expectLater(
          () => service.runFormalPlan(
            context: RequestContext(accountKey: accountKey, requestId: 13),
            catalog: catalog,
            accountInput: BondAccountInput(
              accountKey: accountKey,
              region: Region.cn,
              snapshotId: 'snap-cancel',
              servants: <BondAccountServantInput>[
                BondAccountServantInput(
                  bondGroupId: DecimalId('702'),
                  svtId: DecimalId('702'),
                  points: const DataPresence<int>.present(712),
                  rank: const DataPresence<int>.present(5),
                  exceedCount: const DataPresence<int>.present(0),
                ),
              ],
            ),
            quest: BondQuestContext(
              questId: 'q1',
              apCost: 35,
              baseBond: 12,
              maxCost: 20,
            ),
            formations: const <List<BondFormationSlotSpec>>[
              <BondFormationSlotSpec>[BondFormationSlotSpec()],
            ],
            transport: lateTransport,
            optimizeQuartz: true,
            runLimit: 1,
            isCanceledOrSuperseded: () => canceled,
          ),
          throwsA(
            isA<ShebaError>().having(
              (ShebaError e) => e.kind,
              'kind',
              ShebaFailureKind.userCanceled,
            ),
          ),
        );
      },
    );
  });
}
