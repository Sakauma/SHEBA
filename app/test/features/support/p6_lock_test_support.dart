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
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

/// Shared production-page driver for the P4.506/P4.507 long-term regression
/// suites. Only synthetic portable SQLite, production widgets and QuickJS are
/// used; legacy formats are injected only to establish the original state.

bool p6ClosingQuest = false;
bool p6BothDrops = false;
bool p6ThirdEvent = false;
int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic J0 catalog: two 40-AP quests, A drops X=6501 100/run, B drops
/// Y=6502 100/run. U=1001 has 100 bond left, V=1002 has 200; fixed 1003 is
/// full and contributes 0. Two approved templates differ only in fixed
/// backline bond contributor (U vs V).
final class P6CatalogTransport implements CatalogTransportPort {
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
      if (p6ThirdEvent)
        '8003': <String, Object?>{
          'id': 8003,
          'name': '活动C',
          'warIds': <Object?>[9103],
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
          if (p6ClosingQuest)
            <String, Object?>{
              'id': 910102,
              'warId': 9101,
              'type': 'free',
              'name': '提前关门的C关卡',
              'consume': 40,
              'bond': 100,
              'closedAt': _epoch(2026, 12, 10),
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
      if (p6ThirdEvent)
        '9103': <String, Object?>{
          'id': 9103,
          'quests': <Object?>[
            <String, Object?>{
              'id': 930301,
              'warId': 9103,
              'name': 'C关卡',
              'type': 'free',
              'consume': 40,
              'bond': 50,
            },
          ],
        },
    };
    final drops = <String, Object?>{
      '91010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 100, if (p6BothDrops) '6502': 100},
        'groups': <String, Object?>{'6501': 100, if (p6BothDrops) '6502': 100},
        'sampleRegion': 'CN',
      },
      if (p6ClosingQuest)
        '91010201': <String, Object?>{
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
      if (p6ThirdEvent)
        '93030101': <String, Object?>{
          'runs': 100,
          'items': <String, Object?>{'6501': 10},
          'groups': <String, Object?>{'6501': 10},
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
        '6501': <String, Object?>{
          'id': 6501,
          'name': '素材甲',
          'category': 'material',
        },
        '6502': <String, Object?>{
          'id': 6502,
          'name': '素材乙',
          'category': 'material',
        },
        '100': <String, Object?>{
          'id': 100,
          'name': '黄金果实',
          'category': 'special',
        },
        '101': <String, Object?>{
          'id': 101,
          'name': '白银果实',
          'category': 'special',
        },
        '102': <String, Object?>{
          'id': 102,
          'name': '赤铜果实',
          'category': 'special',
        },
        '104': <String, Object?>{
          'id': 104,
          'name': '青铜果实',
          'category': 'special',
        },
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        for (final id in <String>['8001', '8002', if (p6ThirdEvent) '8003'])
          id: <String, Object?>{
            'id': int.parse(id),
            'startTime': <String, Object?>{
              'cn': _epoch(2026, 12, id == '8002' ? 8 : id == '8003' ? 7 : 1),
            },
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

Future<void> p6Settle(WidgetTester tester, WorkspaceController ctrl) async {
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

Future<void> p6WaitCompleted(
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

Future<void> p6TapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> p6Enter(WidgetTester tester, String key, String text) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> p6SelectDropdown(
  WidgetTester tester,
  Key key,
  String optionText,
) async {
  await p6TapVisible(tester, find.byKey(key));
  await tester.tap(find.text(optionText).last);
  await tester.pumpAndSettle();
}

Future<String> p6AddManualHardDemand(
  WidgetTester tester,
  String itemId,
  String qty,
) async {
  await p6Enter(tester, 'material_manual_item_field', itemId);
  await p6Enter(tester, 'material_manual_qty_field', qty);
  final hard = find.byKey(const Key('material_manual_hard_checkbox'));
  if (tester.widget<Checkbox>(hard).value != true) {
    await tester.tap(hard);
    await tester.pump();
  }
  await p6TapVisible(
    tester,
    find.byKey(const Key('material_add_manual_button')),
  );
  return tester
      .widget<Text>(find.byKey(Key('material_demand_requested_$itemId')))
      .data!;
}

Future<void> p6RecordViaUi(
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
  await p6Enter(tester, 'planner_progress_runs_field', '$runs');
  await p6TapVisible(
    tester,
    find.byKey(const Key('planner_record_progress_button')),
  );
  await p6WaitCompleted(tester, ctrl, expectedCompleted);
  await p6Settle(tester, ctrl);
}

/// Builds the full J0 situation through real page controls.
Future<
  ({
    Directory dir,
    AppDependencies deps,
    WorkspaceController ctrl,
    AccountKey key,
    String t1Name,
    String t2Name,
    String rawPath,
  })
>
p6BuildJ0ThroughPage(WidgetTester tester, {required int appleStock}) async {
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
    catalogTransport: P6CatalogTransport(),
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

  await p6TapVisible(tester, find.byKey(const Key('open_accounts_button')));
  await p6TapVisible(tester, find.byKey(const Key('import_export_file_button')));
  await p6Enter(tester, 'import_file_path_field', rawFile.path);
  await p6TapVisible(tester, find.byKey(const Key('import_parse_button')));
  expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
  await p6TapVisible(tester, find.byKey(const Key('import_commit_button')));
  final key = ctrl.activeAccountKey!;
  ctrl.setEvaluationClock(() => p6ProbeNow);
  expect(find.byKey(const Key('account_report_panel')), findsOneWidget);
  await p6TapVisible(tester, find.byKey(const Key('nav_accounts')));
  final refresh = find.byKey(const Key('catalog_refresh_button'));
  if (refresh.evaluate().isNotEmpty) {
    await p6TapVisible(tester, refresh);
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (ctrl.activeRosterCatalog != null) break;
    }
  }
  expect(ctrl.activeRosterCatalog, isNotNull);

  await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
  expect(find.byKey(const Key('active_account_workspace')), findsOneWidget);
  await p6TapVisible(tester, find.byKey(const Key('nav_development')));
  expect(await p6AddManualHardDemand(tester, '6501', '2'), contains('2'));
  expect(await p6AddManualHardDemand(tester, '6502', '1'), contains('1'));
  await p6TapVisible(tester, find.byKey(const Key('nav_events')));
  for (final id in <String>['8001', '8002']) {
    final box = find.byKey(Key('event_checkbox_$id'));
    if (tester.widget<Checkbox>(box).value != true) {
      await p6TapVisible(tester, box);
    }
  }
  await p6TapVisible(tester, find.byKey(const Key('nav_bond')));
  await p6TapVisible(tester, find.byKey(const Key('bond_tab_formation')));
  await p6SelectDropdown(tester, const Key('bond_slot_role_0'), '指定自有');
  await p6SelectDropdown(tester, const Key('bond_slot_servant_0'), 'U计分从者 (C1)');
  for (var slot = 1; slot < 6; slot++) {
    await p6SelectDropdown(tester, Key('bond_slot_role_$slot'), '明确留空');
  }
  var template = ctrl.activeBondTemplateState.template;
  if (!template.approved) {
    await p6TapVisible(
      tester,
      find.byKey(const Key('bond_template_approved_chip')),
    );
  }
  final t1Id = ctrl.activeBondTemplateState.template.templateId;
  final t1Name = ctrl.activeBondTemplateState.template.name;
  await p6TapVisible(tester, find.byKey(const Key('bond_template_add_button')));
  await p6SelectDropdown(tester, const Key('bond_slot_servant_0'), 'V计分从者 (C1)');
  template = ctrl.activeBondTemplateState.template;
  if (!template.approved) {
    await p6TapVisible(
      tester,
      find.byKey(const Key('bond_template_approved_chip')),
    );
  }
  final t2Id = ctrl.activeBondTemplateState.template.templateId;
  final t2Name = ctrl.activeBondTemplateState.template.name;
  expect(t2Id, isNot(t1Id));
  await p6TapVisible(tester, find.byKey(Key('quest_template_920201_$t2Id')));
  await p6TapVisible(tester, find.byKey(const Key('nav_workspace')));
  if (find.byKey(const Key('create_plan_draft_button')).evaluate().isNotEmpty &&
      ctrl.activeTab?.planDraft == null) {
    await p6TapVisible(
      tester,
      find.byKey(const Key('create_plan_draft_button')),
    );
  }
  await p6SelectDropdown(tester, const Key('planner_mode_dropdown'), '素材优先');
  for (var i = 0; i < 2; i++) {
    final inc = find.byKey(const Key('budget_increment_button'));
    await tester.ensureVisible(inc);
    await tester.tap(inc);
    await tester.pump();
    await p6Settle(tester, ctrl);
  }
  await p6Settle(tester, ctrl);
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

int p6RunsOf(
  List<PlannerStepBreakdown> steps,
  String questId,
  String teamName,
) => steps
    .where((s) => s.questId == questId && s.teamName == teamName)
    .fold<int>(0, (sum, s) => sum + s.runs);

DateTime p6ProbeNow = DateTime.utc(2026, 12, 7, 23, 59, 40);

Future<void> p6SelectLockChoiceByVisibleGroup(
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

Future<void> p6CreateLockThroughVisibleGroup(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required String lockId,
  required String minRuns,
  required String maxRuns,
  required String label,
  required bool Function(String text) matchesGroup,
}) async {
  await p6Enter(tester, 'planner_lock_id_field', lockId);
  await p6Enter(tester, 'planner_lock_min_field', minRuns);
  await p6Enter(tester, 'planner_lock_max_field', maxRuns);
  await p6Enter(tester, 'planner_lock_label_field', label);
  await p6SelectLockChoiceByVisibleGroup(tester, matchesGroup);
  await p6TapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await p6Settle(tester, ctrl);
}

Future<void> p6ImportRawViaPage(
  WidgetTester tester,
  String rawPath, {
  required bool coldAccountsButton,
}) async {
  if (coldAccountsButton) {
    await p6TapVisible(tester, find.byKey(const Key('open_accounts_button')));
  } else {
    await p6TapVisible(tester, find.byKey(const Key('nav_accounts')));
  }
  await p6TapVisible(tester, find.byKey(const Key('import_export_file_button')));
  await p6Enter(tester, 'import_file_path_field', rawPath);
  await p6TapVisible(tester, find.byKey(const Key('import_parse_button')));
  expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
  await p6TapVisible(tester, find.byKey(const Key('import_commit_button')));
}

Future<({AppDependencies deps, WorkspaceController ctrl})> p6ReopenSameDb(
  WidgetTester tester,
  Directory dir,
  AccountKey key,
) async {
  final deps = AppDependencies.createPortable(
    databasePath: '${dir.path}/userdata/sheba.db',
    catalogTransport: P6CatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  ctrl.setEvaluationClock(() => p6ProbeNow);
  ctrl.refreshAccounts();
  if (ctrl.tabs.isEmpty) {
    ctrl.selectAccount(key);
  }
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await p6Settle(tester, ctrl);
  return (deps: deps, ctrl: ctrl);
}

const String p6EarlyRangeLabel = '2026-12-01 08:00–2026-12-08 08:00';
const String p6LateRangeLabel = '2026-12-08 08:00–2026-12-15 08:00';
