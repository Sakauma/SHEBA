// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/design/sheba_theme.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/features/planner/planner_panels.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic S4 catalog: two overlapping events/quests, one 40-AP each, and
/// three cost-1 servants. U (1001) has 100 bond remaining, V (1002) has 200,
/// fixed 1003 is already full. The template has one fixed slot and one
/// adjustable-bond (open) slot.
final class _FormationCatalogTransport implements CatalogTransportPort {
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
        <String, Object?>{
          'id': 1003,
          'collectionNo': 1003,
          'name': '固定从者',
          'classId': 1,
          'rarity': 5,
          'cost': 1,
          'regions': <String>['CN', 'JP'],
          'bondGrowth': curve,
        },
      ]),
      'craft_essences.json': jsonEncode(<Object?>[
        <String, Object?>{
          'id': 5001,
          'collectionNo': 501,
          'name': '午茶时光',
          'rarity': 5,
          'cost': 12,
          'regions': <String>['CN', 'JP'],
        },
        <String, Object?>{
          'id': 5002,
          'collectionNo': 502,
          'name': '贝拉丽莎',
          'rarity': 5,
          'cost': 12,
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
          'timestamp': 1796000600,
          'dataVersion': '2026.p4305.cn',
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

void _loadRaw(WorkspaceController ctrl, String dir, String userId) {
  final file = File('$dir/raw-$userId.json');
  file.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epoch(2026, 12, 5),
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
  final preview = ctrl.previewExportFile(
    filePath: file.path,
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

Future<void> _waitSettled(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 500; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.jobStatus != WorkspaceJobStatus.waitingData &&
        tab.evaluation != null &&
        tab.planDraft != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature() &&
        tab.evaluation!.curve.isNotEmpty) {
      await tester.pump();
      return;
    }
  }
  fail('planner evaluation did not settle');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.305 real pipeline shows actual open-slot servants (U then V), keeps fixed full-bond servant, and survives save/reopen',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4305_');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final dbPath = '${tempDir.path}/userdata/sheba.db';
      var deps = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _FormationCatalogTransport(),
      );
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '43051',
        alias: 'P4.305 实际配置',
      )!;
      await tester.runAsync(() async {
        expect(await ctrl.refreshCatalog(), isTrue);
      });
      _loadRaw(ctrl, tempDir.path, '43051');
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
        ctrl.createBlankPlanDraft(title: '配置展示');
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
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await _waitSettled(tester, ctrl);
      final payload = ctrl.activeTab!.evaluation!.solverPayload!;
      expect(payload.hasPlan, isTrue);
      final steps = payload.stepBreakdowns;
      expect(steps.length, greaterThanOrEqualTo(2));
      final openSequence = <String?>[];
      for (final step in steps) {
        final formation = step.formation;
        expect(formation, isNotNull,
            reason: 'step ${step.stepIndex} must carry its real choice formation');
        expect(formation!.templateId, 'tpl_primary');
        final open = formation.slots.where(
          (s) => s.roleCode == 'adjustable_bond',
        );
        expect(open, hasLength(1));
        openSequence.add(open.single.servantId);
        final fixed = formation.slots.where((s) => s.roleCode == 'fixed_owned');
        expect(fixed.single.servantId, '1003');
        expect(fixed.single.servantName, '固定从者');
        // Full-bond fixed servant remains visible in the real formation even
        // though it cannot appear in bondDeltas.
        expect(step.bondDeltas.containsKey('1003'), isFalse);
      }
      expect(openSequence, contains('1001'));
      expect(openSequence, contains('1002'));
      await tester.ensureVisible(
        find.byKey(const Key('planner_step_detail_list')),
      );
      await tester.pump();
      final rendered = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('planner_step_detail_list')),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data ?? '')
          .toList()
          .join('\n');
      expect(rendered, contains('U计分从者（#1001）'));
      expect(rendered, contains('V计分从者（#1002）'));
      expect(rendered, contains('可调羁绊位'));
      expect(rendered, contains('换人'));
      final firstFormation = tester
          .widget<Text>(find.byKey(const Key('planner_step_formation_0')))
          .data!;
      expect(firstFormation, contains('实际配置'));
      expect(firstFormation, contains('位置 4（可调羁绊位）'));
      final allStepTexts = <String>[
        for (var i = 0; i < steps.length; i++)
          tester
                  .widget<Text>(
                    find.byKey(Key('planner_step_formation_$i')),
                  )
                  .data ??
              '',
      ];
      // ignore: avoid_print
      print('P4.305 steps=${steps.length} open=$openSequence texts=$allStepTexts');

      // Persist, destroy the whole app/deps, reopen the same portable DB from
      // scratch and verify the same real segmented detail is produced.
      await tester.runAsync(() async {
        await ctrl.saveActiveTab();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      deps.dispose();
      deps = AppDependencies.createPortable(
        databasePath: dbPath,
        catalogTransport: _FormationCatalogTransport(),
      );
      final reopened = deps.workspaceController;
      reopened.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
      addTearDown(deps.dispose);
      await tester.runAsync(() async {
        reopened.refreshAccounts();
        reopened.selectAccount(account.accountKey);
        if (reopened.tabs.isEmpty) {
          reopened.createBlankPlanDraft();
        }
      });
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await _waitSettled(tester, reopened);
      final reopenedSteps = reopened
          .activeTab!
          .evaluation!
          .solverPayload!
          .stepBreakdowns;
      expect(reopenedSteps.length, steps.length);
      final reopenedTexts = <String>[
        for (var i = 0; i < reopenedSteps.length; i++)
          tester
                  .widget<Text>(
                    find.byKey(Key('planner_step_formation_$i')),
                  )
                  .data ??
              '',
      ];
      expect(reopenedTexts, allStepTexts);
      expect(reopenedTexts.join('\n'), contains('U计分从者（#1001）'));
      expect(reopenedTexts.join('\n'), contains('V计分从者（#1002）'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'P4.305 step detail renders CE changes, same-name different instances, no-change carryover and full-bond fixed members',
    (tester) async {
      PlannerStepBreakdown step(int index) => PlannerStepBreakdown(
        stepIndex: index,
        windowId: 'w_cn_1',
        eventId: '8001',
        eventName: '活动A',
        questId: '910101',
        questName: 'A关卡',
        teamId: 'tpl_primary@r7',
        teamName: '主力周回编队',
        setup: 's',
        tea: false,
        runs: 1,
        apDelta: 40,
        grossAppleApDelta: 0,
        returnedAppleApDelta: 0,
        netAppleApDelta: 0,
        applesUsedDelta: const <String, int>{},
        applesReturnedDelta: const <String, int>{},
        materialDeltas: const <String, double>{'6501': 1},
        byproductDeltas: const <String, double>{},
        bondDeltas: const <String, int>{'1001': 100},
        crossedStones: const <PlannerBondStoneCrossing>[],
      );
      final baseSlots = <PlannerFormationSlotState>[
        const PlannerFormationSlotState(
          slotIndex: 0,
          roleCode: 'fixed_owned',
          roleLabel: '指定自有',
          servantId: '9000',
          servantName: '固定满绊从者',
        ),
        const PlannerFormationSlotState(
          slotIndex: 3,
          roleCode: 'adjustable_bond',
          roleLabel: '可调羁绊位',
          servantId: '1001',
          servantName: '同名从者',
          ceId: '5001',
          ceName: '午茶时光',
        ),
      ];
      final nextSlots = <PlannerFormationSlotState>[
        const PlannerFormationSlotState(
          slotIndex: 0,
          roleCode: 'fixed_owned',
          roleLabel: '指定自有',
          servantId: '9000',
          servantName: '固定满绊从者',
          ceId: '5009',
          ceName: '月灵髓液',
          ceIsMlb: true,
        ),
        const PlannerFormationSlotState(
          slotIndex: 3,
          roleCode: 'adjustable_bond',
          roleLabel: '可调羁绊位',
          servantId: '1002',
          servantName: '同名从者',
          ceId: '5002',
          ceName: '贝拉丽莎',
          ceIsMlb: true,
          ceIsSupport: true,
        ),
      ];
      final zero = step(0);
      final first = PlannerStepBreakdown(
        stepIndex: 0,
        windowId: 'w_cn_1',
        eventId: '8001',
        eventName: '活动A',
        questId: '910101',
        questName: 'A关卡',
        teamId: 'tpl_primary@r7',
        teamName: '主力周回编队',
        setup: 's',
        tea: false,
        runs: 1,
        apDelta: 40,
        grossAppleApDelta: 0,
        returnedAppleApDelta: 0,
        netAppleApDelta: 0,
        applesUsedDelta: const <String, int>{},
        applesReturnedDelta: const <String, int>{},
        materialDeltas: const <String, double>{'6501': 1},
        byproductDeltas: const <String, double>{},
        bondDeltas: const <String, int>{'1001': 100},
        crossedStones: const <PlannerBondStoneCrossing>[],
        formation: PlannerChoiceFormation(
          templateId: 'tpl_primary',
          templateRevision: 7,
          templateName: '主力周回编队',
          slots: baseSlots,
        ),
      );
      final second = PlannerStepBreakdown(
        stepIndex: 1,
        windowId: 'w_cn_1',
        eventId: '8001',
        eventName: '活动A',
        questId: '910101',
        questName: 'A关卡',
        teamId: 'tpl_primary@r7',
        teamName: '主力周回编队',
        setup: 's',
        tea: false,
        runs: 1,
        apDelta: 40,
        grossAppleApDelta: 0,
        returnedAppleApDelta: 0,
        netAppleApDelta: 0,
        applesUsedDelta: const <String, int>{},
        applesReturnedDelta: const <String, int>{},
        materialDeltas: const <String, double>{'6501': 1},
        byproductDeltas: const <String, double>{},
        bondDeltas: const <String, int>{},
        crossedStones: const <PlannerBondStoneCrossing>[],
        formation: PlannerChoiceFormation(
          templateId: 'tpl_primary',
          templateRevision: 7,
          templateName: '主力周回编队',
          slots: nextSlots,
        ),
        formationChanges: const <PlannerFormationChange>[
          PlannerFormationChange(
            slotIndex: 0,
            roleLabel: '指定自有',
            previousServantId: '9000',
            previousServantName: '固定满绊从者',
            servantId: '9000',
            servantName: '固定满绊从者',
            ceId: '5009',
            ceName: '月灵髓液',
            ceIsMlb: true,
          ),
          PlannerFormationChange(
            slotIndex: 3,
            roleLabel: '可调羁绊位',
            previousServantId: '1001',
            previousServantName: '同名从者',
            servantId: '1002',
            servantName: '同名从者',
            previousCeId: '5001',
            previousCeName: '午茶时光',
            ceId: '5002',
            ceName: '贝拉丽莎',
            ceIsMlb: true,
            ceIsSupport: true,
          ),
        ],
      );
      final third = PlannerStepBreakdown(
        stepIndex: 2,
        windowId: 'w_cn_1',
        eventId: '8002',
        eventName: '活动B',
        questId: '920201',
        questName: 'B关卡',
        teamId: 'tpl_primary@r7',
        teamName: '主力周回编队',
        setup: 's',
        tea: false,
        runs: 1,
        apDelta: 40,
        grossAppleApDelta: 0,
        returnedAppleApDelta: 0,
        netAppleApDelta: 0,
        applesUsedDelta: const <String, int>{},
        applesReturnedDelta: const <String, int>{},
        materialDeltas: const <String, double>{'6502': 1},
        byproductDeltas: const <String, double>{},
        bondDeltas: const <String, int>{},
        crossedStones: const <PlannerBondStoneCrossing>[],
        formation: PlannerChoiceFormation(
          templateId: 'tpl_primary',
          templateRevision: 7,
          templateName: '主力周回编队',
          slots: nextSlots,
        ),
      );
      expect(zero.formation, isNull);
      await tester.pumpWidget(
        MaterialApp(
          theme: ShebaTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PlannerStepDetailList(
                steps: <PlannerStepBreakdown>[first, second, third],
                isComputing: false,
                adoptedSteps: const <int>{},
                onAdoptStep: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      String textAt(int i) => tester
          .widget<Text>(find.byKey(Key('planner_step_formation_$i')))
          .data!;
      final t0 = textAt(0);
      final t1 = textAt(1);
      final t2 = textAt(2);
      // First segment: open slot actual servant + id + CE; fixed front row not
      // re-recommended (its member line is omitted).
      expect(t0, contains('位置 4（可调羁绊位）'));
      expect(t0, contains('同名从者（#1001）'));
      expect(t0, contains('午茶时光'));
      expect(t0, isNot(contains('固定满绊从者')));
      // Second segment: same display name but different instance id and CE
      // change (including CE on a fixed slot), with explicit switch marker.
      expect(t1, contains('换人 · 位置 4（可调羁绊位）'));
      expect(t1, contains('同名从者（#1001） → 同名从者（#1002）'));
      expect(t1, contains('礼装变化 · 位置 4（可调羁绊位）'));
      expect(t1, contains('午茶时光（#5001） → 贝拉丽莎（#5002 · 满破 · 助战）'));
      expect(t1, contains('礼装变化 · 位置 1（指定自有）'));
      expect(t1, contains('无礼装 → 月灵髓液（#5009 · 满破）'));
      // Third segment: nothing changed → explicit carryover marker.
      expect(t2, contains('沿用上一步配置（无换人、无礼装变化）'));
      // ignore: avoid_print
      print('P4.305 CE detail:\n$t0\n$t1\n$t2');
    },
  );
}
