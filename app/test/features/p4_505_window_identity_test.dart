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
import 'package:sheba_optimizer/sheba_optimizer.dart';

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
            'startTime': <String, Object?>{'cn': _epoch(2026, 12, id=='8002'?8:1)},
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
Future<({Directory dir, AppDependencies deps, WorkspaceController ctrl, AccountKey key, String t1Name, String t2Name, String rawPath})>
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
  ctrl.setEvaluationClock(()=>_probeNow);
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
  return (
    dir: dir,
    deps: deps,
    ctrl: ctrl,
    key: key,
    t1Name: t1Name,
    t2Name: t2Name,
    rawPath: rawFile.path,
  );
}

int _runsOf(
  List<PlannerStepBreakdown> steps,
  String questId,
  String teamName,
) =>
    steps
        .where((s) => s.questId == questId && s.teamName == teamName)
        .fold<int>(0, (sum, s) => sum + s.runs);

DateTime _probeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);

Future<void> _selectLockChoiceByVisibleGroup(
  WidgetTester tester,
  bool Function(String text) matchesGroup,
) async {
  final editor = find.byKey(const Key('planner_run_lock_editor'));
  final headerText = find.descendant(
    of: editor,
    matching: find.byWidgetPredicate(
      (widget) => widget is Text && matchesGroup(widget.data ?? ''),
    ),
  );
  expect(
    headerText,
    findsOneWidget,
    reason: 'the player must identify exactly one legal group by its visible time/config text',
  );
  final headerButton = find
      .ancestor(of: headerText, matching: find.byType(OutlinedButton))
      .first;
  final groupColumn = find
      .ancestor(of: headerButton, matching: find.byType(Column))
      .first;
  final chip = find
      .descendant(of: groupColumn, matching: find.byType(FilterChip))
      .first;
  await tester.ensureVisible(chip);
  await tester.pump();
  await tester.tap(chip);
  await tester.pump();
}

Future<void> _createLockThroughVisibleGroup(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required String lockId,
  required String minRuns,
  required String maxRuns,
  required String label,
  required bool Function(String text) matchesGroup,
}) async {
  await _enter(tester, 'planner_lock_id_field', lockId);
  await _enter(tester, 'planner_lock_min_field', minRuns);
  await _enter(tester, 'planner_lock_max_field', maxRuns);
  await _enter(tester, 'planner_lock_label_field', label);
  await _selectLockChoiceByVisibleGroup(tester, matchesGroup);
  await _tapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await _settle(tester, ctrl);
}

Future<void> _importRawViaPage(
  WidgetTester tester,
  String rawPath, {
  required bool coldAccountsButton,
}) async {
  if (coldAccountsButton) {
    await _tapVisible(tester, find.byKey(const Key('open_accounts_button')));
  } else {
    await _tapVisible(tester, find.byKey(const Key('nav_accounts')));
  }
  await _tapVisible(tester, find.byKey(const Key('import_export_file_button')));
  await _enter(tester, 'import_file_path_field', rawPath);
  await _tapVisible(tester, find.byKey(const Key('import_parse_button')));
  expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
  await _tapVisible(tester, find.byKey(const Key('import_commit_button')));
}

Future<({AppDependencies deps, WorkspaceController ctrl})> _reopenSameDb(
  WidgetTester tester,
  Directory dir,
  AccountKey key,
) async {
  final deps = AppDependencies.createPortable(
    databasePath: '${dir.path}/userdata/sheba.db',
    catalogTransport: _J0CatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  ctrl.setEvaluationClock(() => _probeNow);
  ctrl.refreshAccounts();
  if (ctrl.tabs.isEmpty) {
    ctrl.selectAccount(key);
  }
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await _settle(tester, ctrl);
  return (deps: deps, ctrl: ctrl);
}

const String _earlyRangeLabel = '2026-12-01 08:00–2026-12-08 08:00';
const String _lateRangeLabel = '2026-12-08 08:00–2026-12-15 08:00';

Future<void> _runW1(
  WidgetTester tester,
  Duration beforeSpan,
  String spanLabel,
) async {
  final openUtc = DateTime.utc(2026, 12, 8);
  _probeNow = openUtc.subtract(beforeSpan);
  final env = await _buildJ0ThroughPage(tester, appleStock: 2);
  var disposed = false;
  void disposeEnv() {
    if (disposed) return;
    disposed = true;
    env.deps.dispose();
  }

  addTearDown(disposeEnv);
  final c = env.ctrl;
  final initial = c.plannerProblemForAccount(env.key)!;
  final t2Options = plannerLegalChoiceOptions(initial)
      .where(
        (o) =>
            o.questId == '910101' &&
            initial.choiceFormationById[o.choiceId]!.templateName ==
                env.t2Name,
      )
      .toList();
  expect(t2Options, hasLength(2));
  final early = t2Options.singleWhere(
    (o) => o.groupLabel.contains(_earlyRangeLabel),
  );
  final late = t2Options.singleWhere(
    (o) => o.groupLabel.contains(_lateRangeLabel),
  );
  expect(early.choiceId, isNot(late.choiceId));
  expect(early.groupLabel, contains('A关卡'));
  expect(early.groupLabel, contains(env.t2Name));
  expect(early.groupLabel, contains(_earlyRangeLabel));
  expect(late.groupLabel, contains(_lateRangeLabel));
  expect(early.groupLabel, isNot(contains('w_cn_')));
  expect(early.groupLabel, isNot(contains('w2_')));
  expect(
    initial.windowRangeById[early.windowId]!.label,
    '$_earlyRangeLabel (UTC+8)',
  );
  expect(
    initial.windowRangeById[late.windowId]!.label,
    '$_lateRangeLabel (UTC+8)',
  );
  expect(initial.windowRangeById[early.windowId]!.startUtc, DateTime.utc(2026, 12, 1));
  expect(initial.windowRangeById[early.windowId]!.endUtc, openUtc);
  expect(initial.windowRangeById[late.windowId]!.startUtc, openUtc);
  expect(initial.windowRangeById[late.windowId]!.endUtc, DateTime.utc(2026, 12, 15));

  // Select the early window using only visible time + configuration text.
  await _createLockThroughVisibleGroup(
    tester,
    c,
    lockId: 'earlyOnly',
    minRuns: '0',
    maxRuns: '0',
    label: '第一时段禁用',
    matchesGroup: (text) =>
        text.contains('A关卡') &&
        text.contains(env.t2Name) &&
        text.contains(_earlyRangeLabel),
  );
  final draftAfterLock = c.activeTab!.planDraft!;
  expect(draftAfterLock.userLocks, hasLength(1));
  expect(draftAfterLock.userLocks.single.choiceIds, <String>[early.choiceId]);
  final beforeProblem = c.plannerProblemForAccount(env.key)!;
  expect(beforeProblem.hardConstraintError, isNull);
  expect(beforeProblem.request.locks, hasLength(1));
  expect(beforeProblem.request.locks.single.choices, <String>[early.choiceId]);
  expect(beforeProblem.request.locks.single.min, 0);
  expect(beforeProblem.request.locks.single.max, 0);
  final beforePayload = c.activeTab!.evaluation!.solverPayload!;
  expect(beforePayload.hasPlan, isTrue);
  expect(beforePayload.totalBond, 300);
  expect(_runsOf(beforePayload.stepBreakdowns, '910101', env.t2Name), 2);
  expect(_runsOf(beforePayload.stepBreakdowns, '920201', env.t1Name), 1);
  expect(
    beforePayload.stepBreakdowns.any((s) => s.choiceId == early.choiceId),
    isFalse,
  );
  expect(
    beforePayload.stepBreakdowns.every(
      (s) => s.windowId == late.windowId && (s.windowLabel ?? '').contains(_lateRangeLabel),
    ),
    isTrue,
  );

  // Cross the opening moment and continue for a non-zero offset.
  final afterOpen = openUtc.add(const Duration(seconds: 7));
  _probeNow = afterOpen;
  await tester.pump(beforeSpan + const Duration(seconds: 2));
  await tester.pumpAndSettle();
  await _settle(tester, c);
  final afterProblem = c.plannerProblemForAccount(env.key)!;
  final afterEvaluation = c.activeTab!.evaluation!;
  final afterPayload = afterEvaluation.solverPayload!;
  expect(afterProblem.hardConstraintError, isNull);
  expect(afterEvaluation.status, WorkspaceJobStatus.provenOptimal);
  expect(afterPayload.hasPlan, isTrue);
  expect(afterPayload.canAdopt, isTrue);
  expect(afterPayload.totalBond, 300);
  expect(_runsOf(afterPayload.stepBreakdowns, '910101', env.t2Name), 2);
  expect(_runsOf(afterPayload.stepBreakdowns, '920201', env.t1Name), 1);
  expect(
    afterPayload.stepBreakdowns.any((s) => s.choiceId == early.choiceId),
    isFalse,
  );
  expect(
    afterPayload.stepBreakdowns.every(
      (s) => s.windowId == late.windowId && (s.windowLabel ?? '').contains(_lateRangeLabel),
    ),
    isTrue,
  );
  expect(afterProblem.request.windows.map((w) => w.id).toList(), <String>[late.windowId]);
  expect(
    afterProblem.request.locks.any((l) => l.id == 'earlyOnly'),
    isFalse,
  );
  expect(afterProblem.expiredUserLockIds, contains('earlyOnly'));
  // The expired lock remains intact in the user's draft/history; it was not
  // cleared, migrated to the late window or deleted on the user's behalf.
  final untouchedDraft = c.activeTab!.planDraft!.userLocks;
  expect(untouchedDraft.single.lockId, 'earlyOnly');
  expect(untouchedDraft.single.choiceIds, <String>[early.choiceId]);
  expect(
    afterProblem.userLocks.single.choiceIds,
    <String>[early.choiceId],
  );

  // Adopt and use the corrected 300 plan BEFORE any manual lock deletion.
  await _tapVisible(tester, find.byKey(const Key('planner_adopt_button')));
  expect(c.isTabAdopted(c.activeTab!.key), isTrue);
  // Passing a few more seconds must keep the same business binding.
  _probeNow = openUtc.add(const Duration(seconds: 13));
  c.handleAppResumed();
  await tester.pumpAndSettle();
  await _settle(tester, c);
  final laterProblem = c.plannerProblemForAccount(env.key)!;
  final laterPayload = c.activeTab!.evaluation!.solverPayload!;
  expect(laterProblem.expiredUserLockIds, contains('earlyOnly'));
  expect(laterProblem.request.windows.map((w) => w.id).toList(), <String>[late.windowId]);
  expect(laterPayload.totalBond, 300);
  expect(_runsOf(laterPayload.stepBreakdowns, '910101', env.t2Name), 2);
  expect(_runsOf(laterPayload.stepBreakdowns, '920201', env.t1Name), 1);
  // ignore: avoid_print
  print(
    'P4.505 W1[$spanLabel] before-delete requestLocks=${afterProblem.request.locks.map((l) => l.id).toList()} '
    'windows=${afterProblem.request.windows.map((w) => w.id).toList()} '
    'plan=${afterPayload.stepBreakdowns.map((s) => '${s.questId}/${s.teamName}/${s.runs}').join(',')} '
    'bond=${afterPayload.totalBond} adopted=${c.isTabAdopted(c.activeTab!.key)} '
    'retired=${afterProblem.expiredUserLockIds.toList()}',
  );

  // Deletion is only a control: it must not be what restores the 300 plan.
  await _tapVisible(tester, find.byKey(const Key('planner_lock_delete_earlyOnly')));
  await _settle(tester, c);
  final control = c.activeTab!.evaluation!.solverPayload!;
  expect(control.totalBond, 300);
  expect(_runsOf(control.stepBreakdowns, '910101', env.t2Name), 2);
  expect(c.activeTab!.planDraft!.userLocks, isEmpty);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  disposeEnv();
}

Future<void> _runW2(
  WidgetTester tester,
  Duration beforeSpan,
  String spanLabel, {
  required bool exerciseLifecycle,
}) async {
  final openUtc = DateTime.utc(2026, 12, 8);
  _probeNow = openUtc.subtract(beforeSpan);
  final env = await _buildJ0ThroughPage(tester, appleStock: 2);
  var disposed = false;
  void disposeEnv() {
    if (disposed) return;
    disposed = true;
    env.deps.dispose();
  }

  addTearDown(disposeEnv);
  final c = env.ctrl;
  final initial = c.plannerProblemForAccount(env.key)!;
  final bOption = plannerLegalChoiceOptions(initial)
      .singleWhere((o) => o.questId == '920201');
  expect(bOption.groupLabel, contains('B关卡'));
  expect(bOption.groupLabel, contains(_lateRangeLabel));
  expect(bOption.groupLabel, isNot(contains('w_cn_')));
  expect(bOption.groupLabel, isNot(contains('w2_')));
  final beforeWindowId = bOption.windowId;
  final beforeChoiceId = bOption.choiceId;
  expect(initial.windowRangeById[beforeWindowId]!.startUtc, openUtc);
  expect(initial.windowRangeById[beforeWindowId]!.endUtc, DateTime.utc(2026, 12, 15));
  await _createLockThroughVisibleGroup(
    tester,
    c,
    lockId: 'onlyB',
    minRuns: '1',
    maxRuns: '1',
    label: 'B活动一次',
    matchesGroup: (text) =>
        text.contains('B关卡') && text.contains(_lateRangeLabel),
  );
  final beforeProblem = c.plannerProblemForAccount(env.key)!;
  final beforeLock = beforeProblem.request.locks.single;
  expect(beforeLock.id, 'onlyB');
  expect(beforeLock.choices, <String>[beforeChoiceId]);
  expect(beforeLock.min, 1);
  expect(beforeLock.max, 1);
  final beforePayload = c.activeTab!.evaluation!.solverPayload!;
  expect(beforePayload.totalBond, 300);
  expect(_runsOf(beforePayload.stepBreakdowns, '920201', env.t1Name), 1);
  // ignore: avoid_print
  print(
    'P4.505 W2[$spanLabel] before window=$beforeWindowId choice=$beforeChoiceId '
    'locks=${beforeProblem.request.locks.map((l) => '${l.id}:${l.min}..${l.max}').toList()} '
    'bond=${beforePayload.totalBond}',
  );

  Future<void> verifyInherited(String stage) async {
    final problem = c.plannerProblemForAccount(env.key)!;
    expect(problem.hardConstraintError, isNull, reason: stage);
    expect(problem.request.windows.map((w) => w.id).toList(), <String>[beforeWindowId], reason: stage);
    final currentB = plannerLegalChoiceOptions(problem)
        .singleWhere((o) => o.questId == '920201');
    expect(currentB.windowId, beforeWindowId, reason: stage);
    expect(currentB.choiceId, beforeChoiceId, reason: stage);
    expect(currentB.groupLabel, contains(_lateRangeLabel), reason: stage);
    final lock = problem.request.locks.singleWhere((l) => l.id == 'onlyB');
    expect(lock.choices, <String>[beforeChoiceId], reason: stage);
    expect(lock.min, 1, reason: stage);
    expect(lock.max, 1, reason: stage);
    final evaluation = c.activeTab!.evaluation!;
    expect(evaluation.status, WorkspaceJobStatus.provenOptimal, reason: stage);
    final payload = evaluation.solverPayload!;
    expect(payload.hasPlan, isTrue, reason: stage);
    expect(payload.totalBond, 300, reason: stage);
    expect(payload.grossAppleAp, 80, reason: stage);
    expect(_runsOf(payload.stepBreakdowns, '920201', env.t1Name), 1, reason: stage);
    expect(_runsOf(payload.stepBreakdowns, '910101', env.t2Name), 2, reason: stage);
    expect(
      payload.stepBreakdowns.every((s) => s.windowId == beforeWindowId),
      isTrue,
      reason: stage,
    );
    // ignore: avoid_print
    print(
      'P4.505 W2[$spanLabel] $stage windows=${problem.request.windows.map((w) => w.id).toList()} '
      'lock=${lock.choices}..${lock.min}..${lock.max} '
      'plan=${payload.stepBreakdowns.map((s) => '${s.questId}/${s.teamName}/${s.runs}').join(',')} '
      'bond=${payload.totalBond}',
    );
  }

  // Exact opening instant: the pre-created lock must automatically apply to
  // the same business window and the plan remains adoptable.
  _probeNow = openUtc;
  await tester.pump(beforeSpan + const Duration(seconds: 2));
  await tester.pumpAndSettle();
  await _settle(tester, c);
  await verifyInherited('open-instant');
  expect(c.activeTab!.evaluation!.solverPayload!.canAdopt, isTrue);

  // Non-zero post-opening instant and a fresh replan both keep the binding.
  _probeNow = openUtc.add(const Duration(seconds: 37));
  await tester.runAsync(() => c.replanActiveTabFromLatestSnapshot());
  await tester.pumpAndSettle();
  await _settle(tester, c);
  await verifyInherited('open+37s-replan');

  if (exerciseLifecycle) {
    // Cross-boundary progress record → revert → duplicate re-import uses the
    // same stable choice/window binding and keeps the 300 plan intact.
    final steps = c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
    final bStep = steps.firstWhere((s) => s.questId == '920201');
    final bStepIndex = steps.indexOf(bStep);
    await _recordViaUi(
      tester,
      c,
      stepIndex: bStepIndex,
      questName: bStep.questName,
      teamName: bStep.teamName,
      runs: 1,
      expectedCompleted: 1,
    );
    expect(c.activeCompletedRunsByLockId['onlyB'], 1);
    final afterRecordProblem = c.plannerProblemForAccount(env.key)!;
    final afterRecordLock = afterRecordProblem.request.locks.singleWhere((l) => l.id == 'onlyB');
    expect(afterRecordLock.choices, <String>[beforeChoiceId]);
    expect(afterRecordLock.min, 0);
    expect(afterRecordLock.max, 0);
    await _tapVisible(tester, find.byKey(const Key('planner_revert_progress_button')));
    await _waitCompleted(tester, c, 0);
    await _settle(tester, c);
    expect(c.activeCompletedRunsByLockId['onlyB'], 0);
    final afterRevertProblem = c.plannerProblemForAccount(env.key)!;
    final afterRevertLock = afterRevertProblem.request.locks.singleWhere((l) => l.id == 'onlyB');
    expect(afterRevertLock.choices, <String>[beforeChoiceId]);
    expect(afterRevertLock.min, 1);
    expect(afterRevertLock.max, 1);
    final afterRevertPayload = c.activeTab!.evaluation!.solverPayload!;
    expect(afterRevertPayload.totalBond, 300);
    expect(_runsOf(afterRevertPayload.stepBreakdowns, '920201', env.t1Name), 1);

    // Re-importing the exact same raw export at the post-opening instant must
    // not duplicate progress, AP, rewards or drop the inherited lock.
    final snapshotCountBeforeReimport = c.activeAccountSnapshots.length;
    await _importRawViaPage(tester, env.rawPath, coldAccountsButton: false);
    await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
    await _settle(tester, c);
    await verifyInherited('duplicate-reimport');
    expect(c.activeAccountSnapshots.length, snapshotCountBeforeReimport);
    expect(c.activePlanCompletedRuns, 0);
    expect(c.activeCompletedRunsByLockId['onlyB'], 0);
    expect(c.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[beforeChoiceId]);

    // Cold reopen the same database at the post-opening clock: no controller
    // warm-up is needed; restored draft + lock still bind identically.
    final planId = c.activeTab!.key.instanceUuid;
    expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      disposeEnv();
    });
    final reopened = await _reopenSameDb(tester, env.dir, env.key);
    var reopenedDisposed = false;
    void disposeReopened() {
      if (reopenedDisposed) return;
      reopenedDisposed = true;
      reopened.deps.dispose();
    }

    addTearDown(disposeReopened);
    final other = reopened.ctrl;
    expect(other.activeTab!.key.instanceUuid, planId);
    final restoredDraftLock = other.activeTab!.planDraft!.userLocks.singleWhere((l) => l.lockId == 'onlyB');
    expect(restoredDraftLock.choiceIds, <String>[beforeChoiceId]);
    expect(restoredDraftLock.minTotalRuns, 1);
    expect(restoredDraftLock.maxTotalRuns, 1);
    final restoredProblem = other.plannerProblemForAccount(env.key)!;
    expect(restoredProblem.hardConstraintError, isNull);
    expect(restoredProblem.request.windows.map((w) => w.id).toList(), <String>[beforeWindowId]);
    final restoredLock = restoredProblem.request.locks.singleWhere((l) => l.id == 'onlyB');
    expect(restoredLock.choices, <String>[beforeChoiceId]);
    expect(restoredLock.min, 1);
    expect(restoredLock.max, 1);
    final restoredEvaluation = other.activeTab!.evaluation!;
    expect(restoredEvaluation.status, WorkspaceJobStatus.provenOptimal);
    final restoredPayload = restoredEvaluation.solverPayload!;
    expect(restoredPayload.canAdopt, isTrue);
    expect(restoredPayload.totalBond, 300);
    expect(restoredPayload.grossAppleAp, 80);
    expect(_runsOf(restoredPayload.stepBreakdowns, '920201', env.t1Name), 1);
    expect(_runsOf(restoredPayload.stepBreakdowns, '910101', env.t2Name), 2);
    // ignore: avoid_print
    print(
      'P4.505 W2[$spanLabel] cold-reopen planId=$planId '
      'windows=${restoredProblem.request.windows.map((w) => w.id).toList()} '
      'lock=${restoredLock.choices}..${restoredLock.min}..${restoredLock.max} '
      'bond=${restoredPayload.totalBond}',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    disposeReopened();
  } else {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    disposeEnv();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('P4.505 stable window identity uses versioned UTC business intervals', () {
    final start = DateTime.utc(2026, 12, 8);
    final end = DateTime.utc(2026, 12, 15);
    final id = PlannerWindowIdentity.stableId(
      region: Region.cn,
      startUtc: start,
      endUtc: end,
    );
    expect(id, isNot(contains('w_cn')));
    final parsed = PlannerWindowIdentity.parse(id)!;
    expect(parsed.region, Region.cn);
    expect(parsed.startUtc, start);
    expect(parsed.endUtc, end);
    expect(
      PlannerWindowIdentity.stableId(
        region: Region.cn,
        startUtc: start,
        endUtc: end,
      ),
      id,
    );
    expect(
      PlannerWindowIdentity.stableId(
        region: Region.cn,
        startUtc: start,
        endUtc: end.add(const Duration(seconds: 1)),
      ),
      isNot(id),
    );
    expect(
      PlannerWindowIdentity.parseLegacy('w_cn_2'),
      (region: Region.cn, number: 2),
    );
    expect(
      PlannerWindowIdentity.parseLegacy('w_jp_11'),
      (region: Region.jp, number: 11),
    );
    expect(PlannerWindowIdentity.parseLegacy(id), isNull);
    final label = PlannerWindowIdentity.formatServerRange(
      region: Region.cn,
      startUtc: start,
      endUtc: end,
    );
    expect(label, contains('2026-12-08 08:00'));
    expect(label, contains('2026-12-15 08:00'));
    expect(label, contains('(UTC+8)'));
    final choiceId = PlannerChoiceIdentity.stableId(
      windowId: id,
      eventId: '8002',
      questId: '920201',
      phase: 1,
      enemyVersion: 'default',
      templateId: 'tpl',
      templateRevision: 1,
      formationFingerprint: 'fp',
      teaBatchId: null,
      teaMultiplier: 1,
    );
    expect(PlannerChoiceIdentity.windowIdFromChoiceId(choiceId), id);
    expect(
      PlannerChoiceIdentity.withWindowId(choiceId, 'w_cn_1').split('|').skip(1).join('|'),
      choiceId.split('|').skip(1).join('|'),
    );
    expect(PlannerChoiceIdentity.withoutWindowToken(choiceId), isNot(contains('w:')));
    expect(PlannerWindowIdentity.labelForChoiceWindow(choiceId), label);
  });

  for (final span in const <Duration>[
    Duration(seconds: 20),
    Duration(hours: 2),
  ]) {
    final label = span.inHours > 0 ? '2h' : '20s';
    testWidgets(
      'P4.505 W1[$label]: expired early restriction never transfers, adopt 300 before deleting it',
      (tester) async {
        await _runW1(tester, span, label);
      },
    );
    testWidgets(
      'P4.505 W2[$label]: pre-created B lock inherits exact same business window across opening and later replan${label == '20s' ? ', record/revert/reimport and cold reopen' : ''}',
      (tester) async {
        await _runW2(
          tester,
          span,
          label,
          exerciseLifecycle: label == '20s',
        );
      },
    );
  }

  testWidgets(
    'P4.505 ambiguous legacy w_cn_N lock stays intact, blocks adoption and is fixed by visible-range reselection',
    (tester) async {
      _probeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await _buildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final t2Options = plannerLegalChoiceOptions(initial)
          .where(
            (o) =>
                o.questId == '910101' &&
                initial.choiceFormationById[o.choiceId]!.templateName ==
                    env.t2Name,
          )
          .toList();
      final early = t2Options.singleWhere((o) => o.groupLabel.contains(_earlyRangeLabel));
      final late = t2Options.singleWhere((o) => o.groupLabel.contains(_lateRangeLabel));
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        late.choiceId,
        'w_cn_1',
      );
      expect(legacyChoiceId, isNot(late.choiceId));
      await c.updateActivePlanDraft(
        (draft) => draft.copyWith(
          userLocks: <RunLockSpec>[
            RunLockSpec(
              lockId: 'legacyLock',
              choiceIds: <String>[legacyChoiceId],
              minTotalRuns: 1,
              maxTotalRuns: 1,
              label: '旧版时段锁',
            ),
          ],
        ),
      );
      await _settle(tester, c);
      final blocked = c.plannerProblemForAccount(env.key)!;
      expect(blocked.hardConstraintError, isNotNull);
      expect(
        blocked.hardConstraintError!.causeCode,
        'optimizer.lock_legacy_window_reselect_required',
      );
      expect(blocked.request.locks, isEmpty);
      expect(c.activeTab!.evaluation!.status, WorkspaceJobStatus.conflict);
      expect(c.activeTab!.evaluation!.solverPayload?.canAdopt ?? false, isFalse);
      expect(c.isTabAdopted(c.activeTab!.key), isFalse);
      expect(c.adoptActivePlan(), isFalse);
      expect(c.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[legacyChoiceId]);
      expect(blocked.userLocks.single.choiceIds, <String>[legacyChoiceId]);
      final banner = find.byKey(const Key('conflict_banner'));
      expect(banner, findsOneWidget);
      expect(
        tester
            .widgetList<Text>(find.descendant(of: banner, matching: find.byType(Text)))
            .map((t) => t.data ?? '')
            .join(' '),
        contains('重新选择'),
      );

      // Save and cold-reopen without touching the old data: it remains intact
      // and still blocks adoption until the user resolves it.
      final planId = c.activeTab!.key.instanceUuid;
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        disposeEnv();
      });
      final reopened = await _reopenSameDb(tester, env.dir, env.key);
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.deps.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.ctrl;
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[legacyChoiceId]);
      final stillBlocked = other.plannerProblemForAccount(env.key)!;
      expect(stillBlocked.hardConstraintError?.causeCode, 'optimizer.lock_legacy_window_reselect_required');
      expect(other.activeTab!.evaluation!.solverPayload?.canAdopt ?? false, isFalse);

      // Resolve through the real editor: remove the unusable old binding and
      // reselect the early range using only its visible time/config label.
      await _tapVisible(tester, find.byKey(const Key('planner_lock_edit_legacyLock')));
      final remove = find.descendant(
        of: find.byKey(const Key('planner_run_lock_editor')),
        matching: find.widgetWithText(TextButton, '移除'),
      );
      expect(remove, findsOneWidget);
      await _tapVisible(tester, remove);
      await _selectLockChoiceByVisibleGroup(
        tester,
        (text) =>
            text.contains('A关卡') &&
            text.contains(env.t2Name) &&
            text.contains(_earlyRangeLabel),
      );
      await _tapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
      await _settle(tester, other);
      final fixed = other.plannerProblemForAccount(env.key)!;
      expect(fixed.hardConstraintError, isNull);
      expect(fixed.request.locks.single.id, 'legacyLock');
      expect(fixed.request.locks.single.choices, <String>[early.choiceId]);
      expect(fixed.request.locks.single.min, 1);
      expect(fixed.request.locks.single.max, 1);
      final fixedPayload = other.activeTab!.evaluation!.solverPayload!;
      expect(other.activeTab!.evaluation!.status, WorkspaceJobStatus.provenOptimal);
      expect(fixedPayload.hasPlan, isTrue);
      expect(fixedPayload.totalBond, 300);
      expect(_runsOf(fixedPayload.stepBreakdowns, '910101', env.t2Name), 2);
      expect(_runsOf(fixedPayload.stepBreakdowns, '920201', env.t1Name), 1);
      expect(other.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[early.choiceId]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );

  testWidgets(
    'P4.505 uniquely attributable legacy w_cn_2 B lock auto-binds without weakening or rewriting old data',
    (tester) async {
      _probeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await _buildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(initial)
          .singleWhere((o) => o.questId == '920201');
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_2',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await _settle(tester, c);
      final problem = c.plannerProblemForAccount(env.key)!;
      expect(problem.hardConstraintError, isNull);
      expect(problem.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      final lock = problem.request.locks.singleWhere((l) => l.id == 'legacyB');
      expect(lock.choices, <String>[bOption.choiceId]);
      expect(lock.min, 1);
      expect(lock.max, 1);
      // The raw old draft binding is preserved for audit/rollback; the
      // effective runtime binding is the unique stable window choice.
      expect(c.activeTab!.planDraft!.userLocks.single.choiceIds, <String>[legacyChoiceId]);
      expect(problem.userLocks.single.choiceIds, <String>[bOption.choiceId]);
      final payload = c.activeTab!.evaluation!.solverPayload!;
      expect(c.activeTab!.evaluation!.status, WorkspaceJobStatus.provenOptimal);
      expect(payload.totalBond, 300);
      expect(_runsOf(payload.stepBreakdowns, '920201', env.t1Name), 1);
      expect(_runsOf(payload.stepBreakdowns, '910101', env.t2Name), 2);
      // Move past the opening instant; the proven unique binding survives.
      _probeNow = DateTime.utc(2026, 12, 8).add(const Duration(seconds: 11));
      c.handleAppResumed();
      await tester.pump();
      await _settle(tester, c);
      final after = c.plannerProblemForAccount(env.key)!;
      expect(after.hardConstraintError, isNull);
      expect(after.request.locks.single.choices, <String>[bOption.choiceId]);
      final afterPayload = c.activeTab!.evaluation!.solverPayload!;
      expect(afterPayload.totalBond, 300);
      expect(_runsOf(afterPayload.stepBreakdowns, '920201', env.t1Name), 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeEnv();
    },
  );

  testWidgets(
    'P4.505 legacy execution ledger rows follow proven window alias without losing history',
    (tester) async {
      _probeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);
      final env = await _buildJ0ThroughPage(tester, appleStock: 2);
      var envDisposed = false;
      void disposeEnv() {
        if (envDisposed) return;
        envDisposed = true;
        env.deps.dispose();
      }

      addTearDown(disposeEnv);
      final c = env.ctrl;
      final initial = c.plannerProblemForAccount(env.key)!;
      final bOption = plannerLegalChoiceOptions(initial)
          .singleWhere((o) => o.questId == '920201');
      final legacyChoiceId = PlannerChoiceIdentity.withWindowId(
        bOption.choiceId,
        'w_cn_2',
      );
      await tester.runAsync(() async {
        await c.updateActivePlanDraft(
          (draft) => draft.copyWith(
            userLocks: <RunLockSpec>[
              RunLockSpec(
                lockId: 'legacyB',
                choiceIds: <String>[legacyChoiceId],
                minTotalRuns: 1,
                maxTotalRuns: 1,
                label: '旧版B锁',
              ),
            ],
          ),
        );
      });
      await _settle(tester, c);
      final planId = c.activeTab!.key.instanceUuid;
      final problem = c.plannerProblemForAccount(env.key)!;
      expect(
        env.deps.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: env.key,
            planId: planId,
            stepId: 'step_0',
            eventId: 'legacy_window_alias_exec_1',
            runsDelta: 1,
            recordedAtUtc: _probeNow,
            planRevision: problem.planRevision,
            actualChoiceId: legacyChoiceId,
            applicableLockIds: const <String>['legacyB'],
          ),
          requestContext: RequestContext(
            accountKey: env.key,
            requestId: 900505,
            planId: planId,
          ),
        ),
        isTrue,
      );
      expect(await tester.runAsync(() => c.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        disposeEnv();
      });
      final reopened = await _reopenSameDb(tester, env.dir, env.key);
      var reopenedDisposed = false;
      void disposeReopened() {
        if (reopenedDisposed) return;
        reopenedDisposed = true;
        reopened.deps.dispose();
      }

      addTearDown(disposeReopened);
      final other = reopened.ctrl;
      expect(other.activeTab!.key.instanceUuid, planId);
      final restored = other.plannerProblemForAccount(env.key)!;
      expect(restored.legacyChoiceIdAliases[legacyChoiceId], bOption.choiceId);
      expect(other.activeCompletedRunsByLockId['legacyB'], 1);
      final lock = restored.request.locks.singleWhere((l) => l.id == 'legacyB');
      expect(lock.choices, <String>[bOption.choiceId]);
      expect(lock.min, 0);
      expect(lock.max, 0);
      expect(
        reopened.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: planId,
        ),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      disposeReopened();
    },
  );
}
