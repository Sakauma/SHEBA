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
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic production catalog: two 40-AP free quests dropping 100 each of
/// 6501/6502, demand 500 each => 5+5 runs. Three servants: U=1001 (100 bond
/// left), V=1002 (200 left), fixed 1003 (full bond). One adjustable slot.
final class _LockCatalogTransport implements CatalogTransportPort {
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
        'items': <String, Object?>{'6501': 10000},
        'groups': <String, Object?>{'6501': 10000},
        'sampleRegion': 'CN',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6502': 10000},
        'groups': <String, Object?>{'6502': 10000},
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
          'timestamp': 1796000700,
          'dataVersion': '2026.p4306.cn',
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

final class _LockEnv {
  _LockEnv(this.dir, this.deps, this.key);
  final Directory dir;
  final AppDependencies deps;
  final AccountKey key;
}

Future<_LockEnv> _bootReal(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('sheba_p4306_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final dbPath = '${dir.path}/userdata/sheba.db';
  final deps = AppDependencies.createPortable(
    databasePath: dbPath,
    catalogTransport: _LockCatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: '43061',
    alias: 'P4.306 次数锁',
  )!;
  await tester.runAsync(() async {
    expect(await ctrl.refreshCatalog(), isTrue);
  });
  final raw = File('${dir.path}/raw.json');
  raw.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epoch(2026, 12, 5),
        'replaced': <String, Object?>{
          'userGame': <Object?>[
            <String, Object?>{
              'userId': '43061',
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
              '100': 20,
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
  final preview = ctrl.previewExportFile(
    filePath: raw.path,
    confirmedRegion: Region.cn,
    confirmedChannel: AccountChannel.bilibiliAndroid,
  );
  expect(preview?.isValid, isTrue, reason: preview?.errors.map((e) => e.code).join(','));
  expect(
    ctrl.commitPendingImport(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
    ),
    isNotNull,
  );
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(
      i,
      i == 0
          ? TeamSlotSpec(
              slotIndex: i,
              role: SlotRole.fixedOwned,
              lockServant: true,
              servantId: DecimalId('1003'),
            )
          : i == 3
          ? TeamSlotSpec(slotIndex: i, role: SlotRole.adjustableBond)
          : TeamSlotSpec(slotIndex: i, role: SlotRole.explicitEmpty),
    );
  }
  ctrl.setBondTemplateApproved(true);
  ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{'tpl_primary'});
  ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{'tpl_primary'});
  expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
  expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6501'),
      requested: 500,
      hard: true,
    ),
    isTrue,
  );
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6502'),
      requested: 500,
      hard: true,
    ),
    isTrue,
  );
  await tester.runAsync(() async {
    ctrl.createBlankPlanDraft(title: '次数锁全流程');
    await ctrl.updateActivePlanDraft(
      (d) => d.copyWith(
        mode: PlannerPreferenceMode.materialFirst,
        stonesFirst: false,
        switchLoss: 0.0,
        budgetUnits: 20,
        maxBudgetUnits: 20,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await _waitSettled(tester, ctrl);
  return _LockEnv(dir, deps, account.accountKey);
}

Future<void> _waitSettled(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 600; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.planDraft != null &&
        tab.evaluation?.solverPayload != null) {
      await tester.pump();
      return;
    }
  }
  fail('P4.306 planner evaluation did not settle');
}

Future<void> _waitCompleted(
  WidgetTester tester,
  WorkspaceController ctrl,
  int expected,
) async {
  for (var i = 0; i < 400; i++) {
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
  fail('P4.306 progress did not settle at $expected');
}

Future<void> _enterField(
  WidgetTester tester,
  String key,
  String value,
) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump();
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
  await _enterField(tester, 'planner_lock_id_field', lockId);
  await _enterField(tester, 'planner_lock_min_field', minRuns);
  await _enterField(tester, 'planner_lock_max_field', maxRuns);
  await _enterField(tester, 'planner_lock_label_field', label);
  for (final choiceId in choiceIds) {
    final chip = find.byKey(Key('planner_lock_choice_$choiceId'));
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }
  final save = find.byKey(const Key('planner_lock_save_button'));
  await tester.ensureVisible(save);
  await tester.pump();
  await tester.tap(save);
  await tester.pump();
  await _waitSettled(tester, ctrl);
}

Future<void> _recordViaUi(
  WidgetTester tester,
  WorkspaceController ctrl,
  int listIndex,
  int expectedRuns,
) async {
  final steps = ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
  final step = steps[listIndex];
  final stepDropdown = find.byKey(const Key('planner_progress_step_dropdown'));
  await tester.ensureVisible(stepDropdown);
  await tester.pump();
  await tester.tap(stepDropdown);
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .text('第${listIndex + 1}步 · ${step.questName} · ${step.teamName}')
        .last,
  );
  await tester.pumpAndSettle();
  await _enterField(tester, 'planner_progress_runs_field', '2');
  final record = find.byKey(const Key('planner_record_progress_button'));
  await tester.ensureVisible(record);
  await tester.pump();
  await tester.tap(record);
  await tester.pump();
  await _waitCompleted(tester, ctrl, expectedRuns);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.306 user creates/edits A/B 5-locks via real page, records A=2 (3/5), dedupes, survives restart, reverts to 5/5',
    (tester) async {
      var env = await _bootReal(tester);
      var ctrl = env.deps.workspaceController;
      final initialSteps =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      // ignore: avoid_print
      print(
        'P4.306 initial steps='
            '${initialSteps
                .map(
                  (s) =>
                      '${s.stepIndex}:${s.questId}/${s.choiceId}/${s.runs}',
                )
                .join(' | ')}',
      );
      final stepA = initialSteps.firstWhere(
        (s) => s.questId == '910101',
      );
      final stepB = initialSteps.firstWhere(
        (s) => s.questId == '920201',
      );
      expect(ctrl.plannerProblemForAccount(env.key)!.userLocks, isEmpty);
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockA',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepA.choiceId],
        label: 'A关卡五次',
      );
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockB',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepB.choiceId],
        label: 'B关卡五次',
      );
      final locks = ctrl.plannerProblemForAccount(env.key)!.userLocks;
      expect(locks.map((l) => l.lockId), containsAll(<String>['lockA', 'lockB']));
      expect(
        locks.firstWhere((l) => l.lockId == 'lockA').choiceIds,
        <String>[stepA.choiceId],
      );
      expect(
        locks.firstWhere((l) => l.lockId == 'lockA').maxTotalRuns,
        5,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('planner_lock_summary_lockA')),
            )
            .data,
        contains('剩余 5/5'),
      );
      // Edit lockA's label through the real editor and save.
      final edit = find.byKey(const Key('planner_lock_edit_lockA'));
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pump();
      await _enterField(tester, 'planner_lock_label_field', 'A关卡五次·已编辑');
      final save = find.byKey(const Key('planner_lock_save_button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      await _waitSettled(tester, ctrl);
      expect(
        ctrl.plannerProblemForAccount(env.key)!.userLocks
            .firstWhere((l) => l.lockId == 'lockA')
            .label,
        'A关卡五次·已编辑',
      );

      // Record 2 runs on the real A step through the S5 form.
      await _recordViaUi(tester, ctrl, 0, 2);
      final events = env.deps.accountStore!.listExecutions(
        accountKey: env.key,
        planId: ctrl.activeTab!.key.instanceUuid,
      );
      expect(events, hasLength(1));
      final event = events.single;
      expect(event.runsDelta, 2);
      expect(event.actualChoiceId, stepA.choiceId);
      expect(event.planRevision, 1);
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);
      expect(ctrl.activeCompletedRunsByLockId['lockB'], 0);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('planner_lock_summary_lockA')),
            )
            .data,
        contains('剩余 3/5'),
      );
      // Retry the very same operation id: deduped, still 3/5.
      final duplicate = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: event.eventId,
          stepId: event.stepId,
          runsDelta: event.runsDelta,
          actualChoiceId: event.actualChoiceId,
          applicableLockIds: event.applicableLockIds,
          planRevision: event.planRevision,
        ),
      );
      expect(duplicate, isFalse);
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);
      expect(
        env.deps.accountStore!.listExecutions(
          accountKey: env.key,
          planId: ctrl.activeTab!.key.instanceUuid,
        ),
        hasLength(1),
      );
      // Snapshot untouched by progress accounting.
      final snaps = env.deps.accountStore!.listSnapshots(env.key);
      expect(snaps, isNotEmpty);
      expect(
        snaps.last.inventory
            .firstWhere((e) => e.itemId.value == '6501')
            .quantity
            .valueOrNull,
        0,
      );

      // Save, destroy app/deps, reopen same portable DB.
      final planId = ctrl.activeTab!.key.instanceUuid;
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.dir.path}/userdata/sheba.db',
        catalogTransport: _LockCatalogTransport(),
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
      await _waitSettled(tester, other);
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activePlanCompletedRuns, 2);
      expect(
        other.plannerProblemForAccount(env.key)!.userLocks
            .firstWhere((l) => l.lockId == 'lockA')
            .label,
        'A关卡五次·已编辑',
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('planner_lock_summary_lockA')),
            )
            .data,
        contains('剩余 3/5'),
      );
      // Revert the last recorded operation through the real button: 5/5.
      final revert = find.byKey(const Key('planner_revert_progress_button'));
      await tester.ensureVisible(revert);
      await tester.tap(revert);
      await tester.pump();
      await _waitCompleted(tester, other, 0);
      expect(other.activeCompletedRunsByLockId['lockA'] ?? 0, 0);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('planner_lock_summary_lockA')),
            )
            .data,
        contains('剩余 5/5'),
      );
      // Delete lockB through the real editor.
      final del = find.byKey(const Key('planner_lock_delete_lockB'));
      await tester.ensureVisible(del);
      await tester.tap(del);
      await tester.pump();
      await _waitSettled(tester, other);
      expect(
        other.plannerProblemForAccount(env.key)!.userLocks
            .map((l) => l.lockId),
        isNot(contains('lockB')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.306 overlapping locks count both, two independent operations across restart accumulate 2, duplicate deduped and snapshot reconciled',
    (tester) async {
      final env = await _bootReal(tester);
      final ctrl = env.deps.workspaceController;
      final initialSteps =
          ctrl.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
      final stepA = initialSteps.firstWhere((s) => s.questId == '910101');
      final stepB = initialSteps.firstWhere((s) => s.questId == '920201');
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockA',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepA.choiceId],
      );
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockB',
        minRuns: '5',
        maxRuns: '5',
        choiceIds: <String>[stepB.choiceId],
      );
      // A third lock covers both A and B choices => overlaps both.
      await _createLockViaUi(
        tester,
        ctrl,
        lockId: 'lockAB',
        minRuns: '0',
        maxRuns: '20',
        choiceIds: <String>[stepA.choiceId, stepB.choiceId],
      );
      expect(ctrl.activePlanCompletedRuns, 0);
      await _recordViaUi(tester, ctrl, 0, 2);
      expect(ctrl.activeCompletedRunsByLockId['lockA'], 2);
      expect(ctrl.activeCompletedRunsByLockId['lockAB'], 2);
      expect(ctrl.activeCompletedRunsByLockId['lockB'], 0);
      final planId = ctrl.activeTab!.key.instanceUuid;
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.dir.path}/userdata/sheba.db',
        catalogTransport: _LockCatalogTransport(),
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
      await _waitSettled(tester, other);
      expect(other.activePlanCompletedRuns, 2);
      // Second independent operation after restart on the same A choice.
      final nextStep = other
          .activeTab!
          .evaluation!
          .solverPayload!
          .stepBreakdowns
          .firstWhere((s) => s.questId == '910101');
      final op2 = other.allocateExecutionOperationId();
      final ok = await tester.runAsync(
        () => other.recordActivePlanProgress(
          operationId: op2,
          stepId: 'step_${nextStep.stepIndex}',
          runsDelta: 1,
          actualChoiceId: nextStep.choiceId,
        ),
      );
      expect(ok, isTrue);
      await _waitCompleted(tester, other, 3);
      expect(other.activeCompletedRunsByLockId['lockA'], 3);
      expect(other.activeCompletedRunsByLockId['lockAB'], 3);
      expect(other.activeCompletedRunsByLockId['lockB'] ?? 0, 0);
      final events = reopened.accountStore!.listExecutions(
        accountKey: env.key,
        planId: planId,
      );
      expect(events, hasLength(2));
      expect(events.map((e) => e.eventId).toSet(), hasLength(2));
      final last = events.last;
      final dup = await tester.runAsync(
        () => other.recordActivePlanProgress(
          operationId: last.eventId,
          stepId: last.stepId,
          runsDelta: last.runsDelta,
          actualChoiceId: last.actualChoiceId,
          planRevision: last.planRevision,
        ),
      );
      expect(dup, isFalse);
      expect(other.activePlanCompletedRuns, 3);
      final snaps = reopened.accountStore!.listSnapshots(env.key);
      expect(snaps, isNotEmpty);
      expect(
        snaps.last.inventory
            .firstWhere((e) => e.itemId.value == '6501')
            .quantity
            .valueOrNull,
        0,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
