// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/events/event_scope_state.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

DateTime _utc(int y, int m, int d, [int h = 0, int min = 0, int s = 0]) =>
    DateTime.utc(y, m, d, h, min, s);

final class _WindowEventSpec {
  const _WindowEventSpec({
    required this.eventId,
    required this.warId,
    required this.questId,
    required this.name,
    required this.start,
    required this.end,
    required this.dropItemId,
  });

  final int eventId;
  final int warId;
  final int questId;
  final String name;
  final DateTime start;
  final DateTime end;
  final String dropItemId;
}

final class _WindowCatalogTransport implements CatalogTransportPort {
  const _WindowCatalogTransport(this.events);

  final List<_WindowEventSpec> events;

  Map<String, String> _shards() {
    const curve = <int>[100, 200, 300, 400, 1000, 2000];
    final eventsJson = <String, Object?>{};
    final wikiEvents = <String, Object?>{};
    final wars = <String, Object?>{};
    final drops = <String, Object?>{};
    for (final spec in events) {
      eventsJson['${spec.eventId}'] = <String, Object?>{
        'id': spec.eventId,
        'name': spec.name,
        'warIds': <Object?>[spec.warId],
        'startedAt': spec.start.millisecondsSinceEpoch ~/ 1000,
        'endedAt': spec.end.millisecondsSinceEpoch ~/ 1000,
        'shopClosedAt': spec.end.millisecondsSinceEpoch ~/ 1000 + 3600,
      };
      wikiEvents['${spec.eventId}'] = <String, Object?>{
        'id': spec.eventId,
        'startTime': <String, Object?>{
          'cn': spec.start.millisecondsSinceEpoch ~/ 1000,
        },
        'endTime': <String, Object?>{
          'cn': spec.end.millisecondsSinceEpoch ~/ 1000,
        },
        'shopClosedAt': <String, Object?>{
          'cn': spec.end.millisecondsSinceEpoch ~/ 1000 + 3600,
        },
      };
      wars['${spec.warId}'] = <String, Object?>{
        'id': spec.warId,
        'quests': <Object?>[
          <String, Object?>{
            'id': spec.questId,
            'warId': spec.warId,
            'name': '${spec.name}关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      };
      drops['${spec.questId}01'] = <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{spec.dropItemId: 100},
        'groups': <String, Object?>{spec.dropItemId: 100},
        'sampleRegion': 'CN',
      };
    }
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
      'events.json': jsonEncode(eventsJson),
      'wiki_events.json': jsonEncode(wikiEvents),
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
          'dataVersion': '2026.p4202.cn',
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

void _loadSnapshot(
  WorkspaceController ctrl,
  String tempPath, {
  required String userId,
  String? actMax,
  Map<String, int> items = const <String, int>{},
}) {
  final f = File('$tempPath/snapshot-$userId.json');
  final userGame = <String, Object?>{
    'userId': userId,
    'name': 'FIXTURE',
    'lv': '70',
    'qp': '1000',
  };
  if (actMax != null) {
    userGame['actMax'] = actMax;
  }
  f.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _utc(2026, 12, 5).millisecondsSinceEpoch ~/ 1000,
        'replaced': <String, Object?>{
          'userGame': <Object?>[userGame],
          'userItem': <Object?>[
            for (final e in <String, int>{
              '6501': 0,
              '6502': 0,
              '100': 0,
              '101': 0,
              '102': 0,
              '104': 0,
              ...items,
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
    confirmedRegion: Region.cn,
    confirmedChannel: AccountChannel.bilibiliAndroid,
  );
  expect(preview?.isValid, isTrue);
  expect(
    ctrl.commitPendingImport(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
    ),
    isNotNull,
  );
}

Future<void> _waitSettled(WidgetTester tester, WorkspaceController ctrl) async {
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
_setup(
  WidgetTester tester, {
  required List<_WindowEventSpec> events,
  required List<String> selectedEventIds,
  required String userId,
  required Map<String, int> items,
  required int budgetUnits,
  String? actMax = '40',
  bool withDemand958 = true,
  bool checkFarmingWindow = true,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4202_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _WindowCatalogTransport(events),
  );
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: userId,
    alias: 'P4.202 $userId',
  )!;
  expect(await ctrl.refreshCatalog(), isTrue);
  _loadSnapshot(
    ctrl,
    tempDir.path,
    userId: userId,
    actMax: actMax,
    items: items,
  );
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  ctrl.setEventEvaluationTimeUtc(checkFarmingWindow ? _utc(2026, 12, 5) : null);
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(i, _slot(i, fixedServant: DecimalId('1001')));
  }
  final t2Id = ctrl.duplicateActiveBondTemplate(name: 'T2')!;
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(i, _slot(i, fixedServant: DecimalId('1002')));
  }
  ctrl.setBondTemplateApproved(true);
  for (final spec in events) {
    ctrl.setQuestApprovedTemplates(DecimalId('${spec.questId}'), <String>{
      'tpl_primary',
      t2Id,
    });
  }
  for (final id in selectedEventIds) {
    expect(ctrl.setEventSelected(DecimalId(id), true), isTrue);
  }
  if (withDemand958) {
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
  }
  await tester.runAsync(() async {
    ctrl.createBlankPlanDraft();
    await ctrl.updateActivePlanDraft(
      (d) => d.copyWith(
        mode: PlannerPreferenceMode.materialFirst,
        stonesFirst: false,
        switchLoss: 0.0,
        maxBudgetUnits: math.max(budgetUnits, 2),
        budgetUnits: budgetUnits,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  return (deps: deps, ctrl: ctrl, account: account, tempDir: tempDir);
}

int _bChoices(WorkspaceController ctrl, AccountKey key) =>
    ctrl
        .plannerProblemForAccount(key)
        ?.request
        .choices
        .where((c) => c.event == '8002')
        .length ??
    0;

bool _chipSelected(WidgetTester tester, String key) =>
    tester.widget<FilterChip>(find.byKey(Key(key))).selected;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start = _utc(2026, 12, 1);
  final end = _utc(2026, 12, 15);
  final events = <_WindowEventSpec>[
    _WindowEventSpec(
      eventId: 8001,
      warId: 9101,
      questId: 910101,
      name: 'A',
      start: start,
      end: end,
      dropItemId: '6501',
    ),
    _WindowEventSpec(
      eventId: 8002,
      warId: 9102,
      questId: 920201,
      name: 'B',
      start: start,
      end: end,
      dropItemId: '6502',
    ),
  ];

  testWidgets(
    'P4.203 real page unchecking last template yields zero candidates and recheck restores',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42301',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
        'tpl_primary',
      });
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
    expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
    expect(ctrl.adoptActivePlan(), isTrue);
    final t2Id = ctrl.activeBondTemplateState.templates
        .firstWhere((t) => t.templateId != 'tpl_primary')
        .templateId;

      await tester.tap(find.byKey(const Key('nav_bond')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bond_tab_formation')));
      await tester.pumpAndSettle();
      final t1Chip = find.byKey(const Key('quest_template_920201_tpl_primary'));
    final t2Chip = find.byKey(Key('quest_template_920201_$t2Id'));
      await tester.ensureVisible(t1Chip);
      await tester.pumpAndSettle();
      expect(
        _chipSelected(tester, 'quest_template_920201_tpl_primary'),
        isTrue,
      );
    expect(_chipSelected(tester, 'quest_template_920201_$t2Id'), isFalse);

      await tester.tap(t1Chip);
      await tester.pump();
      await _waitSettled(tester, ctrl);
      expect(tester.widget<FilterChip>(t2Chip).selected, isFalse);
      expect(tester.widget<FilterChip>(t1Chip).selected, isFalse);
      expect(
        ctrl.activeEventScopeState.approvedTemplatesByQuestId[DecimalId(
          '920201',
        )],
        isEmpty,
      );
      expect(_bChoices(ctrl, env.account.accountKey), 0);
      expect(
        ctrl.activeTab!.evaluation?.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl.adoptActivePlan(), isFalse);

      await tester.tap(t1Chip);
      await tester.pump();
      await _waitSettled(tester, ctrl);
      expect(tester.widget<FilterChip>(t1Chip).selected, isTrue);
      expect(tester.widget<FilterChip>(t2Chip).selected, isFalse);
      expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
      expect(ctrl.adoptActivePlan(), isTrue);
    },
  );

  testWidgets(
    'P4.203 explicit empty survives restart while missing old-save key stays unconfigured',
    (tester) async {
      final serialized = EventScopeState(
        approvedTemplatesByQuestId: <DecimalId, List<String>>{
          DecimalId('920201'): const <String>[],
        },
      );
      final roundTrip = EventScopeState.fromInputsJson(
        serialized.toInputsJson(),
        revision: 0,
      );
      expect(
        roundTrip.approvedTemplatesByQuestId.containsKey(DecimalId('920201')),
        isTrue,
      );
      expect(
        roundTrip.approvedTemplatesByQuestId[DecimalId('920201')],
        isEmpty,
      );

      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42302',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
      );
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
      await tester.runAsync(() async {
        ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{});
        await ctrl.saveActiveTab();
      });
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), 0);
      expect(ctrl.adoptActivePlan(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();

      final reopened = AppDependencies.createPortable(
        databasePath: '${env.tempDir.path}/userdata/sheba.db',
        catalogTransport: _WindowCatalogTransport(events),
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
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await _waitSettled(tester, ctrl2);
      expect(
        ctrl2.activeEventScopeState.approvedTemplatesByQuestId[DecimalId(
          '920201',
        )],
        isEmpty,
      );
      expect(
        ctrl2.activeEventScopeState.approvedTemplatesByQuestId.containsKey(
          DecimalId('920201'),
        ),
        isTrue,
      );
      expect(_bChoices(ctrl2, env.account.accountKey), 0);
      expect(
        ctrl2.activeTab!.evaluation?.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl2.adoptActivePlan(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());

      // Missing key = old save with no whitelist configured: approved templates apply.
      final oldEnv = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42303',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
      );
      addTearDown(oldEnv.deps.dispose);
      final oldCtrl = oldEnv.ctrl;
      final raw =
          jsonDecode(oldCtrl.activeEventScopeState.toInputsJson()) as Map;
      (raw['approvedTemplatesByQuestId'] as Map).remove('920201');
      final oldDecoded = EventScopeState.fromInputsJson(
        jsonEncode(raw),
        revision: 0,
      );
      expect(
        oldDecoded.approvedTemplatesByQuestId.containsKey(DecimalId('920201')),
        isFalse,
      );
      await tester.pumpWidget(ShebaApp(dependencies: oldEnv.deps));
      await _waitSettled(tester, oldCtrl);
      expect(_bChoices(oldCtrl, oldEnv.account.accountKey), greaterThan(0));
      expect(oldCtrl.adoptActivePlan(), isTrue);
    },
  );

  testWidgets(
    'P4.203 template revoke, revision token mismatch, and cross-tab invalidation',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42304',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      final t1Rev = ctrl.activeBondTemplateState.templates
          .firstWhere((t) => t.templateId == 'tpl_primary')
          .revision;
      ctrl.setActiveBondTemplate('tpl_primary');
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
        'tpl_primary@$t1Rev',
      });
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
      expect(ctrl.adoptActivePlan(), isTrue);

      await tester.runAsync(() async {
        ctrl.updateBondTemplateSlot(
          0,
          _slot(0, fixedServant: DecimalId('1001')),
        );
      });
      expect(ctrl.adoptActivePlan(), isFalse);
      await _waitSettled(tester, ctrl);
      expect(
        ctrl.activeBondTemplateState.templates
            .firstWhere((t) => t.templateId == 'tpl_primary')
            .revision,
        greaterThan(t1Rev),
      );
      expect(_bChoices(ctrl, env.account.accountKey), 0);
      expect(
        ctrl.activeTab!.evaluation?.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl.adoptActivePlan(), isFalse);

      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
        'tpl_primary',
      });
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
      expect(ctrl.adoptActivePlan(), isTrue);

      ctrl.setBondTemplateApproved(false);
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), 0);
      expect(
        ctrl.activeTab!.evaluation?.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl.adoptActivePlan(), isFalse);

      ctrl.setBondTemplateApproved(true);
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
      expect(ctrl.adoptActivePlan(), isTrue);

      await tester.runAsync(() async {
        ctrl.duplicateActiveTab();
      });
      await _waitSettled(tester, ctrl);
      expect(ctrl.tabs, hasLength(2));
      expect(ctrl.adoptActivePlan(), isTrue);
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{});
      await _waitSettled(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isFalse);
      ctrl.activateTab(0);
      await _waitSettled(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(_bChoices(ctrl, env.account.accountKey), 0);
    },
  );

  testWidgets(
    'P4.203 reset deleting a whitelisted template never falls back to another template',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42305',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
      );
      addTearDown(env.deps.dispose);
    final ctrl = env.ctrl;
    await tester.pumpWidget(ShebaApp(dependencies: env.deps));
    await _waitSettled(tester, ctrl);
    final t2Id = ctrl.activeBondTemplateState.templates
        .firstWhere((t) => t.templateId != 'tpl_primary')
        .templateId;
    ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{t2Id});
      await _waitSettled(tester, ctrl);
      expect(_bChoices(ctrl, env.account.accountKey), greaterThan(0));
      expect(ctrl.adoptActivePlan(), isTrue);
      ctrl.resetBondTemplateState();
      await _waitSettled(tester, ctrl);
      expect(
        ctrl.activeBondTemplateState.templates.any(
        (t) => t.templateId == t2Id,
        ),
        isFalse,
      );
      expect(_bChoices(ctrl, env.account.accountKey), 0);
      expect(
        ctrl.activeTab!.evaluation?.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl.adoptActivePlan(), isFalse);
    },
  );
}
