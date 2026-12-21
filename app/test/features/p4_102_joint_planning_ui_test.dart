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

/// Synthetic raw catalog for the J0/J1/J3/J4 production-path fixture:
/// A drops X, B drops Y, one shared window, golden apples restore 40 AP.
final class _JointCatalogTransport implements CatalogTransportPort {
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
        'sampleRegion': 'JP',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6502': 100},
        'groups': <String, Object?>{'6502': 100},
        'sampleRegion': 'JP',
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
          'dataVersion': '2026.p4102.cn',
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

Future<void> _waitForSettled(
  WidgetTester tester,
  WorkspaceController ctrl,
) async {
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

List<Map<String, Object?>> _stepRows(WorkspaceTab tab) =>
    <Map<String, Object?>>[
      for (final step in tab.evaluation!.solverPayload!.stepBreakdowns)
        <String, Object?>{
          'quest': step.questId,
          'team': step.teamName,
          'runs': step.runs,
          'bond': step.totalBondDelta,
          'apples': step.applesUsedDelta,
        },
    ];

Map<String, int> _runsByQuestTeam(List<Map<String, Object?>> rows) {
  final result = <String, int>{};
  for (final row in rows) {
    final key = '${row['quest']}/${row['team']}';
    result[key] = (result[key] ?? 0) + (row['runs']! as int);
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'J0/J1/J3/J4 production path: joint real-QuickJS plan, page budget/template changes, infeasible vs missing data, and page evidence',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4102_j0_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final deps = AppDependencies.createPortable(
        databasePath: '${tempDir.path}/userdata/sheba.db',
        catalogTransport: _JointCatalogTransport(),
      );
      addTearDown(deps.dispose);
      final ctrl = deps.workspaceController;
      final account = ctrl.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '41021',
        alias: 'J0联合规划',
      )!;
      expect(await ctrl.refreshCatalog(), isTrue);
      final now = DateTime.utc(2026, 12, 5);
      deps.accountStore!.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-j0',
          accountKey: account.accountKey,
          serverAtUtc: now,
          importedAtUtc: now,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p4.102-j0',
          dataVersion: '2026.p4102.cn',
          completeness: SnapshotCompleteness.complete,
          actMax: const DataPresence<int>.present(40),
          inventory: <SnapshotInventoryEntry>[
            for (final entry in <String, int>{
              '6501': 0,
              '6502': 0,
              '100': 2,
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
            for (final id in <String>['1001', '1002'])
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('60$id'),
                cardKind: OwnedCardKind.servant,
                svtId: DecimalId(id),
                limitCount: 4,
              ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('1001'),
              svtId: DecimalId('1001'),
              status: 2,
              points: const DataPresence<int>.present(900),
              rank: const DataPresence<int>.present(4),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(5),
            ),
            SnapshotBondEntry(
              bondGroupId: DecimalId('1002'),
              svtId: DecimalId('1002'),
              status: 2,
              points: const DataPresence<int>.present(800),
              rank: const DataPresence<int>.present(4),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(5),
            ),
          ],
        ),
        requestContext: RequestContext(
          accountKey: account.accountKey,
          requestId: 1,
        ),
      );
      ctrl.refreshAccounts();
      ctrl.selectAccount(account.accountKey);
      ctrl.setEventEvaluationTimeUtc(now);

      // T1 = tpl_primary with fixed U and no open backline; T2 = cloned tpl_2
      // with fixed V, explicitly approved. Locks stay unchanged thereafter.
      for (var i = 0; i < 6; i++) {
        ctrl.updateBondTemplateSlot(
          i,
          _slot(i, fixedServant: DecimalId('1001')),
        );
      }
      final t2Id = ctrl.duplicateActiveBondTemplate(name: 'T2')!;
      for (var i = 0; i < 6; i++) {
        ctrl.updateBondTemplateSlot(
          i,
          _slot(i, fixedServant: DecimalId('1002')),
        );
      }
      ctrl.setBondTemplateApproved(true);
      expect(ctrl.activeBondTemplateState.templates.length, 2);
      ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{
        'tpl_primary',
        t2Id,
      });
      ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
        'tpl_primary',
      });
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
            stonesFirst: true,
            switchLoss: 0.0,
            maxBudgetUnits: 2,
            budgetUnits: 2,
            budgetStep: 1,
            budgetUnitLabel: '枚',
          ),
        );
      });
      await ctrl.saveActiveTab();
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await _waitForSettled(tester, ctrl);

      final problem = ctrl.plannerProblemForAccount(account.accountKey)!;
      final assembly = ctrl.plannerAssemblyForAccount(account.accountKey)!;
      expect(problem.request.selectedEvents, <String>['8001', '8002']);
      expect(problem.request.windows, hasLength(1));
      expect(problem.request.windows.single.ap, 40);
      expect(problem.request.choices, hasLength(3));
      expect(assembly.generatedSegmentCount, 3);
      expect(assembly.choiceCount, 3);
      final j0 = ctrl.activeTab!.evaluation!;
      expect(j0.status, WorkspaceJobStatus.provenOptimal);
      final j0Payload = j0.solverPayload!;
      expect(j0Payload.hasPlan, isTrue);
      expect(j0Payload.solverAccountKey, account.accountKey.value);
      expect(j0Payload.solverSnapshotId, 'snap-j0');
      expect(j0Payload.solverDataVersion, '2026.p4102.cn');
      expect(j0Payload.solverInputHash, isNotEmpty);
      expect(j0Payload.solverRequestId, isNotNull);
      expect(j0Payload.grossAppleAp, 80);
      expect(j0Payload.applesUsed['golden'], 2);
      expect(j0Payload.applesUsed.values.fold<int>(0, (a, b) => a + b), 2);
      final j0Steps = _stepRows(ctrl.activeTab!);
      final j0Runs = _runsByQuestTeam(j0Steps);
      expect(j0Runs['910101/T2'], 2);
      expect(j0Runs['920201/主力周回编队'], 1);
      expect(j0Runs.keys, hasLength(2));
      expect(j0Payload.totalBond, 300);
      // J0 totals: A×T2×2, B×T1×1; U=100, V=200 effective bond.
      final j0BondByGroup = <String, int>{};
      for (final step in j0Payload.stepBreakdowns) {
        for (final entry in step.bondDeltas.entries) {
          j0BondByGroup[entry.key] =
              (j0BondByGroup[entry.key] ?? 0) + entry.value;
        }
      }
      expect(j0BondByGroup['1001'], 100);
      expect(j0BondByGroup['1002'], 200);
      expect(j0Payload.solverStatus, 'optimal');
      expect(ctrl.adoptActivePlan(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('planner_adopted_badge')), findsOneWidget);
      // Visible page evidence: stage/team/runs/apples by kind/drops/bond.
      expect(find.textContaining('A关卡'), findsWidgets);
      expect(find.textContaining('T2'), findsWidgets);
      expect(find.textContaining('主力周回编队'), findsWidgets);
      expect(
        find.byKey(const Key('planner_apples_used_by_kind')),
        findsOneWidget,
      );
      expect(find.textContaining('黄金果实×2'), findsWidgets);
      expect(find.textContaining('预计掉落'), findsWidgets);
      expect(find.textContaining('有效羁绊'), findsWidgets);
      // ignore: avoid_print
      print(
        'P4.102 J0 requestChoices=${problem.request.choices.length} '
        'steps=${j0Steps.map((s) => '${s['quest']}/${s['team']}x${s['runs']}').join(',')} '
        'grossAppleAp=${j0Payload.grossAppleAp} totalBond=${j0Payload.totalBond}',
      );

      // J1: page stepper decrements available golden-apple cap 2 -> 1.
      await tester.ensureVisible(
        find.byKey(const Key('budget_decrement_button')),
      );
      await tester.tap(find.byKey(const Key('budget_decrement_button')));
      await _waitForSettled(tester, ctrl);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);
      final j1 = ctrl.activeTab!.evaluation!;
      expect(j1.status, WorkspaceJobStatus.conflict);
      expect(j1.solverPayload!.hasPlan, isFalse);
      expect(j1.solverPayload!.solverStatus, 'infeasible');
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(find.byKey(const Key('planner_conflict_panel')), findsOneWidget);
      expect(find.textContaining('可证明不可行'), findsWidgets);
      expect(find.byKey(const Key('planner_adopted_badge')), findsNothing);
      // Restore J0 on the page before the J3 branch.
      await tester.ensureVisible(
        find.byKey(const Key('budget_increment_button')),
      );
      await tester.tap(find.byKey(const Key('budget_increment_button')));
      await _waitForSettled(tester, ctrl);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
      expect(
        ctrl.activeTab!.evaluation!.solverPayload!.applesUsed['golden'],
        2,
      );

      // J3: only B's permission changes, from T1-only to T2-only, via the
      // real bond page permission chips. A and all template locks stay fixed.
      final fixedSlotsBefore = <String>[
        for (final template in ctrl.activeBondTemplateState.templates)
          jsonEncode(template.toJson()),
      ];
      await tester.tap(find.byKey(const Key('nav_bond')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bond_tab_formation')));
      await tester.pumpAndSettle();
      final t2Chip = find.byKey(Key('quest_template_920201_$t2Id'));
      await tester.ensureVisible(t2Chip);
      await tester.pumpAndSettle();
      await tester.tap(t2Chip);
      await tester.pumpAndSettle();
      final t1Chip = find.byKey(const Key('quest_template_920201_tpl_primary'));
      await tester.ensureVisible(t1Chip);
      await tester.pumpAndSettle();
      await tester.tap(t1Chip);
      await tester.pumpAndSettle();
      final permission = ctrl
          .activeEventScopeState
          .approvedTemplatesByQuestId[DecimalId('920201')]!;
      expect(permission, <String>[t2Id]);
      expect(
        jsonEncode(ctrl.activeBondTemplateState.templates.first.toJson()),
        fixedSlotsBefore.first,
      );
      await tester.tap(find.byKey(const Key('nav_workspace')));
      await tester.pumpAndSettle();
      await _waitForSettled(tester, ctrl);
      final j3 = ctrl.activeTab!.evaluation!;
      expect(j3.status, WorkspaceJobStatus.provenOptimal);
      final j3Payload = j3.solverPayload!;
      expect(j3Payload.hasPlan, isTrue);
      expect(j3Payload.grossAppleAp, 80);
      expect(j3Payload.applesUsed['golden'], 2);
      expect(j3Payload.totalBond, 300);
      final j3Steps = _stepRows(ctrl.activeTab!);
      final j3Runs = _runsByQuestTeam(j3Steps);
      expect(j3Runs['910101/主力周回编队'], 1);
      expect(j3Runs['910101/T2'], 1);
      expect(j3Runs['920201/T2'], 1);
      // ignore: avoid_print
      print(
        'P4.102 J3 steps=${j3Steps.map((s) => '${s['quest']}/${s['team']}x${s['runs']}').join(',')} '
        'grossAppleAp=${j3Payload.grossAppleAp} totalBond=${j3Payload.totalBond}',
      );

      // J4: uncheck event B on the events page; choices must not include B,
      // target Y remains and is reported with a missing source, and the old
      // J3 evaluation cannot be adopted.
      await tester.tap(find.byKey(const Key('nav_events')));
      await tester.pumpAndSettle();
      final eventBCheckbox = find.byKey(const Key('event_checkbox_8002'));
      await tester.ensureVisible(eventBCheckbox);
      await tester.pumpAndSettle();
      await tester.tap(eventBCheckbox);
      await tester.pumpAndSettle();
      expect(
        ctrl.activeEventScopeState.selectedEventIds.contains(DecimalId('8002')),
        isFalse,
      );
      await tester.tap(find.byKey(const Key('nav_workspace')));
      await tester.pumpAndSettle();
      await _waitForSettled(tester, ctrl);
      final j4Problem = ctrl.plannerProblemForAccount(account.accountKey)!;
      expect(j4Problem.request.selectedEvents, <String>['8001']);
      expect(j4Problem.request.choices.every((c) => c.event == '8001'), isTrue);
      expect(j4Problem.request.targets.any((t) => t.id == '6502'), isTrue);
      final j4Assembly = ctrl.plannerAssemblyForAccount(account.accountKey)!;
      expect(
        j4Assembly.issues.any(
          (i) => i.code == 'target_source_missing' && i.entityId == '6502',
        ),
        isTrue,
      );
      final j4 = ctrl.activeTab!.evaluation!;
      expect(j4.status, WorkspaceJobStatus.conflict);
      expect(j4.solverPayload!.hasPlan, isFalse);
      expect(j4.solverPayload!.solverStatus, 'infeasible');
      expect(ctrl.adoptActivePlan(), isFalse);
      expect(find.textContaining('未满足'), findsWidgets);
      expect(find.textContaining('素材Y'), findsWidgets);
      expect(find.textContaining('可证明不可行'), findsWidgets);
      // ignore: avoid_print
      print(
        'P4.102 J4 selected=${j4Problem.request.selectedEvents} '
        'choices=${j4Problem.request.choices.length} '
        'issues=${j4Assembly.issues.map((i) => '${i.code}:${i.entityId}').toList()} '
        'status=${j4.solverPayload!.solverStatus}',
      );

      // Missing prerequisite data is waitingData, not a proven-infeasible
      // conflict, and the page points to the missing activity selection.
      expect(ctrl.setEventSelected(DecimalId('8001'), false), isTrue);
      await tester.runAsync(() async {
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(metric: ChartMetricKind.effectiveBond),
        );
      });
      await _waitForSettled(tester, ctrl);
      final missing = ctrl.activeTab!.evaluation!;
      expect(missing.status, WorkspaceJobStatus.waitingData);
      expect(missing.conflict, isNull);
      expect(missing.solverPayload, isNull);
      expect(
        ctrl
            .plannerAssemblyForAccount(account.accountKey)!
            .issues
            .any((i) => i.code == 'events_not_selected'),
        isTrue,
      );
      expect(
        find.byKey(const Key('planner_assembly_issues_panel')),
        findsOneWidget,
      );

      // J2 (P4.103): restore the J0 scope, then import a new snapshot with
      // X stock net +1 (relative to the original demand baseline 0). The
      // original Q=2 stays untouched; remaining X/Y become 1/1, so the new
      // plan is A×T2×1 + B×T1×1 = 80 AP, 1 golden apple, 200 effective bond.
      await tester.runAsync(() async {
        expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
        expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
        ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{
          'tpl_primary',
          t2Id,
        });
        ctrl.setQuestApprovedTemplates(DecimalId('920201'), <String>{
          'tpl_primary',
        });
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(metric: ChartMetricKind.materialSatisfaction),
        );
      });
      await _waitForSettled(tester, ctrl);
      expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
      for (final snapshotId in <String>['snap-j2', 'snap-j2-repeat']) {
        final snapshotAt = now.add(
          Duration(days: snapshotId == 'snap-j2' ? 1 : 2),
        );
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: snapshotId,
            accountKey: account.accountKey,
            serverAtUtc: snapshotAt,
            importedAtUtc: snapshotAt,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p4.102-j2',
            dataVersion: '2026.p4102.cn',
            completeness: SnapshotCompleteness.complete,
            actMax: const DataPresence<int>.present(40),
            inventory: <SnapshotInventoryEntry>[
              for (final entry in <String, int>{
                '6501': 1,
                '6502': 0,
                '100': 2,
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
              for (final id in <String>['1001', '1002'])
                SnapshotOwnedCardEntry(
                  instanceId: DecimalId('60$id'),
                  cardKind: OwnedCardKind.servant,
                  svtId: DecimalId(id),
                  limitCount: 4,
                ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('1001'),
                svtId: DecimalId('1001'),
                status: 2,
                points: const DataPresence<int>.present(900),
                rank: const DataPresence<int>.present(4),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(5),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('1002'),
                svtId: DecimalId('1002'),
                status: 2,
                points: const DataPresence<int>.present(800),
                rank: const DataPresence<int>.present(4),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(5),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: account.accountKey,
            requestId: 20,
          ),
        );
        ctrl.refreshAccounts();
        await _waitForSettled(tester, ctrl);
        final j2 = ctrl.activeTab!.evaluation!;
        final j2Payload = j2.solverPayload!;
        expect(j2.status, WorkspaceJobStatus.provenOptimal);
        expect(j2Payload.hasPlan, isTrue);
        expect(j2Payload.grossAppleAp, 40);
        expect(j2Payload.applesUsed['golden'], 1);
        expect(j2Payload.totalBond, 200);
        final j2Steps = _stepRows(ctrl.activeTab!);
        final j2Runs = _runsByQuestTeam(j2Steps);
        expect(j2Runs['910101/T2'], 1);
        expect(j2Runs['920201/主力周回编队'], 1);
        expect(
          j2Payload.stepBreakdowns.fold<int>(0, (a, b) => a + b.apDelta),
          80,
        );
        final draftTargets = <String, int>{
          for (final target in ctrl.activeTab!.planDraft!.targets)
            target.itemId: target.requested,
        };
        expect(draftTargets['6501'], 1);
        expect(draftTargets['6502'], 1);
        final j2Problem = ctrl.plannerProblemForAccount(account.accountKey)!;
        expect(
          j2Problem.request.targets.singleWhere((t) => t.id == '6501').need,
          1 * j2Problem.scaleForItem('6501'),
        );
        // Demand Q itself remains 2 (not rewritten to remaining 1).
        expect(
          ctrl.activeMaterialState.demandLines
              .singleWhere((l) => l.itemId.value == '6501')
              .requested,
          2,
        );
        // ignore: avoid_print
        print(
          'P4.103 J2 snapshot=$snapshotId targets=$draftTargets '
          'steps=${j2Steps.map((s) => '${s['quest']}/${s['team']}x${s['runs']}').join(',')} '
          'grossAppleAp=${j2Payload.grossAppleAp} golden=${j2Payload.applesUsed['golden']} '
          'totalAp=${j2Payload.stepBreakdowns.fold<int>(0, (a, b) => a + b.apDelta)} '
          'totalBond=${j2Payload.totalBond}',
        );
      }
    },
  );
}
