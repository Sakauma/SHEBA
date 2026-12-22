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

const _curve = <int>[100, 200, 300, 400, 1000, 2000, 3000, 4000, 5000, 6000];

final class _QuestSpec {
  const _QuestSpec(
    this.questId,
    this.warId,
    this.name,
    this.dropItemId, {
    this.openedAtUtc,
    this.closedAtUtc,
  });
  final int questId;
  final int warId;
  final String name;
  final String dropItemId;
  final DateTime? openedAtUtc;
  final DateTime? closedAtUtc;
}

final class _EventSpec {
  const _EventSpec(
    this.eventId,
    this.warId,
    this.name, {
    required this.cnStart,
    required this.cnEnd,
    required this.cnShopClose,
    this.jpStart,
    this.jpEnd,
    this.jpShopClose,
    required this.quests,
  });
  final int eventId;
  final int warId;
  final String name;
  final DateTime cnStart;
  final DateTime cnEnd;
  final DateTime cnShopClose;
  final DateTime? jpStart;
  final DateTime? jpEnd;
  final DateTime? jpShopClose;
  final List<_QuestSpec> quests;
}

List<_EventSpec> _specs() {
  final dec5 = DateTime.utc(2026, 12, 5);
  return <_EventSpec>[
    _EventSpec(
      8001,
      9101,
      '过期活动',
      cnStart: DateTime.utc(2018, 12, 1),
      cnEnd: DateTime.utc(2018, 12, 15),
      cnShopClose: DateTime.utc(2018, 12, 22),
      quests: const <_QuestSpec>[_QuestSpec(910101, 9101, '过期关卡', '6501')],
    ),
    _EventSpec(
      8002,
      9102,
      '未来活动',
      cnStart: DateTime.utc(2026, 12, 20),
      cnEnd: DateTime.utc(2026, 12, 30),
      cnShopClose: DateTime.utc(2027, 1, 5),
      quests: const <_QuestSpec>[_QuestSpec(920201, 9102, '未来关卡', '6502')],
    ),
    _EventSpec(
      8003,
      9103,
      '仅兑换期',
      cnStart: DateTime.utc(2026, 12, 1),
      cnEnd: DateTime.utc(2026, 12, 4),
      cnShopClose: DateTime.utc(2026, 12, 10),
      quests: const <_QuestSpec>[_QuestSpec(930301, 9103, '兑换关卡', '6503')],
    ),
    _EventSpec(
      8004,
      9104,
      '分阶段活动',
      cnStart: DateTime.utc(2026, 12, 1),
      cnEnd: DateTime.utc(2026, 12, 20),
      cnShopClose: DateTime.utc(2026, 12, 22),
      quests: <_QuestSpec>[
        _QuestSpec(
          940401,
          9104,
          '一阶段',
          '6501',
          openedAtUtc: DateTime.utc(2026, 12, 1),
          closedAtUtc: DateTime.utc(2026, 12, 8),
        ),
        _QuestSpec(
          940402,
          9104,
          '二阶段',
          '6502',
          openedAtUtc: DateTime.utc(2026, 12, 10),
          closedAtUtc: DateTime.utc(2026, 12, 20),
        ),
      ],
    ),
    _EventSpec(
      8006,
      9106,
      '临界日活动',
      cnStart: dec5,
      cnEnd: DateTime.utc(2026, 12, 6),
      cnShopClose: DateTime.utc(2026, 12, 8),
      quests: const <_QuestSpec>[_QuestSpec(960601, 9106, '临界关卡', '6501')],
    ),
    _EventSpec(
      8007,
      9107,
      '区服差异活动',
      cnStart: dec5,
      cnEnd: DateTime.utc(2026, 12, 15),
      cnShopClose: DateTime.utc(2026, 12, 22),
      jpStart: DateTime.utc(2026, 1, 1),
      jpEnd: DateTime.utc(2026, 1, 2),
      jpShopClose: DateTime.utc(2026, 1, 10),
      quests: const <_QuestSpec>[_QuestSpec(970701, 9107, '区服关卡', '6501')],
    ),
  ];
}

final class _TimeCatalogTransport implements CatalogTransportPort {
  _TimeCatalogTransport([List<_EventSpec>? specs]) : specs = specs ?? _specs();
  final List<_EventSpec> specs;

  Map<String, String> _shards() {
    final events = <String, Object?>{};
    final wiki = <String, Object?>{};
    final wars = <String, Object?>{};
    final drops = <String, Object?>{};
    for (final s in specs) {
      events['${s.eventId}'] = <String, Object?>{
        'id': s.eventId,
        'name': s.name,
        'warIds': <Object?>[s.warId],
        // events.json is the JP game-data schedule; CN confirmed times come
        // from wiki_events.
        'startedAt': (s.jpStart ?? s.cnStart).millisecondsSinceEpoch ~/ 1000,
        'endedAt': (s.jpEnd ?? s.cnEnd).millisecondsSinceEpoch ~/ 1000,
        'shopClosedAt':
            (s.jpShopClose ?? s.cnShopClose).millisecondsSinceEpoch ~/ 1000,
      };
      final jpStart = s.jpStart ?? s.cnStart;
      final jpEnd = s.jpEnd ?? s.cnEnd;
      final jpClose = s.jpShopClose ?? s.cnShopClose;
      wiki['${s.eventId}'] = <String, Object?>{
        'id': s.eventId,
        'startTime': <String, Object?>{
          'cn': s.cnStart.millisecondsSinceEpoch ~/ 1000,
          'jp': jpStart.millisecondsSinceEpoch ~/ 1000,
        },
        'endTime': <String, Object?>{
          'cn': s.cnEnd.millisecondsSinceEpoch ~/ 1000,
          'jp': jpEnd.millisecondsSinceEpoch ~/ 1000,
        },
        'shopClosedAt': <String, Object?>{
          'cn': s.cnShopClose.millisecondsSinceEpoch ~/ 1000,
          'jp': jpClose.millisecondsSinceEpoch ~/ 1000,
        },
      };
      wars['${s.warId}'] = <String, Object?>{
        'id': s.warId,
        'quests': <Object?>[
          for (final q in s.quests)
            <String, Object?>{
              'id': q.questId,
              'warId': q.warId,
              'name': q.name,
              'type': 'free',
              'consume': 40,
              'bond': 100,
              if (q.openedAtUtc != null)
                'openedAt': q.openedAtUtc!.millisecondsSinceEpoch ~/ 1000,
              if (q.closedAtUtc != null)
                'closedAt': q.closedAtUtc!.millisecondsSinceEpoch ~/ 1000,
            },
        ],
      };
      for (final q in s.quests) {
        drops['${q.questId}01'] = <String, Object?>{
          'runs': 100,
          'items': <String, Object?>{q.dropItemId: 100},
          'groups': <String, Object?>{q.dropItemId: 100},
          'sampleRegion': 'CN',
        };
      }
    }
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
      'wiki_events.json': jsonEncode(wiki),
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
          'timestamp': 1796000700,
          'dataVersion': '2026.p4302.cn',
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
  required Map<String, int> apples,
  Map<String, int> materials = const <String, int>{},
  String userId = '43101',
  Region region = Region.cn,
  AccountChannel channel = AccountChannel.bilibiliAndroid,
  DateTime? serverTimeUtc,
}) {
  final base = serverTimeUtc ?? DateTime.utc(2026, 12, 5);
  final f = File('$tempPath/snapshot-$userId-$offset-${region.code}.json');
  f.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime':
            base.millisecondsSinceEpoch ~/ 1000 + offset,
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
              '6501': materials['6501'] ?? 0,
              '6502': materials['6502'] ?? 0,
              '6503': materials['6503'] ?? 0,
              '6504': materials['6504'] ?? 0,
              '100': apples['100'] ?? 0,
              '101': apples['101'] ?? 0,
              '102': apples['102'] ?? 0,
              '104': apples['104'] ?? 0,
            }.entries)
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
    confirmedRegion: region,
    confirmedChannel: channel,
  );
  expect(
    preview?.isValid,
    isTrue,
    reason: preview?.errors.map((e) => e.code).join(','),
  );
  expect(
    ctrl.commitPendingImport(region: region, channel: channel),
    isNotNull,
  );
}

Future<void> _settle(WidgetTester tester, WorkspaceController ctrl) async {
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
  required String userId,
  Map<String, int> apples = const <String, int>{'100': 2},
  DateTime? serverTimeUtc,
  Region region = Region.cn,
  AccountChannel channel = AccountChannel.bilibiliAndroid,
  List<_EventSpec>? specs,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4302_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _TimeCatalogTransport(specs),
  );
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: region,
    channel: channel,
    rawGameUserId: userId,
    alias: 'P4.302 $userId',
  )!;
  expect(await ctrl.refreshCatalog(), isTrue);
  _loadSnapshot(
    ctrl,
    tempDir.path,
    0,
    apples: apples,
    userId: userId,
    region: region,
    channel: channel,
    serverTimeUtc: serverTimeUtc,
  );
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  if (region != Region.cn) {
    ctrl.selectCatalogRegion(region);
    expect(await ctrl.refreshCatalog(), isTrue);
  }
  // Do NOT call setEventEvaluationTimeUtc: production default must be the
  // authoritative snapshot clock. Tests that need another instant set it
  // explicitly in the test body.
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(i, _slot(i, fixedServant: DecimalId('1001')));
  }
  ctrl.setBondTemplateApproved(true);
  for (final questId in <String>[
    '910101',
    '920201',
    '930301',
    '940401',
    '940402',
    '960601',
    '970701',
  ]) {
    ctrl.setQuestApprovedTemplates(DecimalId(questId), <String>{'tpl_primary'});
  }
  return (deps: deps, ctrl: ctrl, account: account, tempDir: tempDir);
}

Future<WorkspaceTab?> _makeDraft(
  WidgetTester tester,
  WorkspaceController ctrl, {
  double switchLoss = 0.0,
}) async {
  await tester.runAsync(() async {
    ctrl.createBlankPlanDraft(title: 'D');
    await ctrl.updateActivePlanDraft(
      (d) => d.copyWith(
        mode: PlannerPreferenceMode.materialFirst,
        stonesFirst: false,
        switchLoss: switchLoss,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  return ctrl.activeTab;
}

bool _hasPlan(WorkspaceController ctrl) =>
    ctrl.activeTab?.evaluation?.solverPayload?.hasPlan == true;

Future<void> _waitForCondition(
  WidgetTester tester,
  bool Function() condition,
) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (condition()) {
      await tester.pump();
      return;
    }
  }
  fail('condition did not become true before timeout');
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

String _visiblePageText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .join(' / ');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.302 default production clock rejects expired/exchange-only windows and '
    'allows future events and phase-clipped windows',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(tester, userId: '43101');
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;

      // P4.403: the production clock is the real advancing clock; this
      // fixed-date fixture injects only the allowed external evaluation clock.
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      expect(ctrl.eventEvaluationTimeUtc, DateTime.utc(2026, 12, 5));

      // Expired 2018 event: selectable or rejected, but never plannable.
      final okExpired = ctrl.setEventSelected(DecimalId('8001'), true);
      if (okExpired) {
        expect(
          ctrl.upsertManualDemandLine(
            itemId: DecimalId('6501'),
            requested: 1,
            hard: true,
          ),
          isTrue,
        );
        await _makeDraft(tester, ctrl, switchLoss: 0.0);
        expect(_hasPlan(ctrl), isFalse);
        expect(ctrl.adoptActivePlan(), isFalse);
        expect(
          ctrl.activeEventDropResolution.eligibleQuestProfiles.any(
            (p) => p.eventId == DecimalId('8001'),
          ),
          isFalse,
        );
      }
      // Reset selection for next check.
      if (okExpired) {
        ctrl.setEventSelected(DecimalId('8001'), false);
      }
      expect(ctrl.setEventSelected(DecimalId('8003'), true), isTrue);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      expect(
        ctrl
            .activeEventDropResolution
            .eventViews
            .firstWhere((v) => v.event.eventId == DecimalId('8003'))
            .isExchangeOnlyAtCheckTime,
        isTrue,
      );

      // Future known event is plannable in its future window.
      expect(ctrl.setEventSelected(DecimalId('8003'), false), isTrue);
      expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
      ctrl.removeDemandLine(DecimalId('6501'));
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6502'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _settle(tester, ctrl);
      final p2 = ctrl.plannerProblemForAccount(key)!;
      expect(p2.request.selectedEvents, <String>['8002']);
      expect(p2.request.windows.map((w) => w.ap).toList(), <int>[40]);
      expect(p2.request.choices.every((c) => c.event == '8002'), isTrue);
      expect(_hasPlan(ctrl), isTrue);
      expect(ctrl.adoptActivePlan(), isTrue);

      // Quest phase open/close cuts the window timeline and assigns choices
      // only to windows inside each quest's own open interval.
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            budgetUnits: 2,
            events: <PlanEventToggle>[
              for (final e in ctrl.activeEventDropResolution.eventViews)
                PlanEventToggle(
                  eventId: e.event.eventId.value,
                  name: e.event.name,
                  selected: e.event.eventId == DecimalId('8004'),
                  hasStats: e.hasAnyValidStats,
                ),
            ],
          ),
        );
      });
      expect(ctrl.setEventSelected(DecimalId('8002'), false), isTrue);
      expect(ctrl.setEventSelected(DecimalId('8004'), true), isTrue);
      ctrl.removeDemandLine(DecimalId('6502'));
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _settle(tester, ctrl);
      final p4 = ctrl.plannerProblemForAccount(key)!;
      expect(p4.request.windows, hasLength(2));
      expect(p4.request.windows.map((w) => w.ap).toList(), <int>[40, 0]);
      String windowOf(String quest) => p4.request.choices
          .firstWhere((c) => c.quest == quest)
          .window;
      expect(
        p4.request.choices.where((c) => c.quest == '940401').every(
          (c) => c.window == windowOf('940401'),
        ),
        isTrue,
      );
      expect(
        windowOf('940401') == windowOf('940402'),
        isFalse,
        reason: 'phase 1 ends Dec 8 and phase 2 opens Dec 10',
      );
      expect(_hasPlan(ctrl), isTrue);

      // Critical seconds: window [Dec 5 00:00, Dec 6 00:00).
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            events: <PlanEventToggle>[
              for (final e in ctrl.activeEventDropResolution.eventViews)
                PlanEventToggle(
                  eventId: e.event.eventId.value,
                  name: e.event.name,
                  selected: e.event.eventId == DecimalId('8006'),
                  hasStats: e.hasAnyValidStats,
                ),
            ],
          ),
        );
      });
      expect(ctrl.setEventSelected(DecimalId('8004'), false), isTrue);
      expect(ctrl.setEventSelected(DecimalId('8006'), true), isTrue);
      ctrl.removeDemandLine(DecimalId('6502'));
      await _settle(tester, ctrl);
      // Default asOf == window start is inclusive -> eligible.
      expect(_hasPlan(ctrl), isTrue);
      ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5, 23, 59, 59));
      await _settle(tester, ctrl);
      expect(_hasPlan(ctrl), isTrue);
      ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 6));
      await _settle(tester, ctrl);
      expect(_hasPlan(ctrl), isFalse);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      // Clearing the explicit clock returns to the snapshot server time.
      ctrl.setEventEvaluationTimeUtc(null);
      await _settle(tester, ctrl);
      expect(_hasPlan(ctrl), isTrue);
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
    },
  );

  testWidgets(
    'P4.302 region-specific windows and cross-midnight reopening stay honest',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      Future<bool> runRegion(Region region, AccountChannel channel, String uid) async {
        final env = await _setup(
          tester,
          userId: uid,
          region: region,
          channel: channel,
          serverTimeUtc: DateTime.utc(2026, 12, 5),
        );
        addTearDown(env.deps.dispose);
        final ctrl = env.ctrl;
        ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
        expect(ctrl.setEventSelected(DecimalId('8007'), true), isTrue);
        expect(
          ctrl.upsertManualDemandLine(
            itemId: DecimalId('6501'),
            requested: 1,
            hard: true,
          ),
          isTrue,
        );
        await _makeDraft(tester, ctrl);
        return _hasPlan(ctrl);
      }

      // CN window Dec 5..15 is open at the snapshot time.
      expect(await runRegion(Region.cn, AccountChannel.bilibiliAndroid, '43102'), isTrue);
      // JP window Jan 1..2 already ended at the same snapshot time.
      expect(await runRegion(Region.jp, AccountChannel.jpOfficial, '43102'), isFalse);
    },
  );

  testWidgets(
    'P4.302 apple inventory growth raises only the ceiling; shrinkage clamps; '
    '0->positive, mixed kinds, restart',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        userId: '43103',
        apples: const <String, int>{'100': 2},
      );
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6502'),
          requested: 2,
          hard: true,
        ),
        isTrue,
      );
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: '预算同步');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            stonesFirst: false,
            switchLoss: 0.0,
            budgetUnits: 2,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      var tab = ctrl.activeTab!;
      expect(tab.planDraft!.maxBudgetUnits, 2);
      expect(tab.planDraft!.budgetUnits, 2);
      final incrFinder = find.byKey(const Key('budget_increment_button'));
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _settle(tester, ctrl);
      expect(tester.widget<OutlinedButton>(incrFinder).onPressed, isNull);
      await tester.tap(find.byKey(const Key('budget_decrement_button')));
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);

      // Growth 2 -> 5: ceiling follows, chosen value is NOT silently raised.
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl,
          env.tempDir.path,
          30,
          apples: const <String, int>{'100': 5},
          userId: '43103',
        );
      });
      await _settle(tester, ctrl);
      tab = ctrl.activeTab!;
      expect(tab.planDraft!.maxBudgetUnits, 5);
      expect(tab.planDraft!.budgetUnits, 1);
      expect(
        ctrl
            .plannerProblemForAccount(key)!
            .request
            .apples
            .fold<int>(0, (sum, a) => sum + a.stock),
        5,
      );
      expect(tester.widget<OutlinedButton>(incrFinder).onPressed, isNotNull);
      await tester.tap(incrFinder);
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
      expect(_hasPlan(ctrl), isTrue);

      // Mixed apples: total spendable pieces are summed across kinds.
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl,
          env.tempDir.path,
          60,
          apples: const <String, int>{
            '100': 2,
            '101': 2,
            '102': 1,
            '104': 3,
          },
          userId: '43103',
          serverTimeUtc: DateTime.utc(2026, 12, 5, 0, 1),
        );
      });
      // The new snapshot clock shifted only by minutes; keep explicit clock so
      // the future event stays in the same planning window family.
      ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.maxBudgetUnits, 8);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);

      // Shrinkage below chosen budget: ceiling and chosen value both shrink.
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 6));
      });
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 6);
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl,
          env.tempDir.path,
          180,
          apples: const <String, int>{'100': 2},
          userId: '43103',
        );
      });
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.maxBudgetUnits, 2);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);

      // Saved draft survives restart; a later import re-syncs the ceiling.
      await tester.runAsync(() async {
        await ctrl.saveActiveTab();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      env.deps.dispose();
      closed = true;
      final reopened = AppDependencies.createPortable(
        databasePath: '${env.tempDir.path}/userdata/sheba.db',
        catalogTransport: _TimeCatalogTransport(),
      );
      addTearDown(reopened.dispose);
      final ctrl2 = reopened.workspaceController;
      await tester.runAsync(() async {
        ctrl2.refreshAccounts();
        if (ctrl2.tabs.isEmpty) {
          ctrl2.selectAccount(key);
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      expect(ctrl2.tabs.single.planDraft!.budgetUnits, 2);
      expect(ctrl2.tabs.single.planDraft!.maxBudgetUnits, 2);
      ctrl2.selectAccount(key);
      ctrl2.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl2,
          env.tempDir.path,
          240,
          apples: const <String, int>{'100': 4},
          userId: '43103',
        );
      });
      await _settle(tester, ctrl2);
      expect(ctrl2.activeTab!.planDraft!.maxBudgetUnits, 4);
      expect(ctrl2.activeTab!.planDraft!.budgetUnits, 2);
    },
  );

  testWidgets(
    'P4.302 0 -> positive inventory enables increment without raising chosen budget',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _setup(
        tester,
        userId: '43104',
        apples: const <String, int>{},
      );
      addTearDown(env.deps.dispose);
      final ctrl = env.ctrl;
      expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft(title: '零库存');
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            stonesFirst: false,
            switchLoss: 0.0,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.maxBudgetUnits, 0);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 0);
      final incr = find.byKey(const Key('budget_increment_button'));
      expect(tester.widget<OutlinedButton>(incr).onPressed, isNull);
      await tester.runAsync(() async {
        _loadSnapshot(
          ctrl,
          env.tempDir.path,
          30,
          apples: const <String, int>{'100': 3},
          userId: '43104',
        );
      });
      await _settle(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.maxBudgetUnits, 3);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 0);
      expect(tester.widget<OutlinedButton>(incr).onPressed, isNotNull);
    },
  );

  testWidgets(
    'P4.504 foreground cutoff invalidates active plan, event page 1->0, and rejects adoption/recording at and after boundary',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final end = DateTime.utc(2026, 12, 15);
      final specs = <_EventSpec>[
        _EventSpec(
          8001,
          9101,
          '跨截止活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: end,
          cnShopClose: DateTime.utc(2026, 12, 22),
          quests: const <_QuestSpec>[
            _QuestSpec(910101, 9101, '跨截止关卡', '6501'),
          ],
        ),
      ];
      final env = await _setup(
        tester,
        userId: '45041',
        serverTimeUtc: DateTime.utc(2018, 12, 5),
        specs: specs,
      );
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      var now = end.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, hasLength(1));
      expect(_hasPlan(ctrl), isTrue);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isTrue);
      final pendingOperation = ctrl.allocateExecutionOperationId();
      await _tapKey(tester, 'nav_events');
      final beforeText = _visiblePageText(tester);
      expect(beforeText, contains('合格可刷关卡'));
      expect(beforeText, contains('1 关'));

      // No per-frame recomputation or notification while the clock has not
      // reached a boundary.
      final resolutionBefore = ctrl.activeEventDropResolution;
      var notifications = 0;
      void listener() => notifications++;
      ctrl.addListener(listener);
      await tester.pump();
      await tester.pump();
      expect(ctrl.activeEventDropResolution, same(resolutionBefore));
      expect(notifications, 0);
      ctrl.removeListener(listener);

      now = end;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await _waitForCondition(
        tester,
        () =>
            ctrl.activeEventDropResolution.eligibleQuestProfiles.isEmpty &&
            !_hasPlan(ctrl),
      );
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.activeTab!.jobStatus, isNot(WorkspaceJobStatus.provenOptimal));
      expect(
        ctrl.activeTab!.planDraft!.targets.any(
          (t) => t.itemId == '6501' && t.requested == 1,
        ),
        isTrue,
      );
      final atBoundaryText = _visiblePageText(tester);
      expect(atBoundaryText, contains('0 关'));
      expect(atBoundaryText, contains('兑换期（不可刷本）'));
      final executionsBefore = env.deps.accountStore!
          .listExecutions(
            accountKey: key,
            planId: ctrl.activeTab!.key.instanceUuid,
          )
          .length;
      final recordAtBoundary = await tester.runAsync(
        () => ctrl.recordActivePlanProgress(
          operationId: pendingOperation,
          stepId: 'step_0',
          runsDelta: 1,
        ),
      );
      expect(recordAtBoundary, isFalse);
      expect(
        env.deps.accountStore!
            .listExecutions(
              accountKey: key,
              planId: ctrl.activeTab!.key.instanceUuid,
            )
            .length,
        executionsBefore,
      );

      now = end.add(const Duration(seconds: 1));
      await _tapKey(tester, 'nav_events');
      await _waitForCondition(
        tester,
        () => ctrl.activeEventDropResolution.eligibleQuestProfiles.isEmpty,
      );
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(
        env.deps.accountStore!
            .listExecutions(
              accountKey: key,
              planId: ctrl.activeTab!.key.instanceUuid,
            )
            .length,
        executionsBefore,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
    },
  );

  testWidgets(
    'P4.504 exchange-only window and expired quest phase exclude only the stale items while sibling phase stays plannable',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final phaseClose = DateTime.utc(2026, 12, 10);
      final specs = <_EventSpec>[
        _EventSpec(
          8003,
          9103,
          '仅兑换期活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: DateTime.utc(2026, 12, 4),
          cnShopClose: DateTime.utc(2026, 12, 10),
          quests: const <_QuestSpec>[
            _QuestSpec(930301, 9103, '兑换关卡', '6503'),
          ],
        ),
        _EventSpec(
          8004,
          9104,
          '双阶段活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: DateTime.utc(2026, 12, 20),
          cnShopClose: DateTime.utc(2026, 12, 22),
          quests: <_QuestSpec>[
            _QuestSpec(
              940401,
              9104,
              '一阶段',
              '6501',
              openedAtUtc: DateTime.utc(2026, 12, 1),
              closedAtUtc: phaseClose,
            ),
            _QuestSpec(
              940402,
              9104,
              '二阶段',
              '6502',
              openedAtUtc: DateTime.utc(2026, 12, 1),
              closedAtUtc: DateTime.utc(2026, 12, 20),
            ),
          ],
        ),
      ];
      final env = await _setup(
        tester,
        userId: '45042',
        specs: specs,
      );
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      var now = DateTime.utc(2026, 12, 5, 12);
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8003'), true), isTrue);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      expect(
        ctrl.activeEventDropResolution.eventViews
            .firstWhere((v) => v.event.eventId == DecimalId('8003'))
            .isExchangeOnlyAtCheckTime,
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
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(_hasPlan(ctrl), isFalse);
      await _tapKey(tester, 'nav_events');
      final exchangeText = _visiblePageText(tester);
      expect(exchangeText, contains('兑换期（不可刷本）'));
      expect(exchangeText, contains('0 关'));

      ctrl.removeDemandLine(DecimalId('6503'));
      expect(ctrl.setEventSelected(DecimalId('8003'), false), isTrue);
      now = phaseClose.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8004'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6502'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _tapKey(tester, 'nav_workspace');
      await _settle(tester, ctrl);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, hasLength(2));
      expect(_hasPlan(ctrl), isTrue);
      expect(ctrl.adoptActivePlan(), isTrue);

      final phaseTabKey = ctrl.activeTab!.key;
      now = phaseClose.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await _waitForCondition(tester, () {
        final problem = ctrl.plannerProblemForAccount(key);
        return ctrl.activeEventDropResolution.eligibleQuestProfiles.length ==
                1 &&
            problem != null &&
            !problem.request.choices.any((c) => c.quest == '940401');
      });
      await _settle(tester, ctrl);
      expect(ctrl.isTabAdopted(phaseTabKey), isFalse);
      final remaining =
          ctrl.activeEventDropResolution.eligibleQuestProfiles.single;
      expect(remaining.questId, DecimalId('940402'));
      final problem = ctrl.plannerProblemForAccount(key)!;
      expect(problem.request.choices.any((c) => c.quest == '940401'), isFalse);
      expect(problem.request.choices.any((c) => c.quest == '940402'), isTrue);
      expect(_hasPlan(ctrl), isTrue);
      expect(ctrl.adoptActivePlan(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
    },
  );

  testWidgets(
    'P4.504 daily login rollover crosses while foreground and invalidates old adoption without dropping still-open event',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final specs = <_EventSpec>[
        _EventSpec(
          8001,
          9101,
          '跨登录日活动',
          cnStart: DateTime.utc(2026, 12, 14, 12),
          cnEnd: DateTime.utc(2026, 12, 16),
          cnShopClose: DateTime.utc(2026, 12, 17),
          quests: const <_QuestSpec>[
            _QuestSpec(910101, 9101, '跨日关卡', '6501'),
          ],
        ),
      ];
      final env = await _setup(tester, userId: '45043', specs: specs);
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      // 2026-12-15 04:00 Asia/Shanghai == 2026-12-14 20:00 UTC.
      final resetUtc = DateTime.utc(2026, 12, 14, 20);
      var now = resetUtc.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      final tabKey = ctrl.activeTab!.key;
      now = resetUtc.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await _waitForCondition(
        tester,
        () =>
            ctrl.activeTab!.jobStatus != WorkspaceJobStatus.computing &&
            _hasPlan(ctrl),
      );
      await _settle(tester, ctrl);
      expect(ctrl.isTabAdopted(tabKey), isFalse);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, hasLength(1));
      expect(_hasPlan(ctrl), isTrue);
      expect(ctrl.adoptActivePlan(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
    },
  );

  testWidgets(
    'P4.504 lifecycle pause cancels foreground timer and resume refreshes after deadline',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final end = DateTime.utc(2026, 12, 15);
      final specs = <_EventSpec>[
        _EventSpec(
          8001,
          9101,
          '恢复前台活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: end,
          cnShopClose: DateTime.utc(2026, 12, 22),
          quests: const <_QuestSpec>[
            _QuestSpec(910101, 9101, '恢复关卡', '6501'),
          ],
        ),
      ];
      final env = await _setup(tester, userId: '45044', specs: specs);
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      var now = end.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      final tabKey = ctrl.activeTab!.key;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = end.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, hasLength(1));
      expect(ctrl.isTabAdopted(tabKey), isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await _waitForCondition(
        tester,
        () =>
            ctrl.activeEventDropResolution.eligibleQuestProfiles.isEmpty &&
            !_hasPlan(ctrl),
      );
      expect(ctrl.isTabAdopted(tabKey), isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
      await _tapKey(tester, 'nav_events');
      expect(_visiblePageText(tester), contains('0 关'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
    },
  );

  testWidgets(
    'P4.504 cold reopen and account switch cancel old timers and never restore expired adoptability',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final end = DateTime.utc(2026, 12, 15);
      final specs = <_EventSpec>[
        _EventSpec(
          8001,
          9101,
          '重启计时活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: end,
          cnShopClose: DateTime.utc(2026, 12, 22),
          quests: const <_QuestSpec>[
            _QuestSpec(910101, 9101, '重启关卡', '6501'),
          ],
        ),
      ];
      final env = await _setup(tester, userId: '45045', specs: specs);
      final dbPath = '${env.tempDir.path}/userdata/sheba.db';
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      var now = end.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(
        await tester.runAsync(() => ctrl.saveActiveTab()),
        isTrue,
      );

      // Destroying the shell cancels its scheduled boundary timer.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      now = end.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 5));
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, hasLength(1));

      // Reopen the same database after the cutoff: the stale plan cannot be
      // adopted or revived from persisted state.
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
      final reopened = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _TimeCatalogTransport(specs),
      );
      addTearDown(reopened.dispose);
      final ctrl2 = reopened.workspaceController;
      ctrl2.refreshAccounts();
      if (ctrl2.tabs.isEmpty) ctrl2.selectAccount(key);
      await tester.pumpWidget(ShebaApp(dependencies: reopened));
      await _settle(tester, ctrl2);
      ctrl2.setEvaluationClock(() => now);
      await _settle(tester, ctrl2);
      expect(
        ctrl2.activeEventDropResolution.eligibleQuestProfiles,
        isEmpty,
      );
      expect(_hasPlan(ctrl2), isFalse);
      expect(ctrl2.adoptActivePlan(), isFalse);
      expect(ctrl2.isTabAdopted(ctrl2.activeTab!.key), isFalse);

      // Account switch cancels the old account's timer too.
      final other = ctrl2.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '45046',
        alias: 'P4.504 other',
      )!;
      expect(ctrl2.activeAccountKey, other.accountKey);
      now = end.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 5));
      ctrl2.selectAccount(key);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'nav_events');
      await _waitForCondition(
        tester,
        () => ctrl2.activeEventDropResolution.eligibleQuestProfiles.isEmpty,
      );
      expect(ctrl2.adoptActivePlan(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.504 switching accounts cancels the previous account timer and returning reconciles the crossed deadline',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final end = DateTime.utc(2026, 12, 15);
      final specs = <_EventSpec>[
        _EventSpec(
          8001,
          9101,
          '切号计时活动',
          cnStart: DateTime.utc(2026, 12, 1),
          cnEnd: end,
          cnShopClose: DateTime.utc(2026, 12, 22),
          quests: const <_QuestSpec>[
            _QuestSpec(910101, 9101, '切号关卡', '6501'),
          ],
        ),
      ];
      final env = await _setup(tester, userId: '45047', specs: specs);
      var closed = false;
      addTearDown(() {
        if (!closed) env.deps.dispose();
      });
      final ctrl = env.ctrl;
      final key = env.account.accountKey;
      var now = end.subtract(const Duration(seconds: 2));
      ctrl.setEvaluationClock(() => now);
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await _makeDraft(tester, ctrl);
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await tester.pumpAndSettle();
      await _settle(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);

      final other = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '45048',
        alias: 'P4.504 switch other',
      )!;
      expect(ctrl.activeAccountKey, other.accountKey);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      now = end.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);

      ctrl.selectAccount(key);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'nav_events');
      await _waitForCondition(
        tester,
        () => ctrl.activeEventDropResolution.eligibleQuestProfiles.isEmpty,
      );
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      expect(find.byKey(const Key('nav_workspace')), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        env.deps.dispose();
        closed = true;
      });
    },
  );
}
