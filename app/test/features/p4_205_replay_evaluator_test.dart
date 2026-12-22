// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/optimizer_workspace_evaluator.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

final class _FaultWorker implements SolverWorkerPort {
  _FaultWorker({required this.invalidCalls, this.infeasible = false});

  final Set<int> invalidCalls;
  final bool infeasible;
  int calls = 0;

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    calls++;
    if (infeasible) {
      return SolverSolveResponse(
        stamp: request.stamp,
        status: 'infeasible',
        exhaustive: true,
        truncated: false,
        pruned: false,
        visited: 1,
        skipped: const <String>[],
        plan: null,
        frontier: const <Map<String, Object?>>[],
        rawResult: const <String, Object?>{},
      );
    }
    final invalid = invalidCalls.contains(calls);
    final after = <String, Object?>{
      'runs': invalid ? 2 : 1,
      'usedAp': 40,
      'grossAppleAp': 0,
      'netAppleAp': 0,
      'leftAp': invalid ? 7 : 0,
      'apples': const <String, Object?>{},
      'returned': const <String, Object?>{},
      'materials': const <String, Object?>{},
      'bond': const <String, Object?>{},
      'totalBond': 0,
      'weightedBond': 0,
      'stones': 0,
    };
    return SolverSolveResponse(
      stamp: request.stamp,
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
        'leftAp': invalid ? 7 : 0,
        'totalBond': 0,
        'weightedBond': 0,
        'stones': 0,
        'apples': const <String, Object?>{},
        'returned': const <String, Object?>{},
        'materials': const <String, Object?>{},
        'steps': <Object?>[
          <String, Object?>{
            'window': 'W',
            'choice': 'c1',
            'runs': 1,
            'tea': false,
            'after': after,
          },
        ],
      },
      frontier: const <Map<String, Object?>>[],
      rawResult: const <String, Object?>{},
    );
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) async {
    throw StateError('curve must not run for invalid replay branches');
  }

  @override
  Future<void> cancelActive() async {}

  @override
  Future<void> dispose() async {}
}

SolverRequest _request() => SolverRequest(
  selectedEvents: const <String>['E'],
  targets: const <SolverTarget>[SolverTarget(id: '6501', need: 1, hard: true)],
  people: const <SolverPerson>[],
  apples: const <SolverApple>[],
  windows: <SolverWindow>[SolverWindow(id: 'W', ap: 40, maxRuns: 1)],
  choices: <SolverChoice>[
    SolverChoice(
      id: 'c1',
      event: 'E',
      window: 'W',
      quest: 'Q',
      team: 'T@r1',
      setup: 'S',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: <String, int>{'6501': 1},
    ),
  ],
);

CompiledSolverBundle _bundle(SolverRequest request) => CompiledSolverBundle(
  accountKey: AccountKey('cn:p4205-replay'),
  region: Region.cn,
  planRevision: 1,
  dataVersion: 'p4205',
  ruleVersion: 'v1',
  request: request,
  canonicalJson: request.toCanonicalJson(),
  inputHash: 'h',
  scaleTable: FixedScaleTable(const <String, FixedScaleEntry>{}),
  lookupTable: SolverIdLookupTable(
    itemBySolverId: const <String, DecimalId>{},
    bondGroupBySolverId: const <String, DecimalId>{},
    eventBySolverId: const <String, DecimalId>{},
    questBySolverId: const <String, DecimalId>{},
    appleBySolverId: const <String, AppleKind>{},
    templateByChoiceId: const <String, String>{},
  ),
  byproductsByItemId: const <DecimalId, ByproductProjection>{},
  skippedChoices: const <SkippedChoiceDiagnostic>[],
  excludedBonds: const <ExcludedBondDiagnostic>[],
);

PlannerRewardBranchOption _option(
  SolverRequest request, {
  required String branchId,
}) {
  return PlannerRewardBranchOption(
    branch: CompiledRewardBranch(
      branchId: branchId,
      description: branchId,
      tracks: const <SolverTrack>[],
      rewards: const <SolverReward>[],
      immediateShopItems: const <DecimalId, int>{},
      immediateShopApples: const <AppleKind, int>{},
      immediateShopPurchasesByShopId: const <DecimalId, int>{},
      trackIdByItemId: const <DecimalId, String>{},
    ),
    bundle: _bundle(request),
  );
}

RequestContext _context(int id) => RequestContext(
  accountKey: AccountKey('cn:p4205-replay'),
  requestId: id,
  snapshotId: 'snap',
  planId: 'plan',
);

PlanDraftConfig _draft() =>
    PlanDraftConfig(budgetUnits: 1, maxBudgetUnits: 1, budgetStep: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.205 single-branch replay violation is waitingData/replay_invalid, never an adoptable candidate', () async {
    final problem = PlannerProblemContext(request: _request());
    final evaluator = OptimizerWorkspaceEvaluator(
      worker: _FaultWorker(invalidCalls: const <int>{1}),
      problemProvider: (_, _) => problem,
    );
    final result = await evaluator.evaluate(
      context: _context(1),
      draft: _draft(),
    );
    expect(result.status, WorkspaceJobStatus.waitingData);
    expect(result.conflict?.causeCode, 'optimizer.replay_invalid');
    expect(result.solverPayload?.hasPlan, isFalse);
    expect(result.solverPayload?.canAdopt, isFalse);
    expect(result.solverPayload?.replayViolations, isNotEmpty);
    expect(result.conflict?.nextAction, contains('不代表问题已证明无解'));
    await evaluator.dispose();
  });

  test('P4.205 multi-branch invalid replay is excluded before comparison and valid alternative still compares', () async {
    final request = _request();
    final problem = PlannerProblemContext(
      request: request,
      rewardBranches: <PlannerRewardBranchOption>[
        _option(request, branchId: 'branch_1'),
        _option(request, branchId: 'branch_2'),
      ],
    );
    final worker = _FaultWorker(invalidCalls: const <int>{1});
    final evaluator = OptimizerWorkspaceEvaluator(
      worker: worker,
      problemProvider: (_, _) => problem,
    );
    final result = await evaluator.evaluate(
      context: _context(2),
      draft: _draft(),
    );
    expect(result.status, WorkspaceJobStatus.currentBest);
    expect(result.solverPayload?.hasPlan, isTrue);
    expect(result.solverPayload?.rewardBranchId, 'branch_2');
    expect(result.solverPayload?.rewardBranchesEvaluated, 1);
    expect(result.solverPayload?.rewardBranchWasTruncated, isTrue);
    expect(result.solverPayload?.replayViolations, isEmpty);
    expect(result.solverPayload?.canAdopt, isTrue);
    expect(worker.calls, 2);
    await evaluator.dispose();
  });

  test('P4.205 all branches fail replay -> explicit replay_invalid and no candidate', () async {
    final request = _request();
    final problem = PlannerProblemContext(
      request: request,
      rewardBranches: <PlannerRewardBranchOption>[
        _option(request, branchId: 'branch_1'),
        _option(request, branchId: 'branch_2'),
      ],
    );
    final evaluator = OptimizerWorkspaceEvaluator(
      worker: _FaultWorker(invalidCalls: const <int>{1, 2}),
      problemProvider: (_, _) => problem,
    );
    final result = await evaluator.evaluate(
      context: _context(3),
      draft: _draft(),
    );
    expect(result.status, WorkspaceJobStatus.waitingData);
    expect(result.conflict?.causeCode, 'optimizer.replay_invalid');
    expect(result.solverPayload?.hasPlan, isFalse);
    expect(result.solverPayload?.canAdopt, isFalse);
    expect(
      result.solverPayload?.replayViolations.length,
      greaterThanOrEqualTo(2),
    );
    await evaluator.dispose();
  });

  test('P4.205 truncated reward branch space downgrades candidate and never proves infeasible', () async {
    final request = _request();
    final problem = PlannerProblemContext(
      request: request,
      rewardBranchesTruncated: true,
      rewardBranches: <PlannerRewardBranchOption>[
        _option(request, branchId: 'branch_1'),
        _option(request, branchId: 'branch_2'),
      ],
    );
    final evaluator = OptimizerWorkspaceEvaluator(
      worker: _FaultWorker(invalidCalls: const <int>{}),
      problemProvider: (_, _) => problem,
    );
    final result = await evaluator.evaluate(
      context: _context(4),
      draft: _draft(),
    );
    expect(result.status, WorkspaceJobStatus.currentBest);
    expect(result.solverPayload?.solverStatus, 'candidate');
    expect(result.solverPayload?.isExhaustive, isFalse);
    expect(result.solverPayload?.rewardBranchWasTruncated, isTrue);
    await evaluator.dispose();

    final emptyEvaluator = OptimizerWorkspaceEvaluator(
      worker: _FaultWorker(invalidCalls: const <int>{}, infeasible: true),
      problemProvider: (_, _) => problem,
    );
    final unknown = await emptyEvaluator.evaluate(
      context: _context(5),
      draft: _draft(),
    );
    expect(unknown.status, WorkspaceJobStatus.waitingData);
    expect(unknown.solverPayload, isNull);
    expect(unknown.conflict, isNull);
    await emptyEvaluator.dispose();
  });
}
