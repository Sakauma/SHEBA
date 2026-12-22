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

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Extended synthetic catalog: fixed full-bond servant 1003, adjustable
/// backline candidates U=1001/V=1002 (100 remaining each) and W=1004
/// (300 remaining, COST 50: excluded at cap 44, admitted at cap 80).
/// Two CEs with distinct instances 5001 (MLB) and 5002 (non-MLB).
final class _BacklineCatalogTransport implements CatalogTransportPort {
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
        for (final entry in <int, (String, int)>{
          1001: ('U计分从者', 1),
          1002: ('V计分从者', 1),
          1003: ('固定锚点', 1),
          1004: ('W高分候选', 50),
        }.entries)
          <String, Object?>{
            'id': entry.key,
            'collectionNo': entry.key,
            'name': entry.value.$1,
            'classId': 1,
            'rarity': 5,
            'cost': entry.value.$2,
            'regions': <String>['CN', 'JP'],
            'bondGrowth': curve,
          },
      ]),
      'craft_essences.json': jsonEncode(<Object?>[
        <String, Object?>{
          'id': 5001,
          'collectionNo': 501,
          'name': '固定礼装A',
          'rarity': 5,
          'cost': 1,
          'regions': <String>['CN', 'JP'],
        },
        <String, Object?>{
          'id': 5002,
          'collectionNo': 502,
          'name': '固定礼装B',
          'rarity': 5,
          'cost': 1,
          'regions': <String>['CN', 'JP'],
        },
      ]),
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
          'timestamp': 1796000700,
          'dataVersion': '2026.p4406.cn',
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

Future<void> _settle(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 700; i++) {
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
  fail('P4.406 backline page evaluation did not settle');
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

Future<void> _bondScrollToTop(WidgetTester tester) async {
  final list = find.byKey(const Key('bond_formation_view'));
  if (list.evaluate().isEmpty) return;
  for (var i = 0; i < 3; i++) {
    await tester.drag(list, const Offset(0, 900));
    await tester.pumpAndSettle();
  }
}

Future<String> _addHardDemand(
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

Future<void> _createLock(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required String lockId,
  required String minRuns,
  required String maxRuns,
  required List<String> choiceIds,
}) async {
  await _enter(tester, 'planner_lock_id_field', lockId);
  await _enter(tester, 'planner_lock_min_field', minRuns);
  await _enter(tester, 'planner_lock_max_field', maxRuns);
  await _enter(tester, 'planner_lock_label_field', lockId);
  for (final choiceId in choiceIds) {
    final chip = find.byKey(Key('planner_lock_choice_$choiceId'));
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }
  await _tapVisible(tester, find.byKey(const Key('planner_lock_save_button')));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 500)),
  );
  await tester.pump();
  await _settle(tester, ctrl);
}

Future<void> _recordProgress(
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
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (ctrl.activePlanCompletedRuns == expectedCompleted) break;
  }
  await _settle(tester, ctrl);
}

String _writeExtendedRaw(
  String dir,
  String name, {
  required String userId,
  required int xStock,
  int serverTimeOffset = 0,
}) {
  final file = File('$dir/$name');
  file.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epoch(2026, 12, 5) + serverTimeOffset,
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
            for (final e in <String, ({int id, int limit, int lv})>{
              '1001': (id: 601001, limit: 4, lv: 90),
              '1002': (id: 601002, limit: 4, lv: 90),
              '1003': (id: 601003, limit: 4, lv: 90),
              '1004': (id: 601004, limit: 4, lv: 90),
              '5001': (id: 605001, limit: 4, lv: 100),
              '5002': (id: 605002, limit: 0, lv: 100),
            }.entries)
              <String, Object?>{
                'id': '${e.value.id}',
                'svtId': e.key,
                'status': '0',
                'lv': '${e.value.lv}',
                'limitCount': '${e.value.limit}',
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
              'friendship': '5900',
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
            <String, Object?>{
              'svtId': '1004',
              'status': '2',
              'friendship': '5700',
              'friendshipRank': '9',
              'friendshipExceedCount': '0',
            },
          ],
        },
        'updated': <String, Object?>{},
        'deleted': <String, Object?>{},
      },
    }),
  );
  return file.path;
}

int _runsOf(List<PlannerStepBreakdown> steps, {String? servantId}) => steps
    .where(
      (s) => servantId == null ||
          s.formation?.slots.any((slot) => slot.servantId == servantId) == true,
    )
    .fold<int>(0, (a, s) => a + s.runs);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.406 backline/CE page chain: Cost admits W and raises bond 200->300; lock cap changes solution; page progress dedupes; new snapshot replans; cold reopen keeps locks, CE instances, allocation and revision',
    (tester) async {
      tester.view.physicalSize = const Size(1700, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('sheba_p4406_backline_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final dbPath = '${dir.path}/userdata/sheba.db';
      var deps = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _BacklineCatalogTransport(),
      );
      var closed = false;
      addTearDown(() {
        if (!closed) {
          closed = true;
          deps.dispose();
        }
      });
      var ctrl = deps.workspaceController;
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      final rawPath = _writeExtendedRaw(dir.path, 'raw.json', userId: '44066', xStock: 0);
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Cold import via page, reload catalog via page.
      await _tapVisible(tester, find.byKey(const Key('open_accounts_button')));
      await _tapVisible(tester, find.byKey(const Key('import_export_file_button')));
      await _enter(tester, 'import_file_path_field', rawPath);
      await _tapVisible(tester, find.byKey(const Key('import_parse_button')));
      expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
      await _tapVisible(tester, find.byKey(const Key('import_commit_button')));
      final accountKey = ctrl.activeAccountKey!;
      await _tapVisible(tester, find.byKey(const Key('nav_accounts')));
      await _tapVisible(tester, find.byKey(const Key('catalog_refresh_button')));
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (ctrl.activeRosterCatalog != null) break;
      }
      expect(ctrl.activeRosterCatalog, isNotNull);

      // Demand, events, template via pages.
      await _tapVisible(tester, find.byKey(const Key('nav_development')));
      expect(await _addHardDemand(tester, '6501', '2'), contains('2'));
      expect(await _addHardDemand(tester, '6502', '1'), contains('1'));
      await _tapVisible(tester, find.byKey(const Key('nav_events')));
      for (final id in <String>['8001', '8002']) {
        final box = find.byKey(Key('event_checkbox_$id'));
        if (tester.widget<Checkbox>(box).value != true) {
          await _tapVisible(tester, box);
        }
      }
      await _tapVisible(tester, find.byKey(const Key('nav_bond')));
      await _tapVisible(tester, find.byKey(const Key('bond_tab_formation')));
      await _selectDropdown(tester, const Key('bond_slot_role_0'), '指定自有');
      await _selectDropdown(
        tester,
        const Key('bond_slot_servant_0'),
        '固定锚点 (C1)',
      );
      final anchorChip = find.byKey(const Key('bond_slot_anchor_0'));
      if (tester.widget<FilterChip>(anchorChip).selected != true) {
        await _tapVisible(tester, anchorChip);
      }
      await _selectDropdown(
        tester,
        const Key('bond_slot_ce_0'),
        '固定礼装A (1满/0未)',
      );
      final mlbChip = find.byKey(const Key('bond_slot_ce_mlb_0'));
      if (tester.widget<FilterChip>(mlbChip).selected != true) {
        await _tapVisible(tester, mlbChip);
      }
      await _selectDropdown(
        tester,
        const Key('bond_slot_role_3'),
        '可调羁绊位',
      );
      await _selectDropdown(
        tester,
        const Key('bond_slot_ce_3'),
        '固定礼装B (0满/1未)',
      );
      for (var slot = 1; slot < 6; slot++) {
        if (slot == 3) continue;
        await _selectDropdown(
          tester,
          Key('bond_slot_role_$slot'),
          '明确留空',
        );
      }
      await _bondScrollToTop(tester);
      await _tapVisible(tester, find.byKey(const Key('bond_cost_cap_44')));
      final tpl = ctrl.activeBondTemplateState.template;
      if (!tpl.approved) {
        await _tapVisible(
          tester,
          find.byKey(const Key('bond_template_approved_chip')),
        );
      }
      final tplId = ctrl.activeBondTemplateState.template.templateId;
      // Ensure the template is approved for both quests through page chips.
      for (final quest in <String>['910101', '920201']) {
        final chip = find.byKey(Key('quest_template_${quest}_$tplId'));
        if (chip.evaluate().isEmpty) continue;
        await tester.ensureVisible(chip);
        await tester.pump();
        if (tester.widget<FilterChip>(chip).selected != true) {
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }
      }

      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      if (find.byKey(const Key('create_plan_draft_button')).evaluate().isNotEmpty &&
          ctrl.activeTab?.planDraft == null) {
        await _tapVisible(tester, find.byKey(const Key('create_plan_draft_button')));
      }
      await _selectDropdown(tester, const Key('planner_mode_dropdown'), '素材优先');
      for (var i = 0; i < 2; i++) {
        await _tapVisible(tester, find.byKey(const Key('budget_increment_button')));
        await _settle(tester, ctrl);
      }
      await _settle(tester, ctrl);
      final cap44Payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(cap44Payload.hasPlan, isTrue);
      final steps44 = cap44Payload.stepBreakdowns;
      expect(cap44Payload.totalBond, 200);
      expect(_runsOf(steps44, servantId: '1004'), 0);
      expect(_runsOf(steps44, servantId: '1001'), greaterThan(0));
      expect(_runsOf(steps44, servantId: '1002'), greaterThan(0));
      for (final step in steps44) {
        final slots = step.formation!.slots;
        final fixed = slots.singleWhere((s) => s.roleCode == 'fixed_owned');
        expect(fixed.servantId, '1003');
        expect(fixed.ceId, '5001');
        expect(fixed.ceIsMlb, isTrue);
        final adjustable = slots.singleWhere((s) => s.roleCode == 'adjustable_bond');
        expect(adjustable.ceId, '5002');
        expect(adjustable.ceIsMlb, isFalse);
        expect(adjustable.servantId, anyOf('1001', '1002'));
      }
      // ignore: avoid_print
      print('P4.406 backline cap44 bond=${cap44Payload.totalBond} runs=${steps44.map((s) => '${s.questId}/${s.formation!.slots.singleWhere((x) => x.roleCode == "adjustable_bond").servantId}/${s.runs}').join(",")}');

      // Change only Cost cap 44 -> 80 via bond page: W becomes legal and bond rises.
      await _tapVisible(tester, find.byKey(const Key('nav_bond')));
      await _tapVisible(tester, find.byKey(const Key('bond_tab_formation')));
      await _bondScrollToTop(tester);
      await _tapVisible(tester, find.byKey(const Key('bond_cost_cap_80')));
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      final cap80Payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(cap80Payload.hasPlan, isTrue);
      expect(cap80Payload.totalBond, 300);
      final steps80 = cap80Payload.stepBreakdowns;
      final wChoices = steps80
          .where(
            (s) => s.formation?.slots.any((slot) => slot.servantId == '1004') ==
                true,
          )
          .map((s) => s.choiceId)
          .toSet()
          .toList();
      final wRunsBefore = _runsOf(steps80, servantId: '1004');
      expect(wRunsBefore, greaterThan(1));
      for (final step in steps80) {
        final slots = step.formation!.slots;
        expect(
          slots.singleWhere((s) => s.roleCode == 'fixed_owned').ceId,
          '5001',
        );
        expect(
          slots.singleWhere((s) => s.roleCode == 'adjustable_bond').ceId,
          '5002',
        );
      }
      // ignore: avoid_print
      print('P4.406 backline cap80 bond=${cap80Payload.totalBond} Wruns=$wRunsBefore');

      // Lock W to max once through page UI: it actually changes the solution.
      await _createLock(
        tester,
        ctrl,
        lockId: 'capW1',
        minRuns: '0',
        maxRuns: '1',
        choiceIds: wChoices,
      );
      expect(
        ctrl
            .plannerProblemForAccount(accountKey)!
            .request
            .locks
            .singleWhere((l) => l.id == 'capW1')
            .choices,
        unorderedEquals(wChoices),
      );
      final lockedPayload = ctrl.activeTab!.evaluation!.solverPayload!;
      final lockedSteps = lockedPayload.stepBreakdowns;
      final wRunsLocked = _runsOf(lockedSteps, servantId: '1004');
      expect(wRunsLocked, 1);
      expect(wRunsLocked, lessThan(wRunsBefore));
      expect(lockedPayload.totalBond, 300);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);

      // Page record 1 run of W: lock balance decreases, plan changes; retry
      // with the same operation id is idempotent and does not double deduct.
      final wStep = lockedSteps.firstWhere(
        (s) => _runsOf(<PlannerStepBreakdown>[s], servantId: '1004') == 1,
      );
      await _recordProgress(
        tester,
        ctrl,
        stepIndex: wStep.stepIndex,
        questName: wStep.questName,
        teamName: wStep.teamName,
        runs: 1,
        expectedCompleted: 1,
      );
      final events = deps.accountStore!.listExecutions(
        accountKey: accountKey,
        planId: ctrl.activeTab!.key.instanceUuid,
      );
      expect(events, hasLength(1));
      expect(ctrl.activeCompletedRunsByLockId['capW1'], 1);
      final afterProgressProblem = ctrl.plannerProblemForAccount(accountKey)!;
      final capWLock = afterProgressProblem.request.locks.singleWhere((l) => l.id == 'capW1');
      expect(capWLock.max, 0);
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
        deps.accountStore!.listExecutions(
          accountKey: accountKey,
          planId: ctrl.activeTab!.key.instanceUuid,
        ),
        hasLength(1),
      );
      final afterProgressSteps =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(afterProgressSteps, servantId: '1004'), 0);
      for (final step in afterProgressSteps) {
        expect(
          step.formation!.slots.singleWhere((s) => s.roleCode == 'fixed_owned').ceId,
          '5001',
        );
        expect(
          step.formation!.slots.singleWhere((s) => s.roleCode == 'adjustable_bond').ceId,
          '5002',
        );
      }

      // New snapshot X+1 through page: replan, lock balance/progress retained.
      final newRaw = _writeExtendedRaw(
        dir.path,
        'raw-x1.json',
        userId: '44066',
        xStock: 1,
        serverTimeOffset: 30,
      );
      final snapBefore = ctrl.activeAccountSnapshot!.snapshotId;
      await _tapVisible(tester, find.byKey(const Key('nav_accounts')));
      await _tapVisible(tester, find.byKey(const Key('import_export_file_button')));
      await _enter(tester, 'import_file_path_field', newRaw);
      await _tapVisible(tester, find.byKey(const Key('import_parse_button')));
      await _tapVisible(tester, find.byKey(const Key('import_commit_button')));
      await _tapVisible(tester, find.byKey(const Key('nav_workspace')));
      await _settle(tester, ctrl);
      expect(ctrl.activeAccountSnapshot!.snapshotId, isNot(snapBefore));
      expect(ctrl.activeCompletedRunsByLockId['capW1'], 1);
      final afterImportProblem = ctrl.plannerProblemForAccount(accountKey)!;
      expect(
        afterImportProblem.request.locks.singleWhere((l) => l.id == 'capW1').max,
        0,
      );
      expect(
        deps.accountStore!.listExecutions(
          accountKey: accountKey,
          planId: ctrl.activeTab!.key.instanceUuid,
        ),
        hasLength(1),
      );
      final revisionBefore = ctrl
          .plannerProblemForAccount(accountKey)!
          .planRevision;
      expect(revisionBefore, greaterThanOrEqualTo(1));
      final persistedEventRevision =
          deps.accountStore!.listExecutions(
            accountKey: accountKey,
            planId: ctrl.activeTab!.key.instanceUuid,
          ).single.planRevision;
      final savedSteps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(savedSteps, servantId: '1004'), 0);
      final savedAllocations = savedSteps
          .map((s) => '${s.questId}/${s.formation!.slots.singleWhere((x) => x.roleCode == "adjustable_bond").servantId}/${s.runs}')
          .join(',');
      await _tapVisible(tester, find.byKey(const Key('save_draft_button')));

      // Destroy and cold reopen same root; verify locks, CE instances,
      // allocation, revision, progress and no duplicate execution.
      await tester.pumpWidget(const SizedBox.shrink());
      closed = true;
      deps.dispose();
      deps = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _BacklineCatalogTransport(),
      );
      closed = false;
      ctrl = deps.workspaceController;
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.activePlanCompletedRuns, 1);
      expect(ctrl.activeCompletedRunsByLockId['capW1'], 1);
      expect(
        deps.accountStore!.listExecutions(
          accountKey: accountKey,
          planId: ctrl.activeTab!.key.instanceUuid,
        ),
        hasLength(1),
      );
      final reopenedProblem = ctrl.plannerProblemForAccount(accountKey)!;
      expect(
        ctrl.activeTab!.evaluation!.solverPayload!.solverPlanRevision,
        reopenedProblem.planRevision,
      );
      expect(
        deps.accountStore!.listExecutions(
          accountKey: accountKey,
          planId: ctrl.activeTab!.key.instanceUuid,
        ).single.planRevision,
        persistedEventRevision,
      );
      expect(
        reopenedProblem.request.locks.singleWhere((l) => l.id == 'capW1').max,
        0,
      );
      final reopenSteps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      expect(_runsOf(reopenSteps, servantId: '1004'), 0);
      expect(
        reopenSteps
            .map((s) => '${s.questId}/${s.formation!.slots.singleWhere((x) => x.roleCode == "adjustable_bond").servantId}/${s.runs}')
            .join(','),
        savedAllocations,
      );
      for (final step in reopenSteps) {
        final slots = step.formation!.slots;
        final fixed = slots.singleWhere((s) => s.roleCode == 'fixed_owned');
        expect(fixed.servantId, '1003');
        expect(fixed.ceId, '5001');
        expect(fixed.ceIsMlb, isTrue);
        expect(
          slots.singleWhere((s) => s.roleCode == 'adjustable_bond').ceId,
          '5002',
        );
      }
      final templateAfter = ctrl.activeBondTemplateState.template;
      expect(templateAfter.slots[0].ceId?.value, '5001');
      expect(templateAfter.slots[0].lockCe, isTrue);
      expect(templateAfter.slots[0].isOrderChangeAnchor, isTrue);
      expect(templateAfter.slots[3].ceId?.value, '5002');
      expect(templateAfter.slots[3].lockCe, isTrue);
      // ignore: avoid_print
      print('P4.406 backline cold reopen lock=${ctrl.activeCompletedRunsByLockId} revision=${reopenedProblem.planRevision} allocation=$savedAllocations CE=5001mlb/5002');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
