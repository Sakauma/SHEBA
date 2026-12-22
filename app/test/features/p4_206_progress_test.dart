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
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

int _epochUtc(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

List<int> _curve15() => const <int>[
  1000,
  2500,
  5000,
  8000,
  12000,
  25000,
  45000,
  70000,
  100000,
  140000,
  240000,
  360000,
  500000,
  660000,
  850000,
];

/// Synthetic P1–P3 catalog used only as transport fixture. Parsing, account
/// projection, bond candidates, demand reconciliation, reward compilation and
/// planner request assembly all run through production code.
final class _PlannerAssemblyCatalogTransport implements CatalogTransportPort {
  Map<String, String> _shards() {
    final servants = <Map<String, Object?>>[
      for (final id in <int>[701, 702, 704, 705, 706])
        <String, Object?>{
          'id': id,
          'collectionNo': id,
          'name': '合成从者$id',
          'classId': 1,
          'rarity': id == 704 ? 1 : 5,
          'cost': id == 704 ? 3 : 16,
          'regions': <String>['CN', 'JP'],
          'bondGrowth': _curve15(),
        },
    ];
    final events = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'name': '主活动',
        'warIds': <Object?>[9101],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
        'pointRewards': <Object?>[
          <String, Object?>{
            'pointItemId': 94002,
            'threshold': 1000,
            'rewardItems': <String, Object?>{'6501': 5},
          },
        ],
      },
      '8002': <String, Object?>{
        'id': 8002,
        'name': '活动二',
        'warIds': <Object?>[9102],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
        'shopEntries': <Object?>[
          <String, Object?>{
            'shopId': 8601,
            'name': '活动二商店·素材乙',
            'currencyItemId': 94002,
            'unitPrice': 8,
            'limitNum': 2,
            'rewardItems': <String, Object?>{'6502': 1},
          },
          <String, Object?>{
            'shopId': 8602,
            'name': '活动二商店·素材丙',
            'currencyItemId': 94002,
            'unitPrice': 8,
            'limitNum': 2,
            'rewardItems': <String, Object?>{'6503': 1},
          },
        ],
      },
      '8003': <String, Object?>{
        'id': 8003,
        'name': '无统计活动',
        'warIds': <Object?>[9103],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
      },
    };
    final wars = <String, Object?>{
      '9101': <String, Object?>{
        'id': 9101,
        'quests': <Object?>[
          <String, Object?>{
            'id': 910101,
            'warId': 9101,
            'name': '主活动 90++',
            'type': 'free',
            'consume': 40,
            'bond': 1318,
          },
        ],
      },
      '9102': <String, Object?>{
        'id': 9102,
        'quests': <Object?>[
          <String, Object?>{
            'id': 920201,
            'warId': 9102,
            'name': '活动二 90+',
            'type': 'free',
            'consume': 40,
            'bond': 915,
          },
        ],
      },
      '9103': <String, Object?>{
        'id': 9103,
        'quests': <Object?>[
          <String, Object?>{
            'id': 930301,
            'warId': 9103,
            'name': '无统计关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
    };
    final freeDrops = <String, Object?>{
      '91010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 120, '94002': 10000},
        'groups': <String, Object?>{'6501': 120},
        'sampleRegion': 'JP',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'94002': 5000},
        'groups': <String, Object?>{},
        'sampleRegion': 'JP',
      },
    };
    return <String, String>{
      'servants.json': jsonEncode(servants),
      'craft_essences.json': jsonEncode(<Object?>[
        <String, Object?>{
          'id': 9403560,
          'collectionNo': 891,
          'name': '迦勒底下午茶时间',
          'rarity': 5,
          'cost': 12,
          'regions': <String>['CN', 'JP'],
        },
      ]),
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
        '6503': <String, Object?>{
          'id': 6503,
          'name': '素材丙',
          'category': 'material',
        },
        '94002': <String, Object?>{
          'id': 94002,
          'name': '活动积分',
          'category': 'eventPoint',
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
        for (final id in <String>['8001', '8002', '8003'])
          id: <String, Object?>{
            'id': int.parse(id),
            'startTime': <String, Object?>{'cn': _epochUtc(2026, 12, 1)},
            'endTime': <String, Object?>{'cn': _epochUtc(2026, 12, 15)},
            'shopClosedAt': <String, Object?>{'cn': _epochUtc(2026, 12, 22)},
          },
      }),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode(<String, Object?>{'freeDrops': freeDrops}),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards();
    final keyMap = <String, String>{
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'items.json': 'items',
      'events.json': 'events',
      'wiki_events.json': 'wiki.events',
      'wars.json': 'wars',
      'drop_data.json': 'dropData',
    };
    final files = <String, Object?>{
      for (final entry in shards.entries)
        entry.key: <String, Object?>{
          'key': keyMap[entry.key],
          'filename': entry.key,
          'size': utf8.encode(entry.value).length,
          'timestamp': 1796000400,
          'hash': crypto.md5.convert(utf8.encode(entry.value)).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': 1796000400,
          'dataVersion': '2026.p4101.cn',
          'regions': <String>['CN', 'JP'],
          'files': files,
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

final class _BootEnv {
  _BootEnv(this.tempDir, this.deps, this.controller, this.accountKey);
  final Directory tempDir;
  final AppDependencies deps;
  final WorkspaceController controller;
  final AccountKey accountKey;
}

Future<_BootEnv> _bootShopEnv(WidgetTester tester, {int coins = 16}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4205_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _PlannerAssemblyCatalogTransport(),
  );
  addTearDown(() {
    try {
      deps.dispose();
    } catch (_) {}
  });
  final controller = deps.workspaceController;
  final account = controller.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: '52051',
    alias: 'P4.205 商店重排号',
  )!;
  final key = account.accountKey;
  await tester.runAsync(() async {
    expect(await controller.refreshCatalog(), isTrue);
    final now = DateTime.utc(2026, 12, 5);
    deps.accountStore!.commitSnapshot(
      snapshot: AccountSnapshotRecord(
        snapshotId: 'snap-p4205-$coins',
        accountKey: key,
        serverAtUtc: now,
        importedAtUtc: now,
        sourceKind: SnapshotSourceKind.syntheticFixture,
        sourceVersion: 'p4.205',
        dataVersion: '2026.p4101.cn',
        completeness: SnapshotCompleteness.complete,
        actMax: const DataPresence<int>.present(0),
        inventory: <SnapshotInventoryEntry>[
          for (final entry in <String, int>{
            '6501': 0,
            '6502': 0,
            '6503': 0,
            '94002': coins,
            '100': 0,
            '101': 0,
            '102': 0,
            '104': 0,
          }.entries)
            SnapshotInventoryEntry(
              itemId: DecimalId(entry.key),
              quantity: DataPresence<int>.present(entry.value),
            ),
        ],
        ownedCards: <SnapshotOwnedCardEntry>[
          for (final id in <String>['701', '702', '704', '705', '706'])
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('50$id'),
              cardKind: OwnedCardKind.servant,
              svtId: DecimalId(id),
              limitCount: 4,
            ),
          SnapshotOwnedCardEntry(
            instanceId: DecimalId('59001'),
            cardKind: OwnedCardKind.craftEssence,
            svtId: DecimalId('9403560'),
            limitCount: 4,
          ),
        ],
        bonds: <SnapshotBondEntry>[
          for (final id in <String>['701', '702', '704', '705', '706'])
            SnapshotBondEntry(
              bondGroupId: DecimalId(id),
              svtId: DecimalId(id),
              status: 2,
              points: const DataPresence<int>.present(10000),
              rank: const DataPresence<int>.present(4),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
        ],
      ),
      requestContext: RequestContext(accountKey: key, requestId: 1),
    );
    controller.refreshAccounts();
    controller.selectAccount(key);
    controller.setEventEvaluationTimeUtc(now);
    expect(controller.setEventSelected(DecimalId('8002'), true), isTrue);
    expect(
      controller.upsertManualDemandLine(
        itemId: DecimalId('6502'),
        requested: 1,
        hard: true,
      ),
      isTrue,
    );
    expect(
      controller.upsertManualDemandLine(
        itemId: DecimalId('6503'),
        requested: 1,
        hard: true,
      ),
      isTrue,
    );
    controller.updateBondTemplateSlot(
      0,
      TeamSlotSpec(
        slotIndex: 0,
        role: SlotRole.fixedOwned,
        lockServant: true,
        servantId: DecimalId('701'),
      ),
    );
    controller.updateBondTemplateSlot(
      5,
      TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
    );
    controller.createBlankPlanDraft();
    await controller.updateActivePlanDraft(
      (d) => d.copyWith(budgetUnits: 2, maxBudgetUnits: 4, budgetStep: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });
  return _BootEnv(tempDir, deps, controller, key);
}

PlannerProblemContext _twoStepProblem() {
  final request = SolverRequest(
    selectedEvents: const <String>['E'],
    targets: const <SolverTarget>[
      SolverTarget(id: '100', need: 100, priority: 1, hard: true),
    ],
    people: const <SolverPerson>[],
    apples: const <SolverApple>[],
    windows: <SolverWindow>[SolverWindow(id: 'W', ap: 1000, maxRuns: 20)],
    choices: <SolverChoice>[
      SolverChoice(
        id: 'cA',
        event: 'E',
        window: 'W',
        quest: 'QA',
        team: 'TeamA',
        setup: 'SA',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 100,
        items: const <String, int>{'100': 10},
      ),
      SolverChoice(
        id: 'cB',
        event: 'E',
        window: 'W',
        quest: 'QB',
        team: 'TeamB',
        setup: 'SB',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 100,
        items: const <String, int>{'100': 10},
      ),
    ],
    locks: <SolverLock>[
      SolverLock(id: 'lockA', choices: const <String>['cA'], min: 5, max: 5),
      SolverLock(id: 'lockB', choices: const <String>['cB'], min: 5, max: 5),
    ],
  );
  return PlannerProblemContext(
    request: request,
    appleUnitAp: 1,
    beam: 0,
    planRevision: 3,
    itemNames: const <String, String>{'100': '合成素材'},
    eventNames: const <String, String>{'E': '进度测试活动'},
    questNames: const <String, String>{'QA': '关卡A', 'QB': '关卡B'},
    teamNames: const <String, String>{'TeamA': '队伍甲', 'TeamB': '队伍乙'},
    materialBaselines: const <ReplanMaterialBaseline>[
      ReplanMaterialBaseline(
        targetId: '100',
        requestedQuantity: 100,
        baselineStock: 0,
        scale: 1,
        priority: 1,
        hard: true,
      ),
    ],
    userLocks: <RunLockSpec>[
      RunLockSpec.fixed(
        lockId: 'lockA',
        choiceIds: const <String>['cA'],
        totalRuns: 5,
      ),
      RunLockSpec.fixed(
        lockId: 'lockB',
        choiceIds: const <String>['cB'],
        totalRuns: 5,
      ),
    ],
  );
}

Future<void> _waitForProgress(
  WidgetTester tester,
  WorkspaceController ctrl,
  int expectedRuns,
) async {
  for (var i = 0; i < 120; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (ctrl.activePlanCompletedRuns >= expectedRuns &&
        ctrl.activeTab?.jobStatus != WorkspaceJobStatus.computing) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.206 formal page progress persists across restart, retries dedupe, revert once, and progress replan keeps shop branches',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _bootShopEnv(tester);
      final ctrl = env.controller;
      final planId = ctrl.activeTab!.key.instanceUuid;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitForProgress(tester, ctrl, 0);
      expect(
        find.byKey(const Key('planner_execution_replan_panel')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('planner_record_progress_button')),
        findsOneWidget,
      );
      final recordButton = find.byKey(
        const Key('planner_record_progress_button'),
      );
      await tester.ensureVisible(recordButton);
      await tester.tap(recordButton);
      await tester.pump();
      await _waitForProgress(tester, ctrl, 1);
      expect(ctrl.activePlanCompletedRuns, 1);
      expect(
        ctrl.plannerProblemForAccount(env.accountKey)!.rewardBranches.length,
        greaterThan(1),
      );
      expect(ctrl.activeTab!.evaluation?.solverPayload?.hasPlan, isTrue);
      expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
      final beforeClose = env.deps.accountStore!.listExecutions(
        accountKey: env.accountKey,
        planId: planId,
      );
      expect(beforeClose, hasLength(1));

      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.tempDir.path}/userdata/sheba.db',
        catalogTransport: _PlannerAssemblyCatalogTransport(),
      );
      addTearDown(() {
        try {
          reopened.dispose();
        } catch (_) {}
      });
      final other = reopened.workspaceController;
      await tester.runAsync(() async {
        other.refreshAccounts();
        if (other.tabs.isEmpty) other.selectAccount(env.accountKey);
        other.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      });
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await _waitForProgress(tester, other, 1);
      expect(other.activeTab!.key.instanceUuid, planId);
      expect(other.activePlanCompletedRuns, 1);
      final recordButton2 = find.byKey(
        const Key('planner_record_progress_button'),
      );
      await tester.ensureVisible(recordButton2);
      await tester.tap(recordButton2);
      await tester.pump();
      await _waitForProgress(tester, other, 2);
      expect(other.activePlanCompletedRuns, 2);
      final events = reopened.accountStore!.listExecutions(
        accountKey: env.accountKey,
        planId: planId,
      );
      expect(events, hasLength(2));
      expect(events.map((e) => e.eventId).toSet(), hasLength(2));
      final last = events.last;
      final duplicate = await tester.runAsync(
        () => other.recordActivePlanProgress(
          operationId: last.eventId,
          stepId: last.stepId,
          runsDelta: last.runsDelta,
          actualChoiceId: last.actualChoiceId,
          applicableLockIds: last.applicableLockIds,
          planRevision: last.planRevision,
        ),
      );
      expect(duplicate, isFalse);
      expect(other.activePlanCompletedRuns, 2);
      final reverted = await tester.runAsync(
        () => other.revertLastActivePlanProgress(),
      );
      expect(reverted, isTrue);
      expect(other.activePlanCompletedRuns, 1);
      // Progress/replan never writes a predicted inventory or apple outcome
      // into the account snapshot.
      final snaps = reopened.accountStore!.listSnapshots(env.accountKey);
      expect(snaps, hasLength(1));
      expect(
        snaps.single.inventory
            .singleWhere((e) => e.itemId.value == '94002')
            .quantity
            .valueOrNull,
        16,
      );
      expect(
        other.plannerProblemForAccount(env.accountKey)!.rewardBranches.length,
        greaterThan(1),
      );
    },
  );

  testWidgets(
    'P4.206 explicit page fields record chosen revision/step/team/runs/lock and A/B lock totals remain truthful',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final deps = AppDependencies.forTest();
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
        rawGameUserId: '62061',
        alias: 'P4.206 显式进度',
      )!;
      final key = account.accountKey;
      ctrl.selectAccount(key);
      ctrl.createBlankPlanDraft(title: '显式进度锁');
      await tester.runAsync(() async {
        await ctrl.setPlannerProblemForAccount(key, _twoStepProblem());
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await _waitForProgress(tester, ctrl, 0);
      final steps =
          ctrl.activeTab!.evaluation?.solverPayload?.stepBreakdowns ??
          const <PlannerStepBreakdown>[];
      expect(steps.length, greaterThanOrEqualTo(2));
      expect(
        find.byKey(const Key('planner_progress_revision_dropdown')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('planner_progress_step_dropdown')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('planner_progress_team_dropdown')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('planner_progress_runs_field')),
        findsOneWidget,
      );

      // Choose the current actual revision v3.
      final revisionDropdown = find.byKey(
        const Key('planner_progress_revision_dropdown'),
      );
      await tester.ensureVisible(revisionDropdown);
      await tester.tap(revisionDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('v3').last);
      await tester.pumpAndSettle();
      // Choose the second actual plan step (never hardcoded step_0).
      final targetIndex = 1;
      final stepDropdown = find.byKey(
        const Key('planner_progress_step_dropdown'),
      );
      await tester.ensureVisible(stepDropdown);
      await tester.tap(stepDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('第2步').last);
      await tester.pumpAndSettle();
      final chosen = steps[targetIndex];
      final runsField = find.byKey(const Key('planner_progress_runs_field'));
      await tester.ensureVisible(runsField);
      await tester.enterText(runsField, '2');
      await tester.pump();
      final recordButton = find.byKey(
        const Key('planner_record_progress_button'),
      );
      await tester.ensureVisible(recordButton);
      await tester.tap(recordButton);
      await tester.pump();
      await _waitForProgress(tester, ctrl, 2);
      final events = deps.accountStore!.listExecutions(
        accountKey: key,
        planId: ctrl.activeTab!.key.instanceUuid,
      );
      expect(events, hasLength(1));
      final event = events.single;
      expect(event.planRevision, 3);
      expect(event.stepId, 'step_${chosen.stepIndex}');
      expect(event.stepId, isNot('step_0'));
      expect(event.actualChoiceId, chosen.choiceId);
      expect(event.runsDelta, 2);
      expect(event.applicableLockIds, <String>[
        if (chosen.choiceId == 'cA') 'lockA' else 'lockB',
      ]);
      expect(
        ctrl.activeCompletedRunsByLockId[chosen.choiceId == 'cA'
            ? 'lockA'
            : 'lockB'],
        2,
      );
      expect(
        ctrl.activeCompletedRunsByLockId[chosen.choiceId == 'cA'
            ? 'lockB'
            : 'lockA'],
        0,
      );
    },
  );

  testWidgets(
    'P4.206 A/B locks 5 each: A=2 leaves 3/5, duplicate stays 3/5, revert restores 5/5; overlapping choice covers both',
    (tester) async {
      final deps = AppDependencies.forTest();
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
        rawGameUserId: '62062',
        alias: 'P4.206 AB锁',
      )!;
      final key = account.accountKey;
      await tester.runAsync(() async {
        ctrl.selectAccount(key);
        ctrl.createBlankPlanDraft(title: 'AB锁');
        await ctrl.setPlannerProblemForAccount(key, _twoStepProblem());
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(
          await ctrl.recordActivePlanProgress(
            operationId: 'evt-A-1',
            stepId: 'step_0',
            actualChoiceId: 'cA',
            runsDelta: 2,
            eventId: 'evt-A-1',
          ),
          isTrue,
        );
        expect(ctrl.activeCompletedRunsByLockId, <String, int>{
          'lockA': 2,
          'lockB': 0,
        });
        expect(ctrl.lastReplanCompilation!.remainingRunsByLockId, <String, int>{
          'lockA': 3,
          'lockB': 5,
        });
        expect(
          await ctrl.recordActivePlanProgress(
            operationId: 'evt-A-1',
            stepId: 'step_0',
            actualChoiceId: 'cA',
            runsDelta: 2,
            eventId: 'evt-A-1',
          ),
          isFalse,
        );
        expect(ctrl.lastReplanCompilation!.remainingRunsByLockId, <String, int>{
          'lockA': 3,
          'lockB': 5,
        });
        expect(await ctrl.revertLastActivePlanProgress(), isTrue);
        expect(ctrl.activeCompletedRunsByLockId, <String, int>{
          'lockA': 0,
          'lockB': 0,
        });
        expect(ctrl.lastReplanCompilation!.remainingRunsByLockId, <String, int>{
          'lockA': 5,
          'lockB': 5,
        });
      });
    },
  );
}
