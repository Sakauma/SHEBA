// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

int _epochUtc(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

/// Synthetic two-region catalog transport. It only serves fixtures; all
/// parsing, classification and event admission go through production code.
final class _EventCatalogTransport implements CatalogTransportPort {
  final _keyMap = <String, String>{
    'servants.json': 'servants',
    'items.json': 'items',
    'events.json': 'events',
    'wiki_events.json': 'wiki.events',
    'wars.json': 'wars',
    'drop_data.json': 'dropData',
  };

  Map<String, String> _shards(Region region) {
    final isCn = region == Region.cn;
    final events = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'name': '阶段主活动',
        'warIds': <Object?>[9101],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
      },
      '8002': <String, Object?>{
        'id': 8002,
        'name': '未来视无统计',
        'warIds': <Object?>[9102],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
      },
      '8003': <String, Object?>{
        'id': 8003,
        'name': '未勾选活动',
        'warIds': <Object?>[9103],
        'startedAt': _epochUtc(2025, 12, 1),
        'endedAt': _epochUtc(2025, 12, 15),
        'shopClosedAt': _epochUtc(2025, 12, 22),
      },
    };
    final wikiEvents = <String, Object?>{
      '8001': <String, Object?>{
        'id': 8001,
        'startTime': <String, Object?>{'cn': _epochUtc(2026, 12, 1)},
        'endTime': <String, Object?>{'cn': _epochUtc(2026, 12, 15)},
        'shopClosedAt': <String, Object?>{'cn': _epochUtc(2026, 12, 22)},
      },
      '8003': <String, Object?>{
        'id': 8003,
        'startTime': <String, Object?>{'cn': _epochUtc(2026, 12, 1)},
        'endTime': <String, Object?>{'cn': _epochUtc(2026, 12, 15)},
        'shopClosedAt': <String, Object?>{'cn': _epochUtc(2026, 12, 22)},
      },
    };
    final wars = <String, Object?>{
      '9101': <String, Object?>{
        'id': 9101,
        'name': '阶段嵌套地图',
        'spots': <Object?>[
          <String, Object?>{
            'id': 42,
            'quests': <Object?>[
              <String, Object?>{
                'id': 910101,
                'warId': 9101,
                'name': isCn ? 'CN 阶段一' : 'JP 阶段一',
                'type': 'free',
                'consume': 40,
                'bond': 1318,
                'phase': 1,
                'enemyVersion': 'v1',
              },
              <String, Object?>{
                'id': 910101,
                'warId': 9101,
                'name': isCn ? 'CN 阶段二' : 'JP 阶段二',
                'type': 'free',
                'consume': 40,
                'bond': 915,
                'phase': 2,
                'enemyVersion': 'v2',
              },
            ],
          },
        ],
      },
      '9102': <String, Object?>{
        'id': 9102,
        'quests': <Object?>[
          <String, Object?>{
            'id': 910201,
            'warId': 9102,
            'name': '未来视关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
      '9103': <String, Object?>{
        'id': 9103,
        'quests': <Object?>[
          <String, Object?>{
            'id': 910301,
            'warId': 9103,
            'name': '未勾选关卡',
            'type': 'free',
            'consume': 40,
            'bond': 100,
          },
        ],
      },
    };
    final freeDrops = <String, Object?>{
      if (isCn)
        '91010101': <String, Object?>{
          'runs': 100,
          'items': <String, Object?>{'6501': 120},
          'groups': <String, Object?>{'6501': 100},
          'sampleRegion': 'CN',
        }
      else ...<String, Object?>{
        '91010101': <String, Object?>{
          'runs': 200,
          'items': <String, Object?>{'6501': 300, '6502': 100},
          'groups': <String, Object?>{'6501': 200, '6502': 100},
          'sampleRegion': 'JP',
        },
        '91010102': <String, Object?>{
          'runs': 300,
          'items': <String, Object?>{'6502': 600},
          'groups': <String, Object?>{'6502': 300},
          'sampleRegion': 'JP',
        },
      },
      '91030101': <String, Object?>{
        'runs': 80,
        'items': <String, Object?>{'6501': 160},
        'groups': <String, Object?>{'6501': 80},
        'sampleRegion': region.code,
      },
    };
    final servants = <Object?>[
      <String, Object?>{
        'id': 100100,
        'collectionNo': 2,
        'name': '合成从者',
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
      },
    ];
    final items = <String, Object?>{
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
      '2': <String, Object?>{'id': 2, 'name': '圣晶石', 'category': 'special'},
    };
    return <String, String>{
      'servants.json': jsonEncode(servants),
      'items.json': jsonEncode(items),
      'events.json': jsonEncode(events),
      'wiki_events.json': jsonEncode(wikiEvents),
      'wars.json': jsonEncode(wars),
      'drop_data.json': jsonEncode(<String, Object?>{'freeDrops': freeDrops}),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final shards = _shards(region);
    final timestamp = region == Region.cn ? 1796001200 : 1796001100;
    final files = <String, Object?>{
      for (final entry in shards.entries)
        entry.key: <String, Object?>{
          'key': _keyMap[entry.key],
          'filename': entry.key,
          'size': utf8.encode(entry.value).length,
          'timestamp': timestamp,
          'hash': crypto.md5.convert(utf8.encode(entry.value)).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': timestamp,
          'dataVersion': region == Region.cn
              ? '2026.p2101.cn'
              : '2025.p2101.jp',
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
  }) async => Uint8List.fromList(utf8.encode(_shards(region)[shard.filename]!));
}

Uint8List _syntheticExportBytes() {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, Object?>{
        'cache': <String, Object?>{
          'serverTime': 1777636800,
          'replaced': <String, Object?>{
            'userGame': <Object?>[
              <String, Object?>{
                'userId': '10001',
                'name': 'SYNTHETIC',
                'lv': '70',
                'qp': '12000',
                'stone': 15,
                'freeStone': '10',
                'chargeStone': '5',
                'mana': '12',
                'rarePri': '1',
                'actMax': '85',
              },
            ],
            'userItem': <Object?>[
              <String, Object?>{'itemId': '6501', 'num': '10'},
              <String, Object?>{'itemId': '6502', 'num': '0'},
            ],
            'userSvt': <Object?>[
              <String, Object?>{
                'id': '50001',
                'svtId': '100100',
                'lv': '90',
                'limitCount': '4',
                'skillLv1': '10',
                'skillLv2': '8',
                'skillLv3': '1',
                'status': '0',
              },
            ],
            'userSvtStorage': <Object?>[],
            'userSvtCollection': <Object?>[
              <String, Object?>{
                'svtId': '100100',
                'status': '2',
                'friendship': '10',
                'friendshipRank': '0',
                'friendshipExceedCount': '0',
              },
            ],
            'userSvtCoin': <Object?>[],
            'userEquip': <Object?>[],
            'userGacha': <Object?>[],
          },
          'updated': <String, Object?>{},
          'deleted': <String, Object?>{},
        },
      }),
    ),
  );
}

void main() {
  test('production controller admits only selected, farmable phase quests with region-owned Chaldea stats and explains exclusions', () async {
    final transport = _EventCatalogTransport();
    final deps = AppDependencies.forTest(catalogTransport: transport);
    addTearDown(deps.dispose);
    final controller = deps.workspaceController;

    controller.selectCatalogRegion(Region.cn);
    expect(await controller.refreshCatalog(), isTrue);
    controller.selectCatalogRegion(Region.jp);
    expect(await controller.refreshCatalog(), isTrue);

    final bytes = _syntheticExportBytes();
    controller.selectCatalogRegion(Region.cn);
    final cnPreview = controller.previewExportBytes(
      bytes: bytes,
      confirmedRegion: Region.cn,
      confirmedChannel: AccountChannel.bilibiliAndroid,
    );
    expect(cnPreview?.isValid, isTrue);
    final cnCommit = controller.commitPendingImport(
      region: Region.cn,
      channel: AccountChannel.bilibiliAndroid,
    );
    expect(cnCommit?.outcome, SyncOutcome.committed);
    final cnKey = controller.activeAccountKey!;

    controller.selectCatalogRegion(Region.jp);
    final jpPreview = controller.previewExportBytes(
      bytes: bytes,
      confirmedRegion: Region.jp,
      confirmedChannel: AccountChannel.jpOfficial,
    );
    expect(jpPreview?.isValid, isTrue);
    final jpCommit = controller.commitPendingImport(
      region: Region.jp,
      channel: AccountChannel.jpOfficial,
    );
    expect(jpCommit?.outcome, SyncOutcome.committed);
    final jpKey = controller.activeAccountKey!;
    expect(jpKey, isNot(cnKey));

    controller.selectAccount(cnKey);
    expect(controller.activeRosterRegion, Region.cn);
    controller.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 10));
    expect(controller.activeEventDropResolution.eligibleQuestProfiles, isEmpty);
    expect(controller.setEventSelected(DecimalId('8002'), true), isFalse);
    expect(
      controller.eventScopeError?.causeCode,
      'event_drops.event_without_stats',
    );
    expect(controller.setEventSelected(DecimalId('8001'), true), isTrue);
    var cnResolution = controller.activeEventDropResolution;
    expect(cnResolution.eligibleQuestProfiles, hasLength(1));
    final cnProfile = cnResolution.eligibleQuestProfiles.single;
    expect(cnProfile.region, Region.cn);
    expect(cnProfile.phase, 1);
    expect(cnProfile.questName, 'CN 阶段一');
    expect(cnProfile.apCost, 40);
    expect(cnProfile.baseBond, 1318);
    expect(cnProfile.dropStatProvenance.runs, 100);
    expect(cnProfile.dropStatProvenance.sampleRegion, Region.cn);
    expect(
      cnProfile.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
      RationalQuantity(6, 5),
    );
    expect(
      cnProfile.effectiveRatesByItem.containsKey(DecimalId('6502')),
      isFalse,
    );
    final cnView = cnResolution.eventViews.singleWhere(
      (v) => v.event.eventId == DecimalId('8001'),
    );
    expect(cnView.quests, hasLength(2));
    expect(
      cnView.quests.singleWhere((q) => q.quest.phase == 2).exclusionReason,
      EventExclusionReason.noValidChaldeaStats,
    );
    expect(
      cnResolution.excludedEvents[DecimalId('8003')],
      EventExclusionReason.notSelected,
    );

    controller.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 18));
    final cnExchangeOnly = controller.activeEventDropResolution;
    expect(cnExchangeOnly.eligibleQuestProfiles, isEmpty);
    final exchangeView = cnExchangeOnly.eventViews.singleWhere(
      (v) => v.event.eventId == DecimalId('8001'),
    );
    expect(exchangeView.isExchangeOnlyAtCheckTime, isTrue);
    expect(
      exchangeView.quests
          .singleWhere((q) => q.quest.phase == 1)
          .exclusionReason,
      EventExclusionReason.outsideFarmingWindow,
    );
    expect(
      cnExchangeOnly.excludedEvents[DecimalId('8001')],
      EventExclusionReason.outsideFarmingWindow,
    );

    controller.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 25));
    final cnExpired = controller.activeEventDropResolution;
    expect(cnExpired.eligibleQuestProfiles, isEmpty);
    expect(
      cnExpired.excludedEvents[DecimalId('8001')],
      EventExclusionReason.outsideFarmingWindow,
    );

    controller.selectAccount(jpKey);
    expect(controller.activeRosterRegion, Region.jp);
    controller.setEventEvaluationTimeUtc(DateTime.utc(2025, 12, 10));
    expect(controller.setEventSelected(DecimalId('8001'), true), isTrue);
    final jpResolution = controller.activeEventDropResolution;
    expect(jpResolution.eligibleQuestProfiles, hasLength(2));
    final jpP1 = jpResolution.eligibleQuestProfiles.singleWhere(
      (p) => p.phase == 1,
    );
    final jpP2 = jpResolution.eligibleQuestProfiles.singleWhere(
      (p) => p.phase == 2,
    );
    expect(jpP1.questName, 'JP 阶段一');
    expect(jpP1.apCost, 40);
    expect(jpP1.baseBond, 1318);
    expect(jpP1.dropStatProvenance.runs, 200);
    expect(jpP1.dropStatProvenance.sampleRegion, Region.jp);
    expect(
      jpP1.effectiveRatesByItem[DecimalId('6501')]!.effectivePerRun,
      RationalQuantity(3, 2),
    );
    expect(
      jpP1.effectiveRatesByItem[DecimalId('6502')]!.effectivePerRun,
      RationalQuantity(1, 2),
    );
    expect(jpP2.questName, 'JP 阶段二');
    expect(jpP2.apCost, 40);
    expect(jpP2.baseBond, 915);
    expect(jpP2.dropStatProvenance.runs, 300);
    expect(jpP2.dropStatProvenance.sampleRegion, Region.jp);
    expect(
      jpP2.effectiveRatesByItem[DecimalId('6502')]!.effectivePerRun,
      RationalQuantity(2, 1),
    );
    expect(jpP2.effectiveRatesByItem.containsKey(DecimalId('6501')), isFalse);

    controller.selectAccount(cnKey);
    expect(controller.activeRosterRegion, Region.cn);
    controller.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 10));
    final cnAgain = controller.activeEventDropResolution;
    expect(cnAgain.eligibleQuestProfiles, hasLength(1));
    expect(cnAgain.eligibleQuestProfiles.single.questName, 'CN 阶段一');
    expect(cnAgain.eligibleQuestProfiles.single.phase, 1);
    expect(cnAgain.eligibleQuestProfiles.single.dropStatProvenance.runs, 100);
  });
}
