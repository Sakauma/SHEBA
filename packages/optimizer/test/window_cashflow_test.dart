// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

Future<Map<String, Object?>> _solveViaNode(
  CompiledSolverBundle bundle,
  SolverOptions options,
) async {
  final Process child = await Process.start(
    'node',
    <String>[
      '-e',
      'const fs=require("node:fs");'
          'const api=require("./src/sheba.js");'
          'process.stdout.write(api.solveJSON(fs.readFileSync(0,"utf8")));',
    ],
    workingDirectory: Directory.current.path,
  );
  child.stdin.write(
    jsonEncode(<String, Object?>{
      'input': jsonDecode(bundle.canonicalJson),
      'options': options.toJson(),
    }),
  );
  await child.stdin.close();
  final String stdoutText = await child.stdout.transform(utf8.decoder).join();
  final String stderrText = await child.stderr.transform(utf8.decoder).join();
  final int exitCode = await child.exitCode;
  if (exitCode != 0) {
    fail('Node sheba.js failed (exit $exitCode): $stderrText');
  }
  return jsonDecode(stdoutText) as Map<String, Object?>;
}

QuestProfile _quest({
  required String eventId,
  required String questId,
  required int apCost,
  required Map<DecimalId, RationalQuantity> rates,
}) {
  return QuestProfile(
    region: Region.cn,
    eventId: DecimalId(eventId),
    eventName: 'Event $eventId',
    questId: DecimalId(questId),
    questName: 'Quest $questId',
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
      source: 'chaldea',
      sampleRegion: Region.jp,
      runs: 120,
      isSmallSample: false,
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

CandidateSegment _seg(String id, String questRef, String templateId) {
  return CandidateSegment(
    segmentId: id,
    questRef: questRef,
    templateId: templateId,
    templateRevision: 1,
    members: const <DecimalId?>[null, null, null, null, null, null],
    ceInstances: const <CePlacement>[],
    cost: 32,
    materialProfile: const CandidateMaterialProfile(),
    bondByGroup: const <DecimalId, int>{},
    overflowBondByGroup: const <DecimalId, int>{},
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

void main() {
  group('P4.03 Multi-Window Compiler, Indirect Reward Branches & Cashflow Replay',
      () {
    test(
      'shares ONE natural AP pool across overlapping events, splits at banner deadlines & tea expiries, excludes expired tea, and orders staggered tea batches',
      () {
        final DateTime start = DateTime.utc(2026, 12, 1);
        final DateTime end = DateTime.utc(2026, 12, 15);

        final CompiledWindowPlan plan = WindowCompiler.compile(
          WindowCompileInput(
            horizonStartUtc: start,
            horizonEndUtc: end,
            initialAvailableAp: 40,
            eventSpans: <WindowEventSpan>[
              WindowEventSpan(
                eventId: DecimalId('9001'),
                farmingStartUtc: DateTime.utc(2026, 12, 1),
                farmingEndUtc: DateTime.utc(2026, 12, 10),
                minQuestAp: 40,
              ),
              WindowEventSpan(
                eventId: DecimalId('9002'),
                farmingStartUtc: DateTime.utc(2026, 12, 5),
                farmingEndUtc: DateTime.utc(2026, 12, 15),
                minQuestAp: 40,
              ),
            ],
            bannerDeadlinesUtc: <DateTime>[DateTime.utc(2026, 12, 8)],
            teaBatches: <TeaBatch>[
              TeaBatch(
                batchId: 'tea-expired',
                quantity: 3,
                expiresAtUtc: DateTime.utc(2026, 11, 30),
              ),
              TeaBatch(
                batchId: 'tea-later',
                quantity: 2,
                expiresAtUtc: DateTime.utc(2026, 12, 12),
              ),
              TeaBatch(
                batchId: 'tea-early',
                quantity: 1,
                expiresAtUtc: DateTime.utc(2026, 12, 5),
              ),
            ],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: AppleBudgetSpec(stock: 2, reserve: 1),
            },
            appleApValues: AppleApValues(maxAp: 140),
          ),
        );

        // 14 days * 288 AP/day + 40 initial = 4072 shared natural AP (NEVER doubled on Dec 5-10 overlap!).
        expect(plan.totalSharedNaturalAp, 14 * 288 + 40);
        final int summedWindowNaturalAp = plan.windows.fold<int>(
          0,
          (int sum, CompilerWindowSpec w) => sum + w.naturalAp,
        );
        expect(summedWindowNaturalAp, plan.totalSharedNaturalAp);

        // Expired tea excluded; 2 staggered tea batches produce 1 0-run issuance window + W1 tea.
        expect(plan.excludedExpiredTeaBatchIds, equals(<String>['tea-expired']));
        final CompilerWindowSpec issueWin =
            plan.windows.firstWhere((w) => w.windowId == 'TEA_ISSUE_1');
        expect(issueWin.maxRuns, 0);
        expect(issueWin.naturalAp, 0);
        expect(issueWin.teaCount, 2);

        final CompilerWindowSpec w1 =
            plan.windows.firstWhere((w) => w.windowId == 'W1');
        expect(w1.teaCount, 1);
        expect(w1.teaUntilWindowId, 'W1'); // expires Dec 5 -> W1 only!

        // Overlapping window [Dec 5, Dec 8) has BOTH events active and shares natural AP.
        final WindowMaxRunsProof overlapProof = plan.proofFor('W2')!;
        expect(overlapProof.startUtc, DateTime.utc(2026, 12, 5));
        expect(overlapProof.endUtc, DateTime.utc(2026, 12, 8));
        expect(
          overlapProof.activeEventIds,
          containsAll(<DecimalId>[DecimalId('9001'), DecimalId('9002')]),
        );
      },
    );

    test(
      'computes provable maxRuns upper bound with repeating box (c - r > 0) and runLimit tightening, and rejects unbounded r >= c',
      () {
        final CompiledWindowPlan bounded = WindowCompiler.compile(
          WindowCompileInput(
            horizonStartUtc: DateTime.utc(2026, 12, 1),
            horizonEndUtc: DateTime.utc(2026, 12, 2),
            initialAvailableAp: 0,
            eventSpans: <WindowEventSpan>[
              WindowEventSpan(
                eventId: DecimalId('9001'),
                farmingStartUtc: DateTime.utc(2026, 12, 1),
                farmingEndUtc: DateTime.utc(2026, 12, 2),
                minQuestAp: 40,
                runLimit: 10,
              ),
            ],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: AppleBudgetSpec(stock: 1, reserve: 0),
            },
            appleApValues: AppleApValues(maxAp: 140),
            repeatingBoxBounds: <RepeatingBoxApBound>[
              RepeatingBoxApBound(
                sourceId: 'lotto-repeat',
                minApCostPerCycle: 240,
                maxReturnApPerCycle: 120,
              ),
            ],
          ),
        );

        // Base AP = 288 + 140 = 428; net cost/cycle = 120 -> maxCycles = 3 -> +360 return AP.
        expect(bounded.totalProvenReturnApUpper, 360);
        // Uncapped runs would be (428 + 360) ~/ 40 = 19, tightened by runLimit = 10.
        expect(bounded.windows.single.maxRuns, 10);

        // Unbounded repeating return (r >= c, no maxCycles) must throw!
        expect(
          () => WindowCompiler.compile(
            WindowCompileInput(
              horizonStartUtc: DateTime.utc(2026, 12, 1),
              horizonEndUtc: DateTime.utc(2026, 12, 2),
              eventSpans: <WindowEventSpan>[
                WindowEventSpan(
                  eventId: DecimalId('9001'),
                  farmingStartUtc: DateTime.utc(2026, 12, 1),
                  farmingEndUtc: DateTime.utc(2026, 12, 2),
                  minQuestAp: 40,
                ),
              ],
              appleBudgets: const <AppleKind, AppleBudgetSpec>{},
              repeatingBoxBounds: <RepeatingBoxApBound>[
                RepeatingBoxApBound(
                  sourceId: 'infinite-perpetual',
                  minApCostPerCycle: 120,
                  maxReturnApPerCycle: 120,
                ),
              ],
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'optimizer.unbounded_repeating_return',
            ),
          ),
        );
      },
    );

    test(
      'compiles mutually exclusive shop branches (10 coins vs two price-8 items), skips Box 1 on Box-2 start, and downgrades truncated branch search optimal -> candidate',
      () {
        final DecimalId coin = DecimalId('9402');
        final DecimalId ticket = DecimalId('9409');
        final DecimalId itemA = DecimalId('6501');
        final DecimalId itemB = DecimalId('6502');
        final DecimalId itemC = DecimalId('6503');

        final CatalogEvent event = CatalogEvent(
          eventId: DecimalId('9001'),
          name: '互斥商店与箱池活动',
          warIds: <DecimalId>[DecimalId('9101')],
          windowsByRegion: <Region, CatalogEventWindow>{
            Region.cn: CatalogEventWindow(
              region: Region.cn,
              evidenceKind: TimeEvidenceKind.confirmed,
              farmingStartUtc: DateTime.utc(2026, 12, 1),
              farmingEndUtc: DateTime.utc(2026, 12, 15),
            ),
          },
          shopEntries: <CatalogEventShopEntry>[
            CatalogEventShopEntry(
              shopId: DecimalId('601'),
              name: '龙牙',
              currencyItemId: coin,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: <DecimalId, int>{itemA: 1},
            ),
            CatalogEventShopEntry(
              shopId: DecimalId('602'),
              name: '凶骨',
              currencyItemId: coin,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: <DecimalId, int>{itemB: 1},
            ),
          ],
          lotteries: <CatalogEventLottery>[
            CatalogEventLottery(
              lotteryId: DecimalId('701'),
              name: '冬日箱池',
              currencyItemId: ticket,
              ticketCostPerDraw: 2,
              drawsPerBox: 300,
              finiteBoxes: <int, Map<DecimalId, int>>{
                1: <DecimalId, int>{AppleKind.golden.itemId: 2, itemA: 5},
                2: <DecimalId, int>{AppleKind.golden.itemId: 1, itemA: 4},
              },
              repeatBoxItems: <DecimalId, int>{itemA: 3},
            ),
          ],
        );

        final RewardState baseline = EventRewardEngine.initialState(
          region: Region.cn,
          event: event,
          currencyBalances: <DecimalId, int>{coin: 10},
          lotteryStates: <DecimalId, LotteryProgressState>{
            DecimalId('701'): LotteryProgressState(
              lotteryId: DecimalId('701'),
              currentBoxIndex: 2,
              remainingDrawsInCurrentBox: 150,
            ),
          },
        );

        final RewardBranchCompilation compiled =
            RewardCompiler.compileEventBranches(
          event: event,
          baselineState: baseline,
        );
        expect(compiled.wasTruncated, isFalse);
        // Legal target vectors include buy-nothing, single-item (fewer) and
        // mixed (1,1) via both funding orders: 1 + 2 + 2 = 5 branches.
        expect(compiled.branches, hasLength(5));
        final vectors = <String>{};
        int branchesWithFarmedReward = 0;
        for (final CompiledRewardBranch b in compiled.branches) {
          final c1 = b.immediateShopPurchasesByShopId[DecimalId('601')] ?? 0;
          final c2 = b.immediateShopPurchasesByShopId[DecimalId('602')] ?? 0;
          vectors.add('$c1,$c2');
          final int immediateTotal = b.immediateShopPurchasesByShopId.values
              .fold<int>(0, (int a, int c) => a + c);
          expect(immediateTotal, lessThanOrEqualTo(2));
          final List<SolverReward> shopRews = b.rewards
              .where((r) => r.track.contains('/shop_cur/9402'))
              .toList();
          if (shopRews.isNotEmpty) {
            branchesWithFarmedReward++;
            expect(immediateTotal, 1);
            expect(shopRews, hasLength(1));
            expect(shopRews.single.first, 6);
          }

          // Box 1 MUST NOT be emitted because baseline started at Box 2!
          expect(
            b.rewards.any((r) => r.id.contains('/box/1/')),
            isFalse,
          );
          final SolverReward box2 =
              b.rewards.firstWhere((r) => r.id.contains('/box/2/'));
          expect(box2.first, 300); // 150 remaining draws * 2 tickets/draw.
        }
        expect(vectors, containsAll(<String>['0,0', '1,0', '0,1']));
        expect(vectors, isNot(contains('1,1')));
        expect(branchesWithFarmedReward, 2);

        // Truncated 3-item shop (3! = 6 permutations capped at maxBranches: 2)
        // MUST downgrade `optimal` -> `candidate`!
        final CatalogEvent threeItemEvent = CatalogEvent(
          eventId: DecimalId('9002'),
          name: '三项互斥商店',
          warIds: <DecimalId>[DecimalId('9102')],
          windowsByRegion: event.windowsByRegion,
          shopEntries: <CatalogEventShopEntry>[
            CatalogEventShopEntry(
              shopId: DecimalId('1'),
              name: 'A',
              currencyItemId: coin,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: <DecimalId, int>{itemA: 1},
            ),
            CatalogEventShopEntry(
              shopId: DecimalId('2'),
              name: 'B',
              currencyItemId: coin,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: <DecimalId, int>{itemB: 1},
            ),
            CatalogEventShopEntry(
              shopId: DecimalId('3'),
              name: 'C',
              currencyItemId: coin,
              unitPrice: 8,
              limitNum: 1,
              rewardItems: <DecimalId, int>{itemC: 1},
            ),
          ],
        );
        final RewardBranchCompilation trunc =
            RewardCompiler.compileEventBranches(
          event: threeItemEvent,
          baselineState: EventRewardEngine.initialState(
            region: Region.cn,
            event: threeItemEvent,
            currencyBalances: <DecimalId, int>{coin: 10},
          ),
          maxBranches: 2,
        );
        expect(trunc.wasTruncated, isTrue);

        final SolverJobStamp dummyStamp = SolverJobStamp(
          requestId: 1,
          accountKey: AccountKey('acct-branch'),
          snapshotId: 'snap-1',
          planRevision: 1,
          dataVersion: 'v1',
          ruleVersion: 'p4.03-v1',
          inputHash: 'h1',
        );
        final SelectedBranchOutcome selected = RewardCompiler.selectBestBranch(
          results: <BranchSolveResult>[
            for (final CompiledRewardBranch b in trunc.branches)
              BranchSolveResult(
                branch: b,
                response: SolverSolveResponse(
                  stamp: dummyStamp,
                  status: 'optimal',
                  exhaustive: true,
                  truncated: false,
                  pruned: false,
                  visited: 10,
                  skipped: const <String>[],
                  plan: <String, Object?>{
                    'runs': 0,
                    'grossAppleAp': 0,
                    'weightedBond': 0,
                    'stones': 0,
                    'materials': const <String, Object?>{},
                  },
                  frontier: const <Map<String, Object?>>[],
                  rawResult: const <String, Object?>{},
                ),
              ),
          ],
          originalTargetNeeds: <DecimalId, int>{itemA: 1, itemB: 1},
          scaleTable: FixedScaleTable(const <String, FixedScaleEntry>{}),
          wasTruncated: trunc.wasTruncated,
        );
        expect(selected.effectiveStatus, 'candidate');
        expect(selected.wasDowngradedToCandidate, isTrue);
        expect(selected.downgradeReason, 'branch_space_truncated');
      },
    );

    test(
      'end-to-end live Node sheba.js solve + CashflowReplayVerifier validates 0-AP block, funded box return, raw-rational byproducts, and catches tampered liquidity',
      () async {
        final DecimalId itemX = DecimalId('6501');
        final DecimalId itemY = DecimalId('6502');
        final DecimalId byproductZ = DecimalId('6503');

        final QuestProfile q1 = _quest(
          eventId: '9001',
          questId: '910101',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemX: RationalQuantity(1, 1),
            byproductZ: RationalQuantity(1, 3),
          },
        );
        final QuestProfile q2 = _quest(
          eventId: '9002',
          questId: '920101',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemX: RationalQuantity(1, 2),
            itemY: RationalQuantity(1, 2),
          },
        );

        CompiledSolverBundle buildBundle({
          required int w1Ap,
          required int w2Ap,
          required int goldStock,
        }) {
          return OptimizerInputBuilder.compile(
            OptimizerCompileInput(
              accountKey: AccountKey('acct-p403-replay'),
              region: Region.cn,
              planRevision: 1,
              dataVersion: '2026.12.20-v1',
              selectedEventIds: <DecimalId>{
                DecimalId('9001'),
                DecimalId('9002'),
              },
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
              bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
              bondServants: const <BondAccountServantInput>[],
              appleBudgets: <AppleKind, AppleBudgetSpec>{
                AppleKind.golden: AppleBudgetSpec(stock: goldStock, reserve: 1),
                AppleKind.cobalt: const AppleBudgetSpec(stock: 0),
              },
              appleApValues: AppleApValues(maxAp: 120),
              windows: <CompilerWindowSpec>[
                CompilerWindowSpec(windowId: 'W1', naturalAp: w1Ap, maxRuns: 3),
                CompilerWindowSpec(windowId: 'W2', naturalAp: w2Ap, maxRuns: 4),
              ],
              tracks: const <SolverTrack>[SolverTrack(id: 'cn/9001/box')],
              rewards: <SolverReward>[
                SolverReward(
                  id: 'cn/9001/box/1/bundle/1',
                  track: 'cn/9001/box',
                  first: 2,
                  items: <String, int>{itemY.value: 1},
                  apples: <String, int>{AppleKind.cobalt.code: 1},
                ),
              ],
              candidates: <CompilerQuestCandidate>[
                CompilerQuestCandidate(
                  choiceId: 'c1',
                  windowId: 'W1',
                  questProfile: q1,
                  segment: _seg('s1', '910101', 'T1'),
                  approved: true,
                  trackIncrements: const <String, int>{'cn/9001/box': 1},
                ),
                CompilerQuestCandidate(
                  choiceId: 'c2',
                  windowId: 'W2',
                  questProfile: q2,
                  segment: _seg('s2', '920101', 'T2'),
                  approved: true,
                ),
              ],
              locks: <SolverLock>[
                SolverLock(id: 'l1', choices: const <String>['c1'], min: 2),
              ],
            ),
          );
        }

        final SolverOptions opts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
        );
        final Map<String, QuestProfile> qMap = <String, QuestProfile>{
          'c1': q1,
          'c2': q2,
        };

        // Case A: 0 AP + 0 spendable apples (gold stock 1, reserve 1) -> infeasible,
        // plan == null (cannot borrow future box return to start!).
        final CompiledSolverBundle zeroBundle =
            buildBundle(w1Ap: 0, w2Ap: 0, goldStock: 1);
        final Map<String, Object?> zeroRaw =
            await _solveViaNode(zeroBundle, opts);
        expect(zeroRaw['status'], 'infeasible');
        expect(zeroRaw['plan'], isNull);

        // Case B: Funded multi-window -> optimal 5 runs, box 1 pays ONCE,
        // cobalt return funds subsequent runs, exact raw byproduct Z = 3 * 1/3 = 1/1!
        final CompiledSolverBundle fundedBundle =
            buildBundle(w1Ap: 40, w2Ap: 40, goldStock: 2);
        final Map<String, Object?> fundedRaw =
            await _solveViaNode(fundedBundle, opts);
        final SolverJobStamp stamp = SolverJobStamp(
          requestId: 1,
          accountKey: fundedBundle.accountKey,
          snapshotId: null,
          planRevision: 1,
          dataVersion: fundedBundle.dataVersion,
          ruleVersion: fundedBundle.ruleVersion,
          inputHash: fundedBundle.inputHash,
        );
        final SolverSolveResponse resp =
            SolverSolveResponse.fromRaw(stamp: stamp, raw: fundedRaw);
        expect(resp.status, 'optimal');

        final CashflowReplayReport report = CashflowReplayVerifier.verify(
          bundle: fundedBundle,
          response: resp,
          questProfileByChoiceId: qMap,
        );
        expect(report.isValid, isTrue, reason: 'violations: ${report.violations}');
        expect(report.totalRuns, 5);
        expect(report.totalApSpent, 200);
        expect(report.grossAppleAp, 120);
        expect(report.returnedAppleAp, 40);
        expect(report.netAppleAp, 80);
        expect(report.endingAp, 0);
        expect(
          report.claimedRewardIds,
          equals(<String>{'cn/9001/box/1/bundle/1'}),
        );
        expect(report.exactTargetedDrops[itemX], RationalQuantity(4, 1));
        expect(report.exactTargetedDrops[itemY], RationalQuantity(2, 1));
        // Untargeted byproduct Z dropped 1/3 per run across 3 W1 runs -> exact 1/1!
        expect(report.exactByproductDrops[byproductZ], RationalQuantity(1, 1));

        // Case C: Tampered response pretending 1 run ran on 0 AP -> caught!
        final SolverSolveResponse tampered = SolverSolveResponse(
          stamp: stamp,
          status: 'optimal',
          exhaustive: true,
          truncated: false,
          pruned: false,
          visited: 1,
          skipped: const <String>[],
          plan: <String, Object?>{
            'runs': 1,
            'usedAp': 40,
            'grossAppleAp': 0,
            'netAppleAp': 0,
            'leftAp': 0,
            'returned': const <String, Object?>{'golden': 0, 'cobalt': 0},
            'materials': const <String, Object?>{'6501': 2, '6502': 0},
            'steps': <Object?>[
              <String, Object?>{
                'window': 'W1',
                'choice': 'c1',
                'runs': 1,
                'after': <String, Object?>{
                  'apples': const <String, Object?>{'golden': 0, 'cobalt': 0},
                },
              },
            ],
          },
          frontier: const <Map<String, Object?>>[],
          rawResult: const <String, Object?>{},
        );
        final CashflowReplayReport badReport = CashflowReplayVerifier.verify(
          bundle: zeroBundle,
          response: tampered,
          questProfileByChoiceId: qMap,
        );
        expect(badReport.isValid, isFalse);
        expect(
          badReport.violations.any((v) => v.contains('insufficient AP liquidity')),
          isTrue,
        );
      },
    );

    test(
      'P4.205 live Node positive replay plus per-step fault injection catches runs/AP/apples/returns/material/tea tampering',
      () async {
        final DecimalId itemX = DecimalId('6501');
        final DecimalId target = itemX;
        final QuestProfile q1 = _quest(
          eventId: '9001',
          questId: '910101',
          apCost: 40,
          rates: <DecimalId, RationalQuantity>{
            itemX: RationalQuantity(1, 1),
          },
        );
        final CompiledSolverBundle bundle = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-p4205-fault'),
            region: Region.cn,
            planRevision: 1,
            dataVersion: 'p4.205-fault',
            selectedEventIds: <DecimalId>{DecimalId('9001')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: target,
                source: DemandSource.manual,
                requested: 1,
                baseStock: const DataPresence<int>.present(0),
                hard: true,
              ),
            ],
            bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
            bondServants: const <BondAccountServantInput>[],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: AppleBudgetSpec(stock: 1, reserve: 0),
            },
            appleApValues: AppleApValues(maxAp: 120),
            windows: <CompilerWindowSpec>[
              CompilerWindowSpec(windowId: 'W1', naturalAp: 20, maxRuns: 1),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'c1',
                windowId: 'W1',
                questProfile: q1,
                segment: _seg('s1', '910101', 'T1'),
                approved: true,
              ),
            ],
          ),
        );
        final Map<String, Object?> raw = await _solveViaNode(
          bundle,
          SolverOptions(mode: SolverMode.material, beam: 0),
        );
        final SolverJobStamp stamp = SolverJobStamp(
          requestId: 1,
          accountKey: bundle.accountKey,
          snapshotId: null,
          planRevision: 1,
          dataVersion: bundle.dataVersion,
          ruleVersion: bundle.ruleVersion,
          inputHash: bundle.inputHash,
        );
        final SolverSolveResponse response = SolverSolveResponse.fromRaw(
          stamp: stamp,
          raw: raw,
        );
        final Map<String, QuestProfile> profiles = <String, QuestProfile>{
          'c1': q1,
        };
        final valid = CashflowReplayVerifier.verify(
          bundle: bundle,
          response: response,
          questProfileByChoiceId: profiles,
        );
        expect(valid.isValid, isTrue, reason: valid.violations.join('\n'));
        expect(valid.stepRecords, isNotEmpty);

        Map<String, Object?> clonePlan() =>
            Map<String, Object?>.from(
              jsonDecode(jsonEncode(response.plan)) as Map,
            );
        SolverSolveResponse tampered(
          Map<String, Object?> plan,
        ) =>
            SolverSolveResponse(
              stamp: stamp,
              status: 'optimal',
              exhaustive: true,
              truncated: false,
              pruned: false,
              visited: response.visited,
              skipped: const <String>[],
              plan: plan,
              frontier: const <Map<String, Object?>>[],
              rawResult: response.rawResult,
            );
        List<String> violationsFor(Map<String, Object?> plan) {
          final report = CashflowReplayVerifier.verify(
            bundle: bundle,
            response: tampered(plan),
            questProfileByChoiceId: profiles,
          );
          return report.violations;
        }

        Map<String, Object?> step0(Map<String, Object?> plan) =>
            ((plan['steps'] as List<Object?>).first as Map)
                .cast<String, Object?>();
        Map<String, Object?> after0(Map<String, Object?> plan) =>
            (step0(plan)['after'] as Map).cast<String, Object?>();

        final pRuns = clonePlan();
        after0(pRuns)['runs'] =
            ((after0(pRuns)['runs'] as num).toInt() + 1);
        expect(
          violationsFor(pRuns).any((v) => v.contains('runs mismatch')),
          isTrue,
        );

        final pAp = clonePlan();
        after0(pAp)['usedAp'] =
            ((after0(pAp)['usedAp'] as num).toInt() + 1);
        expect(
          violationsFor(pAp).any((v) => v.contains('usedAp mismatch')),
          isTrue,
        );

        final pLeft = clonePlan();
        after0(pLeft)['leftAp'] =
            ((after0(pLeft)['leftAp'] as num).toInt() + 1);
        expect(
          violationsFor(pLeft).any((v) => v.contains('leftAp mismatch')),
          isTrue,
        );

        final pMaterial = clonePlan();
        final mats = Map<String, Object?>.from(
          after0(pMaterial)['materials'] as Map,
        );
        mats['6501'] = ((mats['6501'] as num).toInt() + 1);
        after0(pMaterial)['materials'] = mats;
        expect(
          violationsFor(pMaterial).any(
            (v) => v.contains('material[6501] mismatch'),
          ),
          isTrue,
        );

        final pTea = clonePlan();
        step0(pTea)['tea'] = true;
        expect(
          violationsFor(pTea).any((v) => v.contains('reported tea')),
          isTrue,
        );

        final pApples = clonePlan();
        final apples = Map<String, Object?>.from(
          after0(pApples)['apples'] as Map,
        );
        apples['golden'] = 0;
        after0(pApples)['apples'] = apples;
        final appleViolations = violationsFor(pApples);
        expect(appleViolations, isNotEmpty);
        expect(
          appleViolations.any(
            (v) =>
                v.contains('insufficient AP liquidity') ||
                v.contains('apples[golden] mismatch'),
          ),
          isTrue,
        );

        final pReturned = clonePlan();
        final returned = Map<String, Object?>.from(
          after0(pReturned)['returned'] as Map,
        );
        returned['golden'] = 1;
        after0(pReturned)['returned'] = returned;
        expect(
          violationsFor(pReturned).any(
            (v) => v.contains('returned[golden] mismatch'),
          ),
          isTrue,
        );
      },
    );
  });
}
