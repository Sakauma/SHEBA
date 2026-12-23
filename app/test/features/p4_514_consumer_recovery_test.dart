// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'support/p6_lock_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.514 crash-after-fact-before-revision rebuilds from settlement, keeps one row and saves matching revision version',
    (tester) async {
      p6ThirdEvent = false;
      p6BothDrops = false;
      p6ClosingQuest = false;
      addTearDown(() {
        p6ThirdEvent = false;
        p6BothDrops = false;
        p6ClosingQuest = false;
      });
      p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
      final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
      final dir = built.dir;
      var deps = built.deps;
      var c = built.ctrl;
      final key = built.key;
      final planId = c.activeTab!.key.instanceUuid;
      final t2Name = built.t2Name;
      var disposed = false;
      void disposeEnv() {
        if (disposed) return;
        disposed = true;
        try {
          deps.dispose();
        } catch (_) {}
      }

      addTearDown(disposeEnv);
      final problem = c.plannerProblemForAccount(key)!;
      final option = plannerLegalChoiceOptions(problem)
          .where(
            (o) =>
                o.questId == '910101' &&
                problem.choiceFormationById[o.choiceId]!.templateName ==
                    t2Name,
          )
          .first;
      expect(
        await tester.runAsync(
          () => c.saveActiveRunLock(
            lockId: 'cap',
            choiceIds: <String>[option.choiceId],
            minTotalRuns: 1,
            maxTotalRuns: 2,
            label: 'cap',
          ),
        ),
        isTrue,
      );
      await p6Settle(tester, c);
      final before = c.plannerProblemForAccount(key)!;
      final beforeVersion = before.executionSettlement!.version;
      expect(before.executionSettlement!.completedByLockId['cap'], 0);
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);

      // Simulate a crash after the SQLite fact commit but before the controller
      // can replan/save a Layer-3 revision: insert only the immutable execution
      // row, without touching the memory ledger or the assembly cache.
      final insertedEventId = 'exec_crash_fact';
      expect(
        deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: key,
            planId: planId,
            stepId: 'step_0',
            eventId: insertedEventId,
            runsDelta: 1,
            recordedAtUtc: p6ProbeNow,
            planRevision: before.planRevision,
            actualChoiceId: option.choiceId,
            applicableLockIds: const <String>['cap'],
          ),
          requestContext: RequestContext(
            accountKey: key,
            planId: planId,
            requestId: 951400,
          ),
        ),
        isTrue,
      );
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );
      final revisionsBeforeCrash = deps.accountStore!
          .listPlanRevisions(accountKey: key, planId: planId)
          .length;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeEnv());
      final reopened = await p6ReopenSameDb(tester, dir, key);
      deps = reopened.deps;
      c = reopened.ctrl;
      disposed = false;

      final rebuilt = c.plannerProblemForAccount(key)!;
      final settlement = rebuilt.executionSettlement!;
      debugPrintSynchronously(
        'P4.514 recovery: oldVersion=$beforeVersion newVersion=${settlement.version} '
        'raw=${settlement.rawNetRuns} done=${settlement.completedByLockId} '
        'rows=${deps.accountStore!.listExecutions(accountKey: key, planId: planId).length} '
        'revisions=$revisionsBeforeCrash',
      );
      expect(settlement.version, isNot(beforeVersion));
      expect(settlement.rawNetRuns, 1);
      expect(settlement.completedByLockId['cap'], 1);
      expect(c.activePlanCompletedRuns, 1);
      expect(c.activeCompletedRunsByLockId['cap'], 1);
      expect(rebuilt.request.locks.single.min, 0);
      expect(rebuilt.request.locks.single.max, 1);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );

      // Same operation retry after recovery is deduplicated, never a second row.
      final retry = await tester.runAsync(
        () => c.recordActivePlanProgress(
          operationId: insertedEventId,
          stepId: 'step_0',
          runsDelta: 1,
          actualChoiceId: option.choiceId,
          planRevision: rebuilt.planRevision,
        ),
      );
      expect(retry, isFalse);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );

      final compiled = await tester.runAsync(
        () => c.replanActiveTabFromLatestSnapshot(),
      );
      expect(compiled, isNotNull);
      expect(compiled!.remainingRunsByLockId['cap'], 0);
      final revisions = deps.accountStore!
          .listPlanRevisions(accountKey: key, planId: planId);
      expect(revisions.length, revisionsBeforeCrash + 1);
      final latest = revisions.last;
      final meta = jsonDecode(latest.inputsJson) as Map<String, Object?>;
      expect(meta['completedRuns'], 1);
      expect((meta['completedRunsByLockId']! as Map)['cap'], 1);
      final afterReplanSettlement =
          c.plannerProblemForAccount(key)!.executionSettlement!;
      expect(meta['settlementVersion'], afterReplanSettlement.version);
      expect(afterReplanSettlement.completedByLockId['cap'], 1);
      expect(
        deps.accountStore!.listExecutions(accountKey: key, planId: planId),
        hasLength(1),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeEnv();
    },
  );
}
