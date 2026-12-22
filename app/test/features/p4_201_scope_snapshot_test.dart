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
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

final class _ScopeCatalogTransport implements CatalogTransportPort {
  const _ScopeCatalogTransport();

  Map<String, String> _shards() {
    const curve = <int>[100, 200, 300, 400, 1000, 2000, 3000, 4000];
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
        <String, Object?>{
          'id': 1001,
          'collectionNo': 1001,
          'name': 'U计分从者',
          'classId': 1,
          'rarity': 5,
          'cost': 1,
          'regions': <String>['CN', 'JP'],
          'bondGrowth': curve,
        },
        <String, Object?>{
          'id': 1002,
          'collectionNo': 1002,
          'name': 'V计分从者',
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
          'name': '素材X',
          'category': 'material',
        },
        '6502': <String, Object?>{
          'id': 6502,
          'name': '素材Y',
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
          'timestamp': 1796000500,
          'dataVersion': '2026.p4201.cn',
          'regions': <String>['CN', 'JP'],
          'files': <String, Object?>{
            for (final entry in shards.entries)
              entry.key: <String, Object?>{
                'key': keys[entry.key],
                'filename': entry.key,
                'size': utf8.encode(entry.value).length,
                'timestamp': 1796000500,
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

void _loadFreshSnapshot(
  WorkspaceController ctrl,
  String tempPath,
  int offset,
  int xStock, {
  Region region = Region.cn,
  AccountChannel channel = AccountChannel.bilibiliAndroid,
  String userId = '42011',
}) {
  final f = File('$tempPath/snapshot-$userId-$offset.json');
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
            for (final e in <String, int>{
              '6501': xStock,
              '6502': 0,
              '100': 2,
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
    confirmedRegion: region,
    confirmedChannel: channel,
  );
  expect(
    preview?.isValid,
    isTrue,
    reason: preview?.errors.map((e) => e.code).join(','),
  );
  expect(ctrl.commitPendingImport(region: region, channel: channel), isNotNull);
}

Future<void> _waitForSettled(
  WidgetTester tester,
  WorkspaceController ctrl,
) async {
  for (var i = 0; i < 500; i++) {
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
  })
>
_setupAccount(WidgetTester tester, {String userId = '42011'}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4201_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: const _ScopeCatalogTransport(),
  );
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: userId,
    alias: 'P4.201 $userId',
  )!;
  expect(await ctrl.refreshCatalog(), isTrue);
  final now = DateTime.utc(2026, 12, 5);
  _loadFreshSnapshot(ctrl, tempDir.path, 0, 0, userId: userId);
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  ctrl.setEventEvaluationTimeUtc(now);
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
  expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
  expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6501'),
      requested: 2,
      hard: true,
    ),
    isTrue,
  );
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6502'),
      requested: 1,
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
        maxBudgetUnits: 2,
        budgetUnits: 2,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  return (deps: deps, ctrl: ctrl, account: account, tempDir: tempDir);
}

bool _selected(PlanDraftConfig? d, String eventId) =>
    d?.events.any((e) => e.eventId == eventId && e.selected) ?? false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.201 draft event scope is isolated and persists across restart',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setupAccount(tester);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitForSettled(tester, ctrl);
      final first = ctrl.activeTab!;
      ctrl.duplicateActiveTab();
      await _waitForSettled(tester, ctrl);
      final second = ctrl.activeTab!;
      await tester.runAsync(() async {
        expect(ctrl.setEventSelected(DecimalId('8002'), false), isTrue);
        await ctrl.saveActiveTab();
      });
      await _waitForSettled(tester, ctrl);
      expect(
        _selected(
          ctrl.tabs.firstWhere((t) => t.key == first.key).planDraft,
          '8002',
        ),
        isTrue,
      );
      expect(
        _selected(
          ctrl.tabs.firstWhere((t) => t.key == second.key).planDraft,
          '8002',
        ),
        isFalse,
      );
      expect(_selected(ctrl.activeTab!.planDraft, '8002'), isFalse);

      // Save the first draft too, then destroy dependencies and reopen the same DB.
      await tester.runAsync(() async {
        ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == first.key));
        await ctrl.saveActiveTab();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();

      final reopened = AppDependencies.createPortable(
        databasePath: '${env.tempDir.path}/userdata/sheba.db',
        catalogTransport: const _ScopeCatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final ctrl2 = reopened.workspaceController;
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(env.account.accountKey);
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      expect(ctrl2.tabs, hasLength(2));
      final reopenedFirst = ctrl2.tabs.firstWhere((t) => t.key == first.key);
      final reopenedSecond = ctrl2.tabs.firstWhere((t) => t.key == second.key);
      expect(_selected(reopenedFirst.planDraft, '8002'), isTrue);
      expect(_selected(reopenedSecond.planDraft, '8002'), isFalse);
      expect(reopenedFirst.planDraft!.budgetUnits, 2);
      expect(reopenedSecond.planDraft!.budgetUnits, 2);
    },
  );

  testWidgets('P4.201 sidebar event toggle writes the active draft only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1550, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final env = await _setupAccount(tester, userId: '42012');
    addTearDown(env.deps.dispose);
    final ctrl = env.ctrl;
    await tester.pumpWidget(ShebaApp(dependencies: env.deps));
    await _waitForSettled(tester, ctrl);
    final rail = find.byKey(const Key('rail_event_8002'));
    await tester.ensureVisible(rail);
    await tester.pumpAndSettle();
    expect(tester.widget<InkWell>(rail).onTap, isNotNull);
    await tester.tap(rail);
    await _waitForSettled(tester, ctrl);
    expect(_selected(ctrl.activeTab!.planDraft, '8002'), isFalse);
    expect(ctrl.activeTab!.evaluation?.solverPayload?.hasPlan == true, isFalse);
  });

  testWidgets(
    'P4.201 shared approval change invalidates other tab and recomputes on activation',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setupAccount(tester, userId: '42013');
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitForSettled(tester, ctrl);
      final tab0 = ctrl.activeTab!;
      expect(ctrl.adoptActivePlan(), isTrue);
      ctrl.duplicateActiveTab();
      await _waitForSettled(tester, ctrl);
      ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == tab0.key));
      await _waitForSettled(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      final t2Id = ctrl.activeBondTemplateState.templates
          .firstWhere((t) => t.name == 'T2')
          .templateId;
      ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key != tab0.key));
      await _waitForSettled(tester, ctrl);
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{t2Id});
      await _waitForSettled(tester, ctrl);
      expect(ctrl.isTabAdopted(tab0.key), isFalse);
      ctrl.activateTab(ctrl.tabs.indexWhere((t) => t.key == tab0.key));
      await _waitForSettled(tester, ctrl);
      final payload = ctrl.activeTab!.evaluation!.solverPayload!;
      final rows = <String>[
        for (final step in payload.stepBreakdowns)
          '${step.questId}/${step.teamName}',
      ];
      expect(
        rows.any((r) => r.startsWith('920201/') && !r.startsWith('920201/T2')),
        isFalse,
        reason:
            'stale T1 segment must not remain after shared permission change',
      );
      expect(ctrl.adoptActivePlan(), isTrue);
    },
  );

  testWidgets(
    'P4.201 fresh snapshot updates draft/problem/reply identity and keeps target baseline',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setupAccount(tester, userId: '42014');
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitForSettled(tester, ctrl);
      final oldSnapshotId = ctrl.activeAccountSnapshot!.snapshotId;
      final oldEval = ctrl.activeTab!.evaluation!;
      expect(oldEval.solverPayload!.solverSnapshotId, oldSnapshotId);
      expect(oldEval.solverPayload!.grossAppleAp, 80);
      final demandBefore = ctrl.activeMaterialState.demandLines.firstWhere(
        (l) => l.itemId == DecimalId('6501'),
      );
      expect(demandBefore.requested, 2);
      expect(demandBefore.baseStock.valueOrNull, 0);

      await tester.runAsync(() async {
        _loadFreshSnapshot(ctrl, env.tempDir.path, 30, 1, userId: '42014');
      });
      await _waitForSettled(tester, ctrl);
      final freshId = ctrl.activeAccountSnapshot!.snapshotId;
      expect(freshId, isNot(oldSnapshotId));
      final e = ctrl.activeTab!.evaluation!;
      final pp = e.solverPayload!;
      expect(e.stamp.snapshotId, freshId);
      expect(pp.solverSnapshotId, freshId);
      expect(ctrl.activeTab!.planDraft!.baseSnapshotId, freshId);
      expect(pp.solverInputHash, isNotEmpty);
      expect(pp.grossAppleAp, 40);
      expect(ctrl.adoptActivePlan(), isTrue);
      final demandAfter = ctrl.activeMaterialState.demandLines.firstWhere(
        (l) => l.itemId == DecimalId('6501'),
      );
      expect(demandAfter.requested, 2);
      expect(demandAfter.baseStock.valueOrNull, 0);
      final targetX = ctrl.activeTab!.planDraft!.targets.firstWhere(
        (t) => t.itemId == '6501',
      );
      expect(targetX.requested, 1);
      expect(targetX.stock.valueOrNull, 1);
    },
  );

  testWidgets('P4.201 same game id under CN and JP stays isolated', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1550, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final tempDir = Directory.systemTemp.createTempSync('sheba_p4201_cross_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final deps = AppDependencies.createPortable(
      databasePath: '${tempDir.path}/userdata/sheba.db',
      catalogTransport: const _ScopeCatalogTransport(),
    );
    addTearDown(deps.dispose);
    final ctrl = deps.workspaceController;
    final cn = ctrl.registerAccount(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
      rawGameUserId: '42015',
      alias: 'CN 42015',
    )!;
    final jp = ctrl.registerAccount(
      region: Region.jp,
      channel: AccountChannel.jpOfficial,
      rawGameUserId: '42015',
      alias: 'JP 42015',
    )!;
    expect(await ctrl.refreshCatalog(), isTrue);
    expect(cn.accountKey, isNot(jp.accountKey));
    _loadFreshSnapshot(ctrl, tempDir.path, 0, 0, userId: '42015');
    ctrl.refreshAccounts();
    ctrl.selectAccount(cn.accountKey);
    ctrl.createBlankPlanDraft(title: 'CN 草稿');
    await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 1));
    ctrl.selectAccount(jp.accountKey);
    ctrl.createBlankPlanDraft(title: 'JP 草稿');
    await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 2));
    expect(ctrl.tabs.single.planDraft!.budgetUnits, 2);
    ctrl.selectAccount(cn.accountKey);
    expect(ctrl.tabs.single.planDraft!.budgetUnits, 1);
    expect(ctrl.tabs.single.title, 'CN 草稿');
  });
}
