// SPDX-License-Identifier: AGPL-3.0-only

import 'identifiers.dart';

/// Immutable version stamp carried by every cross-layer request and async job.
/// Async results whose stamp no longer matches the active scope are discarded.
final class RequestContext {
  RequestContext({
    required this.accountKey,
    required this.requestId,
    this.snapshotId,
    this.dataVersion,
    this.planId,
    this.planRevision,
    this.ruleVersion,
    this.inputHash,
  }) {
    if (requestId <= 0) {
      throw RangeError.value(requestId, 'requestId', 'requestId must be > 0');
    }
  }

  final AccountKey accountKey;
  final int requestId;
  final String? snapshotId;
  final String? dataVersion;
  final String? planId;
  final int? planRevision;
  final String? ruleVersion;
  final String? inputHash;

  /// Returns true only if [other] belongs to the exact same account, snapshot,
  /// data/plan revision, input hash, and request sequence.
  bool matchesExactly(RequestContext other) => this == other;

  /// Returns true if [other] targets the same logical entity and account even
  /// if [requestId] has advanced.
  bool sameTargetScope(RequestContext other) =>
      accountKey == other.accountKey &&
      snapshotId == other.snapshotId &&
      dataVersion == other.dataVersion &&
      planId == other.planId &&
      planRevision == other.planRevision;

  RequestContext nextRequest({
    required int requestId,
    String? inputHash,
    int? planRevision,
    String? snapshotId,
    String? dataVersion,
  }) {
    return RequestContext(
      accountKey: accountKey,
      requestId: requestId,
      snapshotId: snapshotId ?? this.snapshotId,
      dataVersion: dataVersion ?? this.dataVersion,
      planId: planId,
      planRevision: planRevision ?? this.planRevision,
      ruleVersion: ruleVersion,
      inputHash: inputHash ?? this.inputHash,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RequestContext &&
          other.accountKey == accountKey &&
          other.requestId == requestId &&
          other.snapshotId == snapshotId &&
          other.dataVersion == dataVersion &&
          other.planId == planId &&
          other.planRevision == planRevision &&
          other.ruleVersion == ruleVersion &&
          other.inputHash == inputHash;

  @override
  int get hashCode => Object.hash(
        accountKey,
        requestId,
        snapshotId,
        dataVersion,
        planId,
        planRevision,
        ruleVersion,
        inputHash,
      );
}
