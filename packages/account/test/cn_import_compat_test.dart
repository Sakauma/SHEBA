// SPDX-License-Identifier: AGPL-3.0-only
// Copy this and synthetic_cn_updated_login.json to packages/account/test/.
// Synthetic only. No account, network, database or client is required.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

Map<String, dynamic> sample() =>
    jsonDecode(File('test/synthetic_cn_updated_login.json').readAsStringSync())
        as Map<String, dynamic>;

Uint8List bytes(Object object) =>
    Uint8List.fromList(utf8.encode(jsonEncode(object)));

const context = ImportParseContext(
  confirmedRegion: Region.cn,
  confirmedChannel: AccountChannel.bilibiliAndroid,
  catalogClassifier: CatalogIdSetClassifier(
    servantIds: {'100100'},
    craftEssenceIds: {'9400340'},
    knownItemIds: {'6501', '6502'},
  ),
);

SnapshotDraft parse(Map<String, dynamic> root) {
  final r = CaptureImportPipeline.parseBytes(bytes(root), context: context);
  expect(r.isValid, isTrue);
  return r.draft;
}

Matcher issue(String code) =>
    isA<ShebaError>().having((e) => e.causeCode, 'code', code);

void main() {
  test(
    'CN01: large URL-escaped Base64 and plain input give equivalent drafts',
    () {
      final root = sample();
      // Build a realistic wire size with inert JSON whitespace, not a copied dump.
      final text = jsonEncode(root).padRight(7 * 1024 * 1024 + 1);
      final wire = Uri.encodeComponent(base64Encode(utf8.encode(text)));
      expect(wire.length, greaterThan(9 * 1024 * 1024));
      expect(wire.contains('%'), isTrue);
      final parsed = CaptureImportPipeline.parseBytes(
        Uint8List.fromList(ascii.encode(wire)),
        context: context,
      );
      expect(parsed.isValid, isTrue);
      expect(
        parsed.draft.computeBusinessFingerprint(),
        parse(root).computeBusinessFingerprint(),
      );
    },
  );
  test(
    'CN02: missing replacement login is supplied by one same-owner update',
    () {
      final d = parse(sample());
      expect(d.totalLoginCount.valueOrNull, 401);
      expect(d.seqLoginCount.valueOrNull, 11);
      expect(d.lastLoginAtUtc?.millisecondsSinceEpoch, 1767311000000);
      expect(
        d.inventory
            .singleWhere((e) => e.itemId.value == '6501')
            .quantity
            .valueOrNull,
        30,
      );
      expect(
        d.inventory
            .singleWhere((e) => e.itemId.value == '6502')
            .quantity
            .valueOrNull,
        0,
      );
    },
  );
  test('CN03: existing login stays authoritative', () {
    final root = sample();
    root['cache']['replaced']['userLogin'] = [
      {'userId': '10001', 'totalLoginCount': '100'},
    ];
    expect(parse(root).totalLoginCount.valueOrNull, 100);
  });
  test(
    'CN04: reject mixed identity instead of attaching login to the wrong user',
    () {
      final root = sample();
      root['cache']['updated']['userLogin'][0]['userId'] = '20002';
      expect(
        () => parse(root),
        throwsA(issue('import.mixed_accounts_rejected')),
      );
    },
  );
  test('CN05: ambiguous, deleted, missing and anonymous rows stay unknown', () {
    for (final mode in ['multiple', 'deleted', 'absent', 'anonymous']) {
      final root = sample();
      final dynamic cache = root['cache'];
      final dynamic rows = cache['updated']['userLogin'];
      if (mode == 'multiple') rows.add(rows.first);
      if (mode == 'deleted') {
        cache['deleted']['userLogin'] = [
          {'userId': '10001'},
        ];
      }
      if (mode == 'absent') cache['updated'].remove('userLogin');
      if (mode == 'anonymous') rows.first.remove('userId');
      expect(parse(root).totalLoginCount.isPresent, isFalse, reason: mode);
    }
  });
  test('CN06: a delta alone is not a snapshot', () {
    final root = sample();
    root['cache'].remove('replaced');
    expect(() => parse(root), throwsA(issue('import.partial_delta_rejected')));
  });
  test('CN07: storage stays separate, withdrawn cards excluded, typed fixtures resolve', () {
    final d = parse(sample());
    expect(d.ownedCards.length, 3);
    expect(d.ownedCards.where((e) => e.inStorage).length, 1);
    expect(
      d.ownedCards.where((e) => e.cardKind == OwnedCardKind.servant).length,
      2,
    );
    expect(
      d.ownedCards
          .where((e) => e.cardKind == OwnedCardKind.craftEssence)
          .length,
      1,
    );
    expect(d.bonds.length, 1);
    expect(d.bonds.single.unlockedMaxRank.valueOrNull, 10);
  });
  test('CN08: invalid alphabet and bad padding remain rejected', () {
    for (final raw in ['a=b=', 'AA!==', 'AAA===', 'a', '====']) {
      expect(
        () => CaptureDecoder.decode(Uint8List.fromList(ascii.encode(raw))),
        throwsA(issue('import.invalid_base64')),
      );
    }
  });
}
