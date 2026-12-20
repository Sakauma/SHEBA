// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Status of an individual BB compatibility certification track.
enum BbCompatTrackStatus {
  unverified('unverified', '未核验'),
  passed('passed', '已通过'),
  failed('failed', '未通过');

  const BbCompatTrackStatus(this.code, this.label);

  final String code;
  final String label;

  static BbCompatTrackStatus fromCode(String code) {
    for (final BbCompatTrackStatus s in values) {
      if (s.code == code) return s;
    }
    return BbCompatTrackStatus.unverified;
  }
}

/// 4-track compatibility status for a specific `(region, bbVersion)` pair
/// (`03-MODULES.md` § P6.04):
/// - Automated tracks: [syntheticParse], [losslessRoundTrip]
/// - User-external tracks: [userImportConfirmation], [realRunFeedback]
///
/// Automated checks NEVER mark user-external tracks as passed.
final class BbCompatibilityRecord {
  const BbCompatibilityRecord({
    required this.region,
    required this.bbVersion,
    this.syntheticParse = BbCompatTrackStatus.unverified,
    this.losslessRoundTrip = BbCompatTrackStatus.unverified,
    this.userImportConfirmation = BbCompatTrackStatus.unverified,
    this.realRunFeedback = BbCompatTrackStatus.unverified,
    this.userConfirmedAtUtc,
    this.userNote,
  });

  final Region region;
  final String bbVersion;
  final BbCompatTrackStatus syntheticParse;
  final BbCompatTrackStatus losslessRoundTrip;
  final BbCompatTrackStatus userImportConfirmation;
  final BbCompatTrackStatus realRunFeedback;
  final DateTime? userConfirmedAtUtc;
  final String? userNote;

  bool get isAutomatedVerified =>
      syntheticParse == BbCompatTrackStatus.passed &&
      losslessRoundTrip == BbCompatTrackStatus.passed;

  bool get isUserExternallyCertified =>
      userImportConfirmation == BbCompatTrackStatus.passed &&
      realRunFeedback == BbCompatTrackStatus.passed;

  BbCompatibilityRecord copyWith({
    BbCompatTrackStatus? syntheticParse,
    BbCompatTrackStatus? losslessRoundTrip,
    BbCompatTrackStatus? userImportConfirmation,
    BbCompatTrackStatus? realRunFeedback,
    DateTime? userConfirmedAtUtc,
    String? userNote,
  }) =>
      BbCompatibilityRecord(
        region: region,
        bbVersion: bbVersion,
        syntheticParse: syntheticParse ?? this.syntheticParse,
        losslessRoundTrip: losslessRoundTrip ?? this.losslessRoundTrip,
        userImportConfirmation:
            userImportConfirmation ?? this.userImportConfirmation,
        realRunFeedback: realRunFeedback ?? this.realRunFeedback,
        userConfirmedAtUtc: userConfirmedAtUtc ?? this.userConfirmedAtUtc,
        userNote: userNote ?? this.userNote,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'region': region.code,
        'bbVersion': bbVersion,
        'syntheticParse': syntheticParse.code,
        'losslessRoundTrip': losslessRoundTrip.code,
        'userImportConfirmation': userImportConfirmation.code,
        'realRunFeedback': realRunFeedback.code,
        if (userConfirmedAtUtc != null)
          'userConfirmedAtUtc': userConfirmedAtUtc!.toIso8601String(),
        if (userNote != null) 'userNote': userNote,
      };

  factory BbCompatibilityRecord.fromJson(Map<String, Object?> json) =>
      BbCompatibilityRecord(
        region: json['region'] == 'jp' ? Region.jp : Region.cn,
        bbVersion: json['bbVersion']! as String,
        syntheticParse: BbCompatTrackStatus.fromCode(
          (json['syntheticParse'] as String?) ?? 'unverified',
        ),
        losslessRoundTrip: BbCompatTrackStatus.fromCode(
          (json['losslessRoundTrip'] as String?) ?? 'unverified',
        ),
        userImportConfirmation: BbCompatTrackStatus.fromCode(
          (json['userImportConfirmation'] as String?) ?? 'unverified',
        ),
        realRunFeedback: BbCompatTrackStatus.fromCode(
          (json['realRunFeedback'] as String?) ?? 'unverified',
        ),
        userConfirmedAtUtc: json['userConfirmedAtUtc'] is String
            ? DateTime.tryParse(json['userConfirmedAtUtc']! as String)
            : null,
        userNote: json['userNote'] as String?,
      );
}

/// Ledger tracking 4-track compatibility per `(region, bbVersion)`.
final class BbCompatibilityLedger {
  BbCompatibilityLedger({
    List<BbCompatibilityRecord> initialRecords = const <BbCompatibilityRecord>[],
  }) {
    for (final BbCompatibilityRecord r in initialRecords) {
      _records[_key(r.region, r.bbVersion)] = r;
    }
  }

  final Map<String, BbCompatibilityRecord> _records =
      <String, BbCompatibilityRecord>{};

  static String _key(Region region, String bbVersion) =>
      '${region.code}|$bbVersion';

  BbCompatibilityRecord getOrDefault(Region region, String bbVersion) =>
      _records[_key(region, bbVersion)] ??
      BbCompatibilityRecord(region: region, bbVersion: bbVersion);

  List<BbCompatibilityRecord> get allRecords =>
      List<BbCompatibilityRecord>.unmodifiable(_records.values);

  /// Updates ONLY automated tracks (`syntheticParse` & `losslessRoundTrip`).
  /// Strictly leaves `userImportConfirmation` and `realRunFeedback` untouched!
  BbCompatibilityRecord recordAutomatedCheck({
    required Region region,
    required String bbVersion,
    required bool syntheticParsePassed,
    required bool losslessRoundTripPassed,
  }) {
    final BbCompatibilityRecord prev = getOrDefault(region, bbVersion);
    final BbCompatibilityRecord next = prev.copyWith(
      syntheticParse: syntheticParsePassed
          ? BbCompatTrackStatus.passed
          : BbCompatTrackStatus.failed,
      losslessRoundTrip: losslessRoundTripPassed
          ? BbCompatTrackStatus.passed
          : BbCompatTrackStatus.failed,
    );
    _records[_key(region, bbVersion)] = next;
    return next;
  }

  /// Explicit user-driven confirmation of external BBChannel import / real run.
  BbCompatibilityRecord recordUserExternalConfirmation({
    required Region region,
    required String bbVersion,
    required bool importConfirmed,
    required bool realRunConfirmed,
    DateTime? confirmedAtUtc,
    String? note,
  }) {
    final BbCompatibilityRecord prev = getOrDefault(region, bbVersion);
    final BbCompatibilityRecord next = prev.copyWith(
      userImportConfirmation: importConfirmed
          ? BbCompatTrackStatus.passed
          : BbCompatTrackStatus.unverified,
      realRunFeedback: realRunConfirmed
          ? BbCompatTrackStatus.passed
          : BbCompatTrackStatus.unverified,
      userConfirmedAtUtc: (confirmedAtUtc ?? DateTime.now()).toUtc(),
      userNote: note,
    );
    _records[_key(region, bbVersion)] = next;
    return next;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'records': <Object?>[
          for (final BbCompatibilityRecord r in _records.values) r.toJson(),
        ],
      };

  factory BbCompatibilityLedger.fromJson(Map<String, Object?> json) {
    final List<BbCompatibilityRecord> recs = <BbCompatibilityRecord>[];
    final Object? raw = json['records'];
    if (raw is List<Object?>) {
      for (final Object? item in raw) {
        if (item is Map<Object?, Object?>) {
          recs.add(
            BbCompatibilityRecord.fromJson(Map<String, Object?>.from(item)),
          );
        }
      }
    }
    return BbCompatibilityLedger(initialRecords: recs);
  }
}
