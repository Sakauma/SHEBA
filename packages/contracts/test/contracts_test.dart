// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('Identifiers', () {
    test('DecimalId preserves arbitrary-length decimal strings without loss', () {
      const largeId = '18446744073709551615999';
      final id = DecimalId(largeId);
      expect(id.value, equals(largeId));
      expect(id, equals(DecimalId(largeId)));
    });

    test('DecimalId rejects empty, signed, whitespace, and non-digit input', () {
      for (final bad in ['', ' ', '-1', '12a', '12.3', ' 42']) {
        expect(() => DecimalId(bad), throwsFormatException);
      }
    });

    test('AccountIdentityKey separates CN and JP with identical numeric IDs', () {
      final cn = AccountIdentityKey(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        gameUserId: DecimalId('10042'),
      );
      final jp = AccountIdentityKey(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        gameUserId: DecimalId('10042'),
      );
      expect(cn, isNot(equals(jp)));
      expect(cn.canonicalKey, equals('CN:bilibili_android:10042'));
      expect(jp.canonicalKey, equals('JP:jp_official:10042'));
    });

    test('AccountKey rejects blank or untrimmed keys', () {
      expect(() => AccountKey(''), throwsFormatException);
      expect(() => AccountKey('   '), throwsFormatException);
      expect(() => AccountKey(' acc-1 '), throwsFormatException);
      expect(AccountKey('acc-1'), equals(AccountKey('acc-1')));
    });

    test('DataVersion requires UTC timestamp and positive schemaVersion', () {
      final localTime = DateTime(2026, 1, 1);
      expect(
        () => DataVersion(
          region: Region.cn,
          version: '2026.01',
          schemaVersion: 1,
          source: 'chaldea',
          fetchedAtUtc: localTime,
        ),
        throwsFormatException,
      );
      expect(
        () => DataVersion(
          region: Region.cn,
          version: '2026.01',
          schemaVersion: 0,
          source: 'chaldea',
          fetchedAtUtc: DateTime.utc(2026, 1, 1),
        ),
        throwsFormatException,
      );
      final valid = DataVersion(
        region: Region.jp,
        version: '2026.01',
        schemaVersion: 1,
        source: 'chaldea',
        fetchedAtUtc: DateTime.utc(2026, 1, 1),
        digest: 'sha256:abc',
      );
      expect(valid.region, equals(Region.jp));
      expect(valid.fetchedAtUtc.isUtc, isTrue);
    });
  });

  group('Units', () {
    test('ApAmount and QuartzAmount reject negative quantities', () {
      expect(() => ApAmount(-1), throwsRangeError);
      expect(() => QuartzAmount(-1), throwsRangeError);
      expect(ApAmount(40) + ApAmount(80), equals(ApAmount(120)));
      expect(QuartzAmount(0) + QuartzAmount(3), equals(QuartzAmount(3)));
    });

    test('FixedQuantity and RationalQuantity compute exact comparisons', () {
      final a = FixedQuantity(scaledValue: 1500, scale: 1000);
      final b = FixedQuantity(scaledValue: 150, scale: 100);
      expect(a.compareTo(b), equals(0));
      expect(
        () => a + b,
        throwsArgumentError,
      );

      final rate = RationalQuantity(6, 8);
      expect(rate.numerator, equals(3));
      expect(rate.denominator, equals(4));
      expect(rate.toFixed(1000), equals(FixedQuantity(scaledValue: 750, scale: 1000)));
      expect(() => RationalQuantity(1, 0), throwsArgumentError);
    });
  });

  group('DataPresence', () {
    test('explicit zero is distinct from missing and inherited', () {
      const zero = DataPresence<int>.present(0);
      const missing = DataPresence<int>.missing(reason: 'table_absent');
      const inherited = DataPresence<int>.inherited(
        value: 0,
        fromSnapshotId: 'snap-1',
      );

      expect(zero.isPresent, isTrue);
      expect(zero.isMissing, isFalse);
      expect(zero.valueOrNull, equals(0));

      expect(missing.isMissing, isTrue);
      expect(missing.valueOrNull, isNull);

      expect(zero, isNot(equals(missing)));
      expect(zero, isNot(equals(inherited)));
      expect(inherited.isInherited, isTrue);
      expect(inherited.valueOrNull, equals(0));
    });
  });

  group('ShebaError and RequestContext', () {
    test('ShebaError carries structured kind, summary, and nextAction', () {
      const error = ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '还差 240 AP',
        nextAction: '调整预算',
        causeCode: 'ap_shortfall',
      );
      expect(error.kind, equals(ShebaFailureKind.inputConflict));
      expect(error.summary, equals('还差 240 AP'));
      expect(error.nextAction, equals('调整预算'));
    });

    test('RequestContext isolates account and request versions', () {
      final ctx1 = RequestContext(
        accountKey: AccountKey('acc-cn'),
        requestId: 1,
        snapshotId: 'snap-1',
        dataVersion: 'v1',
        planId: 'plan-1',
        planRevision: 2,
        inputHash: 'hash-a',
      );
      final ctx2 = ctx1.nextRequest(requestId: 2);
      final ctxOtherAccount = RequestContext(
        accountKey: AccountKey('acc-jp'),
        requestId: 1,
        snapshotId: 'snap-1',
        dataVersion: 'v1',
        planId: 'plan-1',
        planRevision: 2,
        inputHash: 'hash-a',
      );

      expect(ctx1.matchesExactly(ctx2), isFalse);
      expect(ctx1.sameTargetScope(ctx2), isTrue);
      expect(ctx1.sameTargetScope(ctxOtherAccount), isFalse);
      expect(
        () => RequestContext(accountKey: AccountKey('acc-cn'), requestId: 0),
        throwsRangeError,
      );
    });
  });

  group('StorageMigration', () {
    test('rejects invalid migration definitions', () {
      expect(
        () => StorageMigration(
          version: 0,
          description: 'init',
          statements: const ['SELECT 1'],
        ),
        throwsRangeError,
      );
      expect(
        () => StorageMigration(
          version: 1,
          description: ' ',
          statements: const ['SELECT 1'],
        ),
        throwsFormatException,
      );
      expect(
        () => StorageMigration(
          version: 1,
          description: 'init',
          statements: const [],
        ),
        throwsFormatException,
      );
    });
  });

  group('ProjectedBondRewardEvent', () {
    test('enforces canonical bond/<groupId>/<rank> key, UTC, and non-negative payouts', () {
      final ev = ProjectedBondRewardEvent(
        rewardId: 'bond/702/6',
        bondGroupId: DecimalId('702'),
        svtId: DecimalId('702'),
        targetRank: 6,
        requiredPoints: 720,
        remainingPoints: 8,
        freeStone: 3,
        servantCoins: 10,
        isConfirmedUnlocked: true,
        reliableUpperBoundUtc: DateTime.utc(2026, 6, 1),
      );
      expect(ev.hasAnyPayout, isTrue);

      expect(
        () => ProjectedBondRewardEvent(
          rewardId: 'wrong/702/6',
          bondGroupId: DecimalId('702'),
          svtId: DecimalId('702'),
          targetRank: 6,
          requiredPoints: 720,
          remainingPoints: 8,
          freeStone: 3,
          isConfirmedUnlocked: true,
        ),
        throwsFormatException,
      );

      expect(
        () => ProjectedBondRewardEvent(
          rewardId: 'bond/702/6',
          bondGroupId: DecimalId('702'),
          svtId: DecimalId('702'),
          targetRank: 6,
          requiredPoints: 720,
          remainingPoints: 8,
          freeStone: -1,
          isConfirmedUnlocked: true,
        ),
        throwsFormatException,
      );
    });
  });

  group('BondQuartzTargetRequest', () {
    test('validates UTC deadline/window, non-negative shortfall, and round-trips JSON', () {
      final req = BondQuartzTargetRequest(
        accountKey: AccountKey('acc-cn-1'),
        region: Region.cn,
        bannerId: 'banner_b',
        targetQuartzShortfall: 7,
        windowStartUtc: DateTime.utc(2026, 7, 1),
        deadlineUtc: DateTime.utc(2026, 7, 15),
        excludedRewardIds: const <String>{'bond/702/6'},
        requestRevision: 2,
      );
      expect(BondQuartzTargetRequest.fromJson(req.toJson()), equals(req));

      expect(
        () => BondQuartzTargetRequest(
          accountKey: AccountKey('acc-cn-1'),
          region: Region.cn,
          bannerId: ' ',
          targetQuartzShortfall: 7,
          deadlineUtc: DateTime.utc(2026, 7, 15),
          requestRevision: 1,
        ),
        throwsFormatException,
      );
      expect(
        () => BondQuartzTargetRequest(
          accountKey: AccountKey('acc-cn-1'),
          region: Region.cn,
          bannerId: 'banner_b',
          targetQuartzShortfall: -1,
          deadlineUtc: DateTime.utc(2026, 7, 15),
          requestRevision: 1,
        ),
        throwsRangeError,
      );
      expect(
        () => BondQuartzTargetRequest(
          accountKey: AccountKey('acc-cn-1'),
          region: Region.cn,
          bannerId: 'banner_b',
          targetQuartzShortfall: 7,
          windowStartUtc: DateTime.utc(2026, 7, 20),
          deadlineUtc: DateTime.utc(2026, 7, 15),
          requestRevision: 1,
        ),
        throwsFormatException,
      );
    });
  });
}
