// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epochUtc(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

List<int> _curve15() => const <int>[
  1000,
  2500,
  5000,
  8000,
  12000,
  25000,
  45000,
  70000,
  100000,
  140000,
  240000,
  360000,
  500000,
  660000,
  850000,
];

/// Synthetic P1–P3 catalog used only as transport fixture. Parsing, account
/// projection, bond candidates, demand reconciliation, reward compilation and
/// planner request assembly all run through production code.
final class _PlannerAssemblyCatalogTransport implements CatalogTransportPort {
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
      '8001': <String, Object?>{
        'id': 8001,
        'name': '主活动',
        'warIds': <Object?>[9101],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
        'pointRewards': <Object?>[
          <String, Object?>{
            'pointItemId': 94002,
            'threshold': 1000,
            'rewardItems': <String, Object?>{'6501': 5},
          },
        ],
      },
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
      '8003': <String, Object?>{
        'id': 8003,
        'name': '无统计活动',
        'warIds': <Object?>[9103],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
      },
    };
    final wars = <String, Object?>{
      '9101': <String, Object?>{
        'id': 9101,
        'quests': <Object?>[
          <String, Object?>{
            'id': 910101,
            'warId': 9101,
            'name': '主活动 90++',
            'type': 'free',
            'consume': 40,
            'bond': 1318,
          },
        ],
      },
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
      '9103': <String, Object?>{
        'id': 9103,
        'quests': <Object?>[
          <String, Object?>{
            'id': 930301,
            'warId': 9103,
            'name': '无统计关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
    };
    final freeDrops = <String, Object?>{
      '91010101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 120, '94002': 10000},
        'groups': <String, Object?>{'6501': 120},
        'sampleRegion': 'JP',
      },
      '92020101': <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'94002': 5000},
        'groups': <String, Object?>{},
        'sampleRegion': 'JP',
      },
    };
    return <String, String>{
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
        '6501': <String, Object?>{
          'id': 6501,
          'name': '素材甲',
          'category': 'material',
        },
        '6502': <String, Object?>{
          'id': 6502,
          'name': '素材乙',
          'category': 'material',
        },
        '6503': <String, Object?>{
          'id': 6503,
          'name': '素材丙',
          'category': 'material',
        },
        '94002': <String, Object?>{
          'id': 94002,
          'name': '活动积分',
          'category': 'eventPoint',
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
        for (final id in <String>['8001', '8002', '8003'])
          id: <String, Object?>{
            'id': int.parse(id),
            'startTime': <String, Object?>{'cn': _epochUtc(2026, 12, 1)},
            'endTime': <String, Object?>{'cn': _epochUtc(2026, 12, 15)},
            'shopClosedAt': <String, Object?>{'cn': _epochUtc(2026, 12, 22)},
          },
      }),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode(<String, Object?>{'freeDrops': freeDrops}),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards();
    final keyMap = <String, String>{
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
          'dataVersion': '2026.p4101.cn',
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
  }) async => Uint8List.fromList(utf8.encode(_shards()[shard.filename]!));
}

final class _BootEnv {
  _BootEnv(this.tempDir, this.deps, this.controller, this.accountKey);
  final Directory tempDir;
  final AppDependencies deps;
  final WorkspaceController controller;
  final AccountKey accountKey;
}

Future<_BootEnv> _bootShopEnv(WidgetTester tester, {int coins = 16}) async {
  final tempDir = Directory.systemTemp.createTempSync('sheba_p4205_');
  addTearDown(() => tempDir.deleteSync(recursive: true));
  final deps = AppDependencies.createPortable(
    databasePath: '${tempDir.path}/userdata/sheba.db',
    catalogTransport: _PlannerAssemblyCatalogTransport(),
  );
  addTearDown(deps.dispose);
  final controller = deps.workspaceController;
  final account = controller.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: '52051',
    alias: 'P4.205 商店重排号',
  )!;
  final key = account.accountKey;
  await tester.runAsync(() async {
    expect(await controller.refreshCatalog(), isTrue);
    final now = DateTime.utc(2026, 12, 5);
    deps.accountStore!.commitSnapshot(
      snapshot: AccountSnapshotRecord(
        snapshotId: 'snap-p4205-$coins',
        accountKey: key,
        serverAtUtc: now,
        importedAtUtc: now,
        sourceKind: SnapshotSourceKind.syntheticFixture,
        sourceVersion: 'p4.205',
        dataVersion: '2026.p4101.cn',
        completeness: SnapshotCompleteness.complete,
        actMax: const DataPresence<int>.present(0),
        inventory: <SnapshotInventoryEntry>[
          for (final entry in <String, int>{
            '6501': 0,
            '6502': 0,
            '6503': 0,
            '94002': coins,
            '100': 0,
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
          for (final id in <String>['701', '702', '704', '705', '706'])
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('50$id'),
              cardKind: OwnedCardKind.servant,
              svtId: DecimalId(id),
              limitCount: 4,
            ),
          SnapshotOwnedCardEntry(
            instanceId: DecimalId('59001'),
            cardKind: OwnedCardKind.craftEssence,
            svtId: DecimalId('9403560'),
            limitCount: 4,
          ),
        ],
        bonds: <SnapshotBondEntry>[
          for (final id in <String>['701', '702', '704', '705', '706'])
            SnapshotBondEntry(
              bondGroupId: DecimalId(id),
              svtId: DecimalId(id),
              status: 2,
              points: const DataPresence<int>.present(10000),
              rank: const DataPresence<int>.present(4),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
        ],
      ),
      requestContext: RequestContext(accountKey: key, requestId: 1),
    );
    controller.refreshAccounts();
    controller.selectAccount(key);
    controller.setEventEvaluationTimeUtc(now);
    expect(controller.setEventSelected(DecimalId('8002'), true), isTrue);
    expect(
      controller.upsertManualDemandLine(
        itemId: DecimalId('6502'),
        requested: 1,
        hard: true,
      ),
      isTrue,
    );
    expect(
      controller.upsertManualDemandLine(
        itemId: DecimalId('6503'),
        requested: 1,
        hard: true,
      ),
      isTrue,
    );
    controller.updateBondTemplateSlot(
      0,
      TeamSlotSpec(
        slotIndex: 0,
        role: SlotRole.fixedOwned,
        lockServant: true,
        servantId: DecimalId('701'),
      ),
    );
    controller.updateBondTemplateSlot(
      5,
      TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
    );
    controller.createBlankPlanDraft();
    await controller.updateActivePlanDraft(
      (d) => d.copyWith(budgetUnits: 2, maxBudgetUnits: 4, budgetStep: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });
  return _BootEnv(tempDir, deps, controller, key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.205 R5 same input replans twice rebuild all shop branches and keep mixed immediate purchase',
    (tester) async {
      final env = await _bootShopEnv(tester);
      final ctrl = env.controller;
      await tester.runAsync(() async {
        final initialProblem = ctrl.plannerProblemForAccount(env.accountKey)!;
        expect(initialProblem.rewardBranches.length, greaterThan(1));
        final firstBranch = initialProblem.rewardBranches.first.branch.branchId;
        final initialEval = ctrl.activeTab!.evaluation!;
        expect(initialEval.status, WorkspaceJobStatus.provenOptimal);
        expect(initialEval.solverPayload!.immediateShopItems, <String, int>{
          '6502': 1,
          '6503': 1,
        });
        expect(initialEval.solverPayload!.replayViolations, isEmpty);

        for (var round = 1; round <= 2; round++) {
          final compiled = await ctrl.replanActiveTabFromLatestSnapshot();
          expect(compiled, isNotNull);
          final problem = ctrl.plannerProblemForAccount(env.accountKey)!;
          expect(
            problem.rewardBranches.length,
            greaterThan(1),
            reason: 'round $round must rebuild all reward branches',
          );
          final eval = ctrl.activeTab!.evaluation!;
          final payload = eval.solverPayload!;
          expect(eval.status, WorkspaceJobStatus.provenOptimal);
          expect(payload.hasPlan, isTrue);
          expect(payload.rewardBranchId, isNotNull);
          expect(payload.rewardBranchId, isNot(firstBranch));
          expect(
            payload.rewardBranchesEvaluated,
            problem.rewardBranches.length,
          );
          expect(payload.rewardBranchWasTruncated, isFalse);
          expect(payload.replayViolations, isEmpty);
          expect(payload.canAdopt, isTrue);
          expect(payload.immediateShopItems, <String, int>{
            '6502': 1,
            '6503': 1,
          });
          expect(
            eval.targets.singleWhere((t) => t.itemId == '6502').projectedGain,
            1,
          );
          expect(
            eval.targets.singleWhere((t) => t.itemId == '6503').projectedGain,
            1,
          );
          expect(ctrl.adoptActivePlan(), isTrue);
          // ignore: avoid_print
          print(
            'AUDIT R5 round=$round branches=${problem.rewardBranches.length} '
            'evaluated=${payload.rewardBranchesEvaluated} '
            'selected=${payload.rewardBranchId} first=$firstBranch '
            'immediate=${payload.immediateShopItems} '
            'status=${eval.status.name} replay=${payload.replayViolations}',
          );
        }
      });
    },
  );

  testWidgets(
    'P4.205 10-coin balance, purchased limits and duplicate claimed ordinals replan without overspend or branch loss',
    (tester) async {
      final env = await _bootShopEnv(tester, coins: 10);
      final ctrl = env.controller;
      await tester.runAsync(() async {
        final problem = ctrl.plannerProblemForAccount(env.accountKey)!;
        expect(problem.rewardBranches.length, greaterThan(1));
        for (final option in problem.rewardBranches) {
          final bought = option.branch.immediateShopPurchasesByShopId.values
              .fold<int>(0, (a, b) => a + b);
          expect(bought * 8, lessThanOrEqualTo(10));
        }
        final eval = ctrl.activeTab!.evaluation!;
        final payload = eval.solverPayload!;
        expect(payload.hasPlan, isTrue);
        expect(payload.replayViolations, isEmpty);
        expect(payload.canAdopt, isTrue);
        expect(
          payload.immediateShopItems.values.fold<int>(0, (a, b) => a + b),
          lessThanOrEqualTo(1),
        );

        // Confirmed purchases reduce each shop's remaining limit.
        final eventId = DecimalId('8002');
        final cfg = ctrl.activeEventScopeState.rewardConfigFor(eventId);
        expect(
          ctrl.updateEventRewardConfig(
            eventId: eventId,
            config: cfg.copyWith(
              startingShopPurchasedCounts: <DecimalId, int>{
                DecimalId('8601'): 1,
                DecimalId('8602'): 1,
              },
            ),
          ),
          isTrue,
        );
        final purchasedPlan = await ctrl.replanActiveTabFromLatestSnapshot();
        expect(purchasedPlan, isNotNull);
        final problemPurchased = ctrl.plannerProblemForAccount(env.accountKey)!;
        expect(problemPurchased.rewardBranches, isNotEmpty);
        for (final option in problemPurchased.rewardBranches) {
          expect(
            option.branch.immediateShopPurchasesByShopId[DecimalId('8601')] ??
                0,
            lessThanOrEqualTo(1),
          );
          expect(
            option.branch.immediateShopPurchasesByShopId[DecimalId('8602')] ??
                0,
            lessThanOrEqualTo(1),
          );
        }
        expect(ctrl.activeTab!.evaluation!.solverPayload!.hasPlan, isTrue);
        expect(
          ctrl.activeTab!.evaluation!.solverPayload!.replayViolations,
          isEmpty,
        );

        // Same claimed shop ordinal presented twice (and by the ledger): it is
        // never claimed again and branches are not dropped to zero.
        final claimed = <String>{'cn/8002/shop/8601/1'};
        for (var i = 0; i < 2; i++) {
          final result = await ctrl.replanActiveTabFromLatestSnapshot(
            claimedRewardIds: claimed,
          );
          expect(result, isNotNull);
          final replanned = ctrl.plannerProblemForAccount(env.accountKey)!;
          expect(replanned.rewardBranches, isNotEmpty);
          final p = ctrl.activeTab!.evaluation!.solverPayload!;
          expect(p.hasPlan, isTrue);
          expect(p.replayViolations, isEmpty);
          expect(p.canAdopt, isTrue);
          expect(ctrl.activeTab!.jobStatus, isNot(WorkspaceJobStatus.conflict));
        }
        // Latest snapshot fact: one purchase consumed 8 of 10 coins -> only 2
        // remain; replan must not reuse old 10-coin branch cashflows.
        final consumed = await ctrl.replanActiveTabFromLatestSnapshot(
          snapshotStockOverride: <String, int>{'94002': 2},
        );
        expect(consumed, isNotNull);
        final consumedProblem = ctrl.plannerProblemForAccount(env.accountKey)!;
        expect(consumedProblem.rewardBranches, isNotEmpty);
        for (final option in consumedProblem.rewardBranches) {
          final bought = option.branch.immediateShopPurchasesByShopId.values
              .fold<int>(0, (a, b) => a + b);
          expect(bought * 8, lessThanOrEqualTo(2));
        }
        final consumedEval = ctrl.activeTab!.evaluation!;
        expect(consumedEval.solverPayload!.hasPlan, isTrue);
        expect(consumedEval.solverPayload!.replayViolations, isEmpty);
        expect(consumedEval.solverPayload!.canAdopt, isTrue);
        expect(consumedEval.status, isNot(WorkspaceJobStatus.conflict));
      });
    },
  );
}
