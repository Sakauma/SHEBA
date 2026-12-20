// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_script/sheba_script.dart';
import 'package:test/test.dart';

void main() {
  const String advancedScriptJson = '''{
  "master_equip": 7,
  "assistIdx": 2,
  "round1_turns": 2,
  "round2_turns": 1,
  "round3_turns": 1,
  "explicitNullField": null,
  "explicitFalseField": false,
  "explicitZeroField": 0,
  "vendorExtension": {
    "nestedUnknown": [3, 1, 2],
    "flag": false
  },
  "round1_turn0_strategy": {
    "card1": {"type": 0, "cards": [1], "criticalStar": 0, "more_or_less": true, "customCardMeta": "keep"},
    "card2": {"type": 1, "cards": ["2A"], "criticalStar": 0, "more_or_less": true},
    "card3": {"type": 1, "cards": ["3B"], "criticalStar": 0, "more_or_less": true},
    "breakpoint": [false, true],
    "colorFirst": false,
    "specialKeys": [2, "cc_901"],
    "unrecognizedStrategyHint": "must_survive"
  }
}''';

  test(
    'unmodified save emits byte-for-byte identical output, duplicate keys are rejected, and null/false/0/omitted remain distinct',
    () {
      final Uint8List rawBytes =
          Uint8List.fromList(utf8.encode(advancedScriptJson));
      final BbScriptDocument doc = BbScriptDocument.parseBytes(rawBytes);

      // Unmodified save is byte-for-byte identical (including whitespace/indentation).
      expect(doc.isModified, isFalse);
      expect(doc.toBytes(), equals(rawBytes));

      // Exact key presence: null vs false vs 0 vs omitted.
      expect(doc.hasPath(const <String>['explicitNullField']), isTrue);
      expect(doc.readPath(const <String>['explicitNullField']), isNull);
      expect(doc.hasPath(const <String>['omittedField']), isFalse);
      expect(doc.readPath(const <String>['explicitFalseField']), isFalse);
      expect(doc.readPath(const <String>['explicitZeroField']), equals(0));
      expect(doc.unknownRootKeys, contains('vendorExtension'));

      // 2x lossless round-trip passes cleanly.
      final BbRoundTripReport rt = BbRoundTripVerifier.verify2x(doc);
      expect(rt.passed, isTrue);
      expect(rt.byteIdenticalWhenUnmodified, isTrue);
      expect(rt.preservedUnknownKeyCount, greaterThanOrEqualTo(4));

      // Duplicate ambiguous JSON key is rejected immediately.
      const String dupJson = '{"master_equip": 7, "master_equip": 8}';
      expect(
        () => BbScriptDocument.parseString(dupJson),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.duplicate_json_key',
          ),
        ),
      );
    },
  );

  test(
    'patch-only strategy edits and template re-binding preserve breakpoint, colorFirst, specialKeys, card1/2/3, and unknown fields across 2x round-trip',
    () {
      final BbScriptDocument original =
          BbScriptDocument.parseString(advancedScriptJson);

      // Patch ONLY colorFirst -> true; all sibling advanced fields & unknown keys survive!
      final BbScriptDocument patched = BbStrategyPatcher.patchTurnStrategy(
        original,
        round: 1,
        turn: 0,
        colorFirst: true,
      );
      expect(patched.isModified, isTrue);
      // Original remains immutable.
      expect(
        BbStrategyPatcher.readTurnStrategy(original, round: 1, turn: 0)
            .colorFirst,
        isFalse,
      );

      final BbTurnStrategyView view =
          BbStrategyPatcher.readTurnStrategy(patched, round: 1, turn: 0);
      expect(view.colorFirst, isTrue);
      expect(view.breakpoint, equals(const <bool>[false, true]));
      expect(view.specialKeys, equals(const <Object?>[2, 'cc_901']));
      expect(view.card1?.cards, equals(const <Object?>[1]));
      expect(view.card1?.extraFields['customCardMeta'], equals('keep'));
      expect(view.card2?.cards, equals(const <Object?>['2A']));
      expect(view.card3?.cards, equals(const <Object?>['3B']));
      expect(view.unknownFields['unrecognizedStrategyHint'], equals('must_survive'));

      // Template preview & apply.
      final BbScriptTemplate tpl = BbScriptTemplate(
        templateId: 'tpl_np_arts_buster',
        version: 1,
        name: '宝具+2A+3B 防同人补刀',
        scope: BbScriptTemplateScope.turn,
        patchEntries: const <String, Object?>{
          'breakpoint': <bool>[true, true],
          'colorFirst': false,
        },
      );
      final List<BbTemplateDiffItem> diff = BbTemplateEngine.previewRebind(
        doc: patched,
        template: tpl,
        targetRound: 1,
        targetTurn: 0,
      );
      expect(diff.length, equals(2));
      expect(diff[0].willOverwriteExisting, isTrue);
      expect(diff[0].before, equals(const <bool>[false, true]));
      expect(diff[0].after, equals(const <bool>[true, true]));

      final BbScriptDocument applied = BbTemplateEngine.applyTemplate(
        doc: patched,
        template: tpl,
        targetRound: 1,
        targetTurn: 0,
      );
      final BbTurnStrategyView afterTpl =
          BbStrategyPatcher.readTurnStrategy(applied, round: 1, turn: 0);
      expect(afterTpl.breakpoint, equals(const <bool>[true, true]));
      expect(afterTpl.colorFirst, isFalse);
      // Unknown fields still 100% intact!
      expect(
        afterTpl.unknownFields['unrecognizedStrategyHint'],
        equals('must_survive'),
      );
      expect(
        applied.readPath(const <String>['vendorExtension', 'nestedUnknown']),
        equals(const <int>[3, 1, 2]),
      );

      // 2x lossless round-trip passes on patched+templated document.
      final BbRoundTripReport rt2 = BbRoundTripVerifier.verify2x(applied);
      expect(rt2.passed, isTrue);
    },
  );
}
