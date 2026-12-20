// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_solver_js/sheba_adapter_solver_js.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

Future<Object?> _runNodeSheba(String script, String stdinPayload) async {
  final Process child = await Process.start(
    'node',
    <String>['-e', script],
    workingDirectory: '../../packages/optimizer',
  );
  child.stdin.write(stdinPayload);
  await child.stdin.close();
  final String stdoutText = await child.stdout.transform(utf8.decoder).join();
  final String stderrText = await child.stderr.transform(utf8.decoder).join();
  final int exitCode = await child.exitCode;
  if (exitCode != 0) {
    fail('Node sheba.js failed (exit $exitCode): $stderrText');
  }
  return jsonDecode(stdoutText);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P4.02 QuickJsSolverWorker Real Windows x64 Parity & Lifecycle', () {
    test(
      'matches Node CJS field-for-field on winter.json solveJSON and SHEBA.curve',
      () async {
        final File winterFile =
            File('../../packages/optimizer/fixtures/winter.json');
        final Map<String, Object?> winterJson =
            jsonDecode(winterFile.readAsStringSync()) as Map<String, Object?>;

        final SolverOptions opts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
          stonesFirst: true,
        );

        final Map<String, Object?> nodeSolve = (await _runNodeSheba(
          'const fs=require("node:fs");'
              'const api=require("./src/sheba.js");'
              'process.stdout.write(api.solveJSON(fs.readFileSync(0,"utf8")));',
          jsonEncode(<String, Object?>{
            'input': winterJson,
            'options': opts.toJson(),
          }),
        ))! as Map<String, Object?>;

        final List<Object?> nodeCurve = (await _runNodeSheba(
          'const fs=require("node:fs");'
              'const api=require("./src/sheba.js");'
              'const req=JSON.parse(fs.readFileSync(0,"utf8"));'
              'process.stdout.write(JSON.stringify(api.curve(req.input,req.budgets,req.options)));',
          jsonEncode(<String, Object?>{
            'input': winterJson,
            'budgets': <int>[160, 0, 80, 120, 80],
            'options': opts.toJson(),
          }),
        ))! as List<Object?>;

        final QuickJsSolverWorker worker =
            QuickJsSolverWorker(bundle: rootBundle);
        addTearDown(worker.dispose);

        final SolverJobStamp stamp = SolverJobStamp(
          requestId: 1,
          accountKey: AccountKey('acct-p402-winter'),
          snapshotId: 'snap-1',
          planRevision: 1,
          dataVersion: '2026.12.20-v1',
          ruleVersion: 'p4.02-v1',
          inputHash: 'winter-fixture',
        );

        final SolverSolveResponse qjsSolve = await worker.solve(
          SolverJobRequest(
            stamp: stamp,
            inputJson: winterJson,
            options: opts,
          ),
        );
        expect(qjsSolve.rawResult, equals(nodeSolve));
        expect(qjsSolve.status, 'optimal');
        expect(qjsSolve.plan?['runs'], 5);
        expect(qjsSolve.plan?['stones'], 3);

        final SolverCurveResponse qjsCurve = await worker.curve(
          SolverCurveRequest(
            stamp: stamp,
            inputJson: winterJson,
            budgets: const <int>[160, 0, 80, 120, 80],
            options: opts,
          ),
        );
        expect(
          <Object?>[for (final SolverCurvePoint p in qjsCurve.points) p.toJson()],
          equals(nodeCurve),
        );
      },
    );

    test(
      'matches Node CJS on real P4.01 CompiledSolverBundle via SolverJobCoordinator, recycles worker on cancel, and maps malformed input to ShebaError',
      () async {
        final DecimalId itemX = DecimalId('6501');
        final DecimalId svtA = DecimalId('100100');

        final BondServantCatalog catA = BondServantCatalog(
          svtId: svtA,
          collectionNo: 2,
          name: 'Servant A',
          rarity: 5,
          cost: 16,
          growthThresholds: <int>[
            100, 200, 300, 400, 1000, 1300, 1400, 1500, 1600, 1700,
          ],
        );

        final QuestProfile quest = QuestProfile(
          region: Region.cn,
          eventId: DecimalId('9001'),
          eventName: 'P4.02 Event',
          questId: DecimalId('910101'),
          questName: '90++',
          phase: 1,
          enemyVersion: 'default',
          window: CatalogEventWindow(
            region: Region.cn,
            evidenceKind: TimeEvidenceKind.confirmed,
            farmingStartUtc: DateTime.utc(2026, 12, 1),
            farmingEndUtc: DateTime.utc(2026, 12, 15),
          ),
          apCost: 40,
          entryCap: const QuestEntryCap(
            hasNonApEntryCost: false,
            hasSharedRunCap: false,
          ),
          baseBond: 150,
          dropStatProvenance: DropStatProvenance(
            source: 'chaldea',
            sampleRegion: Region.jp,
            runs: 200,
            isSmallSample: false,
            dataVersion: '2026.12.20-v1',
            ruleVersion: 'chaldea-drop-v1',
          ),
          effectiveRatesByItem: <DecimalId, EffectiveDropRate>{
            itemX: EffectiveDropRate(
              itemId: itemX,
              itemCategory: 'material',
              basePerRun: RationalQuantity(3, 2),
              groupsPerRun: const DataPresence<RationalQuantity>.missing(),
              flatBonusPerStack: 0,
              percentBonus: 0,
              effectivePerRun: RationalQuantity(3, 2),
              flatBonusDisabledMissingGroups: false,
            ),
          },
        );

        final CandidateSegment seg = CandidateSegment(
          segmentId: 'seg-1',
          questRef: '910101',
          templateId: 'T1',
          templateRevision: 1,
          members: <DecimalId?>[svtA, null, null, null, null, null],
          ceInstances: const <CePlacement>[],
          cost: 16,
          materialProfile: const CandidateMaterialProfile(),
          bondByGroup: <DecimalId, int>{svtA: 150},
          overflowBondByGroup: const <DecimalId, int>{},
          nextBoundary: const SegmentBoundary(
            kind: SegmentBoundaryKind.runLimit,
            runsUntilBoundary: 5,
            description: 'test',
          ),
          projectedQuartzAtBoundary: 3,
          crossedRewardIdsAtBoundary: const <String>[],
          constraints: const <String>[],
          provenance: 'test',
        );

        final CompiledSolverBundle bundle = OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('acct-p402-compiled'),
            region: Region.cn,
            planRevision: 3,
            dataVersion: '2026.12.20-v1',
            baseSnapshotId: 'snap-3',
            selectedEventIds: <DecimalId>{DecimalId('9001')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemX,
                source: DemandSource.manual,
                requested: 3,
                baseStock: const DataPresence<int>.present(0),
                hard: true,
              ),
            ],
            bondCatalogBySvtId: <DecimalId, BondServantCatalog>{svtA: catA},
            bondServants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svtA,
                svtId: svtA,
                points: const DataPresence<int>.present(1000),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{
              AppleKind.golden: AppleBudgetSpec(stock: 2, reserve: 1),
            },
            windows: const <CompilerWindowSpec>[
              CompilerWindowSpec(windowId: 'W1', naturalAp: 80, maxRuns: 4),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'c1',
                windowId: 'W1',
                questProfile: quest,
                segment: seg,
                approved: true,
              ),
            ],
          ),
        );

        final SolverOptions opts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
          stonesFirst: true,
        );

        final Map<String, Object?> nodeOut = (await _runNodeSheba(
          'const fs=require("node:fs");'
              'const api=require("./src/sheba.js");'
              'process.stdout.write(api.solveJSON(fs.readFileSync(0,"utf8")));',
          jsonEncode(<String, Object?>{
            'input': jsonDecode(bundle.canonicalJson),
            'options': opts.toJson(),
          }),
        ))! as Map<String, Object?>;

        final QuickJsSolverWorker worker =
            QuickJsSolverWorker(bundle: rootBundle);
        final SolverJobCoordinator coordinator =
            SolverJobCoordinator(worker: worker);
        addTearDown(coordinator.dispose);

        final SolverDispatchOutcome<SolverSolveResponse> outcome1 =
            await coordinator.submitBundleSolve(bundle: bundle, options: opts);
        expect(outcome1.isAccepted, isTrue);
        expect(outcome1.response!.rawResult, equals(nodeOut));
        expect(outcome1.response!.plan?['runs'], 2);
        expect(outcome1.response!.plan?['stones'], 3);
        expect(worker.spawnCount, 1);

        // Cancel recycles the worker Isolate; next solve cleanly respawns it
        // and continues producing identical verified results.
        await coordinator.cancelActive();
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 2);

        final SolverDispatchOutcome<SolverSolveResponse> outcome2 =
            await coordinator.submitBundleSolve(bundle: bundle, options: opts);
        expect(outcome2.isAccepted, isTrue);
        expect(outcome2.response!.rawResult, equals(nodeOut));
        expect(worker.spawnCount, 2);

        // Malformed input returns structured ShebaError without crashing worker.
        final SolverDispatchOutcome<SolverSolveResponse> badOutcome =
            await coordinator.submitSolve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 99,
              accountKey: AccountKey('acct-p402-compiled'),
              snapshotId: 'snap-3',
              planRevision: 3,
              dataVersion: '2026.12.20-v1',
              ruleVersion: 'p4.02-v1',
              inputHash: 'bad-input',
            ),
            inputJson: const <String, Object?>{'version': 999},
          ),
        );
        expect(badOutcome.status, SolverOutcomeStatus.failed);
        expect(badOutcome.error, isA<ShebaError>());
        expect(badOutcome.error!.kind, ShebaFailureKind.versionMismatch);
        // Prior verified result stays preserved on failure.
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 2);
      },
    );

    test(
      'matches Node CJS field-for-field on segmented per-window appleMin/appleMax constraints',
      () async {
        final SolverRequest segReq = PlanConstraintCompiler.applyToRequest(
          baseRequest: SolverRequest(
            selectedEvents: const <String>['e1'],
            targets: const <SolverTarget>[
              SolverTarget(id: 'X', need: 4, hard: true),
            ],
            people: const <SolverPerson>[],
            apples: const <SolverApple>[
              SolverApple(id: 'golden', ap: 120, stock: 2),
              SolverApple(id: 'cobalt', ap: 40, stock: 4),
            ],
            windows: <SolverWindow>[
              SolverWindow(id: 'W1', ap: 0, maxRuns: 3),
              SolverWindow(id: 'W2', ap: 0, maxRuns: 3),
            ],
            choices: <SolverChoice>[
              SolverChoice(
                id: 'c1',
                event: 'e1',
                window: 'W1',
                quest: 'Q1',
                team: 'T1',
                setup: 'S1',
                source: 'chaldea',
                samples: 100,
                approved: true,
                ap: 40,
                items: const <String, int>{'X': 1},
              ),
              SolverChoice(
                id: 'c2',
                event: 'e1',
                window: 'W2',
                quest: 'Q2',
                team: 'T2',
                setup: 'S2',
                source: 'chaldea',
                samples: 100,
                approved: true,
                ap: 40,
                items: const <String, int>{'X': 1},
              ),
            ],
          ),
          segmentedApples: <SegmentedAppleConstraint>[
            SegmentedAppleConstraint(
              windowId: 'W1',
              appleKind: AppleKind.golden,
              maxCount: 0,
            ),
            SegmentedAppleConstraint(
              windowId: 'W1',
              appleKind: AppleKind.cobalt,
              minCount: 2,
            ),
            SegmentedAppleConstraint(
              windowId: 'W2',
              appleKind: AppleKind.golden,
              minCount: 1,
              maxCount: 1,
            ),
          ],
        );

        final SolverOptions opts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
        );
        final Map<String, Object?> nodeOut = (await _runNodeSheba(
          'const fs=require("node:fs");'
              'const api=require("./src/sheba.js");'
              'process.stdout.write(api.solveJSON(fs.readFileSync(0,"utf8")));',
          jsonEncode(<String, Object?>{
            'input': segReq.toJson(),
            'options': opts.toJson(),
          }),
        ))! as Map<String, Object?>;

        final QuickJsSolverWorker worker =
            QuickJsSolverWorker(bundle: rootBundle);
        addTearDown(worker.dispose);

        final SolverSolveResponse qjsOut = await worker.solve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 1,
              accountKey: AccountKey('acct-p404-seg'),
              snapshotId: 'snap-1',
              planRevision: 1,
              dataVersion: 'v1',
              ruleVersion: 'p4.04-v1',
              inputHash: 'seg-apple',
            ),
            inputJson: segReq.toJson(),
            options: opts,
          ),
        );
        expect(qjsOut.rawResult, equals(nodeOut));
        expect(qjsOut.status, 'optimal');
        final Map<String, Object?> winApples = Map<String, Object?>.from(
          qjsOut.plan!['windowApples']! as Map<Object?, Object?>,
        );
        expect((winApples['W1']! as Map<Object?, Object?>)['golden'], 0);
        expect((winApples['W1']! as Map<Object?, Object?>)['cobalt'], 2);
        expect((winApples['W2']! as Map<Object?, Object?>)['golden'], 1);
      },
    );
  });
}
