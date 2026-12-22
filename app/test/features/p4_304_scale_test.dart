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

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic S8 catalog: one event, one 40-AP quest dropping material 6501,
/// and `sampleSize` cheap servants so one template with four open positions
/// produces C(sampleSize,4) legal teams (495 for 12; truncated at 8192 for 24
/// and 100). All parsing, candidate generation, solve, replay and UI state
/// transitions run through production code with the real QuickJS host.
final class _ScaleCatalogTransport implements CatalogTransportPort {
  _ScaleCatalogTransport(this.sampleSize);

  final int sampleSize;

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
          'name': '计分从者U',
          'classId': 1,
          'rarity': 5,
          'cost': 1,
          'regions': <String>['CN', 'JP'],
          'bondGrowth': curve,
        },
        <String, Object?>{
          'id': 1002,
          'collectionNo': 1002,
          'name': '计分从者V',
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
        for (int k = 2; k < sampleSize; k++)
          <String, Object?>{
            'id': 2000 + k,
            'collectionNo': 2000 + k,
            'name': 'unit$k',
            'classId': 1,
            'rarity': 4,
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
          'timestamp': 1796000500,
          'dataVersion': '2026.p4304.cn',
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

List<String> _ownedIds(int sampleSize) => <String>[
  '1001',
  '1002',
  '1003',
  for (int k = 2; k < sampleSize; k++) '${2000 + k}',
];

void _loadRaw(
  WorkspaceController ctrl,
  String dirPath,
  String userId,
  int sampleSize, {
  int goldApples = 0,
}) {
  final file = File('$dirPath/raw-$userId-$sampleSize.json');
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
              '100': goldApples,
              '101': 0,
              '102': 0,
              '104': 0,
            }.entries)
              <String, Object?>{'itemId': e.key, 'num': '${e.value}'},
          ],
          'userSvt': <Object?>[
            for (final id in _ownedIds(sampleSize))
              <String, Object?>{
                'id': '60$id',
                'svtId': id,
                'status': '0',
                'lv': '90',
                'limitCount': '4',
              },
          ],
          'userSvtCollection': <Object?>[
            for (final id in _ownedIds(sampleSize))
              <String, Object?>{
                'svtId': id,
                'status': '2',
                'friendship': id == '1001'
                    ? '5900'
                    : id == '1002'
                    ? '5800'
                    : id == '1003'
                    ? '6000'
                    : '5800',
                'friendshipRank': id == '1003' ? '10' : '9',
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
  expect(preview?.isValid, isTrue);
  expect(
    ctrl.commitPendingImport(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
    ),
    isNotNull,
  );
}

typedef _Env = ({
  AppDependencies deps,
  WorkspaceController ctrl,
  AccountProfile account,
  Directory tempDir,
});

Future<_Env> _prepare(
  WidgetTester tester, {
  required int sampleSize,
  required String userId,
  int goldApples = 0,
  bool registerDispose = true,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4304_');
  addTearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _ScaleCatalogTransport(sampleSize),
  );
  if (registerDispose) {
    addTearDown(deps.dispose);
  }
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: userId,
    alias: 'P4.304 $userId',
  )!;
  await tester.runAsync(() async {
    expect(await ctrl.refreshCatalog(), isTrue);
  });
  _loadRaw(ctrl, tempDir.path, userId, sampleSize, goldApples: goldApples);
  ctrl.refreshAccounts();
  ctrl.selectAccount(account.accountKey);
  ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
  ctrl.updateBondTemplateSlot(
    1,
    TeamSlotSpec(slotIndex: 1, role: SlotRole.explicitEmpty),
  );
  return (deps: deps, ctrl: ctrl, account: account, tempDir: tempDir);
}

Future<void> _waitScaleUiSettled(
  WidgetTester tester,
  WorkspaceController ctrl,
) async {
  for (var i = 0; i < 800; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.evaluation != null &&
        tab.planDraft != null &&
        tab.evaluation!.stamp.inputHash ==
            tab.planDraft!.computeInputSignature()) {
      await tester.pump();
      return;
    }
  }
  fail('P4.503 scale UI did not settle');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.304 S8 12 and 24 people produce a legal one-run plan; first plan and curve are measured separately across first and hot runs',
    (tester) async {
      for (final sampleSize in <int>[12, 24]) {
        for (var run = 0; run < 4; run++) {
          final env = await _prepare(
            tester,
            sampleSize: sampleSize,
            userId: '4304$sampleSize',
          );
          final ctrl = env.ctrl;
          final previewWatch = Stopwatch()..start();
          ctrl.updateBondTemplateSlot(
            0,
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              lockServant: true,
              servantId: DecimalId('1003'),
            ),
          );
          final preview = ctrl.activeBondCandidateResult!;
          previewWatch.stop();
          expect(preview.candidates.length, sampleSize == 12 ? 495 : 8192);
          expect(preview.truncated, sampleSize != 12);
          ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{'tpl_primary'});
          expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
          expect(
            ctrl.upsertManualDemandLine(
              itemId: DecimalId('6501'),
              requested: 1,
              hard: true,
            ),
            isTrue,
          );

          await tester.runAsync(() async {
            final rssBefore = ProcessInfo.currentRss;
            final watch = Stopwatch()..start();
            ctrl.createBlankPlanDraft();
            final draftCallMs = watch.elapsedMilliseconds;
            final problem = ctrl.plannerProblemForAccount(env.account.accountKey)!;
            expect(problem.request.choices.length, sampleSize == 12 ? 495 : 8192);
            int? firstPlanMs;
            int? curveMs;
            for (var i = 0; i < 800; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              final tab = ctrl.activeTab;
              if (tab == null) {
                continue;
              }
              final evaluation = tab.evaluation;
              if (firstPlanMs == null &&
                  tab.jobStatus != WorkspaceJobStatus.computing &&
                  evaluation != null &&
                  evaluation.stamp.inputHash ==
                      tab.planDraft!.computeInputSignature()) {
                firstPlanMs = watch.elapsedMilliseconds;
              }
              if (firstPlanMs != null &&
                  evaluation != null &&
                  evaluation.curve.isNotEmpty) {
                curveMs = watch.elapsedMilliseconds;
                break;
              }
            }
            expect(firstPlanMs, isNotNull, reason: 'no first plan within wait');
            expect(curveMs, isNotNull, reason: 'curve never attached');
            final tab = ctrl.activeTab!;
            final evaluation = tab.evaluation!;
            final payload = evaluation.solverPayload;
            expect(payload, isNotNull);
            expect(payload!.hasPlan, isTrue);
            expect(payload.canAdopt, isTrue);
            expect(payload.replayViolations, isEmpty);
            expect(payload.stepBreakdowns, hasLength(1));
            final step = payload.stepBreakdowns.single;
            expect(step.runs, 1);
            expect(step.apDelta, 40);
            expect(step.questId, '910101');
            expect(step.applesUsedDelta.values.every((v) => v == 0), isTrue);
            expect(step.materialDeltas['6501'] ?? 0, greaterThan(0));
            expect(step.totalBondDelta, 400);
            expect(payload.grossAppleAp, 0);
            expect(payload.netAppleAp, 0);
            if (sampleSize == 12) {
              expect(payload.solverStatus, 'optimal');
              expect(payload.isExhaustive, isTrue);
              expect(tab.jobStatus, WorkspaceJobStatus.provenOptimal);
            } else {
              // 8192 candidates are a bounded subset of C(25,4): honest
              // candidate, never a false proof.
              expect(problem.candidateGenerationTruncated, isTrue);
              expect(payload.solverStatus, 'candidate');
              expect(payload.isExhaustive, isFalse);
              expect(tab.jobStatus, WorkspaceJobStatus.currentBest);
            }
            expect(evaluation.curve, isNotEmpty);
            final curveRuns = evaluation.curve
                .where((p) => p.budgetUnits == 0)
                .map((p) => p.totalRuns)
                .toList();
            expect(curveRuns, <int>[1]);

            final cmpWatch = Stopwatch()..start();
            await ctrl.selectComparisonMode(PlannerPreferenceMode.materialFirst);
            cmpWatch.stop();
            final cmp = ctrl.comparisonSnapshot;
            expect(cmp, isNotNull);
            expect(cmp!.hasPlan, isTrue);
            if (sampleSize == 12) {
              expect(cmp.solverStatus, 'optimal');
            } else {
              expect(cmp.solverStatus, isNot('optimal'));
            }
            final rssAfter = ProcessInfo.currentRss;
            // ignore: avoid_print
            print(
              'P4.304 S8 n=$sampleSize run=${run == 0 ? 'first' : 'hot$run'} '
              'previewMs=${previewWatch.elapsedMilliseconds} '
              'candidates=${preview.candidates.length} '
              'truncated=${preview.truncated} '
              'draftCallMs=$draftCallMs '
              'firstPlanMs=$firstPlanMs curveMs=$curveMs '
              'comparisonMs=${cmpWatch.elapsedMilliseconds} '
              'status=${tab.jobStatus.name} solverStatus=${payload.solverStatus} '
              'runs=${step.runs} ap=${step.apDelta} bond=${step.totalBondDelta} '
              'rssBeforeMiB=${(rssBefore / 1048576).round()} '
              'rssAfterMiB=${(rssAfter / 1048576).round()}',
            );
          });
        }
      }
    },
  );

  testWidgets(
    'P4.304 100-person synthetic pressure stays bounded, cancellable and never claims false optimality',
    (tester) async {
      final env = await _prepare(tester, sampleSize: 100, userId: '430499');
      final ctrl = env.ctrl;
      ctrl.updateBondTemplateSlot(
        0,
        TeamSlotSpec(
          slotIndex: 0,
          role: SlotRole.fixedOwned,
          lockServant: true,
          servantId: DecimalId('1003'),
        ),
      );
      final preview = ctrl.activeBondCandidateResult!;
      expect(preview.candidates.length, 8192);
      expect(preview.truncated, isTrue);
      ctrl.setQuestApprovedTemplates(DecimalId('910101'), <String>{'tpl_primary'});
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );

      await tester.runAsync(() async {
        final rssBefore = ProcessInfo.currentRss;
        final watch = Stopwatch()..start();
        ctrl.createBlankPlanDraft();
        final draftMs = watch.elapsedMilliseconds;
        final firstKey = ctrl.activeTab!.key;
        // Immediately supersede the in-flight 100-person solve with a mode
        // change; the old worker must be cancelled and its late result dropped.
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(mode: PlannerPreferenceMode.bondFirst),
        );
        final afterModeMs = watch.elapsedMilliseconds;
        final tab = ctrl.activeTab!;
        expect(tab.key, firstKey);
        expect(
          tab.evaluation!.stamp.inputHash,
          tab.planDraft!.computeInputSignature(),
        );
        expect(tab.jobStatus, isNot(WorkspaceJobStatus.provenOptimal));
        var payload = tab.evaluation!.solverPayload;
        expect(payload?.hasPlan, isTrue);
        expect(payload!.solverStatus, 'candidate');
        expect(payload.isExhaustive, isFalse);

        // Budget edit is another cancellable supersession; the visible result
        // must belong to the new draft, never to the previous request.
        final previousRequestId = tab.activeRequestId;
        await ctrl.updateActivePlanDraft(
          (d) => d.copyWith(
            budgetUnitLabel: 'AP',
            budgetUnits: 40,
            maxBudgetUnits: 120,
            budgetStep: 40,
          ),
        );
        final afterBudgetMs = watch.elapsedMilliseconds;
        final tab2 = ctrl.activeTab!;
        expect(tab2.activeRequestId, greaterThan(previousRequestId));
        expect(
          tab2.evaluation!.stamp.requestId,
          tab2.activeRequestId,
        );
        expect(
          tab2.evaluation!.stamp.inputHash,
          tab2.planDraft!.computeInputSignature(),
        );
        payload = tab2.evaluation!.solverPayload;
        expect(payload?.solverStatus, 'candidate');

        // Switch away and discard a freshly created draft while it is still
        // computing: the closed tab must not reappear or overwrite the first.
        final countBefore = ctrl.tabs.length;
        final newTab = ctrl.createBlankPlanDraft(title: '压力草稿')!;
        final newIndex = ctrl.tabs.indexWhere((t) => t.key == newTab.key);
        ctrl.activateTab(newIndex);
        ctrl.discardAndCloseActiveTab();
        expect(ctrl.tabs.length, countBefore);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(ctrl.tabs.any((t) => t.key == newTab.key), isFalse);
        final survivor = ctrl.tabs.firstWhere((t) => t.key == tab.key);
        expect(
          survivor.evaluation!.stamp.inputHash,
          survivor.planDraft!.computeInputSignature(),
        );
        final rssAfter = ProcessInfo.currentRss;
        // ignore: avoid_print
        print(
          'P4.304 pressure n=100 draftMs=$draftMs afterModeMs=$afterModeMs '
          'afterBudgetMs=$afterBudgetMs solverStatus=${payload?.solverStatus} '
          'runs=${payload?.stepBreakdowns.fold<int>(0, (s, b) => s + b.runs)} '
          'tabs=${ctrl.tabs.length} '
          'rssBeforeMiB=${(rssBefore / 1048576).round()} '
          'rssAfterMiB=${(rssAfter / 1048576).round()}',
        );
      });
    },
  );

  testWidgets(
    'P4.404 owning one golden apple at budget 0 keeps 12/24-person first plan at one run, zero apples used and seconds-level across first + hot runs',
    (tester) async {
      for (final sampleSize in <int>[12, 24]) {
        for (var run = 0; run < 4; run++) {
          final env = await _prepare(
            tester,
            sampleSize: sampleSize,
            userId: '4404$sampleSize$run',
            goldApples: 1,
            registerDispose: false,
          );
          final ctrl = env.ctrl;
          try {
          await tester.runAsync(() async {
            ctrl.updateBondTemplateSlot(
              0,
              TeamSlotSpec(
                slotIndex: 0,
                role: SlotRole.fixedOwned,
                lockServant: true,
                servantId: DecimalId('1003'),
              ),
            );
            expect(
              ctrl.activeBondCandidateResult!.candidates.length,
              sampleSize == 12 ? 495 : 8192,
            );
            ctrl.setQuestApprovedTemplates(
              DecimalId('910101'),
              const <String>{'tpl_primary'},
            );
            expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
            expect(
              ctrl.upsertManualDemandLine(
                itemId: DecimalId('6501'),
                requested: 1,
                hard: true,
              ),
              isTrue,
            );
          });
          final taskWatch = Stopwatch()..start();
          int? firstPlanMs;
          await tester.runAsync(() async {
            ctrl.createBlankPlanDraft();
            final draftCallMs = taskWatch.elapsedMilliseconds;
            expect(ctrl.activeTab!.planDraft!.budgetUnits, 0);
            for (var i = 0; i < 450; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              final tab = ctrl.activeTab;
              if (tab != null &&
                  tab.jobStatus != WorkspaceJobStatus.computing &&
                  tab.evaluation != null &&
                  tab.planDraft != null &&
                  tab.evaluation!.stamp.inputHash ==
                      tab.planDraft!.computeInputSignature()) {
                firstPlanMs = taskWatch.elapsedMilliseconds;
                final payload = tab.evaluation!.solverPayload!;
                expect(payload.hasPlan, isTrue);
                expect(payload.stepBreakdowns, hasLength(1));
                expect(payload.stepBreakdowns.single.runs, 1);
                expect(
                  payload.stepBreakdowns.single.applesUsedDelta.values
                      .every((v) => v == 0),
                  isTrue,
                );
                expect(payload.grossAppleAp, 0);
                expect(payload.netAppleAp, 0);
                if (sampleSize == 12) {
                  expect(payload.solverStatus, 'optimal');
                  expect(payload.isExhaustive, isTrue);
                } else {
                  expect(payload.solverStatus, 'candidate');
                  expect(payload.isExhaustive, isFalse);
                }
                // ignore: avoid_print
                print(
                  'P4.404 S8+ n=$sampleSize run=${run == 0 ? 'first' : 'hot$run'} '
                  'draftCallMs=$draftCallMs firstPlanMs=$firstPlanMs '
                  'solverStatus=${payload.solverStatus} '
                  'rssMiB=${(ProcessInfo.currentRss / 1048576).round()}',
                );
                break;
              }
            }
          });
          expect(
            firstPlanMs,
            isNotNull,
            reason: 'first plan must arrive without waiting for curve/other modes',
          );
          expect(firstPlanMs!, lessThan(9000));
          } finally {
            env.deps.dispose();
          }
        }
      }
    },
  );

  testWidgets(
    'P4.503 S8 24-person truncated legal domain renders grouped rows on demand, filters without dropping choices, and keeps draft selections isolated',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final env = await _prepare(
        tester,
        sampleSize: 24,
        userId: '450324',
      );
      final ctrl = env.ctrl;
      ctrl.updateBondTemplateSlot(
        0,
        TeamSlotSpec(
          slotIndex: 0,
          role: SlotRole.fixedOwned,
          lockServant: true,
          servantId: DecimalId('1003'),
        ),
      );
      expect(ctrl.activeBondCandidateResult!.candidates.length, 8192);
      ctrl.setQuestApprovedTemplates(
        DecimalId('910101'),
        <String>{'tpl_primary'},
      );
      expect(ctrl.setEventSelected(DecimalId('8001'), true), isTrue);
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId('6501'),
          requested: 1,
          hard: true,
        ),
        isTrue,
      );
      await tester.runAsync(() async {
        ctrl.createBlankPlanDraft();
      });
      await tester.pumpWidget(ShebaApp(dependencies: env.deps));
      await _waitScaleUiSettled(tester, ctrl);
      final problem = ctrl.plannerProblemForAccount(env.account.accountKey)!;
      expect(problem.request.choices.length, 8192);
      expect(problem.candidateGenerationTruncated, isTrue);
      expect(plannerLegalChoiceOptions(problem), hasLength(8192));
      expect(
        find.byKey(const Key('planner_progress_team_dropdown')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('planner_progress_team_picker')),
        findsOneWidget,
      );

      final lockEditor = find.byKey(const Key('planner_run_lock_editor'));
      await tester.ensureVisible(lockEditor);
      await tester.pump();
      expect(
        find.byKey(const Key('planner_lock_domain_truncated')),
        findsOneWidget,
      );
      Finder builtLockChips() => find.descendant(
        of: lockEditor,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is FilterChip &&
              widget.key.toString().contains('planner_lock_choice_'),
        ),
      );
      expect(builtLockChips(), findsNothing);
      final groupHeader = find.descendant(
        of: lockEditor,
        matching: find.textContaining('（8192）'),
      );
      expect(groupHeader, findsOneWidget);

      final expandWatch = Stopwatch()..start();
      await tester.tap(groupHeader);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expandWatch.stop();
      final builtAfterExpand = builtLockChips().evaluate().length;
      // ignore: avoid_print
      print(
        'P4.503 scale expandMs=${expandWatch.elapsedMilliseconds} '
        'builtChips=$builtAfterExpand legalChoices=8192',
      );
      expect(builtAfterExpand, greaterThan(0));
      expect(builtAfterExpand, lessThan(100));
      expect(plannerLegalChoiceOptions(problem), hasLength(8192));

      final search = find.byKey(
        const Key('planner_lock_choice_search_field'),
      );
      await tester.ensureVisible(search);
      await tester.pump();
      await tester.enterText(search, 'unit10');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      final filteredChips = builtLockChips();
      final filteredCount = filteredChips.evaluate().length;
      expect(filteredCount, greaterThan(0));
      expect(filteredCount, lessThan(100));
      for (final element in filteredChips.evaluate()) {
        final chip = element.widget as FilterChip;
        expect((chip.label as Text).data, contains('unit10'));
      }
      expect(plannerLegalChoiceOptions(problem), hasLength(8192));

      // Select one candidate in draft A, switch to a duplicate draft B, and
      // back: editor form selection/search must not leak across tabs.
      await tester.ensureVisible(filteredChips.first);
      await tester.pump();
      await tester.tap(filteredChips.first);
      await tester.pump();
      expect(find.textContaining('已选配置（1）'), findsOneWidget);
      final copy = ctrl.duplicateActiveTab();
      expect(copy, isNotNull);
      await tester.pump();
      await _waitScaleUiSettled(tester, ctrl);
      expect(find.textContaining('已选配置（'), findsNothing);
      final copiedSearch = tester.widget<TextField>(
        find.byKey(const Key('planner_lock_choice_search_field')),
      );
      expect(copiedSearch.controller!.text, isEmpty);
      ctrl.activateTab(0);
      await tester.pump();
      await _waitScaleUiSettled(tester, ctrl);
      expect(find.textContaining('已选配置（'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
