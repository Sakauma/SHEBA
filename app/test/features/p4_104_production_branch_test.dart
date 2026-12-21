// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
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


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'synthetic account + raw activity catalog through production planner changes infeasible first shop branch into mixed immediate purchase plan',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sheba_p4104_');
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
        rawGameUserId: '31044',
        alias: 'P4.104 商店分支号',
      )!;
      await tester.runAsync(() async {
        expect(await controller.refreshCatalog(), isTrue);
        final now = DateTime.utc(2026, 12, 5);
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-p4104',
            accountKey: account.accountKey,
            serverAtUtc: now,
            importedAtUtc: now,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p4.104',
            dataVersion: '2026.p4101.cn',
            completeness: SnapshotCompleteness.complete,
            actMax: const DataPresence<int>.present(0),
            inventory: <SnapshotInventoryEntry>[
              for (final entry in <String, int>{
                '6501': 0,
                '6502': 0,
                '6503': 0,
                '94002': 16,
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
          requestContext: RequestContext(
            accountKey: account.accountKey,
            requestId: 1,
          ),
        );
        controller.refreshAccounts();
        controller.selectAccount(account.accountKey);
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
        final problem = controller.plannerProblemForAccount(account.accountKey)!;
        expect(problem.rewardBranches.length, greaterThan(1));
        final first = problem.rewardBranches.first;
        expect(first.branch.immediateShopPurchasesByShopId, isEmpty);
        expect(
          first.bundle.request.targets.any((t) => t.id == '6503'),
          isTrue,
        );
        final evaluation = controller.activeTab!.evaluation!;
        final payload = evaluation.solverPayload!;
        expect(evaluation.status, WorkspaceJobStatus.provenOptimal);
        expect(payload.hasPlan, isTrue);
        expect(payload.rewardBranchId, isNotNull);
        expect(payload.rewardBranchId, isNot(first.branch.branchId));
        expect(payload.rewardBranchesEvaluated, problem.rewardBranches.length);
        expect(payload.rewardBranchWasTruncated, isFalse);
        expect(payload.replayViolations, isEmpty);
        expect(payload.immediateShopItems, <String, int>{
          '6502': 1,
          '6503': 1,
        });
        expect(
          evaluation.targets
              .singleWhere((t) => t.itemId == '6502')
              .projectedGain,
          1,
        );
        expect(
          evaluation.targets
              .singleWhere((t) => t.itemId == '6503')
              .projectedGain,
          1,
        );
        // ignore: avoid_print
        print(
          'P4.104 production branches=${problem.rewardBranches.length} '
          'evaluated=${payload.rewardBranchesEvaluated} '
          'selected=${payload.rewardBranchId} first=${first.branch.branchId} '
          'status=${evaluation.status.name} runs=${payload.stepBreakdowns.fold<int>(0, (a, b) => a + b.runs)} '
          'immediateItems=${payload.immediateShopItems} '
          'projected=${evaluation.targets.map((t) => '${t.itemId}:${t.projectedGain}').toList()} '
          'replayViolations=${payload.replayViolations}',
        );
      });
    },
  );
}
