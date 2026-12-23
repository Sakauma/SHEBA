// SPDX-License-Identifier: AGPL-3.0-only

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
    'P4.513 L3 page: different-config reversal source ambiguity leaves unrelated combined lock settled and blocks adoption/write',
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
      final options = plannerLegalChoiceOptions(problem);
      final a = options
          .singleWhere(
            (o) =>
                o.questId == '910101' &&
                problem.choiceFormationById[o.choiceId]!.templateName ==
                    t2Name &&
                o.groupLabel.contains(p6LateRangeLabel),
          )
          .choiceId;
      final b = options
          .singleWhere(
            (o) =>
                o.questId == '920201' &&
                o.groupLabel.contains(p6LateRangeLabel),
          )
          .choiceId;
      for (final lock in <({String id, List<String> choices})>[
        (id: 'A', choices: <String>[a]),
        (id: 'B', choices: <String>[b]),
        (id: 'AB', choices: <String>[a, b]),
      ]) {
        expect(
          await tester.runAsync(
            () => c.saveActiveRunLock(
              lockId: lock.id,
              choiceIds: lock.choices,
              minTotalRuns: 0,
              maxTotalRuns: 10,
              label: lock.id,
            ),
          ),
          isTrue,
        );
        await p6Settle(tester, c);
      }
      expect(c.activeTab!.planDraft!.userLocks, hasLength(3));
      final current = c.plannerProblemForAccount(key)!;
      var sequence = 0;
      void row(String step, String eventId, int delta, String choice, String? rev) {
        expect(
          deps.accountStore!.recordExecution(
            event: PlanExecutionEventRecord(
              accountKey: key,
              planId: planId,
              stepId: step,
              eventId: eventId,
              runsDelta: delta,
              recordedAtUtc: p6ProbeNow.subtract(
                Duration(minutes: 10 - sequence++),
              ),
              revertedEventId: rev,
              planRevision: current.planRevision,
              actualChoiceId: choice,
              applicableLockIds: const <String>[],
            ),
            requestContext: RequestContext(
              accountKey: key,
              planId: planId,
              requestId: 905500 + sequence,
            ),
          ),
          isTrue,
        );
      }

      row('step_0', 'shared', 1, a, null);
      row('step_1', 'shared', 1, b, null);
      row('step_2', 'cancel', -1, '', 'shared');
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async => disposeEnv());
      final reopened = await p6ReopenSameDb(tester, dir, key);
      deps = reopened.deps;
      c = reopened.ctrl;
      disposed = false;

      final after = c.plannerProblemForAccount(key)!;
      final settlement = after.executionSettlement!;
      debugPrintSynchronously(
        'P4.513 L3 page: net=${settlement.rawNetRuns} '
        'done=${settlement.completedByLockId} unresolved=${settlement.unresolvedLockIds} '
        'pending=${settlement.pendingReviewEventIds} '
        'ambiguity=${settlement.ambiguousReversalEventIds} '
        'error=${after.hardConstraintError?.causeCode} '
        'adopt=${c.adoptActivePlan()}',
      );
      expect(settlement.rawNetRuns, 1);
      expect(settlement.ambiguousReversalEventIds, contains('shared'));
      expect(settlement.unresolvedLockIds, containsAll(<String>['A', 'B']));
      expect(settlement.unresolvedLockIds, isNot(contains('AB')));
      expect(settlement.completedByLockId['AB'], 1);
      expect(settlement.pendingReviewEventIds, isEmpty);
      expect(
        after.hardConstraintError?.causeCode,
        'optimizer.execution_net_impact_unresolved',
      );
      expect(c.adoptActivePlan(), isFalse);
      final blockedWrite = await tester.runAsync(() async {
        final op = c.allocateExecutionOperationId();
        return c.recordActivePlanProgress(
          operationId: op,
          stepId: 'step_0',
          runsDelta: 1,
          actualChoiceId: a,
          planRevision: after.planRevision,
        );
      });
      expect(blockedWrite, isFalse);
      expect(deps.accountStore!.listExecutions(accountKey: key, planId: planId), hasLength(3));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeEnv();
    },
  );
}
