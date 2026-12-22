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
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic J0 catalog: two 40-AP quests, A drops X=6501 100/run, B drops
/// Y=6502 100/run. U=1001 has 100 bond left, V=1002 has 200; fixed 1003 is
/// full and contributes 0. Two approved templates differ only in fixed
/// backline bond contributor (U vs V).
final class _J0CatalogTransport implements CatalogTransportPort {
  Map<String, String> _shards() {
    const curve = <int>[100, 200, 300, 400, 1000, 2000, 3000, 4000, 5000, 6000];
    final events = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'name': '活动A',
        'warIds': <Object?>[9101],
        'startedAt': _epoch(2025, 12, 1),
        'endedAt': _epoch(2025, 12, 15),
        'shopClosedAt': _epoch(2025, 12, 22),
      },
      '8002': <String, Object?>{
        'id': 8002,
        'name': '活动B',
        'warIds': <Object?>[9102],
        'startedAt': _epoch(2025, 12, 1),
        'endedAt': _epoch(2025, 12, 15),
        'shopClosedAt': _epoch(2025, 12, 22),
      },
    };
    final wars = <String, Object?>{
      '9101': <String, Object?>{
        'id': 9101,
        'quests': <Object?>[
          <String, Object?>{
            'id': 910101,
            'warId': 9101,
            'name': 'A关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
      '9102': <String, Object?>{
        'id': 9102,
        'quests': <Object?>[
          <String, Object?>{
            'id': 920201,
            'warId': 9102,
            'name': 'B关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
    };
    final drops = <String, Object?>{
      '91010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 100},
        'groups': <String, Object?>{'6501': 100},
        'sampleRegion': 'CN',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6502': 100},
        'groups': <String, Object?>{'6502': 100},
        'sampleRegion': 'CN',
      },
    };
    return <String, String>{
      'servants.json': jsonEncode(<Object?>[
        for (final entry in <int, String>{
          1001: 'U计分从者',
          1002: 'V计分从者',
          1003: '固定从者',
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
        '6501': <String, Object?>{'id': 6501, 'name': '素材甲', 'category': 'material'},
        '6502': <String, Object?>{'id': 6502, 'name': '素材乙', 'category': 'material'},
        '100': <String, Object?>{'id': 100, 'name': '黄金果实', 'category': 'special'},
        '101': <String, Object?>{'id': 101, 'name': '白银果实', 'category': 'special'},
        '102': <String, Object?>{'id': 102, 'name': '赤铜果实', 'category': 'special'},
        '104': <String, Object?>{'id': 104, 'name': '青铜果实', 'category': 'special'},
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        for (final id in <String>['8001', '8002'])
          id: <String, Object?>{
            'id': int.parse(id),
            'startTime': <String, Object?>{'cn': _epoch(2026, 12, 1)},
            'endTime': <String, Object?>{'cn': _epoch(2026, 12, 15)},
            'shopClosedAt': <String, Object?>{'cn': _epoch(2026, 12, 22)},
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
          'timestamp': 1796000800,
          'dataVersion': '2026.p4401.cn',
          'regions': <String>['CN', 'JP'],
          'files': <String, Object?>{
            for (final entry in shards.entries)
              entry.key: <String, Object?>{
                'key': keys[entry.key],
                'filename': entry.key,
                'size': utf8.encode(entry.value).length,
                'timestamp': 1796000800,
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

Future<void> _settle(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 600; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.planDraft != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.evaluation != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature()) {
      await tester.pump();
      return;
    }
  }
  fail('P4.401 planner evaluation did not settle');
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
  fail('P4.401 progress did not settle at $expected');
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> _selectDropdown(
  WidgetTester tester,
  Key key,
  String optionText,
) async {
  await _tapVisible(tester, find.byKey(key));
  await tester.tap(find.text(optionText).last);
  await tester.pumpAndSettle();
}

Future<String> _addManualHardDemand(
  WidgetTester tester,
  String itemId,
  String qty,
) async {
  await _enter(tester, 'material_manual_item_field', itemId);
  await _enter(tester, 'material_manual_qty_field', qty);
  final hard = find.byKey(const Key('material_manual_hard_checkbox'));
  if (tester.widget<Checkbox>(hard).value != true) {
    await tester.tap(hard);
    await tester.pump();
  }
  await _tapVisible(tester, find.byKey(const Key('material_add_manual_button')));
  return tester
      .widget<Text>(find.byKey(Key('material_demand_requested_$itemId')))
      .data!;
}

Future<void> _createLockViaUi(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required String lockId,
  required String minRuns,
  required String maxRuns,
  required List<String> choiceIds,
  String label = '',
}) async {
  await _enter(tester, 'planner_lock_id_field', lockId);
  await _enter(tester, 'planner_lock_min_field', minRuns);
  await _enter(tester, 'planner_lock_max_field', maxRuns);
  await _enter(tester, 'planner_lock_label_field', label);
  for (final choiceId in choiceIds) {
    final chip = find.byKey(Key('planner_lock_choice_$choiceId'));
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }
  await _tapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await _settle(tester, ctrl);
}

Future<void> _editLockViaUi(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required String lockId,
  String? minRuns,
  String? maxRuns,
}) async {
  await _tapVisible(tester, find.byKey(Key('planner_lock_edit_$lockId')));
  if (minRuns != null) {
    await _enter(tester, 'planner_lock_min_field', minRuns);
  }
  if (maxRuns != null) {
    await _enter(tester, 'planner_lock_max_field', maxRuns);
  }
  await _tapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await _settle(tester, ctrl);
}

Future<void> _recordViaUi(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required int stepIndex,
  required String questName,
  required String teamName,
  required int runs,
  required int expectedCompleted,
}) async {
  final stepDropdown = find.byKey(const Key('planner_progress_step_dropdown'));
  await tester.ensureVisible(stepDropdown);
  await tester.pump();
  await tester.tap(stepDropdown);
  await tester.pumpAndSettle();
  await tester.tap(
    find.text('第${stepIndex + 1}步 · $questName · $teamName').last,
  );
  await tester.pumpAndSettle();
  await _enter(tester, 'planner_progress_runs_field', '$runs');
  await _tapVisible(
    tester,
    find.byKey(const Key('planner_record_progress_button')),
  );
  await _waitCompleted(tester, ctrl, expectedCompleted);
  await _settle(tester, ctrl);
}

/// Builds the full J0 situation through real page controls.
Future<({Directory dir, AppDependencies deps, WorkspaceController ctrl, AccountKey key, String t1Name, String t2Name})>
_buildJ0ThroughPage(
  WidgetTester tester, {
  required int appleStock,
}) async {
  tester.view.physicalSize = const Size(1700, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('sheba_p4401_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final deps = AppDependencies.createPortable(
    databasePath: '${dir.path}/userdata/sheba.db',
    catalogTransport: _J0CatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  final rawFile = File('${dir.path}/raw-j0.json');
  rawFile.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epoch(2026, 12, 5),
        'replaced': <String, Object?>{
          'userGame': <Object?>[
            <String, Object?>{
              'userId': '44017',
              'name': 'FIXTURE',
              'lv': '70',
              'qp': '1000',
              'actMax': '40',
            },
          ],
          'userItem': <Object?>[
            for (final e in <String, int>{
              '6501': 0,
              '6502': 0,
              '100': appleStock,
              '101': 0,
              '102': 0,
              '104': 0,
            }.entries)
              <String, Object?>{'itemId': e.key, 'num': '${e.value}'},
          ],
          'userSvt': <Object?>[
            for (final id in <String>['1001', '1002', '1003'])
              <String, Object?>{
                'id': '60$id',
                'svtId': id,
                'status': '0',
                'lv': '90',
                'limitCount': '4',
              },
          ],
          'userSvtCollection': <Object?>[
            <String, Object?>{
              'svtId': '1001',
              'status': '2',
              'friendship': '5900',
              'friendshipRank': '9',
              'friendshipExceedCount': '0',
            },
            <String, Object?>{
              'svtId': '1002',
              'status': '2',
              'friendship': '5800',
              'friendshipRank': '9',
              'friendshipExceedCount': '0',
            },
            <String, Object?>{
              'svtId': '1003',
              'status': '2',
              'friendship': '6000',
              'friendshipRank': '10',
              'friendshipExceedCount': '0',
            },
          ],
        },
        'updated': <String, Object?>{},
        'deleted': <String, Object?>{},
      },
    }),
  );
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await tester.pumpAndSettle();

  await _tapVisible(tester, find.byKey(const Key('open_accounts_button')));
  await _tapVisible(tester, find.byKey(const Key('import_export_file_button')));
  await _enter(tester, 'import_file_path_field', rawFile.path);
  await _tapVisible(tester, find.byKey(const Key('import_parse_button')));
  expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const Key('import_commit_button')));
  final key = ctrl.activeAccountKey!;
  ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
  expect(find.byKey(const Key('account_report_panel')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const Key('nav_accounts')));
  final refresh = find.byKey(const Key('catalog_refresh_button'));
  if (refresh.evaluate().isNotEmpty) {
    await _tapVisible(tester, refresh);
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (ctrl.activeRosterCatalog != null) break;
    }
  }
  expect(ctrl.activeRosterCatalog, isNotNull);

  await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
  expect(find.byKey(const Key('active_account_workspace')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const Key('nav_development')));
  expect(await _addManualHardDemand(tester, '6501', '2'), contains('2'));
  expect(await _addManualHardDemand(tester, '6502', '1'), contains('1'));
  await _tapVisible(tester, find.byKey(const Key('nav_events')));
  for (final id in <String>['8001', '8002']) {
    final box = find.byKey(Key('event_checkbox_$id'));
    if (tester.widget<Checkbox>(box).value != true) {
      await _tapVisible(tester, box);
    }
  }
  await _tapVisible(tester, find.byKey(const Key('nav_bond')));
  await _tapVisible(tester, find.byKey(const Key('bond_tab_formation')));
  await _selectDropdown(
    tester,
    const Key('bond_slot_role_0'),
    '指定自有',
  );
  await _selectDropdown(
    tester,
    const Key('bond_slot_servant_0'),
    'U计分从者 (C1)',
  );
  for (var slot = 1; slot < 6; slot++) {
    await _selectDropdown(
      tester,
      Key('bond_slot_role_$slot'),
      '明确留空',
    );
  }
  var template = ctrl.activeBondTemplateState.template;
  if (!template.approved) {
    await _tapVisible(
      tester,
      find.byKey(const Key('bond_template_approved_chip')),
    );
  }
  final t1Id = ctrl.activeBondTemplateState.template.templateId;
  final t1Name = ctrl.activeBondTemplateState.template.name;
  await _tapVisible(tester, find.byKey(const Key('bond_template_add_button')));
  await _selectDropdown(
    tester,
    const Key('bond_slot_servant_0'),
    'V计分从者 (C1)',
  );
  template = ctrl.activeBondTemplateState.template;
  if (!template.approved) {
    await _tapVisible(
      tester,
      find.byKey(const Key('bond_template_approved_chip')),
    );
  }
  final t2Id = ctrl.activeBondTemplateState.template.templateId;
  final t2Name = ctrl.activeBondTemplateState.template.name;
  expect(t2Id, isNot(t1Id));
  await _tapVisible(
    tester,
    find.byKey(Key('quest_template_920201_$t2Id')),
  );
  await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
  if (find.byKey(const Key('create_plan_draft_button')).evaluate().isNotEmpty &&
      ctrl.activeTab?.planDraft == null) {
    await _tapVisible(
      tester,
      find.byKey(const Key('create_plan_draft_button')),
    );
  }
  await _selectDropdown(
    tester,
    const Key('planner_mode_dropdown'),
    '素材优先',
  );
  for (var i = 0; i < 2; i++) {
    final inc = find.byKey(const Key('budget_increment_button'));
    await tester.ensureVisible(inc);
    await tester.tap(inc);
    await tester.pump();
    await _settle(tester, ctrl);
  }
  await _settle(tester, ctrl);
  return (dir: dir, deps: deps, ctrl: ctrl, key: key, t1Name: t1Name, t2Name: t2Name);
}

int _runsOf(
  List<PlannerStepBreakdown> steps,
  String questId,
  String teamName,
) =>
    steps
        .where((s) => s.questId == questId && s.teamName == teamName)
        .fold<int>(0, (sum, s) => sum + s.runs);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.401 choice identity follows business configuration, not enumeration index', () {
    String id({
      String formation = 'tpl@r1|1003,_,_,1001,_,_|0:2001:0:O',
      int revision = 1,
      int phase = 1,
      String windowId = 'w_cn_1',
      int teaMultiplier = 1,
    }) =>
        PlannerChoiceIdentity.stableId(
          windowId: windowId,
          eventId: '8001',
          questId: '910101',
          phase: phase,
          enemyVersion: 'default',
          templateId: 'tpl',
          templateRevision: revision,
          formationFingerprint: formation,
          teaBatchId: null,
          teaMultiplier: teaMultiplier,
        );

    expect(id(), id());
    expect(id(), isNot(matches(RegExp(r'\|s:\d+'))));
    expect(
      id(formation: 'tpl@r1|1003,_,_,1002,_,_|0:2001:0:O'),
      isNot(id()),
    );
    expect(
      id(formation: 'tpl@r1|1003,_,_,1001,_,_|0:2002:1:O'),
      isNot(id()),
    );
    expect(id(revision: 2), isNot(id()));
    expect(id(phase: 2), isNot(id()));
    expect(id(windowId: 'w_cn_2'), isNot(id()));
    expect(id(teaMultiplier: 2), isNot(id()));
  });

  testWidgets(
    'P4.401 J0 page lock: hard B=2 conflict blocks adoption, deletion restores, A×T2 cap=1 reroutes with lower bond, cap=0 excludes',
    (tester) async {
      final env = await _buildJ0ThroughPage(tester, appleStock: 20);
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      final draft = ctrl.activeTab!.planDraft!;
      expect(draft.budgetUnits, 2);
      final initial = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(initial.hasPlan, isTrue);
      final initialSteps = initial.stepBreakdowns;
      expect(_runsOf(initialSteps, '910101', env.t2Name), 2);
      expect(_runsOf(initialSteps, '920201', env.t1Name), 1);
      expect(initial.totalBond, 300);
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_adopt_button')),
      );
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isTrue);
      final b = initialSteps.firstWhere((s) => s.questId == '920201');
      final aT2 = initialSteps.firstWhere(
        (s) => s.questId == '910101' && s.teamName == env.t2Name,
      );

      // P0 defect: hard B=2 must actually be compiled into the solver request.
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'mustB2',
        minRuns: '2',
        maxRuns: '2',
        choiceIds: <String>[b.choiceId],
        label: 'B必须两场',
      );
      var problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      expect(problem.userLocks.single.minTotalRuns, 2);
      expect(problem.userLocks.single.maxTotalRuns, 2);
      expect(problem.request.locks, hasLength(1));
      expect(problem.request.locks.single.id, 'mustB2');
      expect(problem.request.locks.single.choices, <String>[b.choiceId]);
      expect(problem.request.locks.single.min, 2);
      expect(problem.request.locks.single.max, 2);
      var ev = ctrl.activeTab!.evaluation!;
      expect(ev.status, WorkspaceJobStatus.conflict);
      expect(ev.solverPayload?.hasPlan ?? false, isFalse);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(
        find.byKey(const Key('planner_lock_summary_mustB2')),
        findsOneWidget,
      );

      // Removing the hard lock must immediately rebuild without it and restore J0.
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_mustB2')),
      );
      await _settle(tester, ctrl);
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      expect(problem.userLocks, isEmpty);
      expect(problem.request.locks, isEmpty);
      ev = ctrl.activeTab!.evaluation!;
      expect(ev.solverPayload?.hasPlan, isTrue);
      expect(ev.solverPayload!.stepBreakdowns, hasLength(greaterThan(0)));
      expect(_runsOf(ev.solverPayload!.stepBreakdowns, '910101', env.t2Name), 2);
      expect(ctrl.adoptActivePlan(), isTrue);

      // Feasible but binding lock: A×T2 max once must change the allocation
      // rather than turning every lock into a conflict.
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'capAT2',
        minRuns: '',
        maxRuns: '1',
        choiceIds: <String>[aT2.choiceId],
        label: 'A队V至多一次',
      );
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      expect(problem.request.locks, hasLength(1));
      expect(problem.request.locks.single.id, 'capAT2');
      expect(problem.request.locks.single.min, 0);
      expect(problem.request.locks.single.max, 1);
      ev = ctrl.activeTab!.evaluation!;
      final capPayload = ev.solverPayload!;
      expect(capPayload.hasPlan, isTrue);
      final capSteps = capPayload.stepBreakdowns;
      expect(_runsOf(capSteps, '910101', env.t2Name), 1);
      expect(_runsOf(capSteps, '910101', env.t1Name), 1);
      expect(_runsOf(capSteps, '920201', env.t1Name), 1);
      expect(capPayload.totalBond, 200);
      expect(capPayload.replayViolations, isEmpty);
      expect(ctrl.adoptActivePlan(), isTrue);

      // Zero upper bound excludes the exact bound configuration cleanly.
      await _editLockViaUi(
        tester,
        ctrl,
        lockId: 'capAT2',
        minRuns: '0',
        maxRuns: '0',
      );
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      expect(problem.request.locks.single.max, 0);
      ev = ctrl.activeTab!.evaluation!;
      final zeroPayload = ev.solverPayload!;
      expect(zeroPayload.hasPlan, isTrue);
      expect(_runsOf(zeroPayload.stepBreakdowns, '910101', env.t2Name), 0);
      expect(_runsOf(zeroPayload.stepBreakdowns, '910101', env.t1Name), 2);
      expect(zeroPayload.totalBond, 100);
      expect(zeroPayload.replayViolations, isEmpty);
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_capAT2')),
      );
      await _settle(tester, ctrl);
      expect(
        ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!.request.locks,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.401 A/B five-run locks + real progress A=2: request uses remaining 3/5, retry/over-cap rejected, overlap dedupes, restart and undo/edit/delete consistent',
    (tester) async {
      final env = await _buildJ0ThroughPage(tester, appleStock: 20);
      var ctrl = env.ctrl;
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            budgetUnits: 10,
            maxBudgetUnits: 20,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      await _settle(tester, ctrl);
      final initial =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final stepA = initial.firstWhere(
        (s) => s.questId == '910101' && s.teamName == env.t2Name,
      );
      final stepB = initial.firstWhere(
        (s) => s.questId == '920201' && s.teamName == env.t1Name,
      );
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockA',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepA.choiceId],
        label: 'A五次',
      );
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockB',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepB.choiceId],
        label: 'B五次',
      );
      var problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      expect(
        <String, ({int min, int? max})>{
          for (final l in problem.request.locks)
            l.id: (min: l.min, max: l.max),
        },
        <String, ({int min, int? max})>{
          'lockA': (min: 5, max: 5),
          'lockB': (min: 5, max: 5),
        },
      );
      var steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(steps, '910101', env.t2Name), 5);
      expect(_runsOf(steps, '920201', env.t1Name), 5);

      await _recordViaUi(
        tester,
        ctrl,
        stepIndex: 0,
        questName: stepA.questName,
        teamName: stepA.teamName,
        runs: 2,
        expectedCompleted: 2,
      );
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);
      expect(ctrl.activeCompletedRunsByLockId['lockB'], 0);
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      final compiledAfterProgress = <String, ({int min, int? max})>{
        for (final l in problem.request.locks)
          l.id: (min: l.min, max: l.max),
      };
      expect(compiledAfterProgress['lockA'], (min: 3, max: 3));
      expect(compiledAfterProgress['lockB'], (min: 5, max: 5));
      steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(steps, '910101', env.t2Name), 3);
      expect(_runsOf(steps, '920201', env.t1Name), 5);

      final planId = ctrl.activeTab!.key.instanceUuid;
      final events = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(events, hasLength(1));
      // Same operation + same payload is an idempotent retry: no second row.
      final retry = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: events.single.eventId,
          stepId: events.single.stepId,
          runsDelta: events.single.runsDelta,
          actualChoiceId: events.single.actualChoiceId,
          applicableLockIds: events.single.applicableLockIds,
          planRevision: events.single.planRevision,
        ),
      );
      expect(retry, isFalse);
      expect(
        env.deps.accountStore!
            .listExecutions(accountKey: env.key, planId: planId),
        hasLength(1),
      );
      // A new operation cannot push lockA past its upper bound (2 + 4 > 5).
      final overCap = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: ctrl.allocateExecutionOperationId(),
          stepId: 'step_0',
          runsDelta: 4,
          actualChoiceId: stepA.choiceId,
          planRevision: problem.planRevision,
        ),
      );
      expect(overCap, isFalse);
      expect(
        env.deps.accountStore!
            .listExecutions(accountKey: env.key, planId: planId),
        hasLength(1),
      );
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);

      // Overlapping lock: its remaining max is reduced by the same completed 2.
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockAB',
        minRuns: '0',
        maxRuns: '20',
        choiceIds: <String>[stepA.choiceId, stepB.choiceId],
      );
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      final overlapped = <String, ({int min, int? max})>{
        for (final l in problem.request.locks)
          l.id: (min: l.min, max: l.max),
      };
      expect(overlapped['lockA'], (min: 3, max: 3));
      expect(overlapped['lockB'], (min: 5, max: 5));
      expect(overlapped['lockAB'], (min: 0, max: 18));
      expect(ctrl.activeCompletedRunsByLockId['lockAB'], 2);

      // Save, destroy the app/deps and reopen the same portable SQLite root.
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.dir.path}/userdata/sheba.db',
        catalogTransport: _J0CatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final other = reopened.workspaceController;
      await tester.runAsync(() async {
        other.refreshAccounts();
        if (other.tabs.isEmpty) {
          other.selectAccount(env.key);
        }
        other.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      });
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await _settle(tester, other);
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activePlanCompletedRuns, 2);
      expect(other.activeCompletedRunsByLockId['lockA'], 2);
      expect(other.activeCompletedRunsByLockId['lockAB'], 2);
      problem = other.plannerProblemForAccount(env.key)!;
      final restored = <String, ({int min, int? max})>{
        for (final l in problem.request.locks)
          l.id: (min: l.min, max: l.max),
      };
      expect(restored['lockA'], (min: 3, max: 3));
      expect(restored['lockB'], (min: 5, max: 5));
      expect(restored['lockAB'], (min: 0, max: 18));
      final restoredSteps =
          other.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(restoredSteps, '910101', env.t2Name), 3);
      expect(_runsOf(restoredSteps, '920201', env.t1Name), 5);

      // Undo through the page: all three locks return to full remaining bounds.
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_revert_progress_button')),
      );
      await _waitCompleted(tester, other, 0);
      await _settle(tester, other);
      problem = other.plannerProblemForAccount(env.key)!;
      final afterUndo = <String, ({int min, int? max})>{
        for (final l in problem.request.locks)
          l.id: (min: l.min, max: l.max),
      };
      expect(afterUndo['lockA'], (min: 5, max: 5));
      expect(afterUndo['lockB'], (min: 5, max: 5));
      expect(afterUndo['lockAB'], (min: 0, max: 20));
      expect(other.activeCompletedRunsByLockId.values.every((v) => v == 0), isTrue);

      // Edit lockA -> 4/4 (and delete locks one by one) rebuilds request locks.
      await _editLockViaUi(
        tester,
        other,
        lockId: 'lockA',
        minRuns: '4',
        maxRuns: '4',
      );
      problem = other.plannerProblemForAccount(env.key)!;
      expect(problem.request.locks.singleWhere((l) => l.id == 'lockA').min, 4);
      expect(problem.request.locks.singleWhere((l) => l.id == 'lockA').max, 4);
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_lockA')),
      );
      await _settle(tester, other);
      expect(
        other
            .plannerProblemForAccount(env.key)!
            .request
            .locks
            .map((l) => l.id),
        unorderedEquals(<String>['lockB', 'lockAB']),
      );
      for (final lockId in <String>['lockAB', 'lockB']) {
        await _tapVisible(
          tester,
          find.byKey(Key('planner_lock_delete_$lockId')),
        );
        await _settle(tester, other);
      }
      expect(
        other.plannerProblemForAccount(env.key)!.request.locks,
        isEmpty,
      );
      expect(other.plannerProblemForAccount(env.key)!.userLocks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.501 lock edits and reused IDs attribute runs only by stable actual choice, preserve legacy rows for review',
    (tester) async {
      final env = await _buildJ0ThroughPage(tester, appleStock: 20);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final ctrl = env.ctrl;
      for (var i = 2; i < 10; i++) {
        await _tapVisible(
          tester,
          find.byKey(const Key('budget_increment_button')),
        );
        await _settle(tester, ctrl);
      }
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 10);
      final initial =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final stepA = initial.firstWhere(
        (s) => s.questId == '910101' && s.teamName == env.t2Name,
      );
      final stepB = initial.firstWhere(
        (s) => s.questId == '920201' && s.teamName == env.t1Name,
      );
      final stepAIndex = initial.indexOf(stepA);

      Future<void> removeLock(String id) async {
        await _tapVisible(
          tester,
          find.byKey(Key('planner_lock_delete_$id')),
        );
        await _settle(tester, ctrl);
      }

      Future<void> createLock(
        String id, {
        required List<String> choiceIds,
        String minRuns = '5',
        String maxRuns = '5',
        String label = '',
      }) async {
        await _createLockViaUi(
          tester,
          ctrl,
          lockId: id,
          minRuns: minRuns,
          maxRuns: maxRuns,
          choiceIds: choiceIds,
          label: label,
        );
      }

      Future<void> verifyOnlyBAndAdoptable({
        required String lockId,
        required String label,
      }) async {
        final problem =
            ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
        final spec = problem.userLocks.singleWhere(
          (l) => l.lockId == lockId,
        );
        expect(spec.choiceIds, <String>[stepB.choiceId]);
        expect(spec.minTotalRuns, 5);
        expect(spec.maxTotalRuns, 5);
        final compiled = problem.request.locks.single;
        expect(compiled.id, lockId);
        expect(compiled.choices, <String>[stepB.choiceId]);
        expect(compiled.min, 5);
        expect(compiled.max, 5);
        expect(ctrl.activeCompletedRunsByLockId[lockId], 0);
        final evaluation = ctrl.activeTab!.evaluation!;
        expect(
          evaluation.status,
          WorkspaceJobStatus.provenOptimal,
          reason: label,
        );
        final rows = evaluation.solverPayload!.stepBreakdowns;
        expect(_runsOf(rows, '920201', env.t1Name), 5, reason: label);
        final adopt = find.byKey(const Key('planner_adopt_button'));
        if (adopt.evaluate().isNotEmpty) {
          await _tapVisible(tester, adopt);
        }
        expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isTrue, reason: label);
        final planId = ctrl.activeTab!.key.instanceUuid;
        final history = env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        );
        expect(history, hasLength(1));
        expect(history.single.actualChoiceId, stepA.choiceId);
        expect(history.single.runsDelta, 2);
      }

      await createLock('lockA', choiceIds: <String>[stepA.choiceId]);
      await createLock('lockB', choiceIds: <String>[stepB.choiceId]);
      await _recordViaUi(
        tester,
        ctrl,
        stepIndex: stepAIndex,
        questName: stepA.questName,
        teamName: stepA.teamName,
        runs: 2,
        expectedCompleted: 2,
      );
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);
      expect(ctrl.activeCompletedRunsByLockId['lockB'], 0);

      // Edit A→B: old A execution cannot satisfy the edited B lock.
      await removeLock('lockB');
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_edit_lockA')),
      );
      await _enter(tester, 'planner_lock_label_field', 'B五次');
      for (final choiceId in <String>[
        stepA.choiceId,
        stepB.choiceId,
      ]) {
        final chip = find.byKey(Key('planner_lock_choice_$choiceId'));
        await tester.ensureVisible(chip);
        await tester.pump();
        await tester.tap(chip);
        await tester.pump();
      }
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await _settle(tester, ctrl);
      await verifyOnlyBAndAdoptable(lockId: 'lockA', label: 'edited A→B');

      // Delete and recreate with the same reusable display ID.
      await removeLock('lockA');
      await createLock('lockA', choiceIds: <String>[stepB.choiceId]);
      await verifyOnlyBAndAdoptable(lockId: 'lockA', label: 'reused old ID');

      // Fresh display ID is the control and must behave identically.
      await removeLock('lockA');
      await createLock('lockFresh', choiceIds: <String>[stepB.choiceId]);
      await verifyOnlyBAndAdoptable(lockId: 'lockFresh', label: 'fresh ID');
      await removeLock('lockFresh');

      // Partial overlap keeps only the intersection; metadata-only edit keeps
      // the exact same completed count.
      await createLock(
        'lockMix',
        choiceIds: <String>[stepA.choiceId, stepB.choiceId],
        minRuns: '0',
        maxRuns: '6',
        label: '混合',
      );
      expect(ctrl.activeCompletedRunsByLockId['lockMix'], 2);
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_edit_lockMix')),
      );
      await _enter(tester, 'planner_lock_min_field', '1');
      await _enter(tester, 'planner_lock_label_field', '改名不改范围');
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await _settle(tester, ctrl);
      var problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      var mix = problem.userLocks.single;
      expect(mix.label, '改名不改范围');
      expect(mix.choiceIds.toSet(), <String>{
        stepA.choiceId,
        stepB.choiceId,
      });
      expect(ctrl.activeCompletedRunsByLockId['lockMix'], 2);
      expect(problem.request.locks.single.max, 4);

      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_edit_lockMix')),
      );
      final aChip = find.byKey(Key('planner_lock_choice_${stepA.choiceId}'));
      await tester.ensureVisible(aChip);
      await tester.pump();
      await tester.tap(aChip);
      await tester.pump();
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await _settle(tester, ctrl);
      problem = ctrl.plannerProblemForAccount(ctrl.activeAccountKey!)!;
      mix = problem.userLocks.single;
      expect(mix.choiceIds, <String>[stepB.choiceId]);
      expect(ctrl.activeCompletedRunsByLockId['lockMix'], 0);

      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_edit_lockMix')),
      );
      await tester.tap(find.byKey(Key('planner_lock_choice_${stepA.choiceId}')));
      await tester.pump();
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_save_button')),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeCompletedRunsByLockId['lockMix'], 2);

      // Restart with the edited lock: attribution and history still match.
      final planId = ctrl.activeTab!.key.instanceUuid;
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      disposeEnv();
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.dir.path}/userdata/sheba.db',
        catalogTransport: _J0CatalogTransport(),
      );
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.workspaceController;
      await tester.runAsync(() async {
        other.refreshAccounts();
        if (other.tabs.isEmpty) {
          other.selectAccount(env.key);
        }
        other.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      });
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await _settle(tester, other);
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activeCompletedRunsByLockId['lockMix'], 2);
      expect(
        reopened.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );

      // A legacy row without actualChoiceId is retained but is not guessed
      // into any current lock; the page explicitly flags it for review.
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_lock_delete_lockMix')),
      );
      await _settle(tester, other);
      final bStep = other
          .activeTab!
          .evaluation!
          .solverPayload!
          .stepBreakdowns
          .firstWhere((s) => s.questId == '920201');
      await _createLockViaUi(
        tester,
        other,
        lockId: 'legacyLock',
        minRuns: '0',
        maxRuns: '10',
        choiceIds: <String>[bStep.choiceId],
        label: '待核对',
      );
      final legacyProblem =
          other.plannerProblemForAccount(env.key)!;
      expect(
        reopened.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'legacy_exec_1',
            runsDelta: 1,
            recordedAtUtc: DateTime.now().toUtc(),
            planRevision: legacyProblem.planRevision,
            actualChoiceId: '',
            applicableLockIds: const <String>['legacyLock'],
          ),
          requestContext: RequestContext(
            accountKey: env.key,
            requestId: 900501,
            planId: planId,
          ),
        ),
        isTrue,
      );
      expect(await tester.runAsync(() => other.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      disposeReopened();
      final legacyReopened = AppDependencies.createPortable(
        databasePath: '${env.dir.path}/userdata/sheba.db',
        catalogTransport: _J0CatalogTransport(),
      );
      addTearDown(legacyReopened.dispose);
      final reviewed = legacyReopened.workspaceController;
      await tester.runAsync(() async {
        reviewed.refreshAccounts();
        if (reviewed.tabs.isEmpty) {
          reviewed.selectAccount(env.key);
        }
        reviewed.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      });
      await tester.pumpWidget(ShebaApp(dependencies: legacyReopened));
      await _settle(tester, reviewed);
      expect(reviewed.activeCompletedRunsByLockId['legacyLock'], 0);
      expect(
        reviewed.activeUnreconciledExecutionEventIds,
        contains('legacy_exec_1'),
      );
      expect(
        legacyReopened.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(2),
      );
      await tester.pump();
      final reviewNotice = find.byKey(
        const Key('planner_lock_pending_review'),
      );
      expect(reviewNotice, findsOneWidget);
      expect(
        tester.widget<Text>(reviewNotice).data,
        contains('待核对'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
