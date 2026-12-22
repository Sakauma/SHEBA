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

int _epoch(DateTime utc) => utc.millisecondsSinceEpoch ~/ 1000;

final class _ClockCatalogTransport implements CatalogTransportPort {
  _ClockCatalogTransport({required this.start, required this.end});
  final DateTime start;
  final DateTime end;
  Map<String, String> _shards() {
    const curve = <int>[100, 200, 300, 400, 1000, 2000, 3000, 4000, 5000, 6000];
    final events = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'name': '活动A',
        'warIds': <Object?>[9101],
        'startedAt': _epoch(start.subtract(const Duration(days: 365))),
        'endedAt': _epoch(end.subtract(const Duration(days: 365))),
        'shopClosedAt': _epoch(
          end.subtract(const Duration(days: 365)).add(const Duration(days: 7)),
        ),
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
    };
    final drops = <String, Object?>{
      '91010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 100},
        'groups': <String, Object?>{'6501': 100},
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
      ]),
      'craft_essences.json': jsonEncode(<Object?>[]),
      'items.json': jsonEncode(<String, Object?>{
        '6501': <String, Object?>{'id': 6501, 'name': '素材X', 'category': 'material'},
        '100': <String, Object?>{'id': 100, 'name': '黄金果实', 'category': 'special'},
        '101': <String, Object?>{'id': 101, 'name': '白银果实', 'category': 'special'},
        '102': <String, Object?>{'id': 102, 'name': '赤铜果实', 'category': 'special'},
        '104': <String, Object?>{'id': 104, 'name': '青铜果实', 'category': 'special'},
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        '8001': <String, Object?>{
          'id': 8001,
          'startTime': <String, Object?>{'cn': _epoch(start)},
          'endTime': <String, Object?>{'cn': _epoch(end)},
          'shopClosedAt': <String, Object?>{'cn': _epoch(end.add(const Duration(days: 7)))},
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
    return Uint8List.fromList(utf8.encode(jsonEncode(<String, Object?>{
      'timestamp': 1796000500,
      'dataVersion': '2026.p403.cn',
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
    })));
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async => Uint8List.fromList(utf8.encode(_shards()[shard.filename]!));
}

Future<void> _waitForSettled(WidgetTester tester, WorkspaceController ctrl) async {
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

void _loadSnapshot(
  Directory tempDir,
  WorkspaceController ctrl,
  String rawUserId, {
  required DateTime serverTimeUtc,
}) {
  final f = File('${tempDir.path}/snapshot-$rawUserId.json');
  final map = <String, Object?>{
    'cache': <String, Object?>{
      'serverTime': _epoch(serverTimeUtc),
      'replaced': <String, Object?>{
        'userGame': <Object?>[
          <String, Object?>{
            'userId': rawUserId,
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
            <String, Object?>{'itemId': e.key, 'num': e.value.toString()},
        ],
        'userSvt': <Object?>[
          <String, Object?>{
            'id': '601001',
            'svtId': '1001',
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
        ],
      },
      'updated': <String, Object?>{},
      'deleted': <String, Object?>{},
    },
  };
  f.writeAsStringSync(jsonEncode(map));
  final preview = ctrl.previewExportFile(
    filePath: f.path,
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
}

Future<WorkspaceController> _setupController(
  WidgetTester tester,
  AppDependencies deps,
  Directory tempDir,
  AccountKey key, {
  required String rawUserId,
  required DateTime snapshotServerTimeUtc,
  bool save = true,
}) async {
  final ctrl = deps.workspaceController;
  expect(await ctrl.refreshCatalog(), isTrue);
  _loadSnapshot(tempDir, ctrl, rawUserId, serverTimeUtc: snapshotServerTimeUtc);
  ctrl.refreshAccounts();
  ctrl.selectAccount(key);
  for (var i = 0; i < 6; i++) {
    ctrl.updateBondTemplateSlot(
      i,
      i == 0
          ? TeamSlotSpec(
              slotIndex: i,
              role: SlotRole.fixedOwned,
              lockServant: true,
              servantId: DecimalId('1001'),
            )
          : TeamSlotSpec(slotIndex: i, role: SlotRole.explicitEmpty),
    );
  }
  ctrl.setBondTemplateApproved(true);
  ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{'tpl_primary'});
  expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
  expect(
    ctrl.upsertManualDemandLine(
      itemId: DecimalId('6501'),
      requested: 2,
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
        budgetUnits: 2,
        budgetStep: 1,
        budgetUnitLabel: '枚',
      ),
    );
  });
  if (save) {
    expect(await tester.runAsync(() => ctrl.saveActiveTab()), isTrue);
  }
  await tester.pumpWidget(ShebaApp(dependencies: deps));
  await _waitForSettled(tester, ctrl);
  return ctrl;
}

AccountKey _register(WorkspaceController ctrl, String rawId) => ctrl
    .registerAccount(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
      rawGameUserId: rawId,
      alias: 'P4.403 时钟',
    )!
    .accountKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.403 old snapshot does not freeze planning clock; advancing clock stays stable inside validity and invalidates across day rollover/cutoff; explicit planning instant overrides',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4403_clock_');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final fixedNow = DateTime.utc(2026, 12, 5, 18, 0, 0);
      final eventStart = DateTime.utc(2026, 12, 1);
      final eventEnd = DateTime.utc(2026, 12, 15);
      final deps = AppDependencies.createPortable(
        databasePath: '${tempDir.path}/userdata/sheba.db',
        catalogTransport: _ClockCatalogTransport(start: eventStart, end: eventEnd),
      );
      addTearDown(deps.dispose);
      final ctrl = deps.workspaceController;
      final key = _register(ctrl, '44031');
      var current = fixedNow;
      ctrl.setEvaluationClock(() => current);
      await _setupController(
        tester,
        deps,
        tempDir,
        key,
        rawUserId: '44031',
        snapshotServerTimeUtc: DateTime.utc(2018, 12, 5),
      );
      final tabKey = ctrl.activeTab!.key;
      expect(
        deps.accountStore!.listSnapshots(key).first.serverAtUtc,
        DateTime.utc(2018, 12, 5),
      );
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isNotEmpty);
      expect(ctrl.activeTab!.evaluation!.solverPayload?.hasPlan, isTrue);
      final problem = ctrl.plannerProblemForAccount(key)!;
      expect(problem.evaluationTimeUtc, fixedNow);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(ctrl.isTabAdopted(tabKey), isTrue);
      final originalHash = ctrl.activeTab!.planDraft!.effectiveInputHash;
      expect(originalHash, isNotNull);
      expect(
        ctrl.activeTab!.evaluation!.stamp.inputHash,
        ctrl.activeTab!.planDraft!.computeInputSignature(),
      );

      // Advancing seconds inside the same validity interval reuses the same
      // anchored planning time; hash/evaluation/adoption do not churn.
      current = fixedNow.add(const Duration(seconds: 10));
      final reused = ctrl.plannerProblemForAccount(key)!;
      expect(reused.evaluationTimeUtc, fixedNow);
      expect(ctrl.activeTab!.planDraft!.effectiveInputHash, originalHash);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(ctrl.isTabAdopted(tabKey), isTrue);

      // CN daily reset at 20:00 UTC (04:00 server): cross-day invalidates.
      current = DateTime.utc(2026, 12, 5, 20, 0, 0);
      final afterReset = ctrl.plannerProblemForAccount(key);
      expect(afterReset?.evaluationTimeUtc, current);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.isTabAdopted(tabKey), isFalse);
      await tester.runAsync(() async {
        await ctrl.replanActiveTabFromLatestSnapshot();
      });
      await _waitForSettled(tester, ctrl);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(ctrl.isTabAdopted(tabKey), isTrue);

      // Exact cutoff: at eventEnd there is no farming window, old evaluation
      // and adoption become invalid.
      current = eventEnd;
      expect(ctrl.plannerProblemForAccount(key), isNull);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.isTabAdopted(tabKey), isFalse);

      // Explicit planning origin overrides the wall clock even at cutoff.
      await tester.runAsync(() async {
        ctrl.setEventEvaluationTimeUtc(fixedNow);
      });
      await _waitForSettled(tester, ctrl);
      expect(ctrl.eventEvaluationTimeUtc, fixedNow);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isNotEmpty);
      expect(ctrl.adoptActivePlan(), isTrue);
      expect(ctrl.isTabAdopted(tabKey), isTrue);
      // Clearing explicit origin returns to production clock (already cutoff).
      await tester.runAsync(() async {
        ctrl.setEventEvaluationTimeUtc(null);
      });
      await _waitForSettled(tester, ctrl);
      expect(ctrl.eventEvaluationTimeUtc, eventEnd);
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.isTabAdopted(tabKey), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.403 old snapshot with no manual clock is expired by real current time while retaining snapshot fact',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4403_old_');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final deps = AppDependencies.createPortable(
        databasePath: '${tempDir.path}/userdata/sheba.db',
        catalogTransport: _ClockCatalogTransport(
          start: DateTime.utc(2018, 12, 1),
          end: DateTime.utc(2018, 12, 15),
        ),
      );
      addTearDown(deps.dispose);
      final ctrl = deps.workspaceController;
      final key = _register(ctrl, '44032');
      await _setupController(
        tester,
        deps,
        tempDir,
        key,
        rawUserId: '44032',
        snapshotServerTimeUtc: DateTime.utc(2018, 12, 5),
      );
      expect(ctrl.eventEvaluationTimeUtc.year, greaterThanOrEqualTo(2026));
      expect(
        deps.accountStore!.listSnapshots(key).first.serverAtUtc,
        DateTime.utc(2018, 12, 5),
      );
      expect(ctrl.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
      expect(ctrl.activeTab!.evaluation!.solverPayload?.hasPlan ?? false, isFalse);
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(ctrl.isTabAdopted(ctrl.activeTab!.key), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.403 reopen uses a fresh production clock rather than the previous session anchor',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4403_reopen_');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final db = '${tempDir.path}/userdata/sheba.db';
      final deps1 = AppDependencies.createPortable(
        databasePath: db,
        catalogTransport: _ClockCatalogTransport(
          start: DateTime.utc(2026, 12, 1),
          end: DateTime.utc(2026, 12, 31),
        ),
      );
      final ctrl1 = deps1.workspaceController;
      final key = _register(ctrl1, '44033');
      ctrl1.setEvaluationClock(() => DateTime.utc(2026, 12, 5, 12));
      await _setupController(
        tester,
        deps1,
        tempDir,
        key,
        rawUserId: '44033',
        snapshotServerTimeUtc: DateTime.utc(2018, 12, 5),
      );
      expect(
        ctrl1.plannerProblemForAccount(key)!.evaluationTimeUtc,
        DateTime.utc(2026, 12, 5, 12),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      deps1.dispose();

      final deps2 = AppDependencies.createPortable(
        databasePath: db,
        catalogTransport: _ClockCatalogTransport(
          start: DateTime.utc(2026, 12, 1),
          end: DateTime.utc(2026, 12, 31),
        ),
      );
      addTearDown(deps2.dispose);
      final ctrl2 = deps2.workspaceController;
      final reopenedNow = DateTime.utc(2026, 12, 20, 3);
      ctrl2.refreshAccounts();
      if (ctrl2.tabs.isEmpty) ctrl2.selectAccount(key);
      await tester.pumpWidget(ShebaApp(dependencies: deps2));
      await _waitForSettled(tester, ctrl2);
      expect(
        deps2.accountStore!.listSnapshots(key).first.serverAtUtc,
        DateTime.utc(2018, 12, 5),
      );
      final beforeClock = ctrl2.plannerProblemForAccount(key)!;
      expect(beforeClock.evaluationTimeUtc, isNot(DateTime.utc(2026, 12, 5, 12)));
      ctrl2.setEvaluationClock(() => reopenedNow);
      await _waitForSettled(tester, ctrl2);
      expect(ctrl2.plannerProblemForAccount(key)!.evaluationTimeUtc, reopenedNow);
      expect(ctrl2.adoptActivePlan(), isTrue);
      // P4.405 owns QuickJS dispose-timer cleanup; drain its 2s guard here so
      // this clock test isolates clock semantics only.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
