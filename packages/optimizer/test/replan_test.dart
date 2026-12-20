// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

Future<SolverSolveResponse> _solveNode(
  SolverRequest request,
  SolverOptions options,
) async {
  final payload = jsonEncode(<String, Object?>{
    'input': request.toJson(),
    'options': options.toJson(),
  });
  final proc = await Process.start(
    'node',
    <String>[
      '-e',
      'const fs=require("fs"),s=require("./src/sheba.js");'
          'const d=fs.readFileSync(0,"utf8");'
          'process.stdout.write(s.solveJSON(d));',
    ],
    workingDirectory: Directory.current.path,
  );
  proc.stdin.write(payload);
  await proc.stdin.close();
  final stdoutStr = await proc.stdout.transform(utf8.decoder).join();
  final stderrStr = await proc.stderr.transform(utf8.decoder).join();
  final exitCode = await proc.exitCode;
  if (exitCode != 0) {
    throw StateError('Node solve failed ($exitCode): $stderrStr');
  }
  return SolverSolveResponse.fromRaw(
    stamp: SolverJobStamp(
      requestId: 1,
      accountKey: AccountKey('acc-replan'),
      snapshotId: 'snap-latest',
      planRevision: 2,
      dataVersion: 'test',
      ruleVersion: 'v1',
      inputHash: 'replan',
    ),
    raw: Map<String, Object?>.from(jsonDecode(stdoutStr) as Map),
  );
}

void main() {
  group('P4.07 Execution Progress, Snapshot Replanning & Template Invalidation', () {
    test(
      'ExecutionProgressLedger is strictly idempotent (500-200=300, replay stays 300, revert restores 500)',
      () {
        final ledger = ExecutionProgressLedger();
        final acc = AccountKey('acc-cn-1');
        final t0 = DateTime.utc(2026, 12, 20, 10, 0);

        final e1 = ExecutionProgressEvent(
          accountKey: acc,
          planId: 'plan-winter',
          stepId: 'step-q1',
          eventId: 'evt-001',
          runsDelta: 200,
          recordedAtUtc: t0,
        );
        expect(ledger.record(e1), isTrue);
        expect(
          ledger.netCompletedRuns(accountKey: acc, planId: 'plan-winter'),
          200,
        );

        // Replaying the exact same composite key is a no-op -> still 200!
        expect(ledger.record(e1), isFalse);
        expect(
          ledger.netCompletedRuns(accountKey: acc, planId: 'plan-winter'),
          200,
        );

        // Lock remaining: 500 - 200 = 300.
        final lock500 = RunLockSpec.fixed(
          lockId: 'lock_500',
          choiceIds: const <String>['c1'],
          totalRuns: 500,
          completedRuns: ledger.netCompletedRuns(
            accountKey: acc,
            planId: 'plan-winter',
            stepId: 'step-q1',
          ),
        );
        expect(lock500.remainingMinRuns, 300);
        expect(lock500.remainingMaxRuns, 300);

        // Revert restores 500 remaining runs (and double-revert is a no-op).
        expect(
          ledger.revert(
            accountKey: acc,
            planId: 'plan-winter',
            stepId: 'step-q1',
            originalEventId: 'evt-001',
            revertEventId: 'evt-001-rev',
            recordedAtUtc: t0.add(const Duration(minutes: 5)),
          ),
          isTrue,
        );
        expect(
          ledger.revert(
            accountKey: acc,
            planId: 'plan-winter',
            stepId: 'step-q1',
            originalEventId: 'evt-001',
            revertEventId: 'evt-001-rev-2',
            recordedAtUtc: t0.add(const Duration(minutes: 6)),
          ),
          isFalse,
        );
        expect(
          ledger.netCompletedRuns(accountKey: acc, planId: 'plan-winter'),
          0,
        );
        final restoredLock = RunLockSpec.fixed(
          lockId: 'lock_500',
          choiceIds: const <String>['c1'],
          totalRuns: 500,
          completedRuns: ledger.netCompletedRuns(
            accountKey: acc,
            planId: 'plan-winter',
            stepId: 'step-q1',
          ),
        );
        expect(restoredLock.remainingMinRuns, 500);
      },
    );

    test(
      'S02 snapshot replanning preserves requested Q=100, reconciles B=80/S=80->105->105 to remaining 75 without double-deduction, and deduplicates canonical rewardIds',
      () async {
        final baseRequest = SolverRequest(
          selectedEvents: const <String>['ev1'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'bone', need: 100, priority: 1, hard: true),
          ],
          people: <SolverPerson>[
            SolverPerson(
              id: 'svt_a',
              remaining: 1000,
              stones: const <SolverStoneMilestone>[
                SolverStoneMilestone(at: 200, amount: 3),
                SolverStoneMilestone(at: 600, amount: 30),
              ],
            ),
          ],
          apples: const <SolverApple>[
            SolverApple(id: 'gold', ap: 120, stock: 50),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 40, maxRuns: 100),
          ],
          choices: <SolverChoice>[
            SolverChoice(
              id: 'c1',
              event: 'ev1',
              window: 'W1',
              quest: 'Q1',
              team: 'T1',
              setup: 'S1',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'bone': 1},
              tracks: const <String, int>{'ev1_pts': 1},
              bond: const <String, int>{'svt_a': 10},
            ),
          ],
          tracks: const <SolverTrack>[SolverTrack(id: 'ev1_pts')],
          rewards: <SolverReward>[
            SolverReward(
              id: 'shop/ev1/bone_pack',
              track: 'ev1_pts',
              first: 5,
              limit: 1,
              items: const <String, int>{'bone': 20},
            ),
            SolverReward(
              id: 'point/ev1/milestone_2',
              track: 'ev1_pts',
              first: 10,
              limit: 1,
              items: const <String, int>{'bone': 5},
            ),
          ],
        );

        const baselines = <ReplanMaterialBaseline>[
          ReplanMaterialBaseline(
            targetId: 'bone',
            requestedQuantity: 100,
            baselineStock: 80,
            scale: 1,
            priority: 1,
            hard: true,
          ),
        ];

        // Snapshot 1: S = 80 -> remaining = 100.
        final r0 = ExecutionReplanEngine.replan(
          accountKey: AccountKey('acc-s02'),
          planId: 'plan-s02',
          newPlanRevision: 2,
          baseRequest: baseRequest,
          latestSnapshotId: 'snap-1',
          materialBaselines: baselines,
          latestSnapshotStockByTargetId: const <String, int>{'bone': 80},
        );
        expect(r0.requestedByTargetId['bone'], 100);
        expect(r0.remainingByTargetId['bone'], 100);

        // Snapshot 2: S = 105 -> remaining = 75, requested stays 100;
        // already-claimed shop & bond/svt_a/200 are deduplicated!
        final r1 = ExecutionReplanEngine.replan(
          accountKey: AccountKey('acc-s02'),
          planId: 'plan-s02',
          newPlanRevision: 3,
          baseRequest: baseRequest,
          latestSnapshotId: 'snap-2',
          materialBaselines: baselines,
          latestSnapshotStockByTargetId: const <String, int>{'bone': 105},
          claimedCanonicalRewardIds: const <String>{
            'shop/ev1/bone_pack',
            'bond/svt_a/200',
          },
        );
        expect(r1.requestedByTargetId['bone'], 100);
        expect(r1.remainingByTargetId['bone'], 75);
        expect(r1.replannedRequest.targets.single.need, 75);
        expect(
          r1.deduplicatedRewardIds,
          containsAll(<String>['shop/ev1/bone_pack', 'bond/svt_a/200']),
        );
        expect(r1.replannedRequest.rewards.map((r) => r.id),
            const <String>['point/ev1/milestone_2']);
        expect(
          r1.replannedRequest.people.single.stones.map((s) => s.at),
          const <int>[600],
        );

        // Repeated replan on same S = 105 -> STILL 75 (zero double-deduction!).
        final r2 = ExecutionReplanEngine.replan(
          accountKey: AccountKey('acc-s02'),
          planId: 'plan-s02',
          newPlanRevision: 4,
          baseRequest: baseRequest,
          latestSnapshotId: 'snap-2',
          materialBaselines: baselines,
          latestSnapshotStockByTargetId: const <String, int>{'bone': 105},
          claimedCanonicalRewardIds: const <String>{
            'shop/ev1/bone_pack',
            'bond/svt_a/200',
          },
        );
        expect(r2.requestedByTargetId['bone'], 100);
        expect(r2.remainingByTargetId['bone'], 75);
      },
    );

    test(
      'preserves user hard lock on infeasible replan with ConflictExplainer, then re-solves cleanly on explicit unlock',
      () async {
        final baseRequest = SolverRequest(
          selectedEvents: const <String>['ev1'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'X', need: 2, hard: true),
          ],
          people: const <SolverPerson>[],
          apples: const <SolverApple>[
            SolverApple(id: 'gold', ap: 120, stock: 1),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 80, maxRuns: 500),
          ],
          choices: <SolverChoice>[
            SolverChoice(
              id: 'c1',
              event: 'ev1',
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

        final lock500 = RunLockSpec.fixed(
          lockId: 'lock_500',
          choiceIds: const <String>['c1'],
          totalRuns: 500,
        );
        final opts = SolverOptions(mode: SolverMode.material, beam: 0);

        // 200 completed -> remaining 300 runs (12,000 AP > 200 AP available).
        final infOutcome = await ExecutionReplanEngine.replanAndSolve(
          accountKey: AccountKey('acc-lock'),
          planId: 'plan-lock',
          newPlanRevision: 2,
          baseRequest: baseRequest,
          options: opts,
          probeSolve: _solveNode,
          userLocks: <RunLockSpec>[lock500],
          completedRunsByLockId: const <String, int>{'lock_500': 200},
        );
        expect(infOutcome.response.status, 'infeasible');
        expect(infOutcome.compilation.remainingRunsByLockId['lock_500'], 300);
        // Original user lock is preserved intact!
        expect(infOutcome.compilation.preservedUserLocks.single.minTotalRuns, 500);
        expect(infOutcome.conflictAnalysis, isNotNull);
        expect(infOutcome.conflictAnalysis!.theoreticalApDeficit, 11800);

        // User explicitly removes lock -> replan solves cleanly in 2 runs!
        final okOutcome = await ExecutionReplanEngine.replanAndSolve(
          accountKey: AccountKey('acc-lock'),
          planId: 'plan-lock',
          newPlanRevision: 3,
          baseRequest: baseRequest,
          options: opts,
          probeSolve: _solveNode,
          userLocks: const <RunLockSpec>[],
        );
        expect(okOutcome.response.status, 'optimal');
        expect(okOutcome.response.plan!['runs'], 2);
      },
    );

    test(
      'distinguishes frontline template edit (invalidating only dependent timelines) from budget-only edit (0 invalidations)',
      () {
        const timelineTeams = <String, String>{
          'tl_team_a_q1': 'team_a',
          'tl_team_b_q2': 'team_b',
        };

        // Budget-only edit: frontline revisions unchanged -> 0 invalidations!
        final budgetOnly = ExecutionReplanEngine.detectTemplateInvalidation(
          previousFrontlineRevisionsByTeamId: const <String, int>{
            'team_a': 1,
            'team_b': 1,
          },
          nextFrontlineRevisionsByTeamId: const <String, int>{
            'team_a': 1,
            'team_b': 1,
          },
          timelineTeamIdByTimelineId: timelineTeams,
        );
        expect(budgetOnly.requiresBattleReverification, isFalse);
        expect(budgetOnly.reason, 'budget_only_no_invalidation');
        expect(budgetOnly.invalidatedTimelineIds, isEmpty);
        expect(
          budgetOnly.unaffectedTimelineIds,
          const <String>['tl_team_a_q1', 'tl_team_b_q2'],
        );

        // Frontline edit on team_a ONLY -> invalidates tl_team_a_q1, leaves tl_team_b_q2 valid!
        final frontlineEdit = ExecutionReplanEngine.detectTemplateInvalidation(
          previousFrontlineRevisionsByTeamId: const <String, int>{
            'team_a': 1,
            'team_b': 1,
          },
          nextFrontlineRevisionsByTeamId: const <String, int>{
            'team_a': 2,
            'team_b': 1,
          },
          timelineTeamIdByTimelineId: timelineTeams,
        );
        expect(frontlineEdit.requiresBattleReverification, isTrue);
        expect(frontlineEdit.reason, 'frontline_template_changed');
        expect(frontlineEdit.changedTeamIds, const <String>['team_a']);
        expect(
          frontlineEdit.invalidatedTimelineIds,
          const <String>['tl_team_a_q1'],
        );
        expect(
          frontlineEdit.unaffectedTimelineIds,
          const <String>['tl_team_b_q2'],
        );
      },
    );
  });
}
