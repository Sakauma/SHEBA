// SPDX-License-Identifier: AGPL-3.0-only

/// Supported FGO server regions.
enum Region {
  cn('CN', '国服'),
  jp('JP', '日服');

  const Region(this.code, this.displayName);

  final String code;
  final String displayName;

  static Region fromCode(String code) {
    return switch (code.toUpperCase()) {
      'CN' => Region.cn,
      'JP' => Region.jp,
      _ => throw FormatException('Unsupported region code: $code'),
    };
  }
}

/// Known account source channels used alongside region + game user ID.
enum AccountChannel {
  bilibiliAndroid('bilibili_android'),
  bilibiliIos('bilibili_ios'),
  huawei('huawei'),
  jpOfficial('jp_official'),
  localImport('local_import'),
  unknown('unknown');

  const AccountChannel(this.code);

  final String code;

  static AccountChannel fromCode(String code) {
    for (final channel in values) {
      if (channel.code == code) {
        return channel;
      }
    }
    throw FormatException('Unsupported account channel: $code');
  }
}

/// External identifier stored strictly as a non-empty decimal string to avoid
/// 53-bit precision loss across Dart/JS/JSON boundaries.
final class DecimalId implements Comparable<DecimalId> {
  DecimalId(this.value) {
    if (!_digitsPattern.hasMatch(value)) {
      throw FormatException(
        'DecimalId must contain one or more ASCII digits: "$value"',
      );
    }
  }

  static final RegExp _digitsPattern = RegExp(r'^[0-9]+$');

  final String value;

  @override
  int compareTo(DecimalId other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is DecimalId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// Opaque local account identifier (UUID or stable internal token).
final class AccountKey {
  AccountKey(this.value) {
    if (value.trim().isEmpty || value != value.trim()) {
      throw FormatException(
        'AccountKey must be a non-empty trimmed string: "$value"',
      );
    }
  }

  final String value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is AccountKey && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// Canonical business identity tuple for a game account.
/// CN and JP accounts with identical numeric IDs remain strictly distinct.
final class AccountIdentityKey {
  const AccountIdentityKey({
    required this.region,
    required this.channel,
    required this.gameUserId,
  });

  final Region region;
  final AccountChannel channel;
  final DecimalId gameUserId;

  String get canonicalKey =>
      '${region.code}:${channel.code}:${gameUserId.value}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountIdentityKey &&
          other.region == region &&
          other.channel == channel &&
          other.gameUserId == gameUserId;

  @override
  int get hashCode => Object.hash(region, channel, gameUserId);

  @override
  String toString() => canonicalKey;
}

/// Version metadata for an immutable game data catalog snapshot.
final class DataVersion {
  DataVersion({
    required this.region,
    required this.version,
    required this.schemaVersion,
    required this.source,
    required this.fetchedAtUtc,
    this.digest,
  }) {
    if (version.trim().isEmpty) {
      throw const FormatException('DataVersion.version must not be empty');
    }
    if (schemaVersion <= 0) {
      throw const FormatException('DataVersion.schemaVersion must be > 0');
    }
    if (source.trim().isEmpty) {
      throw const FormatException('DataVersion.source must not be empty');
    }
    if (!fetchedAtUtc.isUtc) {
      throw const FormatException('DataVersion.fetchedAtUtc must be UTC');
    }
  }

  final Region region;
  final String version;
  final int schemaVersion;
  final String source;
  final DateTime fetchedAtUtc;
  final String? digest;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DataVersion &&
          other.region == region &&
          other.version == version &&
          other.schemaVersion == schemaVersion &&
          other.source == source &&
          other.fetchedAtUtc == fetchedAtUtc &&
          other.digest == digest;

  @override
  int get hashCode => Object.hash(
        region,
        version,
        schemaVersion,
        source,
        fetchedAtUtc,
        digest,
      );
}
