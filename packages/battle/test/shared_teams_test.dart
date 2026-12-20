// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  const BattleShareParser parser = BattleShareParser();

  final Map<String, Object?> sampleTeamJson = <String, Object?>{
    'schemaVersion': 1,
    'appBuild': 451,
    'name': '三面蓝卡周回样本',
    'server': 'CN',
    'questId': 91001,
    'phase': 1,
    'tags': <String>['3T', '换人'],
    'extraCustomField': <String, Object?>{'origin': 'local-test'},
    // Deliberately use upstream `team` key instead of `formation`.
    'team': <String, Object?>{
      'mysticCode': <String, Object?>{'mysticCodeId': 500101, 'level': 10},
      'onFieldSvts': <Object?>[
        <String, Object?>{
          'svtId': 100101,
          'lv': 90,
          'tdLv': 2,
          'skillLvs': <int>[10, 10, 10],
          'equip1': <String, Object?>{'id': 400101, 'lv': 100},
          'supportType': 'none',
        },
        <String, Object?>{
          'svtId': 100201,
          'lv': 90,
          'tdLv': 1,
          'skillLvs': <int>[10, 10, 10],
          'supportType': 'none',
        },
        <String, Object?>{
          'svtId': 100301,
          'lv': 90,
          'tdLv': 1,
          'skillLvs': <int>[10, 10, 10],
          'supportType': 'friend',
        },
      ],
      'backupSvts': <Object?>[
        <String, Object?>{
          'svtId': 100401,
          'lv': 90,
          'tdLv': 1,
          'skillLvs': <int>[10, 10, 10],
          'supportType': 'none',
        },
      ],
    },
    'actions': <Object?>[
      <String, Object?>{
        'type': 'skill',
        'svt': 0,
        'skill': 0,
        'options': <String, Object?>{'playerTarget': 0, 'enemyTarget': 0},
      },
      <String, Object?>{
        'type': 'skill',
        'svt': null,
        'skill': 2,
        'options': <String, Object?>{'playerTarget': 0, 'enemyTarget': 0},
      },
      <String, Object?>{
        'type': 'attack',
        'attacks': <Object?>[
          <String, Object?>{
            'svt': 0,
            'card': null,
            'isTD': true,
            'critical': false,
            'cardType': 'arts',
          },
        ],
        'options': <String, Object?>{'playerTarget': 0, 'enemyTarget': 0},
      },
    ],
    'delegate': <String, Object?>{
      'replaceMemberIndexes': <Object?>[
        <int>[1, 0],
      ],
    },
  };

  test(
    'JSON, long URL, G-prefix, and legacy H4s decode to identical fingerprint, formation, actions, and extra keys',
    () {
      final String rawJson = jsonEncode(sampleTeamJson);
      final String gToken =
          BattleShareParser.encodeCompressedShare(rawJson, gPrefix: true);
      final String h4sToken =
          BattleShareParser.encodeCompressedShare(rawJson, gPrefix: false);
      final String longUrl =
          'https://chaldea.center/laplace?data=${Uri.encodeComponent(gToken)}';

      final SharedTeamRecord fromJson = parser.parse(rawJson);
      final SharedTeamRecord fromUrl = parser.parse(longUrl);
      final SharedTeamRecord fromG = parser.parse('配队分享 $gToken');
      final SharedTeamRecord fromH4s = parser.parse(h4sToken);

      expect(fromJson.sourceFormat, equals(SharedTeamFormat.rawJson));
      expect(fromUrl.sourceFormat, equals(SharedTeamFormat.longUrl));
      expect(fromG.sourceFormat, equals(SharedTeamFormat.gPrefix));
      expect(fromH4s.sourceFormat, equals(SharedTeamFormat.legacyH4s));

      // All 4 encodings yield the exact same SHA-256 fingerprint and actions.
      expect(fromJson.contentFingerprint.length, equals(64));
      expect(fromUrl.contentFingerprint, equals(fromJson.contentFingerprint));
      expect(fromG.contentFingerprint, equals(fromJson.contentFingerprint));
      expect(fromH4s.contentFingerprint, equals(fromJson.contentFingerprint));
      expect(fromJson.formation.length, equals(4));
      expect(fromJson.formation[2].isSupport, isTrue);
      expect(fromJson.actions.length, equals(3));
      expect(fromJson.hasOrderChange, isTrue);
      expect(fromJson.turnCount, equals(1));
      expect(fromJson.unknownKeys, contains('extraCustomField'));
      expect(fromJson.rawPayload['extraCustomField'], isA<Map<Object?, Object?>>());
    },
  );

  test(
    'empty actions yield formationOnly, unknown version stays unknownVersion, and zip-bomb/deep-JSON/oversized are rejected',
    () {
      final String emptyActionsJson = jsonEncode(<String, Object?>{
        'schemaVersion': 99,
        'name': '未来未知版本空动作队',
        'team': sampleTeamJson['team'],
        'actions': const <Object?>[],
      });
      final SharedTeamRecord rec = parser.parse(emptyActionsJson);
      expect(rec.compatibility, equals(SharedTeamCompatibility.unknownVersion));
      expect(rec.hasActions, isFalse);

      final draft = rec.copyToEditableDraft(
        newTimelineId: 'tl_empty',
        fallbackRegion: Region.cn,
      );
      expect(
        draft.timeline.capability,
        equals(BattleTimelineCapability.formationOnly),
      );

      // Zip bomb: 200 KiB of zeros compresses to < 1 KiB, rejected by 16 KiB cap.
      const BattleShareParser tightParser = BattleShareParser(
        maxDecodedBytes: 16 * 1024,
        maxJsonDepth: 6,
        maxActions: 4,
      );
      final String bigPayload = '{"pad":"${'0' * (200 * 1024)}"}';
      final String bombToken =
          BattleShareParser.encodeCompressedShare(bigPayload, gPrefix: true);
      expect(
        () => tightParser.parse(bombToken),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'share_zip_bomb_rejected',
          ),
        ),
      );

      // Deep JSON rejected.
      final String deepJson = '{"a":{"b":{"c":{"d":{"e":{"f":{"g":1}}}}}}}';
      expect(
        () => tightParser.parse(deepJson),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'share_json_too_deep',
          ),
        ),
      );

      // Excessive actions rejected.
      final String manyActionsJson = jsonEncode(<String, Object?>{
        'actions': List<Object?>.generate(
          6,
          (int i) => <String, Object?>{'type': 'skill', 'svt': 0, 'skill': 0},
        ),
      });
      expect(
        () => tightParser.parse(manyActionsJson),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'share_too_many_actions',
          ),
        ),
      );
    },
  );

  test(
    '原配 / 我的账号 diff reports gaps without auto-replacing, copy edits keep original hash immutable, and offline provider separates unconfigured online short codes',
    () async {
      final SharedTeamRecord original = parser.parse(jsonEncode(sampleTeamJson));
      final String originalHash = original.contentFingerprint;
      final int originalActionCount = original.actions.length;

      // Compare against an account that owns 100101 at NP1 (needs NP2 + CE 400101),
      // misses 100201 completely, and owns 100401 fully. Slot 2 (100301) is support.
      final TeamAccountDiffReport diff = TeamAccountDiffEngine.compare(
        share: original,
        ownedServants: <DecimalId, OwnedServantSummary>{
          DecimalId('100101'): OwnedServantSummary(
            servantId: DecimalId('100101'),
            maxNpLevel: 1,
            skillLevels: const <int>[10, 8, 10],
          ),
          DecimalId('100401'): OwnedServantSummary(
            servantId: DecimalId('100401'),
            maxNpLevel: 2,
            skillLevels: const <int>[10, 10, 10],
          ),
        },
        ownedCes: const <DecimalId, OwnedCeSummary>{},
      );

      expect(diff.canBookmark, isTrue);
      expect(diff.missingServantCount, equals(1)); // 100201
      expect(diff.upgradeGapCount, equals(1)); // 100101 NP1<NP2 & S2 8<10
      expect(diff.missingCeCount, equals(1)); // 400101
      expect(diff.slots[0].status, equals(TeamSlotDiffStatus.lowerNpOrSkill));
      expect(diff.slots[1].status, equals(TeamSlotDiffStatus.missingServant));
      expect(diff.slots[2].status, equals(TeamSlotDiffStatus.supportSlot));
      expect(diff.slots[3].status, equals(TeamSlotDiffStatus.matched));

      // Copy to editable draft and mutate heavily via BattleTimelineEditor.
      final draft = original.copyToEditableDraft(
        newTimelineId: 'tl_user_copy',
        fallbackRegion: Region.cn,
      );
      final BattleTimelineEditor editor =
          BattleTimelineEditor(initial: draft.timeline);
      editor.insertAction(
        waveIndex: 0,
        turnIndex: 0,
        action: TimelineAction(
          actionId: 'extra_user_skill',
          source: BattleActionSource.masterSkill,
          skillIndex: 0,
        ),
      );
      expect(editor.current.revision, equals(2));
      // Original share remains 100% immutable!
      expect(original.contentFingerprint, equals(originalHash));
      expect(original.actions.length, equals(originalActionCount));

      // LocalSharedTeamProvider: offline search works; short code explicitly fails.
      final LocalSharedTeamProvider provider = LocalSharedTeamProvider(
        initialRecords: <SharedTeamRecord>[original],
      );
      final SharedTeamSearchPage page = await provider.search(
        const SharedTeamFilter(
          region: Region.cn,
          hasOrderChange: true,
          requireActions: true,
          query: '蓝卡',
        ),
      );
      expect(page.isOfflineLocalOnly, isTrue);
      expect(page.items.length, equals(1));
      expect(page.items.first.contentFingerprint, equals(originalHash));

      await expectLater(
        () => provider.resolve('abc12345'),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'online_short_code_unconfigured',
          ),
        ),
      );
    },
  );
}
