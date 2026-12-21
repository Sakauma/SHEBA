// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:sheba_adapter_chaldea_data/sheba_adapter_chaldea_data.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:test/test.dart';

Uint8List _encode(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

DataCatalog _parseCatalog({
  required Region region,
  String dataVersion = 'synthetic.p2101',
  required Map<String, Object?> wars,
  Map<String, Object?> quests = const {},
  required Map<String, Object?> events,
  Map<String, Object?> wikiEvents = const {},
  required Map<String, Object?> freeDrops,
}) {
  final shardTexts = <String, ({String key, String json})>{
    'servants.json': (
      key: 'servants',
      json: jsonEncode(<String, Object?>{
        '100100': <String, Object?>{
          'id': 100100,
          'collectionNo': 2,
          'name': '合成从者',
          'rarity': 5,
          'cost': 16,
          'regions': <String>['CN', 'JP'],
        },
      }),
    ),
    'items.json': (
      key: 'items',
      json: jsonEncode(<String, Object?>{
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
      }),
    ),
    'events.json': (key: 'events', json: jsonEncode(events)),
    'wiki_events.json': (key: 'wiki.events', json: jsonEncode(wikiEvents)),
    'wars.json': (key: 'wars', json: jsonEncode(wars)),
    'quests.json': (key: 'quests', json: jsonEncode(quests)),
    'drop_data.json': (
      key: 'dropData',
      json: jsonEncode(<String, Object?>{'freeDrops': freeDrops}),
    ),
  };
  final shardBytes = <String, Uint8List>{};
  final files = <String, Object?>{};
  for (final entry in shardTexts.entries) {
    final bytes = Uint8List.fromList(utf8.encode(entry.value.json));
    shardBytes[entry.key] = bytes;
    files[entry.key] = <String, Object?>{
      'key': entry.value.key,
      'filename': entry.key,
      'size': bytes.length,
      'timestamp': 1796000200,
      'hash': crypto.md5.convert(bytes).toString(),
    };
  }
  const parser = ChaldeaCatalogParser();
  final manifest = parser.parseManifest(
    expectedRegion: region,
    rawBytes: _encode(<String, Object?>{
      'timestamp': 1796000200,
      'dataVersion': dataVersion,
      'regions': <String>['CN', 'JP'],
      'files': files,
    }),
  );
  return parser.parseStagedCatalog(
    manifest: manifest,
    metadata: DataCatalogMetadata(
      catalogId: '${region.code}_$dataVersion',
      region: region,
      dataVersion: manifest.dataVersion,
      schemaVersion: manifest.schemaVersion,
      source: manifest.source,
      fetchedAtUtc: manifest.fetchedAtUtc,
      digest: manifest.manifestSha256,
      status: CatalogVersionStatus.active,
      byteSize: 0,
      fileDigests: const {},
    ),
    shardBytesByFilename: shardBytes,
  );
}

void main() {
  group('Chaldea catalog war/map structure and phase-aware drops', () {
    test('parses nested spots, flat war.quests and standalone quests; dedups stable identities while preserving phase/enemyVersion', () {
      final dropBase = <String, Object?>{
        'runs': 100,
        'items': <String, Object?>{'6501': 120},
        'groups': <String, Object?>{'6501': 120},
        'sampleRegion': 'CN',
      };
      final catalog = _parseCatalog(
        region: Region.cn,
        wars: <String, Object?>{
          '9101': <String, Object?>{
            'id': 9101,
            'name': '嵌套与平铺',
            'quests': <Object?>[
              <String, Object?>{
                'id': 910101,
                'warId': 9101,
                'name': 'phase1-flat',
                'type': 'free',
                'consume': 40,
                'bond': 1318,
                'phase': 1,
                'enemyVersion': 'v1',
              },
            ],
            'spots': <Object?>[
              <String, Object?>{
                'id': 42,
                'quests': <Object?>[
                  <String, Object?>{
                    'id': 910101,
                    'warId': 9101,
                    'name': 'phase1-flat',
                    'type': 'free',
                    'consume': 40,
                    'bond': 1318,
                    'phase': 1,
                    'enemyVersion': 'v1',
                  },
                  <String, Object?>{
                    'id': 910101,
                    'warId': 9101,
                    'name': 'phase2-alt',
                    'type': 'free',
                    'consume': 40,
                    'bond': 915,
                    'phase': 2,
                    'enemyVersion': 'v2',
                  },
                  <String, Object?>{
                    'id': 910102,
                    'warId': 9101,
                    'name': 'nested-only',
                    'type': 'free',
                    'consume': 40,
                    'bond': 100,
                  },
                ],
              },
            ],
          },
          '9102': <String, Object?>{
            'id': 9102,
            'quests': <Object?>[
              <String, Object?>{
                'id': 920201,
                'warId': 9102,
                'name': 'old-flat',
                'type': 'free',
                'consume': 30,
              },
            ],
          },
          '9104': <String, Object?>{
            'id': 9104,
            'spots': <Object?>[
              <String, Object?>{
                'id': 99,
                'quests': <Object?>[
                  <String, Object?>{
                    'id': 940101,
                    'warId': 9104,
                    'name': 'nested-single',
                    'type': 'free',
                    'consume': 21,
                  },
                ],
              },
            ],
          },
        },
        quests: <String, Object?>{
          '920201': <String, Object?>{
            'id': 920201,
            'warId': 9102,
            'name': 'canonical-standalone',
            'type': 'free',
            'consume': 40,
          },
        },
        events: const <String, Object?>{},
        freeDrops: <String, Object?>{
          '91010101': dropBase,
          '91010102': <String, Object?>{
            'runs': 200,
            'items': <String, Object?>{'6502': 400},
            'groups': <String, Object?>{'6502': 200},
            'sampleRegion': 'JP',
          },
          '91010201': <String, Object?>{
            'runs': 50,
            'items': <String, Object?>{'6501': 50},
            'groups': <String, Object?>{'6501': 50},
          },
          '92020101': <String, Object?>{
            'runs': 75,
            'items': <String, Object?>{'6501': 75},
            'groups': <String, Object?>{'6501': 75},
          },
          '94010101': <String, Object?>{
            'runs': 60,
            'items': <String, Object?>{'6501': 60},
            'groups': <String, Object?>{'6501': 60},
          },
          '91010199': <String, Object?>{
            'runs': 999,
            'items': <String, Object?>{'6501': 999},
            'groups': <String, Object?>{'6501': 999},
          },
        },
      );

      expect(catalog.questVariants, hasLength(5));
      expect(catalog.questsForWar(DecimalId('9101')), hasLength(3));
      expect(catalog.questsForWar(DecimalId('9104')), hasLength(1));
      final p1 = catalog.findQuestVariant(
        questId: DecimalId('910101'),
        phase: 1,
        enemyVersion: 'v1',
      )!;
      final p2 = catalog.findQuestVariant(
        questId: DecimalId('910101'),
        phase: 2,
        enemyVersion: 'v2',
      )!;
      expect(p1.name, 'phase1-flat');
      expect(p1.baseBond, 1318);
      expect(p2.name, 'phase2-alt');
      expect(p2.baseBond, 915);
      expect(p1.variantKey, isNot(p2.variantKey));

      final conflict = catalog.findQuestVariant(
        questId: DecimalId('920201'),
        phase: 1,
        enemyVersion: 'default',
      )!;
      expect(conflict.name, 'canonical-standalone');
      expect(conflict.apCost, 40);
      expect(
        catalog.questResolutionNotes.any(
          (note) =>
              note.contains('quest_variant_conflict 920201#p1#default') &&
              note.contains('kept quests over war.quests'),
        ),
        isTrue,
      );
      expect(
        catalog.questResolutionNotes.any(
          (note) => note.contains('quest_variants_preserved 910101'),
        ),
        isTrue,
      );

      final stat1 = catalog.dropStatForQuest(p1)!;
      final stat2 = catalog.dropStatForQuest(p2)!;
      expect(stat1.runs, 100);
      expect(stat1.phase, 1);
      expect(stat1.items[DecimalId('6501')], 120);
      expect(stat1.items.containsKey(DecimalId('6502')), isFalse);
      expect(stat2.runs, 200);
      expect(stat2.phase, 2);
      expect(stat2.items[DecimalId('6502')], 400);
      expect(stat2.items.containsKey(DecimalId('6501')), isFalse);
      expect(
        catalog.eventFreeDropsByQuestId.containsKey(DecimalId('910101')),
        isFalse,
      );
      expect(catalog.eventFreeDropsByQuestId[DecimalId('910102')]!.runs, 50);
      expect(catalog.eventFreeDropsByQuestId[DecimalId('940101')]!.runs, 60);
      expect(
        catalog.questResolutionNotes.any(
          (note) => note.contains('drop_data_phase_unmatched 91010199'),
        ),
        isTrue,
      );
    });

    test(
      'keeps CN and JP windows and phase stats isolated for identical IDs',
      () {
        int epochUtc(int y, int m, int d) =>
            DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

        final events = <String, Object?>{
          '8001': <String, Object?>{
            'id': 8001,
            'name': '跨服同号活动',
            'warIds': <Object?>[9101],
            'startedAt': epochUtc(2025, 12, 1),
            'endedAt': epochUtc(2025, 12, 15),
            'shopClosedAt': epochUtc(2025, 12, 22),
          },
        };
        final wars = <String, Object?>{
          '9101': <String, Object?>{
            'id': 9101,
            'quests': <Object?>[
              <String, Object?>{
                'id': 910101,
                'warId': 9101,
                'name': '同号关卡',
                'type': 'free',
                'consume': 40,
                'bond': 1318,
              },
            ],
          },
        };
        final cnCatalog = _parseCatalog(
          region: Region.cn,
          dataVersion: 'cn.p2101',
          wars: wars,
          events: events,
          wikiEvents: <String, Object?>{
            '8001': <String, Object?>{
              'id': 8001,
              'startTime': <String, Object?>{'cn': epochUtc(2026, 12, 1)},
              'endTime': <String, Object?>{'cn': epochUtc(2026, 12, 15)},
              'shopClosedAt': <String, Object?>{'cn': epochUtc(2026, 12, 22)},
            },
          },
          freeDrops: <String, Object?>{
            '91010101': <String, Object?>{
              'runs': 100,
              'items': <String, Object?>{'6501': 120},
              'groups': <String, Object?>{'6501': 120},
              'sampleRegion': 'CN',
            },
          },
        );
        final jpCatalog = _parseCatalog(
          region: Region.jp,
          dataVersion: 'jp.p2101',
          wars: wars,
          events: events,
          freeDrops: <String, Object?>{
            '91010101': <String, Object?>{
              'runs': 250,
              'items': <String, Object?>{'6502': 500},
              'groups': <String, Object?>{'6502': 250},
              'sampleRegion': 'JP',
            },
          },
        );

        expect(cnCatalog.region, Region.cn);
        expect(jpCatalog.region, Region.jp);
        expect(cnCatalog.dataVersion, 'cn.p2101');
        expect(jpCatalog.dataVersion, 'jp.p2101');
        expect(
          cnCatalog
              .findEvent(DecimalId('8001'))!
              .windowFor(Region.cn)!
              .evidenceKind,
          TimeEvidenceKind.confirmed,
        );
        expect(
          jpCatalog
              .findEvent(DecimalId('8001'))!
              .windowFor(Region.cn)!
              .evidenceKind,
          TimeEvidenceKind.estimatedFromJp,
        );
        expect(
          jpCatalog
              .findEvent(DecimalId('8001'))!
              .windowFor(Region.jp)!
              .farmingStartUtc,
          DateTime.utc(2025, 12, 1),
        );
        final cnQuest = cnCatalog.findQuestVariant(
          questId: DecimalId('910101'),
        )!;
        final jpQuest = jpCatalog.findQuestVariant(
          questId: DecimalId('910101'),
        )!;
        final cnDrop = cnCatalog.dropStatForQuest(cnQuest)!;
        final jpDrop = jpCatalog.dropStatForQuest(jpQuest)!;
        expect(cnDrop.runs, 100);
        expect(cnDrop.sampleRegion, Region.cn);
        expect(cnDrop.items[DecimalId('6501')], 120);
        expect(jpDrop.runs, 250);
        expect(jpDrop.sampleRegion, Region.jp);
        expect(jpDrop.items[DecimalId('6502')], 500);
      },
    );
  });
}
