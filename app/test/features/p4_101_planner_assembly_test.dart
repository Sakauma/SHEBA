// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';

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
        'items': <String, Object?>{'6502': 200, '94002': 5000},
        'groups': <String, Object?>{'6502': 200},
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
  test('first production planner request binds account facts, selected events, manual demand, approved template candidates and rewards; state/template changes refresh it', () async {
    final tempDir = Directory.systemTemp.createTempSync('sheba_p4101_');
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
      rawGameUserId: '30001',
      alias: '规划组装号',
    )!;
    expect(await controller.refreshCatalog(), isTrue);
    final now = DateTime.utc(2026, 12, 5);
    deps.accountStore!.commitSnapshot(
      snapshot: AccountSnapshotRecord(
        snapshotId: 'snap-p4101',
        accountKey: account.accountKey,
        serverAtUtc: now,
        importedAtUtc: now,
        sourceKind: SnapshotSourceKind.syntheticFixture,
        sourceVersion: 'p4.101',
        dataVersion: '2026.p4101.cn',
        completeness: SnapshotCompleteness.complete,
        actMax: const DataPresence<int>.present(140),
        inventory: <SnapshotInventoryEntry>[
          for (final entry in <String, int>{
            '6501': 80,
            '6502': 0,
            '94002': 0,
            '100': 2,
            '101': 1,
            '102': 0,
            '104': 1,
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
    expect(controller.setEventSelected(DecimalId('8001'), true), isTrue);
    expect(controller.setEventSelected(DecimalId('8003'), true), isFalse);
    expect(
      controller.upsertManualDemandLine(
        itemId: DecimalId('6501'),
        requested: 100,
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

    final draft = controller.activeTab!.planDraft!;
    expect(draft.events.map((e) => e.eventId), contains('8001'));
    expect(draft.targets.single.itemId, '6501');
    expect(draft.targets.single.requested, 100);
    final problem = controller.plannerProblemForAccount(account.accountKey)!;
    final assembly = controller.plannerAssemblyForAccount(account.accountKey)!;
    expect(problem.request.selectedEvents, <String>['8001']);
    expect(problem.request.targets.single.id, '6501');
    expect(
      problem.request.targets.single.need,
      100 * problem.scaleForItem('6501'),
    );
    expect(assembly.eligibleQuestCount, 1);
    expect(assembly.windowCount, 1);
    expect(assembly.templateId, 'tpl_primary');
    expect(assembly.templateApproved, isTrue);
    expect(assembly.generatedSegmentCount, greaterThanOrEqualTo(4));
    expect(assembly.choiceCount, assembly.generatedSegmentCount);
    expect(problem.request.choices, hasLength(assembly.choiceCount));
    final choice = problem.request.choices.first;
    expect(choice.event, '8001');
    expect(choice.quest, '910101');
    expect(choice.approved, isTrue);
    expect(choice.source, 'chaldea');
    expect(choice.samples, 100);
    expect(choice.ap, 40);
    expect(choice.team, contains('tpl_primary@'));
    expect(choice.setup, isNotEmpty);
    expect(choice.tracks, isNotEmpty);
    expect(problem.request.tracks, isNotEmpty);
    expect(problem.request.rewards, isNotEmpty);
    expect(problem.request.apples, hasLength(4));
    expect(
      problem.request.apples
          .singleWhere((a) => a.id == AppleKind.golden.code)
          .stock,
      2,
    );
    expect(problem.windowDateUtcById.values.single, DateTime.utc(2026, 12, 1));
    expect(problem.request.windows.single.maxRuns, greaterThan(0));
    expect(problem.request.windows.single.ap, 40);
    expect(
      assembly.issues.any((i) => i.code == 'current_ap_missing'),
      isFalse,
    );
    // ignore: avoid_print
    print(
      'P4.101 firstRequest quest=${choice.quest} team=${choice.team} '
      'templateApproved=${assembly.templateApproved} '
      'legalSegments=${assembly.generatedSegmentCount} '
      'choices=${assembly.choiceCount} '
      'issues=${assembly.issues.map((i) => i.code).toList()}',
    );

    // Hand-entered 100 means +100, independent of the existing stock 80.
    final oldHash = controller.activeTab!.evaluation?.stamp.inputHash;
    expect(
      controller.editDemandLine(itemId: DecimalId('6501'), requested: 15),
      isTrue,
    );
    final refreshed = controller.plannerProblemForAccount(account.accountKey)!;
    expect(
      refreshed.request.targets.single.need,
      15 * refreshed.scaleForItem('6501'),
    );
    expect(controller.activeTab!.planDraft!.targets.single.requested, 15);
    expect(
      refreshed.request.toCanonicalJson(),
      isNot(problem.request.toCanonicalJson()),
    );
    expect(oldHash, isNotNull);

    // Switching event updates the actual solver request, not only the list.
    expect(controller.setEventSelected(DecimalId('8001'), false), isTrue);
    expect(controller.setEventSelected(DecimalId('8002'), true), isTrue);
    final switched = controller.plannerProblemForAccount(account.accountKey)!;
    expect(switched.request.selectedEvents, <String>['8002']);
    expect(switched.request.choices.every((c) => c.event == '8002'), isTrue);
    expect(switched.request.choices.first.quest, '920201');

    // Withdrawing user approval blocks every template candidate honestly.
    controller.setBondTemplateApproved(false);
    final unapproved = controller.plannerProblemForAccount(account.accountKey)!;
    expect(unapproved.request.choices, isEmpty);
    expect(
      controller
          .plannerAssemblyForAccount(account.accountKey)!
          .issues
          .any((i) => i.code == 'template_not_approved'),
      isTrue,
    );
    controller.setBondTemplateApproved(true);
    expect(
      controller.plannerProblemForAccount(account.accountKey)!.request.choices,
      isNotEmpty,
    );
  });
}
