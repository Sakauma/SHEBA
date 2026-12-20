// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable upstream pin metadata verified against `upstream/versions.json`.
final class ConverterUpstreamPin {
  const ConverterUpstreamPin._();

  static const String sourceId = 'converter';
  static const String repo = 'NOBU1999/chaldea2bb';
  static const String commit = 'adf46057c70ab4410991b45a135e602aa33c527f';
  static const String license = 'MIT';
  static const String anchor = 'app/resources/js/convert.js';

  /// `MAX_VERIFIED_BUILD` declared in pinned `convert.js`.
  static const int maxVerifiedBuild = 992;

  /// Maximum wave count representable by the target script format.
  static const int maxWaves = 3;
}

/// Explicit target server code passed to the converter (never relies on default).
enum ScriptServerCode {
  ch('CH'),
  jp('JP');

  const ScriptServerCode(this.code);

  final String code;
}

/// Input boundary for converting a timeline/share payload into a draft script.
final class ScriptConvertRequest {
  ScriptConvertRequest({
    required this.context,
    required this.server,
    required List<int> waveTurns,
    required List<List<int>> waveSlots,
    required this.attackTurnCount,
    this.emitStrategy = true,
    this.sourceBuild,
  })  : waveTurns = List<int>.unmodifiable(waveTurns),
        waveSlots = List<List<int>>.unmodifiable(
          waveSlots.map<List<int>>(List<int>.unmodifiable),
        ) {
    if (attackTurnCount <= 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Cannot convert a timeline with zero attack turns.',
        nextAction: 'Record or edit actions before exporting a script.',
        causeCode: 'converter.empty_actions',
      );
    }
    if (this.waveTurns.isEmpty ||
        this.waveTurns.length > ConverterUpstreamPin.maxWaves ||
        this.waveTurns.any((int t) => t <= 0)) {
      throw const ShebaError(
        kind: ShebaFailureKind.lossyExport,
        summary: 'waveTurns must specify 1 to 3 waves with positive turn counts.',
        nextAction: 'Assign explicit turns per wave (for example 2+1+1).',
        causeCode: 'converter.invalid_wave_turns',
      );
    }
    final int totalAssigned =
        this.waveTurns.fold<int>(0, (int sum, int n) => sum + n);
    if (totalAssigned != attackTurnCount) {
      throw ShebaError(
        kind: ShebaFailureKind.lossyExport,
        summary:
            'waveTurns sum ($totalAssigned) does not match attack turns ($attackTurnCount).',
        nextAction: 'Adjust per-wave turn assignment so no turns are dropped.',
        causeCode: 'converter.wave_turn_mismatch',
      );
    }
  }

  final RequestContext context;
  final ScriptServerCode server;
  final List<int> waveTurns;
  final List<List<int>> waveSlots;
  final int attackTurnCount;
  final bool emitStrategy;
  final int? sourceBuild;

  bool get requiresCompatibilityReview =>
      sourceBuild == null ||
      sourceBuild! > ConverterUpstreamPin.maxVerifiedBuild;
}

/// Per-action semantic audit finding produced after draft conversion.
final class ScriptAuditIssue {
  const ScriptAuditIssue({
    required this.actionId,
    required this.targetPath,
    required this.issueCode,
    required this.summary,
    required this.blocking,
  });

  final String actionId;
  final String targetPath;
  final String issueCode;
  final String summary;
  final bool blocking;
}

/// Draft script output paired with independent semantic audit findings.
final class ScriptConvertResult {
  ScriptConvertResult({
    required Map<String, Object?> draftJson,
    required List<String> upstreamWarnings,
    required List<ScriptAuditIssue> auditIssues,
    required this.verifiedBuild,
  })  : draftJson = Map<String, Object?>.unmodifiable(draftJson),
        upstreamWarnings = List<String>.unmodifiable(upstreamWarnings),
        auditIssues = List<ScriptAuditIssue>.unmodifiable(auditIssues);

  final Map<String, Object?> draftJson;
  final List<String> upstreamWarnings;
  final List<ScriptAuditIssue> auditIssues;
  final bool verifiedBuild;

  bool get canExportLosslessly =>
      auditIssues.every((ScriptAuditIssue issue) => !issue.blocking);
}

/// Public port implemented in P0.05 / P6.02 via the embedded JS host.
abstract interface class ScriptConverterPort {
  Future<ScriptConvertResult> convert(ScriptConvertRequest request);
}
