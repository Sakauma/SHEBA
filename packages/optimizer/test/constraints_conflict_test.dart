// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

Future<SolverSolveResponse> _solveNode(
  SolverRequest request,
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
      'input': request.toJson(),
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
  final Map<String, Object?> raw =
      jsonDecode(stdoutText) as Map<String, Object?>;
  return SolverSolveResponse.fromRaw(
    stamp: SolverJobStamp(
      requestId: 1,
      accountKey: AccountKey('acct-p404'),
      snapshotId: 'snap-1',
      planRevision: 1,
      dataVersion: 'v1',
      ruleVersion: 'p4.04-v1',
      inputHash: 'p404',
    ),
    raw: raw,
  );
}

void main() {
  group('P4.04 Run Locks, Segmented Apple Bounds & Conflict Explainer', () {
    test(
      'S08: fixed lock 500 with 200 completed -> remaining 300 exceeds AP budget; keeps lock intact, reports exact AP deficit & counterfactual unlock, and re-solves cleanly when user removes lock',
      () async {
        // Remaining lock is 500 - 200 = 300 runs @ 40 AP = 12,000 AP required.
        final RunLockSpec s08Lock = RunLockSpec.fixed(
          lockId: 'lock_500',
          choiceIds: const <String>['c1'],
          totalRuns: 500,
          completedRuns: 200,
        );
        expect(s08Lock.remainingMinRuns, 300);
        expect(s08Lock.remainingMaxRuns, 300);

        // Also check 1000 - 200 = 800 remaining runs.
        final RunLockSpec k1000Lock = RunLockSpec.fixed(
          lockId: 'lock_1000',
          choiceIds: const <String>['c1'],
          totalRuns: 1000,
          completedRuns: 200,
        );
        expect(k1000Lock.remainingMinRuns, 800);
        expect(k1000Lock.remainingMaxRuns, 800);

        // Base request has only 80 natural AP + 2 gold apples (280 AP) = 360 AP (9 runs max).
        final SolverRequest baseReq = SolverRequest(
          selectedEvents: const <String>['e1'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'X', need: 5, hard: true),
          ],
          people: const <SolverPerson>[],
          apples: const <SolverApple>[
            SolverApple(id: 'golden', ap: 140, stock: 3, reserve: 1),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 80, maxRuns: 10),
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
          ],
        );

        final SolverRequest lockedReq = PlanConstraintCompiler.applyToRequest(
          baseRequest: baseReq,
          runLocks: <RunLockSpec>[s08Lock],
        );
        final String originalCanonical = lockedReq.toCanonicalJson();

        final SolverOptions exactOpts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
        );
        final SolverSolveResponse resp = await _solveNode(lockedReq, exactOpts);
        expect(resp.status, 'infeasible');
        expect(resp.plan, isNull);

        final ConflictAnalysis analysis = await ConflictExplainer.analyze(
          originalRequest: lockedReq,
          response: resp,
          options: exactOpts,
          probeSolve: _solveNode,
        );

        // Lock stays completely intact; original request was NOT mutated!
        expect(lockedReq.toCanonicalJson(), equals(originalCanonical));
        expect(lockedReq.locks.single.min, 300);
        expect(analysis.isProvenInfeasible, isTrue);
        // 300 runs * 40 AP = 12000 AP required vs 80 + 280 = 360 AP available -> 11640 deficit.
        expect(analysis.theoreticalMinApRequired, 12000);
        expect(analysis.maxAvailableApUpper, 360);
        expect(analysis.theoreticalApDeficit, 11640);
        expect(analysis.unmetLockRunsByLockId['lock_500'], greaterThan(0));

        // Counterfactual relaxation identifies removing lock_500 unblocks a feasible plan.
        final ConflictRelaxationSuggestion unlockSug = analysis.suggestions
            .firstWhere((s) => s.suggestionId == 'remove_lock_lock_500');
        expect(unlockSug.producesFeasiblePlan, isTrue);
        expect(unlockSug.counterfactualRuns, 5);

        // Once user explicitly removes the lock, re-solve succeeds cleanly.
        final SolverRequest unlockedReq = PlanConstraintCompiler.applyToRequest(
          baseRequest: baseReq,
          runLocks: const <RunLockSpec>[],
          replaceExistingLocks: true,
        );
        final SolverSolveResponse solved =
            await _solveNode(unlockedReq, exactOpts);
        expect(solved.status, 'optimal');
        expect(solved.plan?['runs'], 5);
      },
    );

    test(
      'enforces team exclusion (max=0), fixed exact runs (min=max), and segmented per-window appleMin/appleMax in Node sheba.js',
      () async {
        final SolverRequest baseReq = SolverRequest(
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
              id: 'w1_excluded',
              event: 'e1',
              window: 'W1',
              quest: 'Q1',
              team: 'T_bad',
              setup: 'S_bad',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'X': 5},
            ),
            SolverChoice(
              id: 'w1_ok',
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
              id: 'w2_ok',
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
        );

        final SolverRequest constrained = PlanConstraintCompiler.applyToRequest(
          baseRequest: baseReq,
          runLocks: <RunLockSpec>[
            RunLockSpec.exclude(
              lockId: 'ban_bad_team',
              choiceIds: const <String>['w1_excluded'],
            ),
            RunLockSpec.fixed(
              lockId: 'exact_2_in_w1',
              choiceIds: const <String>['w1_ok'],
              totalRuns: 2,
            ),
          ],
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

        final SolverSolveResponse resp = await _solveNode(
          constrained,
          SolverOptions(mode: SolverMode.material, beam: 0),
        );
        expect(resp.status, 'optimal');
        final Map<String, Object?> plan = resp.plan!;
        final List<Object?> steps = plan['steps']! as List<Object?>;
        // Excluded choice NEVER appears; W1 ran exactly 2 times.
        expect(
          steps.any((s) => (s! as Map<Object?, Object?>)['choice'] == 'w1_excluded'),
          isFalse,
        );
        final Map<String, Object?> winApples = Map<String, Object?>.from(
          plan['windowApples']! as Map<Object?, Object?>,
        );
        expect((winApples['W1']! as Map<Object?, Object?>)['golden'], 0);
        expect((winApples['W1']! as Map<Object?, Object?>)['cobalt'], 2);
        expect((winApples['W2']! as Map<Object?, Object?>)['golden'], 1);
      },
    );

    test(
      'distinguishes premature search cap (unknown) from proven infeasible and proposes relaxing window apple cap on conflict',
      () async {
        final SolverRequest req = SolverRequest(
          selectedEvents: const <String>['e1'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'X', need: 3, hard: true),
          ],
          people: const <SolverPerson>[],
          apples: const <SolverApple>[
            SolverApple(id: 'golden', ap: 120, stock: 1),
          ],
          windows: <SolverWindow>[
            SolverWindow(
              id: 'W1',
              ap: 40,
              maxRuns: 3,
              appleMax: const <String, int>{'golden': 0},
            ),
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
              window: 'W1',
              quest: 'Q2',
              team: 'T2',
              setup: 'S2',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{},
            ),
          ],
        );

        // Premature maxNodes=1 -> status == unknown, NEVER proven infeasible!
        final SolverOptions tinyOpts = SolverOptions(
          mode: SolverMode.material,
          beam: 1,
          maxNodes: 1,
        );
        final SolverSolveResponse unknownResp = await _solveNode(req, tinyOpts);
        expect(unknownResp.status, 'unknown');
        final ConflictAnalysis unknownAnalysis = await ConflictExplainer.analyze(
          originalRequest: req,
          response: unknownResp,
          options: tinyOpts,
          probeSolve: _solveNode,
        );
        expect(unknownAnalysis.isProvenInfeasible, isFalse);
        expect(
          unknownAnalysis.suggestions
              .any((s) => s.category == 'increase_search_budget'),
          isTrue,
        );

        // Exhaustive solve -> proven infeasible; counterfactual relaxing W1
        // segmented apple cap unblocks a feasible 3-run plan!
        final SolverOptions fullOpts = SolverOptions(
          mode: SolverMode.material,
          beam: 0,
        );
        final SolverSolveResponse infResp = await _solveNode(req, fullOpts);
        expect(infResp.status, 'infeasible');
        final ConflictAnalysis infAnalysis = await ConflictExplainer.analyze(
          originalRequest: req,
          response: infResp,
          options: fullOpts,
          probeSolve: _solveNode,
        );
        expect(infAnalysis.isProvenInfeasible, isTrue);
        expect(
          infAnalysis.suggestions.any(
            (s) =>
                s.category == 'relax_window_apple_cap' &&
                s.producesFeasiblePlan &&
                s.counterfactualRuns == 3,
          ),
          isTrue,
        );
      },
    );
  });
}
