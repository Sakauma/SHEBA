// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

const _curve = <int>[
  100,
  200,
  300,
  400,
  1000,
  2000,
  3000,
  4000,
  5000,
  6000,
];

/// Synthetic raw catalog. A drops 甲 + event currency and has no shop;
/// B and C have their own shops paid with the *same raw currency item id*
/// 94002 while their quest tracks are namespaced per event.
final class _IsolationCatalogTransport implements CatalogTransportPort {
  Map<String, String> _shards() {
    final events = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'name': '主活动A',
        'warIds': <Object?>[9101],
        'startedAt': _epoch(2025, 12, 1),
        'endedAt': _epoch(2025, 12, 15),
        'shopClosedAt': _epoch(2025, 12, 22),
        'pointRewards': <Object?>[
          <String, Object?>{
            'pointItemId': 94002,
            'threshold': 100000,
            'rewardItems': <String, Object?>{'6501': 5},
          },
        ],
      },
      '8002': <String, Object?>{
        'id': 8002,
        'name': '活动B',
        'warIds': <Object?>[9102],
        'startedAt': _epoch(2025, 12, 1),
        'endedAt': _epoch(2025, 12, 15),
        'shopClosedAt': _epoch(2025, 12, 22),
        'shopEntries': <Object?>[
          <String, Object?>{
            'shopId': 8601,
            'name': 'B商店·乙',
            'currencyItemId': 94002,
            'unitPrice': 8,
            'limitNum': 2,
            'rewardItems': <String, Object?>{'6502': 1},
          },
          <String, Object?>{
            'shopId': 8602,
            'name': 'B商店·丙',
            'currencyItemId': 94002,
            'unitPrice': 8,
            'limitNum': 2,
            'rewardItems': <String, Object?>{'6503': 1},
          },
        ],
      },
      '8003': <String, Object?>{
        'id': 8003,
        'name': '活动C',
        'warIds': <Object?>[9103],
        'startedAt': _epoch(2025, 12, 1),
        'endedAt': _epoch(2025, 12, 15),
        'shopClosedAt': _epoch(2025, 12, 22),
        'shopEntries': <Object?>[
          <String, Object?>{
            'shopId': 8603,
            'name': 'C商店·丁',
            'currencyItemId': 94002,
            'unitPrice': 8,
            'limitNum': 2,
            'rewardItems': <String, Object?>{'6504': 1},
          },
        ],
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
      '9103': <String, Object?>{
        'id': 9103,
        'quests': <Object?>[
          <String, Object?>{
            'id': 930301,
            'warId': 9103,
            'name': 'C关卡',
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
        'items': <String, Object?>{'6501': 100, '94002': 10000},
        'groups': <String, Object?>{'6501': 100},
        'sampleRegion': 'JP',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'94002': 5000},
        'groups': <String, Object?>{},
        'sampleRegion': 'JP',
      },
      '93030101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'94002': 5000},
        'groups': <String, Object?>{},
        'sampleRegion': 'JP',
      },
    };
    return <String, String>{
      'servants.json': jsonEncode(<Object?>[
        for (final id in <int>[1001, 1002])
          <String, Object?>{
            'id': id,
            'collectionNo': id,
            'name': id == 1001 ? 'U计分从者' : 'V计分从者',
            'classId': 1,
            'rarity': 5,
            'cost': 1,
            'regions': <String>['CN', 'JP'],
            'bondGrowth': _curve,
          },
      ]),
      'craft_essences.json': jsonEncode(<Object?>[]),
      'items.json': jsonEncode(<String, Object?>{
        for (final e in <String, String>{
          '6501': '素材甲',
          '6502': '素材乙',
          '6503': '素材丙',
          '6504': '素材丁',
        }.entries)
          e.key: <String, Object?>{
            'id': int.parse(e.key),
            'name': e.value,
            'category': 'material',
          },
        '94002': <String, Object?>{
          'id': 94002,
          'name': '活动积分',
          'category': 'eventPoint',
        },
        for (final e in <String, String>{
          '100': '黄金果实',
          '101': '白银果实',
          '102': '赤铜果实',
          '104': '青铜果实',
        }.entries)
          e.key: <String, Object?>{
            'id': int.parse(e.key),
            'name': e.value,
            'category': 'special',
          },
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        for (final id in <String>['8001', '8002', '8003'])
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
    final keys = <String, String>{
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
          'timestamp': 1796000600,
          'dataVersion': '2026.p4301.cn',
          'regions': <String>['CN', 'JP'],
          'files': <String, Object?>{
            for (final entry in shards.entries)
              entry.key: <String, Object?>{
                'key': keys[entry.key],
                'filename': entry.key,
                'size': utf8.encode(entry.value).length,
                'timestamp': 1796000600,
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

TeamSlotSpec _slot(int index, {DecimalId? fixedServant}) =>
    index == 0 && fixedServant != null
    ? TeamSlotSpec(
        slotIndex: index,
        role: SlotRole.fixedOwned,
        lockServant: true,
        servantId: fixedServant,
      )
    : TeamSlotSpec(slotIndex: index, role: SlotRole.explicitEmpty);

void _loadSnapshot(
  WorkspaceController ctrl,
  String tempPath,
  int offset, {
  required Map<String, int> items,
  String userId = '43011',
}) {
  final f = File('$tempPath/snapshot-$offset.json');
  f.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime':
            DateTime.utc(2026, 12, 5).millisecondsSinceEpoch ~/ 1000 + offset,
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
            for (final e in items.entries)
              <String, Object?>{
                'itemId': e.key,
                'num': e.value.toString(),
              },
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
                'friendship': id == '1001' ? '5900' : '5800',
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
  final preview = ctrl.previewExportFile(
    filePath: f.path,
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

Future<void> _settle(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.evaluation != null &&
        tab.planDraft != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature()) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('planner evaluation did not settle');
}

Future<
  ({
    AppDependencies deps,
    WorkspaceController ctrl,
    AccountProfile account,
    Directory tempDir,
    String t2Id,
  })
>
_setup(
  WidgetTester tester, {
  String userId = '43011',
  int currency = 16,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4301_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _IsolationCatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: userId,
    alias: 'P4.301 $userId',
  )!;
  expect(await ctrl.refreshCatalog(), isTrue);
  _loadSnapshot(ctrl, tempDir.path, 0, items: <String, int>{
    '6501': 0,
    '6502': 0,
    '6503': 0,
    '6504': 0,
    '94002': currency,
    '100': 2,
    '101': 0,
    '102': 0,
    '104': 0,
  }, userId: userId);
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(i, _slot(i, fixedServant: DecimalId('1001')));
  }
  final t2Id = ctrl.duplicateActiveBondTemplate(name: 'T2')!;
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(i, _slot(i, fixedServant: DecimalId('1002')));
  }
  ctrl.setBondTemplateApproved(true);
  ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{
    'tpl_primary',
    t2Id,
  });
  ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{'tpl_primary'});
  ctrl.setQuestApprovedTemplates(DecimalId('930301'), <String>{'tpl_primary'});
  return (
    deps: deps,
    ctrl: ctrl,
    account: account,
    tempDir: tempDir,
    t2Id: t2Id,
  );
}

PlannerProblemContext _problem(WorkspaceController ctrl, AccountKey key) =>
    ctrl.plannerProblemForAccount(key)!;

List<String> _eventsOf(PlannerProblemContext p) =>
    p.request.selectedEvents.toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.301 each draft compiles own windows, shop branches, tracks and AP; '
    'reorder/shared stock/shared approval stay isolated',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(tester);
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;

      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6502'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6503'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: 'D1-B');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            stonesFirst: false,
            switchLoss: 0.0,
            budgetUnits: 2,
            maxBudgetUnits: 4,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      final d1 = ctrl.activeTab!;
      final p1 = _problem(ctrl, key);
      expect(_eventsOf(p1), <String>['8002']);
      expect(p1.request.windows.map((w) => w.ap).toList(), <int>[40]);
      expect(p1.request.choices.every((c) => c.event == '8002'), isTrue);
      expect(p1.request.choices, isNotEmpty);
      expect(p1.rewardBranches.length, greaterThan(2));
      expect(
        p1.rewardBranches.any(
          (b) => b.branch.immediateShopItems[DecimalId('6502')] == 1 &&
              b.branch.immediateShopItems[DecimalId('6503')] == 1,
        ),
        isTrue,
      );
      expect(
        p1.rewardBranches.every(
          (b) => b.branch.trackIdByItemId.values.every(
            (id) => id.contains('/8002/'),
          ) || b.branch.trackIdByItemId.isEmpty,
        ),
        isTrue,
      );
      final e1 = d1.evaluation!;
      expect(e1.status, WorkspaceJobStatus.provenOptimal);
      expect(e1.solverPayload!.hasPlan, isTrue);
      expect(e1.solverPayload!.immediateShopItems, <String, int>{
        '6502': 1,
        '6503': 1,
      });
      expect(ctrl.adoptActivePlan(), isTrue);

      // Independent copy: switch only to A. A drops neither 乙 nor 丙 and has
      // no shop, so this draft must be infeasible and never see B's shop.
      ctrl.duplicateActiveTab();
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft((d) {
          return d.copyWith(
            events: <PlanEventToggle>[
              for (final e in d.events)
                e.copyWith(
                  selected: e.eventId == '8001',
                ),
            ],
          );
        });
      });
      final d2 = ctrl.activeTab!;
      final p2 = _problem(ctrl, key);
      expect(_eventsOf(p2), <String>['8001']);
      expect(p2.request.windows.map((w) => w.ap).toList(), <int>[40]);
      expect(p2.request.choices.every((c) => c.event == '8001'), isTrue);
      expect(p2.rewardBranches, isNotEmpty);
      expect(
        p2.rewardBranches.every(
          (b) => b.branch.immediateShopItems.isEmpty,
        ),
        isTrue,
        reason: 'A has no shop; B purchases must not leak into A draft',
      );
      expect(
        p2.rewardBranches.every(
          (b) => b.branch.trackIdByItemId.values.every(
            (id) => !id.contains('/8002/'),
          ),
        ),
        isTrue,
      );
      expect(d2.evaluation!.solverPayload!.hasPlan, isFalse);
      expect(d2.evaluation!.solverPayload!.immediateShopItems, isEmpty);
      expect(ctrl.adoptActivePlan(), isFalse);

      // D1 keeps its own event scope and result after D2 existed.
      ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == d1.key));
      await _settle(tester, ctrl);
      expect(_eventsOf(_problem(ctrl, key)), <String>['8002']);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.immediateShopItems, {
        '6502': 1,
        '6503': 1,
      });
      expect(ctrl.adoptActivePlan(), isTrue);

      // Toggling event selection on D1 changes only D1.
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      await _settle(tester, ctrl);
      final pBoth = _problem(ctrl, key);
      expect(_eventsOf(pBoth), <String>['8001', '8002']);
      expect(pBoth.request.windows.map((w) => w.ap).toList(), <int>[40]);
      expect(
        pBoth.request.choices.map((c) => c.event).toSet(),
        <String>{'8001', '8002'},
      );
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);

      // Reordering draft events must not change the compiled request.
      final canonicalBefore = pBoth.request.toCanonicalJson();
      final choiceCountBefore = pBoth.request.choices.length;
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(events: d.events.reversed.toList()),
        );
      });
      final pReordered = _problem(ctrl, key);
      expect(pReordered.request.toCanonicalJson(), canonicalBefore);
      expect(pReordered.request.choices.length, choiceCountBefore);

      // D2 remains A-only with no shop even though D1 now has both events.
      final d2Stored = ctrl.tabs.firstWhere((t) => t.key == d2.key);
      expect(
        d2Stored.planDraft!.events.where((e) => e.selected).map((e) => e.eventId),
        <String>['8001'],
      );

      // Shared approval change invalidates only results that use the changed
      // quest permission; restore afterwards.
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{});
      await _settle(tester, ctrl);
      expect(
        _problem(ctrl, key).request.choices.any((c) => c.event == '8002'),
        isFalse,
      );
      final blocked = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(
        blocked.stepBreakdowns.every((s) => s.questId == '910101'),
        isTrue,
        reason: 'revoked B templates may not produce B farming segments',
      );
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
        'tpl_primary',
      });
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);

      // Shared inventory change: 乙 is already owned, only 丙 remains missing.
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl,
          env.tempDir.path,
          30,
          items: const <String, int>{
            '6501': 0,
            '6502': 1,
            '6503': 0,
            '6504': 0,
            '94002': 16,
            '100': 2,
            '101': 0,
            '102': 0,
            '104': 0,
          },
        );
      });
      await _settle(tester, ctrl);
      final afterStock = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(afterStock.hasPlan, isTrue);
      expect(afterStock.immediateShopItems, <String, int>{'6503': 1});
      expect(_eventsOf(_problem(ctrl, key)), <String>['8001', '8002']);

      // Close & reopen the same database: each draft keeps its own scope and
      // compiles its own problem again from persisted facts.
      await tester.runAsync(() async {
        await ctrl.saveActiveTab();
        ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == d2.key));
        await ctrl.saveActiveTab();
      });
      env.deps.dispose();
      closed = true;
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.tempDir.path}/userdata/sheba.db',
        catalogTransport: _IsolationCatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final ctrl2 = reopened.workspaceController;
      ctrl2.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(key);
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      expect(ctrl2.tabs, hasLength(2));
      final reopenedD1 = ctrl2.tabs.firstWhere((t) => t.key == d1.key);
      final reopenedD2 = ctrl2.tabs.firstWhere((t) => t.key == d2.key);
      expect(
        reopenedD1.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId)
            .toSet(),
        <String>{'8001', '8002'},
      );
      expect(
        reopenedD2.planDraft!.events
            .where((e) => e.selected)
            .map((e) => e.eventId),
        <String>['8001'],
      );
      ctrl2.selectAccount(key);
      ctrl2.activateTab(ctrl2.tabs.indexWhere((t) => t.key == d1.key));
      await _settle(tester, ctrl2);
      expect(_eventsOf(_problem(ctrl2, key)), <String>['8001', '8002']);
      expect(ctrl2.activeTab!.evaluation!.solverPayload!.immediateShopItems, {
        '6503': 1,
      });
    },
  );

  testWidgets(
    'P4.301 identical raw currency id never crosses draft/event shop tracks',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(tester, userId: '43012', currency: 0);
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6504'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      expect(ctrl.setEventSelected(DecimalId('8003'), true), isTrue);
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: 'D3-C');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            stonesFirst: false,
            switchLoss: 0.0,
            budgetUnits: 2,
            maxBudgetUnits: 4,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      final pC = _problem(ctrl, key);
      expect(_eventsOf(pC), <String>['8003']);
      expect(pC.request.choices.every((c) => c.event == '8003'), isTrue);
      expect(
        pC.rewardBranches.any(
          (b) =>
              b.branch.trackIdByItemId[DecimalId('94002')] ==
                  'cn/8003/shop_cur/94002' &&
              b.branch.rewards.any(
                (r) =>
                    r.track == 'cn/8003/shop_cur/94002' &&
                    r.items.values.any((v) => v > 0),
              ),
        ),
        isTrue,
      );
      final eC = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(eC.hasPlan, isTrue);
      expect(
        eC.stepBreakdowns.every((s) => s.questId == '930301'),
        isTrue,
      );
      expect(
        eC.stepBreakdowns.fold<double>(
          0,
          (sum, s) => sum + (s.materialDeltas['6504'] ?? 0),
        ),
        greaterThanOrEqualTo(1),
      );

      // Same raw currency 94002 but event B only: B's shop cannot buy 丁 and
      // B must not see C's currency track or shop branch.
      ctrl.duplicateActiveTab();
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft((d) {
          return d.copyWith(
            events: <PlanEventToggle>[
              for (final e in d.events)
                e.copyWith(
                  selected: e.eventId == '8002',
                ),
            ],
          );
        });
      });
      final pB = _problem(ctrl, key);
      expect(_eventsOf(pB), <String>['8002']);
      expect(pB.request.choices.every((c) => c.event == '8002'), isTrue);
      expect(
        pB.rewardBranches.every(
          (b) =>
              !b.branch.immediateShopItems.containsKey(DecimalId('6504')) &&
              b.branch.immediateShopItems.isEmpty &&
              b.branch.trackIdByItemId.entries.every(
                (e) =>
                    e.key != DecimalId('94002') ||
                    e.value == 'cn/8002/shop_cur/94002',
              ) &&
              b.branch.trackIdByItemId.values.every(
                (id) => !id.contains('/8003/'),
              ),
        ),
        isTrue,
      );
      final eB = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(eB.hasPlan, isFalse);
      expect(eB.immediateShopItems, isEmpty);
      expect(ctrl.adoptActivePlan(), isFalse);
    },
  );
}
