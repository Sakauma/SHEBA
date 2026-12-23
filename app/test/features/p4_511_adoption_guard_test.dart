// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'support/p6_lock_test_support.dart';

final class _Env {
  _Env({
    required this.dir,
    required this.deps,
    required this.ctrl,
    required this.key,
    required this.t2Name,
  });

  final Directory dir;
  AppDependencies deps;
  WorkspaceController ctrl;
  final AccountKey key;
  final String t2Name;
  bool _disposed = false;

  void disposeDepsOnce() {
    if (_disposed) return;
    _disposed = true;
    try {
      deps.dispose();
    } catch (_) {}
  }

  Future<void> cold(WidgetTester tester) async {
    expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async => disposeDepsOnce());
    final reopened = await p6ReopenSameDb(tester, dir, key);
    deps = reopened.deps;
    ctrl = reopened.ctrl;
    _disposed = false;
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    disposeDepsOnce();
  }
}

List<PlanExecutionEventRecord> _rows(_Env env, String planId) =>
    env.deps.accountStore!.listExecutions(accountKey: env.key, planId: planId);

int _net(List<PlanExecutionEventRecord> rows) =>
    rows.fold<int>(0, (sum, row) => sum + row.runsDelta);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final exact in <bool>[true, false]) {
    final tag = exact ? 'K4' : 'K5';
    testWidgets(
      'P4.511 $tag: historical negative row settles exact net and adoption result',
      (tester) async {
        p6ThirdEvent = false;
        p6BothDrops = true;
        p6ClosingQuest = false;
        addTearDown(() => p6BothDrops = false);
        p6ProbeNow = DateTime.utc(2026, 12, 8, 2);
        final built = await p6BuildJ0ThroughPage(tester, appleStock: 2);
        final env = _Env(
          dir: built.dir,
          deps: built.deps,
          ctrl: built.ctrl,
          key: built.key,
          t2Name: built.t2Name,
        );
        addTearDown(env.disposeDepsOnce);
        var c = env.ctrl;
        final planId = c.activeTab!.key.instanceUuid;
        await p6CreateLockThroughVisibleGroup(
          tester,
          c,
          lockId: 'twice',
          minRuns: '2',
          maxRuns: '2',
          label: '两场',
          matchesGroup: (s) =>
              s.startsWith('A关卡') &&
              s.contains(env.t2Name) &&
              s.contains(p6LateRangeLabel),
        );
        final problem = c.plannerProblemForAccount(env.key)!;
        final choice = problem.request.locks.single.choices.single;
        for (var i = 0; i < 3; i++) {
          final negative = i == 2;
          expect(
            env.deps.accountStore!.recordExecution(
              event: PlanExecutionEventRecord(
                accountKey: env.key,
                planId: planId,
                stepId: negative && exact ? 'step_1' : 'step_$i',
                eventId: negative ? 'cancel' : 'shared',
                runsDelta: negative ? -1 : 1,
                recordedAtUtc: p6ProbeNow.subtract(
                  Duration(minutes: 10 - i),
                ),
                planRevision: problem.planRevision,
                revertedEventId: negative ? 'shared' : null,
                actualChoiceId: choice,
                applicableLockIds: const <String>['twice'],
              ),
              requestContext: RequestContext(
                accountKey: env.key,
                planId: planId,
                requestId: 101200 + i,
              ),
            ),
            isTrue,
          );
        }
        await env.cold(tester);
        c = env.ctrl;
        final current = c.plannerProblemForAccount(env.key)!;
        final lock = current.request.locks.single;
        final rows = _rows(env, planId);
        expect(rows, hasLength(3));
        expect(_net(rows), 1);
        expect(rows.every((row) => row.actualChoiceId == choice), isTrue);
        final done = c.activeCompletedRunsByLockId['twice'];
        final plan = c.activeTab!.evaluation?.solverPayload;
        final extra = plan?.stepBreakdowns
            .where((step) => step.choiceId == choice)
            .fold<int>(0, (total, step) => total + step.runs);
        final accepted = c.adoptActivePlan();
        debugPrintSynchronously(
          'P4.511 $tag cold: exact=$exact net=${_net(rows)} '
          'total=${c.activePlanCompletedRuns} done=$done '
          'remaining=${lock.min}..${lock.max} extra=$extra '
          'adopted=$accepted error=${current.hardConstraintError?.causeCode}',
        );
        expect(current.hardConstraintError, isNull);
        expect(done, 1);
        expect(<int?>[lock.min, lock.max], <int?>[1, 1]);
        expect(extra, 1);
        expect(accepted, isTrue);
        await env.finish(tester);
      },
    );
  }
}
