// SPDX-License-Identifier: AGPL-3.0-only

/// Standardized failure categories shared across all domain and UI layers.
enum ShebaFailureKind {
  userCanceled,
  missingData,
  versionMismatch,
  inputConflict,
  noFeasibleFoundYet,
  provenInfeasible,
  lossyExport,
  externalSourceUnavailable,
  storageFailure,
  invalidInput,
}

/// Structured, user-actionable domain/infrastructure error.
final class ShebaError implements Exception {
  const ShebaError({
    required this.kind,
    required this.summary,
    this.nextAction,
    this.diagnosticDetail,
    this.causeCode,
  });

  final ShebaFailureKind kind;

  /// Concise user-facing explanation of the concrete state or gap.
  final String summary;

  /// Direct action label or guidance shown next to [summary].
  final String? nextAction;

  /// Desensitized technical diagnostic detail exposed only on user expansion.
  final String? diagnosticDetail;

  /// Stable machine-readable code for tests and diagnostics.
  final String? causeCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShebaError &&
          other.kind == kind &&
          other.summary == summary &&
          other.nextAction == nextAction &&
          other.diagnosticDetail == diagnosticDetail &&
          other.causeCode == causeCode;

  @override
  int get hashCode =>
      Object.hash(kind, summary, nextAction, diagnosticDetail, causeCode);

  @override
  String toString() => 'ShebaError(${kind.name}: $summary)';
}
