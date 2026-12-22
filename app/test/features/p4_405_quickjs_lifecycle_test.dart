// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/optimizer_workspace_evaluator.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

PlannerProblemContext _problem() => PlannerProblemContext(
  request: SolverRequest(
    selectedEvents: const <String>['ev'],
    targets: const <SolverTarget>[
      SolverTarget(id: 'bone', need: 2, priority: 1, hard: true),
    ],
    people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
    apples: const <SolverApple>[
      SolverApple(id: 'gold', ap: 40, stock: 1),
    ],
    windows: <SolverWindow>[
      SolverWindow(id: 'W', ap: 40, maxRuns: 2),
    ],
    choices: <SolverChoice>[
      SolverChoice(
        id: 'c1',
        event: 'ev',
        window: 'W',
        quest: 'Q',
        team: 'T1',
        setup: 'S1',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'bone': 1},
      ),
      SolverChoice(
        id: 'c2',
        event: 'ev',
        window: 'W',
        quest: 'Q',
        team: 'T2',
        setup: 'S2',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'bone': 1},
      ),
    ],
  ),
  planRevision: 1,
  appleUnitAp: 1,
);

PlanDraftConfig _draft() => PlanDraftConfig(
  mode: PlannerPreferenceMode.materialFirst,
  budgetUnits: 1,
  maxBudgetUnits: 2,
  budgetStep: 1,
  budgetUnitLabel: '枚',
  baseSnapshotId: 'snap',
);

RequestContext _context(int requestId) => RequestContext(
  accountKey: AccountKey('p405'),
  requestId: requestId,
  snapshotId: 'snap',
  planId: 'plan',
  inputHash: 'hash-$requestId',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.405 evaluator main/comparison/curve concurrent dispose and disposeNow discard in-flight work without timers', () async {
    for (final immediate in <bool>[false, true]) {
      final evaluator = OptimizerWorkspaceEvaluator();
      final draft = _draft();
      evaluator.setProblemProvider((_, _) => _problem());
      final mainFuture = evaluator.evaluate(
        context: _context(1),
        draft: draft,
      );
      final comparisonFuture = evaluator.evaluateModeForComparison(
        context: _context(1),
        draft: draft,
        comparisonMode: PlannerPreferenceMode.bondFirst,
      );
      final curveFuture = evaluator.evaluateCurve(
        context: _context(1),
        draft: draft,
      );
      await Future<void>.delayed(Duration.zero);
      if (immediate) {
        evaluator.disposeNow();
        evaluator.disposeNow();
        final d1 = evaluator.dispose();
        final d2 = evaluator.dispose();
        expect(identical(d1, d2), isTrue);
        await Future.wait(<Future<void>>[d1, d2]);
      } else {
        final disposeFuture = evaluator.dispose();
        final again = evaluator.dispose();
        expect(identical(disposeFuture, again), isTrue);
        await disposeFuture;
        await again;
      }
      final mainResult = await mainFuture;
      final comparison = await comparisonFuture;
      final curve = await curveFuture;
      expect(mainResult.discarded, isTrue);
      expect(mainResult.solverPayload, isNull);
      expect(comparison, isNull);
      expect(curve, isNull);
    }
  });
}
