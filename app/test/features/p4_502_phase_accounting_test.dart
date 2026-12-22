// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

int _epoch(DateTime utc) => utc.millisecondsSinceEpoch ~/ 1000;

final class _PhaseCatalogTransport implements CatalogTransportPort {
  Map<String, String> _shards() {
    const curve = <int>[100, 200, 300, 400, 1000, 2000, 3000, 4000, 5000, 6000];
    final events = <String, Object?>{
      '8701': <String, Object?>{
        'id': 8701,
        'name': '阶段对账活动',
        'warIds': <Object?>[9701],
        'startedAt': _epoch(DateTime.utc(2026, 12, 1)),
        'endedAt': _epoch(DateTime.utc(2026, 12, 15)),
        'shopClosedAt': _epoch(DateTime.utc(2026, 12, 22)),
      },
    };
    final wars = <String, Object?>{
      '9701': <String, Object?>{
        'id': 9701,
        'quests': <Object?>[
          <String, Object?>{
            'id': 970101,
            'warId': 9701,
            'name': '阶段一',
            'phase': 1,
            'enemyVersion': 'default',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
          <String, Object?>{
            'id': 970101,
            'warId': 9701,
            'name': '阶段二',
            'phase': 2,
            'enemyVersion': 'default',
            'type': 'free',
            'consume': 40,
            'bond': 80,
          },
          <String, Object?>{
            'id': 970101,
            'warId': 9701,
            'name': '阶段一异敌',
            'phase': 1,
            'enemyVersion': 'v2',
            'type': 'free',
            'consume': 40,
            'bond': 60,
          },
          <String, Object?>{
            'id': 970101,
            'warId': 9701,
            'name': '阶段二异敌',
            'phase': 2,
            'enemyVersion': 'v2',
            'type': 'free',
            'consume': 40,
            'bond': 40,
          },
        ],
      },
    };
    final drops = <String, Object?>{
      '97010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6701': 100},
        'groups': <String, Object?>{'6701': 100},
        'sampleRegion': 'CN',
      },
      '97010102': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6701': 100},
        'groups': <String, Object?>{'6701': 100},
        'sampleRegion': 'CN',
      },
    };
    return <String, String>{
      'servants.json': jsonEncode(<Object?>[
        for (final entry in <int, String>{
          1001: '甲计分从者',
          1002: '乙计分从者',
        }.entries)
          <String, Object?>{
            'id': entry.key,
            'collectionNo': entry.key,
            'name': entry.value,
            'classId': 1,
            'rarity': 5,
            'cost': 1,
            'regions': <String>['CN', 'JP'],
            'bondGrowth': curve,
          },
      ]),
      'craft_essences.json': jsonEncode(<Object?>[]),
      'items.json': jsonEncode(<String, Object?>{
        '6701': <String, Object?>{
          'id': 6701,
          'name': '阶段素材',
          'category': 'material',
        },
        '100': <String, Object?>{'id': 100, 'name': '黄金果实', 'category': 'special'},
        '101': <String, Object?>{'id': 101, 'name': '白银果实', 'category': 'special'},
        '102': <String, Object?>{'id': 102, 'name': '赤铜果实', 'category': 'special'},
        '104': <String, Object?>{'id': 104, 'name': '青铜果实', 'category': 'special'},
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        '8701': <String, Object?>{
          'id': 8701,
          'startTime': <String, Object?>{'cn': _epoch(DateTime.utc(2026, 12, 1))},
          'endTime': <String, Object?>{'cn': _epoch(DateTime.utc(2026, 12, 15))},
          'shopClosedAt': <String, Object?>{
            'cn': _epoch(DateTime.utc(2026, 12, 22)),
          },
        },
      }),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode(<String, Object?>{'freeDrops': drops}),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards();
    const keys = <String, String>{
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'items.json': 'items',
      'events.json': 'events',
      'wiki_events.json': 'wiki.events',
      'wars.json': 'wars',
      'drop_data.json': 'dropData',
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': 1796000700,
          'dataVersion': '2026.p4502.cn',
          'regions': <String>['CN', 'JP'],
          'files': <String, Object?>{
            for (final entry in shards.entries)
              entry.key: <String, Object?>{
                'key': keys[entry.key],
                'filename': entry.key,
                'size': utf8.encode(entry.value).length,
                'timestamp': 1796000700,
                'hash': crypto.md5.convert(utf8.encode(entry.value)).toString(),
              },
          },
        }),
      ),
    );
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async => Uint8List.fromList(utf8.encode(_shards()[shard.filename]!));
}

Future<void> _waitSettled(
  WidgetTester tester,
  WorkspaceController ctrl,
) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.evaluation != null &&
        tab.planDraft != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature()) {
      await tester.pump();
      return;
    }
  }
  fail('P4.502 planner evaluation did not settle');
}

Future<void> _waitCompleted(
  WidgetTester tester,
  WorkspaceController ctrl,
  int expected,
) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (ctrl.activePlanCompletedRuns == expected &&
        ctrl.activeTab?.jobStatus != WorkspaceJobStatus.computing) {
      await tester.pump();
      return;
    }
  }
  fail('P4.502 progress did not settle at $expected');
}

void _loadSnapshot(
  Directory dir,
  WorkspaceController ctrl,
  String rawUserId,
) {
  final file = File('${dir.path}/snapshot-$rawUserId.json');
  final map = <String, Object?>{
    'cache': <String, Object?>{
      'serverTime': _epoch(DateTime.utc(2026, 12, 5)),
      'replaced': <String, Object?>{
        'userGame': <Object?>[
          <String, Object?>{
            'userId': rawUserId,
            'name': 'FIXTURE',
            'lv': '70',
            'qp': '1000',
            'actMax': '40',
          },
        ],
        'userItem': <Object?>[
          for (final e in <String, int>{
            '6701': 0,
            '100': 8,
            '101': 0,
            '102': 0,
            '104': 0,
          }.entries)
            <String, Object?>{'itemId': e.key, 'num': e.value.toString()},
        ],
        'userSvt': <Object?>[
          for (final id in <String>['1001', '1002'])
            <String, Object?>{
              'id': '60$id',
              'svtId': id,
              'status': '0',
              'lv': '90',
              'limitCount': '4',
            },
        ],
        'userSvtCollection': <Object?>[
          for (final id in <String>['1001', '1002'])
            <String, Object?>{
              'svtId': id,
              'status': '2',
              'friendship': '5900',
              'friendshipRank': '9',
              'friendshipExceedCount': '0',
            },
        ],
      },
      'updated': <String, Object?>{},
      'deleted': <String, Object?>{},
    },
  };
  file.writeAsStringSync(jsonEncode(map));
  final preview = ctrl.previewExportFile(
    filePath: file.path,
    confirmedRegion: Region.cn,
    confirmedChannel: AccountChannel.bilibiliAndroid,
  );
  expect(
    preview?.isValid,
    isTrue,
    reason: preview?.errors.map((e) => e.code).join(','),
  );
  expect(
    ctrl.commitPendingImport(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
    ),
    isNotNull,
  );
}

final class _PhaseEnv {
  _PhaseEnv({
    required this.dir,
    required this.deps,
    required this.key,
    required this.templateOne,
    required this.templateTwo,
  });

  final Directory dir;
  final AppDependencies deps;
  final AccountKey key;
  final String templateOne;
  final String templateTwo;

  WorkspaceController get ctrl => deps.workspaceController;
}

Future<_PhaseEnv> _buildEnv(
  WidgetTester tester, {
  bool pumpApp = true,
}) async {
  tester.view.physicalSize = const Size(1700, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('sheba_p4502_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final deps = AppDependencies.createPortable(
    databasePath: '${dir.path}/userdata/sheba.db',
    catalogTransport: _PhaseCatalogTransport(),
  );
  addTearDown(deps.dispose);
  final ctrl = deps.workspaceController;
  final key = ctrl
      .registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '45002',
        alias: 'P4.502 阶段',
      )!
      .accountKey;
  ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5, 18));
  expect(await ctrl.refreshCatalog(), isTrue);
  _loadSnapshot(dir, ctrl, '45002');
  ctrl.refreshAccounts();
  ctrl.selectAccount(key);
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(
      i,
      i == 0
          ? TeamSlotSpec(
              slotIndex: i,
              role: SlotRole.fixedOwned,
              lockServant: true,
              servantId: DecimalId('1001'),
            )
          : TeamSlotSpec(slotIndex: i, role: SlotRole.explicitEmpty),
    );
  }
  ctrl.setBondTemplateApproved(true);
  final templateOne = ctrl.activeBondTemplateState.template.templateId;
  final templateTwo = ctrl.duplicateActiveBondTemplate(name: '第二队')!;
  ctrl.setActiveBondTemplate(templateTwo);
  ctrl.updateBondTemplateSlot(
    0,
    TeamSlotSpec(
      slotIndex: 0,
      role: SlotRole.fixedOwned,
      lockServant: true,
      servantId: DecimalId('1002'),
    ),
  );
  ctrl.setBondTemplateApproved(true);
  ctrl.setQuestApprovedTemplates(DecimalId('970101'), <String>{
    templateOne,
    templateTwo,
  });
  expect(ctrl.setEventSelected(DecimalId('8701'), true), isTrue);
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6701'),
      requested: 4,
      hard: true,
    ),
    isTrue,
  );
  await tester.runAsync(() async {
    ctrl.createBlankPlanDraft();
    await ctrl.updateActivePlanDraft(
      (d) => d.copyWith(
        mode: PlannerPreferenceMode.materialFirst,
        stonesFirst: false,
        switchLoss: 0.0,
        budgetUnits: 4,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  if (pumpApp) {
    await tester.pumpWidget(ShebaApp(dependencies: deps));
    await _waitSettled(tester, ctrl);
  }
  return _PhaseEnv(
    dir: dir,
    deps: deps,
    key: key,
    templateOne: templateOne,
    templateTwo: templateTwo,
  );
}

SolverChoice _choiceFor(
  PlannerProblemContext problem, {
  required int phase,
  required String enemyVersion,
  required String templateId,
}) {
  return problem.request.choices.firstWhere(
    (choice) =>
        problem.choicePhaseById[choice.id] == phase &&
        problem.choiceEnemyVersionById[choice.id] == enemyVersion &&
        problem.choiceFormationById[choice.id]?.templateId == templateId,
  );
}

Future<void> _createMatrixLocks(
  WidgetTester tester,
  _PhaseEnv env,
) async {
  final problem = env.ctrl.plannerProblemForAccount(env.key)!;
  final target = _choiceFor(
    problem,
    phase: 1,
    enemyVersion: 'default',
    templateId: env.templateOne,
  );
  final phaseOnly = _choiceFor(
    problem,
    phase: 2,
    enemyVersion: 'default',
    templateId: env.templateOne,
  );
  final versionOnly = _choiceFor(
    problem,
    phase: 1,
    enemyVersion: 'v2',
    templateId: env.templateOne,
  );
  final both = _choiceFor(
    problem,
    phase: 2,
    enemyVersion: 'v2',
    templateId: env.templateOne,
  );
  final alternative = _choiceFor(
    problem,
    phase: 1,
    enemyVersion: 'default',
    templateId: env.templateTwo,
  );
  await tester.runAsync(() async {
    expect(
      await env.ctrl.saveActiveRunLock(
        lockId: 'mustTarget',
        choiceIds: <String>[target.id],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      ),
      isTrue,
    );
    expect(
      await env.ctrl.saveActiveRunLock(
        lockId: 'mustPhaseOnly',
        choiceIds: <String>[phaseOnly.id],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      ),
      isTrue,
    );
    expect(
      await env.ctrl.saveActiveRunLock(
        lockId: 'mustVersionOnly',
        choiceIds: <String>[versionOnly.id],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      ),
      isTrue,
    );
    expect(
      await env.ctrl.saveActiveRunLock(
        lockId: 'mustBoth',
        choiceIds: <String>[both.id],
        minTotalRuns: 1,
        maxTotalRuns: 1,
      ),
      isTrue,
    );
    expect(
      await env.ctrl.saveActiveRunLock(
        lockId: 'watchStageOne',
        choiceIds: <String>[target.id, alternative.id],
        minTotalRuns: 0,
        maxTotalRuns: 10,
      ),
      isTrue,
    );
  });
  if (find.byType(ShebaApp).evaluate().isNotEmpty) {
    await _waitSettled(tester, env.ctrl);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.502 controller rejects phase/version mismatches and accepts same-stage legal team while accounting locks',
    (tester) async {
      final env = await _buildEnv(tester);
      await _createMatrixLocks(tester, env);
      final ctrl = env.ctrl;
      final problem = ctrl.plannerProblemForAccount(env.key)!;
      final target = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'default',
        templateId: env.templateOne,
      );
      final phaseOnly = _choiceFor(
        problem,
        phase: 2,
        enemyVersion: 'default',
        templateId: env.templateOne,
      );
      final versionOnly = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'v2',
        templateId: env.templateOne,
      );
      final both = _choiceFor(
        problem,
        phase: 2,
        enemyVersion: 'v2',
        templateId: env.templateOne,
      );
      final alternative = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'default',
        templateId: env.templateTwo,
      );
      final payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(payload.hasPlan, isTrue);
      final stepIds = payload.stepBreakdowns.map((s) => s.choiceId).toSet();
      expect(stepIds, containsAll(<String>[
        target.id,
        phaseOnly.id,
        versionOnly.id,
        both.id,
      ]));
      final targetStep = payload.stepBreakdowns.firstWhere(
        (s) => s.choiceId == target.id,
      );
      final targetStepId = 'step_${targetStep.stepIndex}';
      final planId = ctrl.activeTab!.key.instanceUuid;
      final store = env.deps.accountStore!;
      final revisionBefore = problem.planRevision;
      final rowsBefore = store.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      final completedBefore = ctrl.activePlanCompletedRuns;
      final locksBefore = Map<String, int>.of(
        ctrl.activeCompletedRunsByLockId,
      );
      expect(completedBefore, 0);

      for (final (name, choice) in <(String, SolverChoice)>[
        ('phase-only', phaseOnly),
        ('version-only', versionOnly),
        ('both-changed', both),
      ]) {
        final accepted = await tester.runAsync(
          () => ctrl.recordActivePlanProgress(
            operationId: ctrl.allocateExecutionOperationId(),
            stepId: targetStepId,
            actualChoiceId: choice.id,
            planRevision: revisionBefore,
            runsDelta: 1,
          ),
        );
        expect(accepted, isFalse, reason: name);
        expect(
          store.listExecutions(accountKey: env.key, planId: planId),
          hasLength(rowsBefore.length),
          reason: name,
        );
        expect(ctrl.activePlanCompletedRuns, completedBefore, reason: name);
        expect(
          ctrl.activeCompletedRunsByLockId,
          equals(locksBefore),
          reason: name,
        );
        expect(
          ctrl.plannerProblemForAccount(env.key)!.planRevision,
          revisionBefore,
          reason: name,
        );
      }

      final firstChoiceId = ctrl.allocateExecutionOperationId();
      final accepted = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: firstChoiceId,
          stepId: targetStepId,
          actualChoiceId: alternative.id,
          planRevision: revisionBefore,
          runsDelta: 1,
        ),
      );
      expect(accepted, isTrue);
      await _waitCompleted(tester, ctrl, 1);
      await _waitSettled(tester, ctrl);
      final rowsAfter = store.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(rowsAfter, hasLength(1));
      expect(rowsAfter.single.actualChoiceId, alternative.id);
      expect(rowsAfter.single.applicableLockIds, <String>['watchStageOne']);
      expect(ctrl.activeCompletedRunsByLockId['watchStageOne'], 1);
      expect(ctrl.activeCompletedRunsByLockId['mustTarget'], 0);
      final replanned = ctrl.plannerProblemForAccount(env.key)!;
      final watch = replanned.request.locks.firstWhere(
        (l) => l.id == 'watchStageOne',
      );
      final mustTarget = replanned.request.locks.firstWhere(
        (l) => l.id == 'mustTarget',
      );
      expect(watch.max, 9);
      expect(mustTarget.min, 1);
      expect(mustTarget.max, 1);
      final duplicate = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: firstChoiceId,
          stepId: targetStepId,
          actualChoiceId: alternative.id,
          planRevision: revisionBefore,
          runsDelta: 1,
        ),
      );
      expect(duplicate, isFalse);
      expect(
        store.listExecutions(accountKey: env.key, planId: planId),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.502 page disables incompatible stage alternatives, accepts visible same-stage team, and switches by step first',
    (tester) async {
      final env = await _buildEnv(tester);
      await _createMatrixLocks(tester, env);
      final ctrl = env.ctrl;
      final problem = ctrl.plannerProblemForAccount(env.key)!;
      final target = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'default',
        templateId: env.templateOne,
      );
      final phaseOnly = _choiceFor(
        problem,
        phase: 2,
        enemyVersion: 'default',
        templateId: env.templateOne,
      );
      final versionOnly = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'v2',
        templateId: env.templateOne,
      );
      final both = _choiceFor(
        problem,
        phase: 2,
        enemyVersion: 'v2',
        templateId: env.templateOne,
      );
      final alternative = _choiceFor(
        problem,
        phase: 1,
        enemyVersion: 'default',
        templateId: env.templateTwo,
      );
      final steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final targetStep = steps.firstWhere((s) => s.choiceId == target.id);
      final phaseStep = steps.firstWhere((s) => s.choiceId == phaseOnly.id);

      Future<void> pickStep(PlannerStepBreakdown step) async {
        final picker = find.byKey(const Key('planner_progress_step_dropdown'));
        await tester.ensureVisible(picker);
        await tester.pump();
        await tester.tap(picker);
        await tester.pumpAndSettle();
        final label =
            '第${step.stepIndex + 1}步 · ${step.questName} · ${step.teamName}';
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      Map<String, bool> teamItemEnabled() {
        final dd = tester.widget<DropdownButton<String>>(
          find.byKey(const Key('planner_progress_team_dropdown')),
        );
        return <String, bool>{
          for (final item in dd.items!)
            if (item.value != null) item.value!: item.enabled,
        };
      }

      await pickStep(targetStep);
      var enabled = teamItemEnabled();
      expect(enabled[target.id], isTrue);
      expect(enabled[alternative.id], isTrue);
      expect(enabled[phaseOnly.id], isFalse);
      expect(enabled[versionOnly.id], isFalse);
      expect(enabled[both.id], isFalse);

      await pickStep(phaseStep);
      enabled = teamItemEnabled();
      expect(enabled[phaseOnly.id], isTrue);
      expect(enabled[target.id], isFalse);
      expect(enabled[alternative.id], isFalse);

      await pickStep(targetStep);
      final teamDd = tester.widget<DropdownButton<String>>(
        find.byKey(const Key('planner_progress_team_dropdown')),
      );
      final altItem = teamDd.items!.firstWhere(
        (item) => item.value == alternative.id,
      );
      expect(altItem.enabled, isTrue);
      final label = (altItem.child as Text).data!;
      final picker = find.byKey(const Key('planner_progress_team_dropdown'));
      await tester.ensureVisible(picker);
      await tester.pump();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<String>>(picker)
            .value,
        alternative.id,
      );
      final runs = find.byKey(const Key('planner_progress_runs_field'));
      await tester.ensureVisible(runs);
      await tester.enterText(runs, '1');
      await tester.pump();
      final submit = find.byKey(const Key('planner_record_progress_button'));
      await tester.ensureVisible(submit);
      await tester.pump();
      await tester.tap(submit);
      await tester.pump();
      await _waitCompleted(tester, ctrl, 1);
      await _waitSettled(tester, ctrl);
      final rows = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: ctrl.activeTab!.key.instanceUuid,
      );
      expect(rows, hasLength(1));
      expect(rows.single.actualChoiceId, alternative.id);
      expect(ctrl.activeCompletedRunsByLockId['watchStageOne'], 1);
      expect(ctrl.activeCompletedRunsByLockId['mustTarget'], 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
