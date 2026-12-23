// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_lock_accounting.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

String _token() => 'e:8501|q:910101|p:1|v:default|t:tpl@r1|b:cfg';

String _stableChoice(int startDay, int endDay) =>
    PlannerChoiceIdentity.withWindowId(
      _token(),
      PlannerWindowIdentity.stableId(
        region: Region.cn,
        startUtc: DateTime.utc(2026, 12, startDay),
        endUtc: DateTime.utc(2026, 12, endDay),
      ),
    );

String _legacyRaw() => PlannerChoiceIdentity.withWindowId(_token(), 'w_cn_1');

SolverRequest _requestFor(String earlyChoice) => SolverRequest(
  selectedEvents: const <String>['E'],
  targets: const <SolverTarget>[SolverTarget(id: 'X', need: 1, hard: true)],
  people: const <SolverPerson>[],
  apples: const <SolverApple>[],
  windows: <SolverWindow>[SolverWindow(id: 'W', ap: 400, maxRuns: 10)],
  choices: <SolverChoice>[
    SolverChoice(
      id: earlyChoice,
      event: 'E',
      window: 'W',
      quest: 'Q',
      team: 'T@r1',
      setup: 'setup',
      approved: true,
      ap: 40,
      source: 'chaldea',
      samples: 100,
      items: const <String, int>{'X': 1},
    ),
  ],
  locks: const <SolverLock>[],
);

PlannerProblemContext _problemFor(String earlyChoice, RunLockSpec lock) =>
    PlannerProblemContext(
      request: _requestFor(earlyChoice),
      planRevision: 1,
      userLocks: <RunLockSpec>[lock],
      choiceQuestNameById: const <String, String>{'Q': 'K1关卡'},
      choiceFormationById: <String, PlannerChoiceFormation>{
        earlyChoice: PlannerChoiceFormation(
          templateId: 'tpl',
          templateName: 'K1模板',
          templateRevision: 1,
          slots: const <PlannerFormationSlotState>[],
        ),
      },
    );

Future<void> _verifyColdReadback({
  required AppDependencies deps,
  required AccountKey key,
  required PlannerProblemContext problem,
  required String planId,
  required String rawChoice,
  required String confirmedChoice,
  required String phase,
}) async {
  final ctrl = deps.workspaceController;
  await ctrl.setPlannerProblemForAccount(key, problem);
  final tab = ctrl.activeTab!;
  expect(tab.key.instanceUuid, planId, reason: '$phase active tab');
  final draft = tab.planDraft!;
  expect(draft.executionChoiceEvidenceByEventId, isNotEmpty);
  final evidence = draft.executionChoiceEvidenceByEventId.values.single;
  expect(
    evidence.sourceChoiceId,
    rawChoice,
    reason: '$phase immutable source',
  );
  expect(
    evidence.confirmedChoiceId,
    confirmedChoice,
    reason: '$phase confirmation read back from SQLite',
  );
  expect(
    PlannerLockAccounting.selectableChoicesFor(
      sourceChoiceId: rawChoice,
      evidence: evidence,
    ),
    <String>[confirmedChoice],
    reason: '$phase confirmed range',
  );
  expect(
    ctrl.activeLegacyExecutionReviews,
    isEmpty,
    reason: '$phase pending review count',
  );
  expect(
    ctrl.activeUnreconciledExecutionEventIds,
    isEmpty,
    reason: '$phase unreconciled count',
  );
  expect(
    ctrl.activeCompletedRunsByLockId['K1Lock'],
    1,
    reason: '$phase completed count',
  );
  expect(ctrl.activePlanCompletedRuns, 1, reason: '$phase net row count');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'P4.518 K1 persistence contract: controller save path and two SQLite cold readbacks retain confirmed range, pending and completed counts',
    () async {
      final temp = Directory.systemTemp.createTempSync('sheba_p4518_k1_');
      addTearDown(() {
        try {
          temp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final dbPath = p.join(temp.path, 'userdata', 'sheba.db');
      Directory(p.dirname(dbPath)).createSync(recursive: true);
      final raw = _legacyRaw();
      final early = _stableChoice(1, 8);
      final late = _stableChoice(8, 15);
      final lock = RunLockSpec(
        lockId: 'K1Lock',
        choiceIds: <String>[early],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      );
      final problem = _problemFor(early, lock);

      var deps = AppDependencies.createPortable(databasePath: dbPath);
      var ctrl = deps.workspaceController;
      final profile = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '451801',
        alias: 'K1持久化',
      )!;
      final key = profile.accountKey;
      final draftTab = ctrl.createBlankPlanDraft(title: 'K1 保存契约')!;
      final planId = draftTab.key.instanceUuid;
      expect(
        deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'hist',
            runsDelta: 1,
            recordedAtUtc: DateTime.utc(2026, 12, 8, 2),
            planRevision: 1,
            actualChoiceId: raw,
            applicableLockIds: const <String>['K1Lock'],
          ),
          requestContext: RequestContext(
            accountKey: key,
            planId: planId,
            requestId: 518001,
          ),
        ),
        isTrue,
      );
      await ctrl.updateActivePlanDraft(
        (draft) => draft.copyWith(
          userLocks: <RunLockSpec>[lock],
          executionChoiceEvidenceByEventId:
              <String, PlannerExecutionChoicesEvidence>{
                'hist': PlannerExecutionChoicesEvidence(
                  sourceChoiceId: raw,
                  possibleChoiceIds: <String>[early, late],
                ),
          },
        ),
      );
      expect(await ctrl.saveActiveTab(), isTrue);
      deps.dispose();

      // Reopen once so the controller hydrates the pre-existing execution
      // ledger row from SQLite, then exercise confirmation and the real save.
      deps = AppDependencies.createPortable(databasePath: dbPath);
      ctrl = deps.workspaceController;
      await ctrl.setPlannerProblemForAccount(key, problem);
      expect(
        ctrl.activeLegacyExecutionReviews,
        hasLength(1),
        reason: 'precondition: split legacy execution needs review before confirmation',
      );
      expect(ctrl.activeCompletedRunsByLockId['K1Lock'], 0);
      expect(
        await ctrl.confirmLegacyExecutionAttribution(
          eventId: 'hist',
          stepId: 'step_0',
          choiceId: early,
        ),
        isTrue,
      );
      expect(
        ctrl.activeTab!.planDraft!.executionChoiceEvidenceByEventId.values
            .single
            .confirmedChoiceId,
        early,
      );
      expect(await ctrl.saveActiveTab(), isTrue);
      final rawPayload = deps.storage.select(
        'SELECT payload_json FROM sheba_workspace_drafts '
        'WHERE account_key = ? AND instance_uuid = ?',
        <Object?>[key.value, planId],
      ).single['payload_json']! as String;
      expect(rawPayload, contains('confirmedChoiceId'));
      expect(rawPayload, contains(early));
      deps.dispose();

      // First cold open through the real portable composition root.
      deps = AppDependencies.createPortable(databasePath: dbPath);
      await _verifyColdReadback(
        deps: deps,
        key: key,
        problem: problem,
        planId: planId,
        rawChoice: raw,
        confirmedChoice: early,
        phase: 'first cold open',
      );
      deps.dispose();

      // Second cold open from the same database and persisted draft.
      deps = AppDependencies.createPortable(databasePath: dbPath);
      await _verifyColdReadback(
        deps: deps,
        key: key,
        problem: problem,
        planId: planId,
        rawChoice: raw,
        confirmedChoice: early,
        phase: 'second cold open',
      );
      final rows = deps.accountStore!.listExecutions(
        accountKey: key,
        planId: planId,
      );
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, raw);
      expect(rows.single.runsDelta, 1);
      deps.dispose();
    },
  );
}
