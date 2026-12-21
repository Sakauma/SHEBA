// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

/// Deterministic component-test worker: can hold a solve response to exercise
/// the real SolverJobCoordinator/controller stale-result guards without
/// pretending to be the production engine.
final class _ControlledWorker implements SolverWorkerPort {
  int solveCalls = 0;
  bool _holdNext = false;
  Completer<void>? _started;
  Completer<void>? _gate;

  void armHold() {
    _holdNext = true;
    _started = Completer<void>();
    _gate = Completer<void>();
  }

  Future<void> get started {
    final completer = _started;
    if (completer == null) {
      return Future<void>.value();
    }
    return completer.future;
  }

  void release() {
    final gate = _gate;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  SolverSolveResponse _planResponse(SolverJobRequest request) {
    return SolverSolveResponse.fromRaw(
      stamp: request.stamp,
      raw: <String, Object?>{
        'status': 'optimal',
        'exhaustive': true,
        'truncated': false,
        'pruned': false,
        'visited': 1,
        'skipped': const <Object?>[],
        'frontier': const <Object?>[],
        'plan': <String, Object?>{
          'runs': 0,
          'usedAp': 0,
          'grossAppleAp': 0,
          'netAppleAp': 0,
          'leftAp': 0,
          'switches': 0,
          'totalBond': 0,
          'weightedBond': 0,
          'stones': 0,
          'apples': const <String, Object?>{},
          'returned': const <String, Object?>{},
          'materials': const <String, Object?>{},
          'steps': const <Object?>[],
        },
      },
    );
  }

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    solveCalls++;
    if (_holdNext) {
      _holdNext = false;
      final started = _started;
      final gate = _gate;
      if (started != null && !started.isCompleted) {
        started.complete();
      }
      if (gate != null) {
        await gate.future;
      }
    }
    return _planResponse(request);
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) async =>
      SolverCurveResponse(
        stamp: request.stamp,
        points: const <SolverCurvePoint>[],
      );

  @override
  Future<void> cancelActive() async {}

  @override
  Future<void> dispose() async {}
}

PlannerProblemContext _componentProblem() {
  return PlannerProblemContext(
    request: SolverRequest(
      selectedEvents: const <String>['E'],
      targets: const <SolverTarget>[
        SolverTarget(id: 'X', need: 100, priority: 1, hard: true),
      ],
      people: const <SolverPerson>[],
      apples: const <SolverApple>[],
      windows: <SolverWindow>[SolverWindow(id: 'W', ap: 100, maxRuns: 10)],
      choices: <SolverChoice>[
        SolverChoice(
          id: 'c',
          event: 'E',
          window: 'W',
          quest: 'Q',
          team: 'T@r1',
          setup: 'setup',
          approved: true,
          ap: 10,
          source: 'chaldea',
          samples: 100,
          items: <String, int>{'X': 10},
        ),
      ],
      locks: const <SolverLock>[],
      tracks: const <SolverTrack>[],
      rewards: const <SolverReward>[],
    ),
    ruleVersion: 'component-stale-test',
  );
}

Future<void> _waitUntil(bool Function() condition, {int attempts = 200}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition was not reached');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'late response after tab switch/edit/close never overwrites the current tab, edited A, or a closed tab',
    (tester) async {
      final worker = _ControlledWorker();
      final deps = AppDependencies.forTest(solverWorker: worker);
      addTearDown(() async {
        await tester.runAsync(
          () async => deps.workspaceController.optimizerEvaluator?.dispose(),
        );
        deps.dispose();
      });
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '41022',
        alias: '迟到响应隔离',
      )!;
      await tester.runAsync(() async {
        await ctrl.setPlannerProblemForAccount(
          account.accountKey,
          _componentProblem(),
        );
      });

      await tester.runAsync(() async {
        worker.armHold();
        final tabA = ctrl.createBlankPlanDraft(title: 'A计划')!;
        await worker.started;
        expect(ctrl.activeTab!.jobStatus, WorkspaceJobStatus.computing);

        // Switch to a duplicated tab B while A's solve is still held.
        final tabB = ctrl.duplicateActiveTab()!;
        await _waitUntil(
          () =>
              ctrl.activeTab!.key == tabB.key &&
              ctrl.activeTab!.jobStatus == WorkspaceJobStatus.provenOptimal,
        );
        final bBefore = ctrl.activeTab!.evaluation!;
        expect(bBefore.solverPayload!.hasPlan, isTrue);

        // Edit A (new budget point) while its first request remains in flight.
        ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == tabA.key));
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 1));
        final aAfterEdit = ctrl.activeTab!.evaluation!;
        expect(aAfterEdit.solverPayload!.hasPlan, isTrue);

        // Switch back to B and release the original A response: it must be
        // discarded and must not overwrite A's newer result or B's result.
        ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == tabB.key));
        worker.release();
        await _waitUntil(
          () =>
              ctrl.activeTab!.evaluation!.stamp.planId == tabB.key.instanceUuid,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final aNow = ctrl.tabs.firstWhere((t) => t.key == tabA.key);
        final bNow = ctrl.tabs.firstWhere((t) => t.key == tabB.key);
        expect(aNow.evaluation!.stamp.requestId, aAfterEdit.stamp.requestId);
        expect(aNow.jobStatus, WorkspaceJobStatus.provenOptimal);
        expect(bNow.evaluation!.stamp.requestId, bBefore.stamp.requestId);

        // A stale side-by-side comparison result must not replace the panel
        // after the draft request version changed.
        worker.armHold();
        final comparisonFuture = ctrl.selectComparisonMode(
          PlannerPreferenceMode.bondFirst,
        );
        await worker.started;
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 2));
        worker.release();
        await comparisonFuture;
        expect(ctrl.comparisonSnapshot, isNull);
        expect(ctrl.isLoadingComparison, isFalse);
        ctrl.toggleComparisonPanel();

        // Closing a tab with a still-held request drops the result on arrival.
        worker.armHold();
        final tabC = ctrl.createBlankPlanDraft(title: 'C计划')!;
        await worker.started;
        final cIndex = ctrl.tabs.indexWhere((t) => t.key == tabC.key);
        ctrl.activateTab(cIndex);
        ctrl.discardAndCloseActiveTab();
        expect(ctrl.tabs.any((t) => t.key == tabC.key), isFalse);
        worker.release();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(ctrl.tabs.any((t) => t.key == tabC.key), isFalse);
        expect(ctrl.tabs.length, 2);
        // ignore: avoid_print
        print(
          'P4.102 stale-guard tabs=${ctrl.tabs.map((t) => '${t.title}:${t.jobStatus.name}').toList()} '
          'A.request=${aNow.evaluation!.stamp.requestId} '
          'B.request=${bNow.evaluation!.stamp.requestId} '
          'workerSolveCalls=${worker.solveCalls}',
        );
      });
    },
  );

  testWidgets(
    'restart new draft never collides with persisted plan-1/draft-1; both drafts reopen with independent revisions',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4102_tabs_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final dbPath = '${tempDir.path}/userdata/sheba.db';
      final deps1 = AppDependencies.createPortable(databasePath: dbPath);
      final ctrl1 = deps1.workspaceController;
      final account = ctrl1.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '41023',
        alias: '持久化双草稿',
      )!;
      final key = account.accountKey;
      String firstKey = '';
      String firstTitle = '';
      String secondKey = '';
      String secondTitle = '';
      String? secondTemplateId;
      await tester.runAsync(() async {
        final first = ctrl1.createBlankPlanDraft(title: '旧草稿')!;
        await ctrl1.updateActivePlanDraft(
          (d) => d.copyWith(budgetUnits: 7, maxBudgetUnits: 20),
        );
        firstKey = first.key.instanceUuid;
        firstTitle = first.title;
        expect(await ctrl1.saveActiveTab(), isTrue);
        final second = ctrl1.createBlankPlanDraft(title: '新草稿')!;
        await ctrl1.updateActivePlanDraft(
          (d) => d.copyWith(budgetUnits: 3, maxBudgetUnits: 20),
        );
        secondKey = second.key.instanceUuid;
        secondTitle = second.title;
        expect(await ctrl1.saveActiveTab(), isTrue);
        secondTemplateId = ctrl1.duplicateActiveBondTemplate(name: '持久模板二');
        expect(secondTemplateId, isNotNull);
        ctrl1.setQuestApprovedTemplates(DecimalId('920201'), <String>{
          secondTemplateId!,
        });
        expect(ctrl1.tabs, hasLength(2));
        expect(firstKey, isNot(secondKey));
        expect(firstKey, 'plan-1');
        expect(secondKey, 'plan-2');
      });
      deps1.dispose();

      final deps2 = AppDependencies.createPortable(databasePath: dbPath);
      addTearDown(deps2.dispose);
      final ctrl2 = deps2.workspaceController;
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(key);
        }
        await _waitUntil(() => ctrl2.tabs.length == 2);
        expect(ctrl2.tabs.map((t) => t.key.instanceUuid).toList(), <String>[
          firstKey,
          secondKey,
        ]);
        expect(ctrl2.tabs.map((t) => t.title).toList(), <String>[
          firstTitle,
          secondTitle,
        ]);
        expect(ctrl2.activeBondTemplateState.templates, hasLength(2));
        expect(
          ctrl2.activeBondTemplateState.templates.any(
            (t) => t.name == '持久模板二' && !t.approved,
          ),
          isTrue,
        );
        expect(
          ctrl2.activeEventScopeState.approvedTemplatesByQuestId[DecimalId(
            '920201',
          )],
          <String>[secondTemplateId!],
        );
        // Reopen each tab separately and verify its own draft payload.
        ctrl2.activateTab(0);
        expect(ctrl2.activeTab!.title, firstTitle);
        expect(ctrl2.activeTab!.planDraft!.budgetUnits, 7);
        ctrl2.activateTab(1);
        expect(ctrl2.activeTab!.title, secondTitle);
        expect(ctrl2.activeTab!.planDraft!.budgetUnits, 3);
        // Creating another draft after restart gets a fresh non-colliding id.
        final third = ctrl2.createBlankPlanDraft(title: '重启后新草稿')!;
        expect(third.key.instanceUuid, isNot(anyOf(firstKey, secondKey)));
        expect(third.key.revisionOrDraftId, 'draft-3');
        // ignore: avoid_print
        print(
          'P4.102 restart drafts=${ctrl2.tabs.map((t) => '${t.key.instanceUuid}/${t.key.revisionOrDraftId}:${t.title}:budget${t.planDraft?.budgetUnits}').toList()}',
        );
      });
    },
  );
}
