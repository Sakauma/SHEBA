// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/optimizer_workspace_evaluator.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

int _epochUtc(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

List<int> _curve15() => const <int>[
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
  7000,
  8000,
  9000,
  10000,
  11000,
];

/// Synthetic catalog for S2/R5: one event whose shop sells two materials
/// (each unit costs 8 event currency, limit 2) with a single currency-dropping
/// quest. All parsing, branch compilation, solve, replay and comparison use
/// production code and real QuickJS.
final class _ShopCatalogTransport implements CatalogTransportPort {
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
    };
    final wars = <String, Object?>{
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
    };
    final freeDrops = <String, Object?>{
      '92020101': <String, Object?>{
        'runs': 100,
        // The quest itself does not drop the shop currency: the only budget
        // is the starting balance (16 -> both items, 10 -> not both).
        'items': <String, Object?>{'6501': 600},
        'groups': <String, Object?>{'6501': 600},
        'sampleRegion': 'JP',
      },
    };
    final shards = <String, String>{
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
        '6501': <String, Object?>{'id': 6501, 'name': '素材甲', 'category': 'material'},
        '6502': <String, Object?>{'id': 6502, 'name': '素材乙', 'category': 'material'},
        '6503': <String, Object?>{'id': 6503, 'name': '素材丙', 'category': 'material'},
        '94002': <String, Object?>{'id': 94002, 'name': '活动积分', 'category': 'eventPoint'},
        '100': <String, Object?>{'id': 100, 'name': '黄金果实', 'category': 'special'},
        '101': <String, Object?>{'id': 101, 'name': '白银果实', 'category': 'special'},
        '102': <String, Object?>{'id': 102, 'name': '赤铜果实', 'category': 'special'},
        '104': <String, Object?>{'id': 104, 'name': '青铜果实', 'category': 'special'},
      }),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(<String, Object?>{
        '8002': <String, Object?>{
          'id': 8002,
          'startTime': <String, Object?>{'cn': _epochUtc(2026, 12, 1)},
          'endTime': <String, Object?>{'cn': _epochUtc(2026, 12, 15)},
          'shopClosedAt': <String, Object?>{'cn': _epochUtc(2026, 12, 22)},
        },
      }),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode(<String, Object?>{'freeDrops': freeDrops}),
    };
    return shards;
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards();
    const keyMap = <String, String>{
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
          'dataVersion': '2026.p4303.cn',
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
  }) async =>
      Uint8List.fromList(utf8.encode(_shards()[shard.filename]!));
}

void _writeRaw(
  WorkspaceController ctrl,
  String dirPath, {
  required String userId,
  required int currency,
  required int desired6502,
  required int desired6503,
}) {
  final file = File('$dirPath/raw-$userId-$currency.json');
  file.writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epochUtc(2026, 12, 5),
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
              '6503': 0,
              '94002': currency,
              '100': 0,
              '101': 0,
              '102': 0,
              '104': 0,
            }.entries)
              <String, Object?>{'itemId': e.key, 'num': '${e.value}'},
          ],
          'userSvt': <Object?>[
            for (final id in <String>[
              '701',
              '702',
              '704',
              '705',
              '706',
              '9403560',
            ])
              <String, Object?>{
                'id': '50$id',
                'svtId': id,
                'status': '0',
                'lv': '90',
                'limitCount': '4',
              },
          ],
          'userSvtCollection': <Object?>[
            for (final id in <String>['701', '702', '704', '705', '706'])
              <String, Object?>{
                'svtId': id,
                'status': '2',
                'friendship': '10000',
                'friendshipRank': '4',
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
  int currency = 16,
  Map<String, (int, bool)> demand = const <String, (int, bool)>{
    '6502': (1, true),
    '6503': (1, true),
  },
  int budgetUnits = 2,
  int maxBudgetUnits = 4,
  PlannerPreferenceMode mode = PlannerPreferenceMode.saveApples,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4303_');
  addTearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _ShopCatalogTransport(),
  );
  addTearDown(deps.dispose);
  final ctrl = deps.workspaceController;
  final account = ctrl.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: userId,
    alias: 'P4.303 $userId',
  )!;
  await tester.runAsync(() async {
    expect(await ctrl.refreshCatalog(), isTrue);
    _writeRaw(
      ctrl,
      tempDir.path,
      userId: userId,
      currency: currency,
      desired6502: 0,
      desired6503: 0,
    );
    ctrl.refreshAccounts();
    ctrl.selectAccount(account.accountKey);
    ctrl.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
    expect(ctrl.setEventSelected(DecimalId('8002'), true), isTrue);
    for (final entry in demand.entries) {
      expect(
        ctrl.upsertManualDemandLine(
          itemId: DecimalId(entry.key),
          requested: entry.value.$1,
          hard: entry.value.$2,
        ),
        isTrue,
      );
    }
    ctrl.updateBondTemplateSlot(
      0,
      TeamSlotSpec(
        slotIndex: 0,
        role: SlotRole.fixedOwned,
        lockServant: true,
        servantId: DecimalId('701'),
      ),
    );
    ctrl.updateBondTemplateSlot(
      5,
      TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
    );
    ctrl.setBondTemplateApproved(true);
    ctrl.createBlankPlanDraft();
    await ctrl.updateActivePlanDraft(
      (d) => d.copyWith(
        mode: mode,
        budgetUnits: budgetUnits,
        maxBudgetUnits: maxBudgetUnits,
        budgetStep: 1,
      ),
    );
  });
  return (deps: deps, ctrl: ctrl, account: account, tempDir: tempDir);
}

Future<void> _waitSettled(WidgetTester tester, WorkspaceController ctrl) async {
  for (var i = 0; i < 400; i++) {
    final tab = ctrl.activeTab;
    if (tab != null &&
        tab.jobStatus != WorkspaceJobStatus.computing &&
        tab.evaluation != null &&
        tab.planDraft != null) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  fail('planner evaluation did not settle');
}

Future<void> _selectMode(
  WidgetTester tester,
  WorkspaceController ctrl,
  PlannerPreferenceMode mode,
) async {
  await tester.runAsync(() async {
    await ctrl.updateActivePlanDraft((d) => d.copyWith(mode: mode));
    await ctrl.selectComparisonMode(mode);
  });
  await _waitSettled(tester, ctrl);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.303 16 coins buys each shop item once in main and every mode comparison; 10 coins never invents the missing copy',
    (tester) async {
      final env = await _setup(tester, userId: '43031', currency: 16);
      final ctrl = env.ctrl;
      final mainChecks = <String>[];
      for (final mode in PlannerPreferenceMode.values) {
        await _selectMode(tester, ctrl, mode);
        final payload = ctrl.activeTab!.evaluation!.solverPayload;
        expect(payload?.hasPlan, isTrue, reason: 'mode=$mode');
        expect(payload!.immediateShopItems, <String, int>{
          '6502': 1,
          '6503': 1,
        }, reason: 'mode=$mode');
        expect(payload.canAdopt, isTrue);
        expect(payload.rewardBranchesEvaluated, greaterThan(1));
        final direct = payload.toComparisonSnapshot(mode.label);
        final snap = ctrl.comparisonSnapshot;
        expect(snap, isNotNull, reason: 'comparison missing for $mode');
        expect(snap!.label, mode.label);
        expect(snap.hasPlan, isTrue);
        expect(snap.solverStatus, direct.solverStatus);
        expect(snap.solverStatus, 'optimal');
        expect(snap.runs, direct.runs);
        expect(snap.usedAp, direct.usedAp);
        expect(snap.grossAppleAp, direct.grossAppleAp);
        expect(snap.returnedAppleAp, direct.returnedAppleAp);
        expect(snap.netAppleAp, direct.netAppleAp);
        expect(snap.swaps, direct.swaps);
        expect(snap.materialRate, direct.materialRate);
        expect(snap.totalBond, direct.totalBond);
        expect(snap.weightedBond, direct.weightedBond);
        expect(snap.stones, direct.stones);
        expect(snap.hasPlan, direct.hasPlan);
        mainChecks.add(
          '${mode.name}:runs=${direct.runs},mate=${direct.materialRate},bond=${direct.totalBond}',
        );
      }
      // ignore: avoid_print
      print('P4.303 16coins ${mainChecks.join(' ')}');

      final env10 = await _setup(tester, userId: '43032', currency: 10);
      final ctrl10 = env10.ctrl;
      for (final mode in PlannerPreferenceMode.values) {
        await _selectMode(tester, ctrl10, mode);
        final payload = ctrl10.activeTab!.evaluation!.solverPayload;
        // ignore: avoid_print
        print('P4.303 10coins mode=$mode hasPlan=${payload?.hasPlan} '
            'items=${payload?.immediateShopItems} '
            'runs=${payload?.stepBreakdowns.map((s) => '${s.choiceId}x${s.runs}').toList()} '
            'status=${payload?.solverStatus} branch=${payload?.rewardBranchId}');
        expect(payload?.hasPlan ?? false, isFalse, reason: 'mode=$mode');
        expect(payload?.immediateShopItems ?? const <String, int>{}, isNot(<String, int>{
          '6502': 1,
          '6503': 1,
        }));
        expect(payload?.canAdopt ?? false, isFalse);
        expect(
          payload?.stepBreakdowns ?? const <PlannerStepBreakdown>[],
          isEmpty,
        );
        final snap = ctrl10.comparisonSnapshot;
        expect(snap, isNotNull, reason: 'comparison missing for $mode');
        expect(snap!.hasPlan, isFalse);
        expect(snap.solverStatus, isNot('optimal'));
        expect(snap.runs, 0);
        expect(snap.grossAppleAp, 0);
        expect(snap.totalBond, 0);
        expect(snap.materialRate, 0);
        expect(
          ctrl10.activeTab!.evaluation!.curve.where(
            (p) => p.totalRuns > 0 || p.materialRate > 0,
          ),
          isEmpty,
          reason: 'a 10-coin plan must not claim a second copy on the curve',
        );
      }
      // ignore: avoid_print
      print('P4.303 10coins main.status=${ctrl10.activeTab!.jobStatus.name} '
          'comparison=${ctrl10.comparisonSnapshot?.solverStatus} hasPlan=${ctrl10.comparisonSnapshot?.hasPlan}');
    },
  );

  testWidgets(
    'P4.303 fewer purchases, no purchase and repeated shop purchases behave identically in main and comparison',
    (tester) async {
      // Only 素材乙 is needed: buy exactly one copy, never the unneeded 素材丙.
      final onlyOne = await _setup(
        tester,
        userId: '43033',
        currency: 16,
        demand: const <String, (int, bool)>{'6502': (1, true)},
      );
      await _selectMode(tester, onlyOne.ctrl, PlannerPreferenceMode.saveApples);
      final onePayload = onlyOne.ctrl.activeTab!.evaluation!.solverPayload!;
      expect(onePayload.hasPlan, isTrue);
      expect(onePayload.immediateShopItems, <String, int>{'6502': 1});
      final oneDirect = onePayload.toComparisonSnapshot(
        PlannerPreferenceMode.saveApples.label,
      );
      final oneSnap = onlyOne.ctrl.comparisonSnapshot!;
      expect(oneSnap.hasPlan, isTrue);
      expect(oneSnap.runs, oneDirect.runs);
      expect(oneSnap.usedAp, oneDirect.usedAp);
      expect(oneSnap.materialRate, oneDirect.materialRate);
      expect(oneSnap.solverStatus, oneDirect.solverStatus);
      // ignore: avoid_print
      print('P4.303 fewer shopItems=${onePayload.immediateShopItems} runs=${onePayload.stepBreakdowns.fold<int>(0, (s, x) => s + x.runs)}');

      // Two copies of the same shop item: with 16 coins the repeated purchase
      // is legal and both main and comparison must agree on buying twice.
      final repeated = await _setup(
        tester,
        userId: '43034',
        currency: 16,
        demand: const <String, (int, bool)>{'6502': (2, true)},
      );
      await _selectMode(
        tester,
        repeated.ctrl,
        PlannerPreferenceMode.materialFirst,
      );
      final repPayload = repeated.ctrl.activeTab!.evaluation!.solverPayload!;
      expect(repPayload.hasPlan, isTrue);
      expect(repPayload.immediateShopItems, <String, int>{'6502': 2});
      final repDirect = repPayload.toComparisonSnapshot(
        PlannerPreferenceMode.materialFirst.label,
      );
      final repSnap = repeated.ctrl.comparisonSnapshot!;
      expect(repSnap.hasPlan, isTrue);
      expect(repSnap.runs, repDirect.runs);
      expect(repSnap.materialRate, repDirect.materialRate);
      // ignore: avoid_print
      print('P4.303 repeated shopItems=${repPayload.immediateShopItems} runs=${repDirect.runs}');

      // No shop material is needed: buy nothing (do not spend currency for
      // unneeded items) while the event drop still satisfies the demand.
      final none = await _setup(
        tester,
        userId: '43035',
        currency: 16,
        demand: const <String, (int, bool)>{'6501': (6, true)},
      );
      await _selectMode(tester, none.ctrl, PlannerPreferenceMode.saveApples);
      final nonePayload = none.ctrl.activeTab!.evaluation!.solverPayload!;
      expect(nonePayload.hasPlan, isTrue);
      expect(nonePayload.immediateShopItems, isEmpty);
      final noneDirect = nonePayload.toComparisonSnapshot(
        PlannerPreferenceMode.saveApples.label,
      );
      final noneSnap = none.ctrl.comparisonSnapshot!;
      expect(noneSnap.hasPlan, isTrue);
      expect(noneSnap.runs, noneDirect.runs);
      expect(noneSnap.materialRate, noneDirect.materialRate);
      // ignore: avoid_print
      print('P4.303 none shopItems=${nonePayload.immediateShopItems} runs=${noneDirect.runs}');
    },
  );

  test(
    'P4.303 comparison shares replay gate, multi-branch selection and truncation honesty with the main result',
    () async {
      for (final mode in PlannerPreferenceMode.values) {
        final request = _request();
        final problem = PlannerProblemContext(
          request: request,
          rewardBranches: <PlannerRewardBranchOption>[
            _option(request, branchId: 'branch_1'),
            _option(request, branchId: 'branch_2'),
          ],
        );
        final worker = _FaultWorker(invalidCalls: const <int>{1});
        final evaluator = OptimizerWorkspaceEvaluator(
          worker: worker,
          problemProvider: (_, _) => problem,
        );
        final context = _context(3031);
        final draft = _draft();
        final cmp = await evaluator.evaluateModeForComparison(
          context: context,
          draft: draft,
          comparisonMode: mode,
        );
        expect(cmp, isNotNull, reason: 'mode=$mode');
        expect(cmp!.hasPlan, isTrue, reason: 'mode=$mode');
        expect(cmp.solverStatus, 'candidate', reason: 'invalid branch excluded -> branch space incomplete');
        final compareOnlyCalls = worker.calls;
        expect(compareOnlyCalls, 2);
        // Direct main evaluation with the same mode must give the same numbers.
        // Fresh worker so its first call is the same replay-invalid branch.
        final directEvaluator = OptimizerWorkspaceEvaluator(
          worker: _FaultWorker(invalidCalls: const <int>{1}),
          problemProvider: (_, _) => problem,
        );
        final main = await directEvaluator.evaluate(
          context: context,
          draft: draft,
        );
        expect(main.solverPayload?.hasPlan, isTrue);
        final direct = main.solverPayload!.toComparisonSnapshot(mode.label);
        expect(cmp.runs, direct.runs);
        expect(cmp.usedAp, direct.usedAp);
        expect(cmp.totalBond, direct.totalBond);
        expect(cmp.weightedBond, direct.weightedBond);
        expect(cmp.materialRate, direct.materialRate);
        expect(cmp.grossAppleAp, direct.grossAppleAp);
        expect(cmp.returnedAppleAp, direct.returnedAppleAp);
        expect(cmp.netAppleAp, direct.netAppleAp);
        expect(cmp.stones, direct.stones);
        expect(cmp.solverStatus, direct.solverStatus);
        expect(main.solverPayload!.rewardBranchId, 'branch_2');
        await evaluator.dispose();
        await directEvaluator.dispose();
      }

      // Single branch whose only plan fails replay: neither main nor
      // comparison may present it as feasible.
      final singleRequest = _request();
      final singleProblem = PlannerProblemContext(request: singleRequest);
      final singleEvaluator = OptimizerWorkspaceEvaluator(
        worker: _FaultWorker(invalidCalls: const <int>{1}),
        problemProvider: (_, _) => singleProblem,
      );
      final singleMain = await singleEvaluator.evaluate(
        context: _context(3032),
        draft: _draft(),
      );
      expect(singleMain.status, WorkspaceJobStatus.waitingData);
      expect(singleMain.conflict?.causeCode, 'optimizer.replay_invalid');
      expect(singleMain.solverPayload?.canAdopt ?? false, isFalse);
      final singleCmpEvaluator = OptimizerWorkspaceEvaluator(
        worker: _FaultWorker(invalidCalls: const <int>{1}),
        problemProvider: (_, _) => singleProblem,
      );
      final singleCmp = await singleCmpEvaluator.evaluateModeForComparison(
        context: _context(3033),
        draft: _draft(),
        comparisonMode: PlannerPreferenceMode.bondFirst,
      );
      await singleEvaluator.dispose();
      await singleCmpEvaluator.dispose();
      expect(singleCmp, isNotNull);
      expect(singleCmp!.hasPlan, isFalse);
      expect(singleCmp.solverStatus, 'replay_invalid');
      expect(singleCmp.runs, 0);
      expect(singleCmp.totalBond, 0);
      expect(singleCmp.materialRate, 0);

      // Every branch fails replay: main is explicit replay_invalid, and the
      // comparison reports no feasible plan for any mode.
      final badRequest = _request();
      final badProblem = PlannerProblemContext(
        request: badRequest,
        rewardBranches: <PlannerRewardBranchOption>[
          _option(badRequest, branchId: 'branch_1'),
          _option(badRequest, branchId: 'branch_2'),
        ],
      );
      final badEvaluator = OptimizerWorkspaceEvaluator(
        worker: _FaultWorker(invalidCalls: const <int>{1, 2}),
        problemProvider: (_, _) => badProblem,
      );
      final badMain = await badEvaluator.evaluate(
        context: _context(3034),
        draft: _draft(),
      );
      expect(badMain.status, WorkspaceJobStatus.waitingData);
      expect(badMain.conflict?.causeCode, 'optimizer.replay_invalid');
      expect(badMain.solverPayload?.hasPlan ?? false, isFalse);
      final badCmpEvaluator = OptimizerWorkspaceEvaluator(
        worker: _FaultWorker(invalidCalls: const <int>{1, 2}),
        problemProvider: (_, _) => badProblem,
      );
      final badCmp = await badCmpEvaluator.evaluateModeForComparison(
        context: _context(3035),
        draft: _draft(),
        comparisonMode: PlannerPreferenceMode.balanced,
      );
      await badEvaluator.dispose();
      await badCmpEvaluator.dispose();
      expect(badCmp!.hasPlan, isFalse);
      expect(badCmp.solverStatus, 'replay_invalid');

      // Truncated branch search: both main and comparison must say candidate,
      // never proven optimal.
      final truncRequest = _request();
      final truncProblem = PlannerProblemContext(
        request: truncRequest,
        rewardBranchesTruncated: true,
        rewardBranches: <PlannerRewardBranchOption>[
          _option(truncRequest, branchId: 'branch_1'),
          _option(truncRequest, branchId: 'branch_2'),
        ],
      );
      final truncEvaluator = OptimizerWorkspaceEvaluator(
        worker: _FaultWorker(invalidCalls: const <int>{}),
        problemProvider: (_, _) => truncProblem,
      );
      final truncMain = await truncEvaluator.evaluate(
        context: _context(3036),
        draft: _draft(),
      );
      expect(truncMain.solverPayload?.hasPlan, isTrue);
      expect(truncMain.solverPayload?.solverStatus, 'candidate');
      expect(truncMain.solverPayload?.isExhaustive, isFalse);
      final truncCmp = await truncEvaluator.evaluateModeForComparison(
        context: _context(3037),
        draft: _draft(),
        comparisonMode: PlannerPreferenceMode.balanced,
      );
      expect(truncCmp!.hasPlan, isTrue);
      expect(truncCmp.solverStatus, 'candidate');
      await truncEvaluator.dispose();
    },
  );
}

// ---------------------------------------------------------------------------
// Minimal deterministic worker for replay/selection/truncation semantics.

final class _FaultWorker implements SolverWorkerPort {
  _FaultWorker({required this.invalidCalls});

  final Set<int> invalidCalls;
  int calls = 0;

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    calls++;
    final invalid = invalidCalls.contains(calls);
    final after = <String, Object?>{
      'runs': invalid ? 2 : 1,
      'usedAp': invalid ? 80 : 40,
      'grossAppleAp': 0,
      'netAppleAp': 0,
      'leftAp': 0,
      'apples': const <String, Object?>{},
      'returned': const <String, Object?>{},
      'materials': const <String, Object?>{},
      'bond': const <String, Object?>{},
      'totalBond': 0,
      'weightedBond': 0,
      'stones': 0,
    };
    return SolverSolveResponse(
      stamp: request.stamp,
      status: 'optimal',
      exhaustive: true,
      truncated: false,
      pruned: false,
      visited: 1,
      skipped: const <String>[],
      plan: <String, Object?>{
        'runs': invalid ? 2 : 1,
        'usedAp': invalid ? 80 : 40,
        'grossAppleAp': 0,
        'netAppleAp': 0,
        'leftAp': invalid ? 0 : 0,
        'totalBond': 0,
        'weightedBond': 0,
        'stones': 0,
        'apples': const <String, Object?>{},
        'returned': const <String, Object?>{},
        'materials': const <String, Object?>{},
        'steps': <Object?>[
          <String, Object?>{
            'window': 'W',
            'choice': 'c1',
            'runs': invalid ? 2 : 1,
            'tea': false,
            'after': after,
          },
        ],
      },
      frontier: const <Map<String, Object?>>[],
      rawResult: const <String, Object?>{},
    );
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) async {
    throw StateError('curve must not run for invalid replay branches');
  }

  @override
  Future<void> cancelActive() async {}

  @override
  Future<void> dispose() async {}
}

SolverRequest _request() => SolverRequest(
  selectedEvents: const <String>['E'],
  targets: const <SolverTarget>[SolverTarget(id: '6501', need: 1, hard: true)],
  people: const <SolverPerson>[],
  apples: const <SolverApple>[],
  windows: <SolverWindow>[SolverWindow(id: 'W', ap: 40, maxRuns: 1)],
  choices: <SolverChoice>[
    SolverChoice(
      id: 'c1',
      event: 'E',
      window: 'W',
      quest: 'Q',
      team: 'T@r1',
      setup: 'S',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: <String, int>{'6501': 1},
    ),
  ],
);

CompiledSolverBundle _bundle(SolverRequest request) => CompiledSolverBundle(
  accountKey: AccountKey('cn:p4303-unified'),
  region: Region.cn,
  planRevision: 1,
  dataVersion: 'p4303',
  ruleVersion: 'v1',
  request: request,
  canonicalJson: request.toCanonicalJson(),
  inputHash: 'h',
  scaleTable: FixedScaleTable(const <String, FixedScaleEntry>{}),
  lookupTable: SolverIdLookupTable(
    itemBySolverId: const <String, DecimalId>{},
    bondGroupBySolverId: const <String, DecimalId>{},
    eventBySolverId: const <String, DecimalId>{},
    questBySolverId: const <String, DecimalId>{},
    appleBySolverId: const <String, AppleKind>{},
    templateByChoiceId: const <String, String>{},
  ),
  byproductsByItemId: const <DecimalId, ByproductProjection>{},
  skippedChoices: const <SkippedChoiceDiagnostic>[],
  excludedBonds: const <ExcludedBondDiagnostic>[],
);

PlannerRewardBranchOption _option(
  SolverRequest request, {
  required String branchId,
}) {
  return PlannerRewardBranchOption(
    branch: CompiledRewardBranch(
      branchId: branchId,
      description: branchId,
      tracks: const <SolverTrack>[],
      rewards: const <SolverReward>[],
      immediateShopItems: const <DecimalId, int>{},
      immediateShopApples: const <AppleKind, int>{},
      immediateShopPurchasesByShopId: const <DecimalId, int>{},
      trackIdByItemId: const <DecimalId, String>{},
    ),
    bundle: _bundle(request),
  );
}

RequestContext _context(int id) => RequestContext(
  accountKey: AccountKey('cn:p4303-unified'),
  requestId: id,
  snapshotId: 'snap',
  planId: 'plan',
);

PlanDraftConfig _draft() => PlanDraftConfig(
  budgetUnits: 1,
  maxBudgetUnits: 1,
  budgetStep: 1,
  mode: PlannerPreferenceMode.saveApples,
);
