// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic J0 catalog: two 40-AP quests, A drops X=6501 1/run, B drops
/// Y=6502 1/run. U=1001 has 100 bond left, V=1002 has 200; fixed 1003 is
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
          'dataVersion': '2026.p4307.cn',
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
  fail('P4.307 page evaluation did not settle');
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

void _writeJ0Raw(
  File file, {
  required String userId,
  required int serverTime,
  required int xStock,
}) {
  file.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': serverTime,
        'replaced': <String, Object?>{
          'userGame': <Object?>[
            <String, Object?>{
              'userId': userId,
              'name': 'FIXTURE',
              'lv': '70',
              'qp': '1000',
              'actMax': '40',
            },
          ],
          'userItem': <Object?>[
            for (final e in <String, int>{
              '6501': xStock,
              '6502': 0,
              '100': 2,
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

Future<
  ({
    AppDependencies deps,
    WorkspaceController ctrl,
    Directory dir,
    AccountKey accountKey,
    String t1Id,
    String t2Id,
    String t1Name,
    String t2Name,
    String rawPath,
    void Function() dispose,
  })
>
_bootJ0ThroughPages(
  WidgetTester tester, {
  required String userId,
  required String prefix,
}) async {
  tester.view.physicalSize = const Size(1700, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final deps = AppDependencies.createPortable(
    databasePath: '${dir.path}/userdata/sheba.db',
    catalogTransport: _J0CatalogTransport(),
  );
  var closed = false;
  void disposeOnce() {
    if (closed) return;
    closed = true;
    deps.dispose();
  }
  addTearDown(disposeOnce);
  final ctrl = deps.workspaceController;
  ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
  final rawPath = '${dir.path}/raw-j0.json';
  _writeJ0Raw(
    File(rawPath),
    userId: userId,
    serverTime: _epoch(2026, 12, 5),
    xStock: 0,
  );
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await tester.pumpAndSettle();
  await _importRawViaPage(tester, rawPath, coldAccountsButton: true);
  final accountKey = ctrl.activeAccountKey!;
  await _tapVisible(tester, find.byKey(const Key('nav_accounts')));
  final refresh = find.byKey(const Key('catalog_refresh_button'));
  if (refresh.evaluate().isNotEmpty) {
    await _tapVisible(tester, refresh);
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (ctrl.activeRosterCatalog != null) break;
    }
  }
  expect(ctrl.activeRosterCatalog, isNotNull);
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
  await _tapVisible(tester, find.byKey(Key('quest_template_920201_$t2Id')));
  await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
  if (find.byKey(const Key('create_plan_draft_button')).evaluate().isNotEmpty &&
      ctrl.activeTab?.planDraft == null) {
    await _tapVisible(tester, find.byKey(const Key('create_plan_draft_button')));
  }
  await _selectDropdown(tester, const Key('planner_mode_dropdown'), '素材优先');
  for (var i = 0; i < 2; i++) {
    final inc = find.byKey(const Key('budget_increment_button'));
    await tester.ensureVisible(inc);
    await tester.tap(inc);
    await tester.pump();
    await _settle(tester, ctrl);
  }
  await _settle(tester, ctrl);
  expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
  expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
  final t1Name = ctrl.activeBondTemplateState.templates
      .firstWhere((t) => t.templateId == t1Id)
      .name;
  final t2Name = ctrl.activeBondTemplateState.templates
      .firstWhere((t) => t.templateId == t2Id)
      .name;
  return (
    deps: deps,
    ctrl: ctrl,
    dir: dir,
    accountKey: accountKey,
    t1Id: t1Id,
    t2Id: t2Id,
    t1Name: t1Name,
    t2Name: t2Name,
    rawPath: rawPath,
    dispose: disposeOnce,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.307 J0 page flow: import raw export, demand, events, templates/permissions, budget, solve, adopt, switch B permission to T2 (J3), cold reopen same root',
    (tester) async {
      tester.view.physicalSize = const Size(1700, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('sheba_p4307_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final dbPath = '${dir.path}/userdata/sheba.db';
      final deps = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _J0CatalogTransport(),
      );
      final ctrl = deps.workspaceController;
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      final rawFile = File('${dir.path}/raw-j0.json');
      rawFile.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'cache': <String, Object?>{
            'serverTime': _epoch(2026, 12, 5),
            'replaced': <String, Object?>{
              'userGame': <Object?>[
                <String, Object?>{
                  'userId': '43071',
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
                  '100': 2,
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

      // 1. Cold start: accounts page -> import raw export -> preview -> commit.
      await _tapVisible(tester, find.byKey(const Key('open_accounts_button')));
      await _tapVisible(
        tester,
        find.byKey(const Key('import_export_file_button')),
      );
      await _enter(tester, 'import_file_path_field', rawFile.path);
      await _tapVisible(tester, find.byKey(const Key('import_parse_button')));
      expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
      await _tapVisible(tester, find.byKey(const Key('import_commit_button')));
      // Report/inventory page visible after import confirmation.
      expect(find.byKey(const Key('account_report_panel')), findsOneWidget);
      // Catalog refresh through the page button (external I/O only).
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

      // 2. Switch to workspace planning page.
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      expect(find.byKey(const Key('active_account_workspace')), findsOneWidget);

      // 3. Hard material targets X=2, Y=1 through the demand page.
      await _tapVisible(tester, find.byKey(const Key('nav_development')));
      expect(await _addManualHardDemand(tester, '6501', '2'), contains('2'));
      expect(await _addManualHardDemand(tester, '6502', '1'), contains('1'));

      // 4. Select both events through the events page.
      await _tapVisible(tester, find.byKey(const Key('nav_events')));
      for (final id in <String>['8001', '8002']) {
        final box = find.byKey(Key('event_checkbox_$id'));
        if (tester.widget<Checkbox>(box).value != true) {
          await _tapVisible(tester, box);
        }
      }
      final selectedEvents = ctrl.activeEventScopeState.selectedEventIds
          .map((e) => e.value)
          .toSet();
      expect(selectedEvents, containsAll(<String>['8001', '8002']));

      // 5. Templates through bond page: T1 fixed U, duplicate -> T2 fixed V,
      // approve, then B only T1 (J0). All clicks/inputs on real widgets.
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
      await _tapVisible(
        tester,
        find.byKey(const Key('bond_template_add_button')),
      );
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
      expect(t2Id, isNot(t1Id));
      // J0: B accepts only T1 (T2 unchecked).
      await _tapVisible(
        tester,
        find.byKey(Key('quest_template_920201_$t2Id')),
      );
      expect(
        ctrl.activeEventScopeState.approvedTemplatesByQuestId.values
            .any((list) => list.contains(t2Id) && list.length == 1),
        isFalse,
      );

      // 6. Workspace -> create draft -> mode materialFirst, stonesFirst=false,
      // switchLoss=0, budget 2 apples via page controls.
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
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
      expect(ctrl.activeTab!.planDraft!.mode, PlannerPreferenceMode.materialFirst);
      final payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(payload.hasPlan, isTrue);
      final j0Steps = payload.stepBreakdowns;
      final t1Name = ctrl.activeBondTemplateState.templates
          .firstWhere((t) => t.templateId == t1Id)
          .name;
      final t2Name = ctrl.activeBondTemplateState.templates
          .firstWhere((t) => t.templateId == t2Id)
          .name;
      String summary(List<dynamic> steps) => steps
          .map((s) => '${s.questId}/${s.teamName}/${s.runs}')
          .join(',');
      // ignore: avoid_print
      print('P4.307 J0 expected A/$t2Name x2, B/$t1Name x1; actual ${summary(j0Steps)}');
      int runsOf(List<dynamic> steps, String quest, String team) => steps
          .where((s) => s.questId == quest && s.teamName == team)
          .fold<int>(0, (a, s) => a + (s.runs as int));
      expect(runsOf(j0Steps, '910101', t2Name), 2);
      expect(runsOf(j0Steps, '920201', t1Name), 1);
      expect(payload.totalBond, 300);

      // Adopt through real button; adopted step badge becomes visible.
      await _tapVisible(tester, find.byKey(const Key('planner_adopt_button')));
      expect(find.byKey(const Key('planner_adopted_badge')), findsOneWidget);

      // 7. J3: only change B permission from only T1 to only T2 via bond page.
      await _tapVisible(tester, find.byKey(const Key('nav_bond')));
      await _tapVisible(tester, find.byKey(const Key('bond_tab_formation')));
      await _tapVisible(
        tester,
        find.byKey(Key('quest_template_920201_$t1Id')),
      );
      await _tapVisible(
        tester,
        find.byKey(Key('quest_template_920201_$t2Id')),
      );
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      final j3Payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(j3Payload.hasPlan, isTrue);
      final j3Steps = j3Payload.stepBreakdowns;
      // ignore: avoid_print
      print('P4.307 J3 expected A/$t1Name x1, A/$t2Name x1, B/$t2Name x1; actual ${summary(j3Steps)}');
      expect(runsOf(j3Steps, '910101', t1Name), 1);
      expect(runsOf(j3Steps, '910101', t2Name), 1);
      expect(runsOf(j3Steps, '920201', t2Name), 1);
      expect(runsOf(j3Steps, '920201', t1Name), 0);
      expect(j3Payload.totalBond, 300);

      // 8. Save, destroy app, reopen same portable root; permissions, targets,
      // active draft and J3 allocation remain (snapshot clock, no manual set).
      await _tapVisible(tester, find.byKey(const Key('save_draft_button')));
      await tester.pumpWidget(const SizedBox.shrink());
      deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _J0CatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final other = reopened.workspaceController;
      other.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await tester.pumpAndSettle();
      await _settle(tester, other);
      expect(other.activeTab!.planDraft!.budgetUnits, 2);
      expect(
        other.activeTab!.planDraft!.mode,
        PlannerPreferenceMode.materialFirst,
      );
      expect(
        other.activeEventScopeState.approvedTemplatesByQuestId[
            DecimalId('920201')],
        contains(t2Id),
      );
      expect(
        other.activeEventScopeState.approvedTemplatesByQuestId[
            DecimalId('920201')],
        isNot(contains(t1Id)),
      );
      final reopenedSteps =
          other.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(runsOf(reopenedSteps, '910101', t1Name), 1);
      expect(runsOf(reopenedSteps, '910101', t2Name), 1);
      expect(runsOf(reopenedSteps, '920201', t2Name), 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.406 J1 from J0: lowering only the apple cap to one clears adoption and refuses to reuse the three-run plan',
    (tester) async {
      final h = await _bootJ0ThroughPages(
        tester,
        userId: '44061',
        prefix: 'sheba_p4406_j1_',
      );
      final ctrl = h.ctrl;
      int runsOf(List<dynamic> steps, String quest, String team) => steps
          .where((s) => s.questId == quest && s.teamName == team)
          .fold<int>(0, (a, s) => a + (s.runs as int));
      final j0 = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(runsOf(j0.stepBreakdowns, '910101', h.t2Name), 2);
      expect(runsOf(j0.stepBreakdowns, '920201', h.t1Name), 1);
      await _tapVisible(tester, find.byKey(const Key('planner_adopt_button')));
      expect(find.byKey(const Key('planner_adopted_badge')), findsOneWidget);
      await _tapVisible(
        tester,
        find.byKey(const Key('budget_decrement_button')),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);
      final payload = ctrl.activeTab!.evaluation!.solverPayload;
      expect(payload?.hasPlan ?? false, isFalse);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      expect(find.byKey(const Key('planner_adopted_badge')), findsNothing);
      // ignore: avoid_print
      print('P4.406 J1 budget=1 hasPlan=${payload?.hasPlan ?? false} adopted=${ctrl.isTabAdopted(ctrl.activeTab!.key)}');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.406 J2 from J0: reimporting X+1 keeps the target, recomputes remaining to 1/1 and 80 AP; duplicate import changes nothing',
    (tester) async {
      final h = await _bootJ0ThroughPages(
        tester,
        userId: '44062',
        prefix: 'sheba_p4406_j2_',
      );
      final ctrl = h.ctrl;
      final originalSnapshot = ctrl.activeAccountSnapshot!.snapshotId;
      expect(ctrl.activeAccountSnapshots, hasLength(1));
      final newRaw = '${h.dir.path}/raw-j2-x1.json';
      _writeJ0Raw(
        File(newRaw),
        userId: '44062',
        serverTime: _epoch(2026, 12, 5) + 30,
        xStock: 1,
      );
      await _importRawViaPage(tester, newRaw, coldAccountsButton: false);
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      final newSnapshot = ctrl.activeAccountSnapshot!.snapshotId;
      expect(newSnapshot, isNot(originalSnapshot));
      expect(ctrl.activeAccountSnapshots, hasLength(2));
      await _tapVisible(tester, find.byKey(const Key('nav_development')));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_requested_6501')))
            .data,
        '2',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_remaining_6501')))
            .data,
        '1',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_requested_6502')))
            .data,
        '1',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_remaining_6502')))
            .data,
        '1',
      );
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      int runsOf(List<dynamic> steps, String quest, String team) => steps
          .where((s) => s.questId == quest && s.teamName == team)
          .fold<int>(0, (a, s) => a + (s.runs as int));
      final j2 = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(j2.hasPlan, isTrue);
      expect(runsOf(j2.stepBreakdowns, '910101', h.t2Name), 1);
      expect(runsOf(j2.stepBreakdowns, '920201', h.t1Name), 1);
      expect(j2.grossAppleAp, 40);
      expect(j2.totalBond, 200);
      // ignore: avoid_print
      print('P4.406 J2 newSnapshot=$newSnapshot runs=${j2.stepBreakdowns.map((s) => '${s.questId}/${s.teamName}/${s.runs}').join(',')} gross=${j2.grossAppleAp} bond=${j2.totalBond}');

      // Reimport the exact same export: no new snapshot, no double deduction.
      await _importRawViaPage(tester, newRaw, coldAccountsButton: false);
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      expect(ctrl.activeAccountSnapshot!.snapshotId, newSnapshot);
      expect(ctrl.activeAccountSnapshots, hasLength(2));
      await _tapVisible(tester, find.byKey(const Key('nav_development')));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_remaining_6501')))
            .data,
        '1',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_remaining_6502')))
            .data,
        '1',
      );
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      final dup = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(dup.hasPlan, isTrue);
      expect(runsOf(dup.stepBreakdowns, '910101', h.t2Name), 1);
      expect(runsOf(dup.stepBreakdowns, '920201', h.t1Name), 1);
      expect(dup.grossAppleAp, 40);
      expect(dup.totalBond, 200);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.406 J4 from original J0: unchecking B keeps Y hard demand, shows explicit conflict feedback and clears old adoption',
    (tester) async {
      final h = await _bootJ0ThroughPages(
        tester,
        userId: '44064',
        prefix: 'sheba_p4406_j4_',
      );
      final ctrl = h.ctrl;
      await _tapVisible(tester, find.byKey(const Key('planner_adopt_button')));
      expect(find.byKey(const Key('planner_adopted_badge')), findsOneWidget);
      await _tapVisible(tester, find.byKey(const Key('nav_events')));
      final bBox = find.byKey(const Key('event_checkbox_8002'));
      expect(tester.widget<Checkbox>(bBox).value, isTrue);
      await _tapVisible(tester, bBox);
      expect(tester.widget<Checkbox>(bBox).value, isFalse);
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.events.any(
        (e) => e.eventId == '8002' && e.selected,
      ), isFalse);
      expect(ctrl.activeTab!.planDraft!.targets.any(
        (t) => t.itemId == '6502' && t.requested == 1,
      ), isTrue);
      final choices =
          ctrl.plannerProblemForAccount(h.accountKey)?.request.choices ??
          const [];
      expect(choices.any((c) => c.quest == '920201'), isFalse);
      final payload = ctrl.activeTab!.evaluation!.solverPayload;
      expect(payload?.hasPlan ?? false, isFalse);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      expect(find.byKey(const Key('planner_adopted_badge')), findsNothing);
      expect(find.byKey(const Key('conflict_banner')), findsOneWidget);
      final pageText = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .join(' ');
      expect(
        pageText,
        anyOf(
          contains('素材乙'),
          contains('6502'),
          contains('缺少'),
          contains('无法'),
        ),
      );
      await _tapVisible(tester, find.byKey(const Key('nav_development')));
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_requested_6502')))
            .data,
        '1',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('material_demand_remaining_6502')))
            .data,
        '1',
      );
      // ignore: avoid_print
      print('P4.406 J4 choicesB=${choices.where((c) => c.quest == '920201').length} hasPlan=${payload?.hasPlan ?? false} adopted=${ctrl.isTabAdopted(ctrl.activeTab!.key)}');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.406 same-account dual drafts: edit A, switch B, edit A then switch B again; budgets/events stay isolated through save and cold reopen',
    (tester) async {
      final h = await _bootJ0ThroughPages(
        tester,
        userId: '44065',
        prefix: 'sheba_p4406_dual_',
      );
      final ctrl = h.ctrl;
      final tabA = ctrl.tabs.single;
      expect(tabA.planDraft!.budgetUnits, 2);
      expect(tabA.planDraft!.events.where((e) => e.selected).map((e) => e.eventId),
          unorderedEquals(<String>['8001', '8002']));
      await _tapVisible(
        tester,
        find.byKey(const Key('tab_add_or_duplicate_button')),
      );
      await _settle(tester, ctrl);
      final tabB = ctrl.activeTab!;
      expect(tabB.key, isNot(tabA.key));
      // Draft B: only event B and budget 1.
      await _tapVisible(tester, find.byKey(const Key('nav_events')));
      await _tapVisible(tester, find.byKey(const Key('event_checkbox_8001')));
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('event_checkbox_8001')))
            .value,
        isFalse,
      );
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      final decB = find.byKey(const Key('budget_decrement_button'));
      await tester.ensureVisible(decB);
      await tester.tap(decB);
      await tester.pump();
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.key, tabB.key);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);
      expect(
        ctrl.activeTab!.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId),
        <String>['8002'],
      );

      // Switch to A through its real tab chip; A still has both events/budget 2.
      await _tapVisible(
        tester,
        find.byKey(
          Key('workspace_tab_${tabA.key.instanceUuid}'),
        ),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.key, tabA.key);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
      expect(
        ctrl.activeTab!.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId),
        unorderedEquals(<String>['8001', '8002']),
      );
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);

      // Edit A's preference and immediately switch to B; B must not be
      // overwritten by A's still-running refresh, and A must retain its edit.
      await _tapVisible(
        tester,
        find.byKey(const Key('planner_mode_dropdown')),
      );
      await tester.tap(find.text('羁绊优先').last);
      await tester.pump();
      await _tapVisible(
        tester,
        find.byKey(
          Key('workspace_tab_${tabB.key.instanceUuid}'),
        ),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.key, tabB.key);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);
      expect(
        ctrl.activeTab!.planDraft!.mode,
        PlannerPreferenceMode.materialFirst,
      );
      expect(
        ctrl.activeTab!.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId),
        <String>['8002'],
      );
      final savedA = ctrl.tabs.firstWhere((t) => t.key == tabA.key);
      expect(savedA.planDraft!.budgetUnits, 2);
      expect(savedA.planDraft!.mode, PlannerPreferenceMode.bondFirst);
      expect(
        savedA.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId),
        unorderedEquals(<String>['8001', '8002']),
      );
      // Return to A and let its newer result settle on the page.
      await _tapVisible(
        tester,
        find.byKey(Key('workspace_tab_${tabA.key.instanceUuid}')),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.key, tabA.key);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
      expect(ctrl.activeTab!.planDraft!.mode, PlannerPreferenceMode.bondFirst);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
      await _tapVisible(tester, find.byKey(const Key('save_draft_button')));
      await _tapVisible(
        tester,
        find.byKey(Key('workspace_tab_${tabB.key.instanceUuid}')),
      );
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.key, tabB.key);
      await _tapVisible(tester, find.byKey(const Key('save_draft_button')));
      // ignore: avoid_print
      print('P4.406 dual before close A=${tabA.key.instanceUuid}:2:bondFirst:8001+8002 B=${tabB.key.instanceUuid}:1:materialFirst:8002');

      // Destroy and cold reopen the same portable root; both drafts survive.
      await tester.pumpWidget(const SizedBox.shrink());
      h.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${h.dir.path}/userdata/sheba.db',
        catalogTransport: _J0CatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final other = reopened.workspaceController;
      other.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await tester.pumpAndSettle();
      expect(other.tabs, hasLength(2));
      final draftSnaps = other.tabs
          .map(
            (t) => (
              budget: t.planDraft!.budgetUnits,
              mode: t.planDraft!.mode,
              selected: t.planDraft!.events
                  .where((e) => e.selected)
                  .map((e) => e.eventId)
                  .toList()
                ..sort(),
            ),
          )
          .toList();
      expect(draftSnaps, hasLength(2));
      final snapA = draftSnaps.firstWhere((d) => d.budget == 2);
      final snapB = draftSnaps.firstWhere((d) => d.budget == 1);
      expect(snapA.mode, PlannerPreferenceMode.bondFirst);
      expect(snapA.selected, unorderedEquals(<String>['8001', '8002']));
      expect(snapB.mode, PlannerPreferenceMode.materialFirst);
      expect(snapB.selected, <String>['8002']);
      await _settle(tester, other);
      // Select A on the restored real page and verify its own plan renders.
      await _tapVisible(
        tester,
        find.byKey(Key('workspace_tab_${tabA.key.instanceUuid}')),
      );
      await _settle(tester, other);
      expect(other.activeTab!.key, tabA.key);
      expect(other.activeTab!.planDraft!.budgetUnits, 2);
      expect(other.activeTab!.planDraft!.mode, PlannerPreferenceMode.bondFirst);
      expect(other.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
      // ignore: avoid_print
      print('P4.406 dual after cold reopen tabs=${draftSnaps.map((d) => '${d.budget}:${d.mode.code}:${d.selected.join("+")}').join(",")} activeBudget=${other.activeTab!.planDraft!.budgetUnits}');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
