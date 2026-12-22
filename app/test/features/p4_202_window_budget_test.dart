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
  // Explicit planning instant: Dec 5 filters the live window; Nov 30 keeps all
  // synthetic Dec windows in the future for pure segmentation checks.
  ctrl.setEventEvaluationTimeUtc(
    checkFarmingWindow ? _utc(2026, 12, 5) : _utc(2026, 11, 30),
  );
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final start = _utc(2026, 12, 1);
  final end = _utc(2026, 12, 15);

  testWidgets(
    'P4.202 R1 overlapping different-end events share one starting AP',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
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
          end: end.subtract(const Duration(seconds: 1)),
          dropItemId: '6502',
        ),
      ];
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42211',
        items: const <String, int>{'100': 2},
        budgetUnits: 1,
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
      final problem = ctrl.plannerProblemForAccount(env.account.accountKey)!;
      final windows = problem.request.windows;
      expect(windows, hasLength(2));
      expect(windows.fold<int>(0, (s, w) => s + w.ap), 40);
      expect(windows.last.ap, 0);
      final ev = ctrl.activeTab!.evaluation!;
      expect(ev.solverPayload?.hasPlan == true, isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
    },
  );

  testWidgets(
    'P4.202 temporal segmentation handles partial/containing/adjacent/disjoint windows',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final events = <_WindowEventSpec>[
        _WindowEventSpec(
          eventId: 8101,
          warId: 9101,
          questId: 910101,
          name: 'P1',
          start: _utc(2026, 12, 1),
          end: _utc(2026, 12, 2),
          dropItemId: '6501',
        ),
        _WindowEventSpec(
          eventId: 8102,
          warId: 9102,
          questId: 910102,
          name: 'P2',
          start: _utc(2026, 12, 1, 12),
          end: _utc(2026, 12, 2, 12),
          dropItemId: '6502',
        ),
        _WindowEventSpec(
          eventId: 8103,
          warId: 9103,
          questId: 910103,
          name: 'C1',
          start: _utc(2026, 12, 10),
          end: _utc(2026, 12, 12),
          dropItemId: '6501',
        ),
        _WindowEventSpec(
          eventId: 8104,
          warId: 9104,
          questId: 910104,
          name: 'C2',
          start: _utc(2026, 12, 10, 12),
          end: _utc(2026, 12, 11),
          dropItemId: '6502',
        ),
        _WindowEventSpec(
          eventId: 8105,
          warId: 9105,
          questId: 910105,
          name: 'N1',
          start: _utc(2026, 12, 20),
          end: _utc(2026, 12, 21),
          dropItemId: '6501',
        ),
        _WindowEventSpec(
          eventId: 8106,
          warId: 9106,
          questId: 910106,
          name: 'N2',
          start: _utc(2026, 12, 21),
          end: _utc(2026, 12, 22),
          dropItemId: '6502',
        ),
        _WindowEventSpec(
          eventId: 8107,
          warId: 9107,
          questId: 910107,
          name: 'D1',
          start: _utc(2026, 12, 25),
          end: _utc(2026, 12, 26),
          dropItemId: '6501',
        ),
        _WindowEventSpec(
          eventId: 8108,
          warId: 9108,
          questId: 910108,
          name: 'D2',
          start: _utc(2026, 12, 29),
          end: _utc(2026, 12, 30),
          dropItemId: '6502',
        ),
      ];

      Future<void> checkPair(
        String userId,
        List<String> selected,
        int expectedWindows,
        List<int> expectedNatural,
        Set<String> expectedEventIds,
      ) async {
        final env = await _setup(
          tester,
          events: events,
          selectedEventIds: selected,
          userId: userId,
          items: const <String, int>{},
          budgetUnits: 0,
          withDemand958: false,
          checkFarmingWindow: false,
        );
        try {
          final ctrl = env.ctrl;
          await tester.pumpWidget(ShebaApp(dependencies: env.deps));
          await _waitSettled(tester, ctrl);
          final problem = ctrl.plannerProblemForAccount(
            env.account.accountKey,
          )!;
          final windows = problem.request.windows;
          expect(windows.map((w) => w.ap).toList(), expectedNatural);
          expect(windows, hasLength(expectedWindows));
          final windowIdsByEvent = <String, Set<String>>{};
          for (final c in problem.request.choices) {
            windowIdsByEvent
                .putIfAbsent(c.event, () => <String>{})
                .add(c.window);
          }
          expect(windowIdsByEvent.keys.toSet(), expectedEventIds);
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          env.deps.dispose();
        }
      }

      await checkPair('42221', ['8101', '8102'], 3, [40, 0, 0], {
        '8101',
        '8102',
      });
      await checkPair('42222', ['8103', '8104'], 3, [40, 0, 0], {
        '8103',
        '8104',
      });
      await checkPair('42223', ['8105', '8106'], 2, [40, 40], {'8105', '8106'});
      await checkPair('42224', ['8107', '8108'], 2, [40, 40], {'8107', '8108'});
    },
  );

  testWidgets(
    'P4.202 R3 missing actMax blocks apple-dependent adoption but allows natural AP',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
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
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42231',
        items: const <String, int>{'100': 2},
        budgetUnits: 2,
        actMax: null,
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
      expect(
        ctrl
            .plannerAssemblyForAccount(env.account.accountKey)!
            .issues
            .any((i) => i.code == 'missing_act_max'),
        isTrue,
      );
      expect(
        ctrl.activeTab!.evaluation!.solverPayload?.hasPlan == true,
        isFalse,
      );
      expect(ctrl.adoptActivePlan(), isFalse);

      // Natural-AP-only scene: remove Y source and require only one run of A.
      await tester.runAsync(() async {
        ctrl.setEventSelected(DecimalId('8002'), false);
        ctrl.editDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        );
        ctrl.removeDemandLine(DecimalId('6502'));
      });
      await _waitSettled(tester, ctrl);
      final naturalOnly = ctrl.activeTab!.evaluation!;
      expect(naturalOnly.solverPayload?.hasPlan, isTrue);
      expect(
        naturalOnly.solverPayload!.applesUsed.values.fold<int>(
          0,
          (a, b) => a + b,
        ),
        0,
      );
      expect(ctrl.adoptActivePlan(), isTrue);
    },
  );

  testWidgets(
    'P4.202 R7 piece budget caps total apples across kinds and curve matches solve',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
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
      final env = await _setup(
        tester,
        events: events,
        selectedEventIds: const <String>['8001', '8002'],
        userId: '42241',
        items: const <String, int>{'101': 2},
        budgetUnits: 1,
        actMax: '80',
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitSettled(tester, ctrl);
      final oneUnit = ctrl.activeTab!.evaluation!;
      expect(oneUnit.solverPayload?.hasPlan == true, isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
      // Curve at 1 piece must also not certify a 2-piece plan.
      final pointOne = oneUnit.curve.where((p) => p.budgetUnits == 1);
      if (pointOne.isNotEmpty) {
        expect(pointOne.first.totalRuns, 0);
      }
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 2));
      });
      await _waitSettled(tester, ctrl);
      final twoUnits = ctrl.activeTab!.evaluation!;
      final payload = twoUnits.solverPayload!;
      expect(payload.hasPlan, isTrue);
      expect(
        payload.applesUsed.values.fold<int>(0, (a, b) => a + b),
        lessThanOrEqualTo(2),
      );
      expect(payload.applesUsed['silver'], 2);
      expect(payload.grossAppleAp, 80);
      expect(payload.applesReturned.values.fold<int>(0, (a, b) => a + b), 0);
    },
  );
}
