// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

Uint8List _utf8Bytes(String text) => Uint8List.fromList(utf8.encode(text));

const CatalogIdSetClassifier _syntheticClassifier = CatalogIdSetClassifier(
  servantIds: <String>{'100100', '504500', '800100'},
  craftEssenceIds: <String>{'9400340'},
  knownItemIds: <String>{'100', '101', '102', '4001', '6501'},
);

void main() {
  group('P1.02 CaptureImportPipeline — Encoding & Normalization Equivalence', () {
    test(
      'synthetic CN fixture produces identical canonical draft across plain JSON, Base64, BOM, URL-encoded Base64, URL-safe Base64, [single] wrapper, and gzip',
      () {
        final plainBytes = File(
          '../../tests/fixtures/account/synthetic_cn_snapshot_plain.json',
        ).readAsBytesSync();
        final b64Bytes = File(
          '../../tests/fixtures/account/synthetic_cn_snapshot_b64.txt',
        ).readAsBytesSync();

        final bomPlainBytes = Uint8List.fromList(<int>[
          0xef,
          0xbb,
          0xbf,
          ...plainBytes,
        ]);
        final plainB64Text = utf8.decode(b64Bytes).trim();
        final urlEncodedB64Bytes = _utf8Bytes(
          Uri.encodeComponent(plainB64Text),
        );
        final urlSafeUnpaddedB64Bytes = _utf8Bytes(
          plainB64Text
              .replaceAll('+', '-')
              .replaceAll('/', '_')
              .replaceAll('=', ''),
        );
        final singleArrayWrappedBytes = _utf8Bytes(
          '[${utf8.decode(plainBytes)}]',
        );
        final gzippedBytes = Uint8List.fromList(gzip.encode(plainBytes));

        final fixedNow = DateTime.utc(2026, 6, 1, 12);
        final ctx = ImportParseContext(
          confirmedRegion: Region.cn,
          confirmedChannel: AccountChannel.bilibiliAndroid,
          dataVersion: '2026.01.01',
          catalogClassifier: _syntheticClassifier,
          importedAtUtc: fixedNow,
        );

        final baseline = CaptureImportPipeline.parseBytes(
          plainBytes,
          context: ctx,
        );
        expect(baseline.isValid, isTrue);
        expect(baseline.requiresIdentityConfirmation, isFalse);

        final baselineFp = baseline.draft.computeBusinessFingerprint();
        for (final entry in <String, Uint8List>{
          'base64_fixture': b64Bytes,
          'bom_plain': bomPlainBytes,
          'url_encoded_b64': urlEncodedB64Bytes,
          'url_safe_unpadded_b64': urlSafeUnpaddedB64Bytes,
          'single_array_wrapped': singleArrayWrappedBytes,
          'gzip_plain': gzippedBytes,
        }.entries) {
          final report = CaptureImportPipeline.parseBytes(
            entry.value,
            context: ctx,
          );
          expect(report.isValid, isTrue, reason: entry.key);
          expect(
            report.draft.computeBusinessFingerprint(),
            equals(baselineFp),
            reason: 'Canonical mismatch for ${entry.key}',
          );
        }

        // Verify explicit field normalization on synthetic_cn_snapshot_plain.json.
        final draft = baseline.draft;
        expect(draft.gameUserId, equals(DecimalId('100001')));
        expect(draft.masterName, equals('SyntheticMaster'));
        expect(draft.masterLv, equals(const DataPresence<int>.present(140)));
        expect(draft.qp, equals(const DataPresence<int>.present(125000000)));
        expect(draft.totalStone, equals(const DataPresence<int>.present(120)));
        expect(draft.freeStone, equals(const DataPresence<int>.present(100)));
        expect(draft.chargeStone, equals(const DataPresence<int>.present(20)));
        expect(draft.stoneConflictDelta, isNull);
        expect(
          draft.totalLoginCount,
          equals(const DataPresence<int>.present(365)),
        );
        expect(
          draft.seqLoginCount,
          equals(const DataPresence<int>.present(14)),
        );

        // Explicit 0 (`itemId: 102, num: 0`) stays DataPresent(0); unknown `7999` preserved!
        final item102 = draft.inventory.firstWhere(
          (e) => e.itemId == DecimalId('102'),
        );
        expect(item102.quantity, equals(const DataPresence<int>.present(0)));
        expect(item102.itemKind, equals(InventoryItemKind.item));

        final item7999 = draft.inventory.firstWhere(
          (e) => e.itemId == DecimalId('7999'),
        );
        expect(item7999.quantity, equals(const DataPresence<int>.present(1)));
        expect(item7999.itemKind, equals(InventoryItemKind.unknown));

        // Multiple copies of servant 100100 + CE in active & storage preserved distinctly.
        expect(draft.ownedCards, hasLength(4));
        expect(
          draft.ownedCards
              .where((c) => c.svtId == DecimalId('100100'))
              .map((c) => c.instanceId.value),
          containsAll(<String>['500001', '500002']),
        );
        expect(
          draft.ownedCards
              .firstWhere((c) => c.instanceId == DecimalId('600002'))
              .inStorage,
          isTrue,
        );
        expect(
          draft.ownedCards
              .firstWhere((c) => c.instanceId == DecimalId('600001'))
              .cardKind,
          equals(OwnedCardKind.craftEssence),
        );

        // Shared bond: 100100 exact; 504500 missing points/exceed -> DataMissing (NOT 0!).
        final bond100100 = draft.bonds.firstWhere(
          (b) => b.svtId == DecimalId('100100'),
        );
        expect(bond100100.points, equals(const DataPresence<int>.present(1095000)));
        expect(bond100100.rank, equals(const DataPresence<int>.present(9)));
        expect(bond100100.exceedCount, equals(const DataPresence<int>.present(1)));
        expect(
          bond100100.unlockedMaxRank,
          equals(const DataPresence<int>.present(11)),
        );
        expect(bond100100.isEligibleForExactBondPlanning, isTrue);

        final bond504500 = draft.bonds.firstWhere(
          (b) => b.svtId == DecimalId('504500'),
        );
        expect(bond504500.points.isMissing, isTrue);
        expect(bond504500.exceedCount.isMissing, isTrue);
        expect(bond504500.unlockedMaxRank.isMissing, isTrue);
        expect(bond504500.rank, equals(const DataPresence<int>.present(6)));
        expect(bond504500.isEligibleForExactBondPlanning, isFalse);
        expect(
          baseline.warnings.any((w) => w.code == 'import.bond_fields_missing'),
          isTrue,
        );

        // Gacha raw counter preserved verbatim.
        expect(draft.gachaRecords, hasLength(1));
        expect(draft.gachaRecords.single.gachaId, equals(DecimalId('90001')));
        expect(draft.gachaRecords.single.num, equals(33));
      },
    );

    test(
      'merges aux tables (grand, append skills, CC, command cards, coins, equips, events), filters withdrawn cards, preserves int64+ appuid, and computes Mash cap',
      () {
        final rawPayload = <String, Object?>{
          'response': <Object?>[
            <String, Object?>{'resCode': '00', 'success': <String, Object?>{}},
          ],
          'cache': <String, Object?>{
            'serverTime': 1767312000,
            'replaced': <String, Object?>{
              'userGame': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'appuid': '18446744073709551617',
                  'rkchannel': 24,
                  'name': 'AuxMaster',
                  'lv': 150,
                  'qp': 5000000,
                  'stone': 125,
                  'freeStone': 100,
                  'chargeStone': 20, // Intentional mismatch -> delta = +5
                  'mana': 400,
                  'rarePri': 0,
                  'usk': 'drop-me',
                  'appname': 'drop-me-too',
                },
              ],
              'userItem': <Object?>[
                // Duplicate currency IDs (QP=1, Stone=2) must NOT be double-counted!
                <String, Object?>{'itemId': 1, 'num': 5000000},
                <String, Object?>{'itemId': 2, 'num': 999},
                <String, Object?>{'itemId': 6501, 'num': 42},
                // Collision regression: real itemId 800001 must NOT collide with equipId 1.
                <String, Object?>{'itemId': 800001, 'num': 7},
              ],
              'userSvtCoin': <Object?>[
                <String, Object?>{'userId': '200001', 'svtId': 100100, 'num': 180},
              ],
              'userEquip': <Object?>[
                <String, Object?>{'userId': '200001', 'equipId': 1, 'lv': 10},
                <String, Object?>{'userId': '200001', 'equipId': 900, 'lv': 10},
              ],
              'userSvt': <Object?>[
                <String, Object?>{
                  'id': '700001',
                  'svtId': 100100,
                  'status': 17, // locked (1) + party (16)
                  'lv': 100,
                  'limitCount': 4,
                  'dispLimitCount': 2,
                  'transformVal': 1,
                  'dispLimitCount2': 3,
                  'skillLv1': 10,
                  'skillLv2': 10,
                  'skillLv3': 10,
                  'treasureDeviceLv1': 3,
                  'exceedCount': 2,
                  'adjustHp': 200,
                  'adjustAtk': 200,
                },
                <String, Object?>{
                  'id': '700002',
                  'svtId': 100100,
                  'status': 5, // withdrawal (4) | lock (1) -> MUST be excluded!
                  'lv': 1,
                  'limitCount': 0,
                },
                <String, Object?>{
                  'id': '700003',
                  'svtId': 800100,
                  'isLock': 1,
                  'status': 0,
                  'lv': 80,
                  'limitCount': 4,
                },
              ],
              'userSvtGrand': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'userSvtId': '700001',
                  'svtId': 100100,
                },
              ],
              'userSvtAppendPassiveSkill': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'svtId': 100100,
                  'unlockNums': <int>[1, 2],
                },
              ],
              'userSvtAppendPassiveSkillLv': <Object?>[
                <String, Object?>{
                  'userSvtId': '700001',
                  'appendPassiveSkillNums': <int>[1, 2],
                  'appendPassiveSkillLvs': <int>[10, 6],
                },
              ],
              'userCommandCode': <Object?>[
                <String, Object?>{'id': '8801', 'commandCodeId': 840010},
              ],
              'userSvtCommandCode': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'svtId': 100100,
                  'userCommandCodeIds': <Object?>['8801', 0, 0, 0, 0],
                },
              ],
              'userSvtCommandCard': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'svtId': 100100,
                  'commandCardParam': <int>[500, 100, 0, 200, 40],
                },
              ],
              'userSvtCollection': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'svtId': 800100,
                  'status': 2,
                  'friendship': 500000,
                  'friendshipRank': 8,
                  'friendshipExceedCount': 3,
                  'costumeIds': <int>[12, -11],
                },
                // CE collection entry must NOT generate a bond row.
                <String, Object?>{
                  'userId': '200001',
                  'svtId': 9400340,
                  'status': 2,
                },
              ],
              'userEvent': <Object?>[
                <String, Object?>{
                  'userId': '200001',
                  'eventId': 80500,
                  'value': 120000,
                  'updatedAt': 1767312000,
                },
              ],
              // Duplicate gachaId rows must deduplicate cleanly without SQLite PK crash.
              'userGacha': <Object?>[
                <String, Object?>{'userId': '200001', 'gachaId': 90001, 'num': 10},
                <String, Object?>{'userId': '200001', 'gachaId': 90001, 'num': 25},
              ],
            },
          },
        };

        final report = CaptureImportPipeline.parseBytes(
          _utf8Bytes(jsonEncode(rawPayload)),
          context: const ImportParseContext(
            catalogClassifier: _syntheticClassifier,
          ),
        );
        expect(report.isValid, isTrue);
        final draft = report.draft;

        expect(draft.inferredRegion, equals(Region.cn));
        expect(draft.inferredChannel, equals(AccountChannel.bilibiliAndroid));
        expect(draft.appUid?.value, equals('18446744073709551617'));
        expect(
          draft.serverAtUtc,
          equals(DateTime.fromMillisecondsSinceEpoch(1767312000 * 1000, isUtc: true)),
        );

        // Stone cross-check preserves original values & records delta = +5.
        expect(draft.totalStone, equals(const DataPresence<int>.present(125)));
        expect(draft.freeStone, equals(const DataPresence<int>.present(100)));
        expect(draft.chargeStone, equals(const DataPresence<int>.present(20)));
        expect(draft.stoneConflictDelta, equals(5));
        expect(
          report.warnings.any((w) => w.code == 'import.stone_sum_mismatch'),
          isTrue,
        );
        expect(
          report.warnings
              .any((w) => w.code == 'import.currency_duplicate_conflict'),
          isTrue,
        );

        // QP (1) and Stone (2) excluded from inventory; item 6501 + coin + equip retained.
        expect(
          draft.inventory.any((e) => e.itemId == DecimalId('1')),
          isFalse,
        );
        expect(
          draft.inventory.any((e) => e.itemId == DecimalId('2')),
          isFalse,
        );
        expect(
          draft.inventory.any((e) => e.itemKind == InventoryItemKind.svtCoin),
          isTrue,
        );
        expect(
          draft.inventory.any((e) => e.itemKind == InventoryItemKind.mysticCode),
          isTrue,
        );
        // Collision regression: itemId 800001 coexists intact alongside equipId 1.
        final item800001 = draft.inventory.firstWhere(
          (e) => e.itemId == DecimalId('800001'),
        );
        expect(item800001.quantity, equals(const DataPresence<int>.present(7)));
        expect(
          draft.inventory.any((e) => e.sourceTable == 'userEquip:1'),
          isTrue,
        );
        // Duplicate gachaId rows deduplicate cleanly & commit to AccountStore with 0 PK errors.
        expect(draft.gachaRecords, hasLength(1));
        expect(draft.gachaRecords.single.num, equals(25));
        final dbCheck = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(dbCheck.close);
        dbCheck.open();
        final storeCheck = AccountStore(dbCheck);
        final accCheck = storeCheck.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: draft.gameUserId,
          alias: 'AuxMaster',
          appUid: draft.appUid,
        );
        final commitCheck = storeCheck.commitSnapshot(
          snapshot: draft.toSnapshotRecord(
            accountKey: accCheck.accountKey,
            snapshotId: 'snap-aux-dedup',
          ),
          requestContext: RequestContext(
            accountKey: accCheck.accountKey,
            requestId: 1,
          ),
        );
        expect(commitCheck.outcome, equals(SyncOutcome.committed));

        // Withdrawn card 700002 excluded; 700001 & 700003 retained with merged fields.
        expect(draft.ownedCards, hasLength(2));
        final card1 = draft.ownedCards.firstWhere(
          (c) => c.instanceId == DecimalId('700001'),
        );
        expect(card1.isLocked, isTrue);
        expect(card1.isGrand, isTrue);
        expect(card1.dispLimitCount, equals(3)); // transformVal == 1 -> dispLimitCount2
        expect(card1.appendUnlockMask, equals(3)); // bits 0 & 1
        expect(card1.appendLvs, equals(const <int>[10, 6, 0, 0, 0]));
        expect(card1.cmdCodes, equals(const <int?>[840010, null, null, null, null]));
        expect(card1.cmdCardStrengthen, equals(const <int>[25, 5, 0, 10, 2]));

        final cardMash = draft.ownedCards.firstWhere(
          (c) => c.instanceId == DecimalId('700003'),
        );
        expect(cardMash.isLocked, isTrue); // CN isLock == 1

        // Mash base cap 5 + exceed 3 = 8; CE 9400340 skipped from bonds.
        expect(draft.bonds, hasLength(1));
        expect(draft.bonds.single.svtId, equals(DecimalId('800100')));
        expect(
          draft.bonds.single.unlockedMaxRank,
          equals(const DataPresence<int>.present(8)),
        );
        expect(draft.bonds.single.unlockedRankSource, equals('mash5+exceed'));
        expect(draft.bonds.single.costumeIds, equals(const <int>[-11, 12]));

        // Event progress preserved.
        expect(draft.eventProgress, hasLength(1));
        expect(draft.eventProgress.single.tableName, equals('userEvent'));
      },
    );

    test('infers JP official region from JP plaintext payload', () {
      final jpPayload = <String, Object?>{
        'cache': <String, Object?>{
          'replaced': <String, Object?>{
            'userGame': <Object?>[
              <String, Object?>{
                'userId': '300001',
                'name': 'JpMaster',
                'lv': 160,
                'stone': 50,
                'freeStone': 50,
                'chargeStone': 0,
                'carryOverActPoint': 10,
              },
            ],
            'userItem': const <Object?>[],
            'userSvt': const <Object?>[],
            'userSvtCollection': const <Object?>[],
          },
        },
      };

      final report = CaptureImportPipeline.parseBytes(
        _utf8Bytes(jsonEncode(jpPayload)),
      );
      expect(report.isValid, isTrue);
      expect(report.draft.inferredRegion, equals(Region.jp));
      expect(report.draft.inferredChannel, equals(AccountChannel.jpOfficial));
      expect(report.requiresIdentityConfirmation, isFalse);
    });
  });

  group('P1.02 Strict Rejections, Resource Limits & Zero DB Writes', () {
    test('rejects credentials payloads and forbidden credential filenames', () {
      // Short 4-char synthetic token (never real credentials).
      final authJson = _utf8Bytes(
        jsonEncode(<String, Object?>{'authkey': 'tok1', 'uid': '100001'}),
      );
      final authFullJson = _utf8Bytes(
        jsonEncode(<String, Object?>{
          'auth': <String, Object?>{'uid': '100001'},
          'request': <String, Object?>{'method': 'POST'},
        }),
      );

      for (final bytes in <Uint8List>[authJson, authFullJson]) {
        expect(
          () => CaptureImportPipeline.parseBytes(bytes),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.credentials_rejected',
            ),
          ),
        );
      }

      // Filename guard blocks auth.json even before reading payload.
      expect(
        () => CaptureImportPipeline.parseBytes(
          _utf8Bytes('{}'),
          context: const ImportParseContext(sourceFileName: 'auth.json'),
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'import.credentials_rejected',
          ),
        ),
      );
    });

    test('rejects Chaldea personal backup files (multi-user & single-user)', () {
      final chaldeaUserData = _utf8Bytes(
        jsonEncode(<String, Object?>{
          'version': 4,
          'curUserKey': 0,
          'users': <Object?>[
            <String, Object?>{'name': 'Local', 'servants': <String, Object?>{}},
          ],
          'itemAbundantValue': <int>[100, 100, 100],
        }),
      );
      final chaldeaSingleUser = _utf8Bytes(
        jsonEncode(<String, Object?>{
          'servants': <String, Object?>{},
          'items': <String, Object?>{},
          'dupServantMapping': <String, Object?>{},
        }),
      );

      for (final bytes in <Uint8List>[chaldeaUserData, chaldeaSingleUser]) {
        expect(
          () => CaptureImportPipeline.parseBytes(bytes),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.chaldea_backup_rejected',
            ),
          ),
        );
      }
    });

    test(
      'rejects delta-only responses, mixed accounts, missing identity, missing tables, negative values, truncation, and resource-limit violations',
      () {
        // 1. Delta-only response (`cache.updated` without `cache.replaced`).
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(
              jsonEncode(<String, Object?>{
                'cache': <String, Object?>{
                  'updated': <String, Object?>{
                    'userItem': <Object?>[
                      <String, Object?>{'itemId': 100, 'num': 1},
                    ],
                  },
                },
              }),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.partial_delta_rejected',
            ),
          ),
        );

        // 2. Mixed accounts inside one file.
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(
              jsonEncode(<String, Object?>{
                'userGame': <Object?>[
                  <String, Object?>{'userId': '100001', 'stone': 10},
                ],
                'userSvtCollection': <Object?>[
                  <String, Object?>{
                    'userId': '100002',
                    'svtId': 100100,
                    'status': 2,
                  },
                ],
              }),
            ),
          ),
          throwsA(
            isA<ShebaError>()
                .having((e) => e.kind, 'kind', ShebaFailureKind.inputConflict)
                .having(
                  (e) => e.causeCode,
                  'causeCode',
                  'import.mixed_accounts_rejected',
                ),
          ),
        );

        // 3. Missing identity (`userGame` omitted).
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(
              jsonEncode(<String, Object?>{
                'userItem': <Object?>[
                  <String, Object?>{'itemId': 100, 'num': 5},
                ],
              }),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.missing_identity',
            ),
          ),
        );

        // 4. All core tables missing.
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(jsonEncode(<String, Object?>{'unrelated': 123})),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.missing_core_tables',
            ),
          ),
        );

        // 5. Negative quantity rejected.
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(
              jsonEncode(<String, Object?>{
                'userGame': <Object?>[
                  <String, Object?>{'userId': '100001', 'stone': -5},
                ],
              }),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.negative_quantity',
            ),
          ),
        );

        // 6. Truncated JSON and truncated Base64.
        expect(
          () => CaptureImportPipeline.parseBytes(_utf8Bytes('{"userGame":[{')),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.malformed_json',
            ),
          ),
        );
        expect(
          () => CaptureImportPipeline.parseBytes(_utf8Bytes('eyJ1c2VyR2FtZSI6')),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.malformed_json',
            ),
          ),
        );

        // 7. Oversized raw bytes, decoded gzip bomb, nesting depth, and row cap.
        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes('{"userGame":[]}'),
            context: const ImportParseContext(
              limits: ImportLimits(maxRawBytes: 8),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.oversized_raw',
            ),
          ),
        );

        final bigPlain = _utf8Bytes('{"pad":"${'a' * 4096}"}');
        final gzBomb = Uint8List.fromList(gzip.encode(bigPlain));
        expect(
          () => CaptureImportPipeline.parseBytes(
            gzBomb,
            context: const ImportParseContext(
              limits: ImportLimits(maxDecodedBytes: 512),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.oversized_decoded',
            ),
          ),
        );

        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes('{"a":{"b":{"c":{"d":1}}}}'),
            context: const ImportParseContext(
              limits: ImportLimits(maxJsonDepth: 3),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.nesting_depth_exceeded',
            ),
          ),
        );

        expect(
          () => CaptureImportPipeline.parseBytes(
            _utf8Bytes(
              jsonEncode(<String, Object?>{
                'userGame': <Object?>[
                  <String, Object?>{'userId': '100001'},
                ],
                'userItem': <Object?>[
                  <String, Object?>{'itemId': 100, 'num': 1},
                  <String, Object?>{'itemId': 101, 'num': 2},
                  <String, Object?>{'itemId': 102, 'num': 3},
                ],
              }),
            ),
            context: const ImportParseContext(
              limits: ImportLimits(maxRecordsPerTable: 2),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'import.table_limit_exceeded',
            ),
          ),
        );
      },
    );

    test(
      'batch file parsing isolates per-file errors and valid draft commits cleanly to AccountStore with zero DB writes for rejected files',
      () {
        final tempDir =
            Directory.systemTemp.createTempSync('sheba_p102_batch_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final validPath = p.join(tempDir.path, 'cn_sample.json');
        File(
          '../../tests/fixtures/account/synthetic_cn_snapshot_plain.json',
        ).copySync(validPath);

        final badPath = p.join(tempDir.path, 'chaldea_export.json');
        File(badPath).writeAsStringSync(
          jsonEncode(<String, Object?>{
            'version': 4,
            'curUserKey': 0,
            'users': const <Object?>[],
          }),
        );

        final batch = CaptureImportPipeline.parseBatchFiles(
          <String>[validPath, badPath],
          context: const ImportParseContext(
            confirmedRegion: Region.cn,
            confirmedChannel: AccountChannel.bilibiliAndroid,
            catalogClassifier: _syntheticClassifier,
          ),
        );
        expect(batch, hasLength(2));
        expect(batch[0].isSuccess, isTrue);
        expect(batch[1].isSuccess, isFalse);
        expect(
          batch[1].error?.causeCode,
          equals('import.chaldea_backup_rejected'),
        );

        // Commit valid draft into AccountStore and verify exact persistence.
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        final draft = batch[0].report!.draft;
        final profile = store.registerAccount(
          region: draft.resolvedRegion!,
          channel: draft.resolvedChannel!,
          gameUserId: draft.gameUserId,
          alias: draft.masterName ?? '合成档案',
          appUid: draft.appUid,
        );
        final snap = draft.toSnapshotRecord(
          accountKey: profile.accountKey,
          snapshotId: 'snap-p102-1',
        );
        final commit = store.commitSnapshot(
          snapshot: snap,
          requestContext: RequestContext(
            accountKey: profile.accountKey,
            requestId: 1,
          ),
        );
        expect(commit.outcome, equals(SyncOutcome.committed));
        final reloaded = store.getSnapshot(
          accountKey: profile.accountKey,
          snapshotId: 'snap-p102-1',
        )!;
        expect(reloaded.totalStone, equals(const DataPresence<int>.present(120)));
        expect(reloaded.ownedCards, hasLength(4));
        expect(reloaded.bonds, hasLength(2));
        expect(
          reloaded.bonds
              .firstWhere((b) => b.svtId == DecimalId('504500'))
              .points
              .isMissing,
          isTrue,
        );
      },
    );
  });
}
