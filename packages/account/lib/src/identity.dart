// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable locally stored profile for an isolated FGO account.
///
/// The internal [accountKey] is an opaque deterministic UUID derived solely
/// from `(region, channel, gameUserId)` — never from filename, nickname
/// ([alias]), friend code, or the active workspace tab.
final class AccountProfile {
  AccountProfile({
    required this.accountKey,
    required this.identity,
    required this.alias,
    required this.createdAtUtc,
    this.activeSnapshotId,
    this.lastSyncedAtUtc,
    this.appUid,
    this.deletedAtUtc,
  }) {
    if (alias.trim().isEmpty) {
      throw const FormatException('AccountProfile.alias must not be empty');
    }
    if (!createdAtUtc.isUtc) {
      throw const FormatException('AccountProfile.createdAtUtc must be UTC');
    }
    if (lastSyncedAtUtc != null && !lastSyncedAtUtc!.isUtc) {
      throw const FormatException(
        'AccountProfile.lastSyncedAtUtc must be UTC',
      );
    }
    if (deletedAtUtc != null && !deletedAtUtc!.isUtc) {
      throw const FormatException('AccountProfile.deletedAtUtc must be UTC');
    }
  }

  final AccountKey accountKey;
  final AccountIdentityKey identity;
  final String alias;
  final String? activeSnapshotId;
  final DateTime? lastSyncedAtUtc;
  final DateTime createdAtUtc;

  /// Optional platform/channel numeric ID (e.g., CN channel `appuid`), kept
  /// strictly as a decimal string because CN channel IDs can exceed signed
  /// 64-bit integer limits.
  final DecimalId? appUid;
  final DateTime? deletedAtUtc;

  Region get region => identity.region;
  AccountChannel get channel => identity.channel;
  DecimalId get gameUserId => identity.gameUserId;
  bool get isDeleted => deletedAtUtc != null;

  AccountSummary toSummary() => AccountSummary(
        accountKey: accountKey,
        region: identity.region,
        alias: alias,
        activeSnapshotId: activeSnapshotId,
        lastSyncedAtUtc: lastSyncedAtUtc,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountProfile &&
          other.accountKey == accountKey &&
          other.identity == identity &&
          other.alias == alias &&
          other.activeSnapshotId == activeSnapshotId &&
          other.lastSyncedAtUtc == lastSyncedAtUtc &&
          other.createdAtUtc == createdAtUtc &&
          other.appUid == appUid &&
          other.deletedAtUtc == deletedAtUtc;

  @override
  int get hashCode => Object.hash(
        accountKey,
        identity,
        alias,
        activeSnapshotId,
        lastSyncedAtUtc,
        createdAtUtc,
        appUid,
        deletedAtUtc,
      );
}

/// Validates canonical account identity tuples and derives deterministic
/// opaque internal [AccountKey] UUIDs.
final class AccountIdentityResolver {
  const AccountIdentityResolver._();

  static const String _namespacePrefix = 'sheba.account.identity.v1:';

  static const Set<AccountChannel> cnChannels = <AccountChannel>{
    AccountChannel.bilibiliAndroid,
    AccountChannel.bilibiliIos,
    AccountChannel.huawei,
    AccountChannel.localImport,
  };

  static const Set<AccountChannel> jpChannels = <AccountChannel>{
    AccountChannel.jpOfficial,
    AccountChannel.localImport,
  };

  /// Returns the allowed confirmed channels for [region].
  static List<AccountChannel> channelsForRegion(Region region) {
    return switch (region) {
      Region.cn => const <AccountChannel>[
          AccountChannel.bilibiliAndroid,
          AccountChannel.bilibiliIos,
          AccountChannel.huawei,
          AccountChannel.localImport,
        ],
      Region.jp => const <AccountChannel>[
          AccountChannel.jpOfficial,
          AccountChannel.localImport,
        ],
    };
  }

  /// Human-readable Chinese label for [channel].
  static String channelLabel(AccountChannel channel) {
    return switch (channel) {
      AccountChannel.bilibiliAndroid => 'B服安卓区',
      AccountChannel.bilibiliIos => 'B服 iOS 区',
      AccountChannel.huawei => '华为渠道服',
      AccountChannel.jpOfficial => '日服官服',
      AccountChannel.localImport => '本地导出档案',
      AccountChannel.unknown => '未确认渠道',
    };
  }

  /// Validates that [identity] has a confirmed channel matching its [Region].
  ///
  /// Throws a structured [ShebaError] when the channel is ambiguous
  /// (`AccountChannel.unknown`) or incompatible with [identity.region].
  static void validateIdentity(AccountIdentityKey identity) {
    if (identity.channel == AccountChannel.unknown) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '无法可靠判定账号渠道，请先手动确认区服与渠道。',
        nextAction: '请在登记账号时明确选择具体渠道，不依赖文件名或昵称推断。',
        causeCode: 'account.channel_confirmation_required',
      );
    }

    final allowed = switch (identity.region) {
      Region.cn => cnChannels,
      Region.jp => jpChannels,
    };
    if (!allowed.contains(identity.channel)) {
      throw ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary:
            '区服「${identity.region.displayName}」与渠道「${channelLabel(identity.channel)}」不匹配。',
        nextAction: '请核对区服与渠道归属后重试。',
        causeCode: 'account.region_channel_mismatch',
      );
    }
  }

  /// Parses a non-empty decimal string into [DecimalId], throwing a structured
  /// [ShebaError] on invalid input.
  static DecimalId parseDecimalId(String raw, {required String fieldLabel}) {
    final trimmed = raw.trim();
    try {
      return DecimalId(trimmed);
    } on FormatException {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '$fieldLabel 必须为纯十进制数字字符串。',
        nextAction: '请检查并重新输入不含空格或字母的数字编号。',
        causeCode: 'account.invalid_decimal_id',
      );
    }
  }

  /// Derives a deterministic opaque RFC-4122-shaped v5-style UUID [AccountKey]
  /// from a validated [AccountIdentityKey].
  ///
  /// CN and JP accounts with identical numeric [AccountIdentityKey.gameUserId]
  /// always produce distinct keys.
  static AccountKey deriveAccountKey(AccountIdentityKey identity) {
    validateIdentity(identity);
    final digest = sha256.convert(
      utf8.encode('$_namespacePrefix${identity.canonicalKey}'),
    );
    final bytes = List<int>.of(digest.bytes.sublist(0, 16));
    // Set version 5 (0101) and RFC 4122 variant (10xx) bits.
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    final hex = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final uuid = '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
    return AccountKey(uuid);
  }
}
