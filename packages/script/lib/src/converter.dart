// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'audit.dart';
import 'context.dart';

/// Pure-Dart execution port for the pinned `convert.js` / `converter_engine.js`
/// core (implemented via QuickJS `JsConverterClient` or Node reference in tests;
/// NEVER invokes any external BBChannel executable).
abstract interface class ScriptConvertEnginePort {
  Future<Map<String, Object?>> convertTeamRaw({
    required Map<String, Object?> mappingData,
    required Map<String, Object?> team,
    required ScriptServerCode server,
    required List<int> waveTurns,
    required List<List<int>> waveSlots,
    bool emitStrategy = true,
  });
}

/// Complete result of a P6.02 BB script conversion paired with independent
/// per-action audit entries.
final class BbScriptConversionReport {
  BbScriptConversionReport({
    required Map<String, Object?> draftJson,
    required List<String> upstreamWarnings,
    required List<ExportAuditEntry> auditEntries,
    required this.server,
    required this.waveTurns,
    required this.requiresCompatibilityReview,
    required this.mappingVersion,
  })  : draftJson = Map<String, Object?>.unmodifiable(draftJson),
        upstreamWarnings = List<String>.unmodifiable(upstreamWarnings),
        auditEntries = List<ExportAuditEntry>.unmodifiable(auditEntries);

  final Map<String, Object?> draftJson;
  final List<String> upstreamWarnings;
  final List<ExportAuditEntry> auditEntries;
  final ScriptServerCode server;
  final List<int> waveTurns;
  final bool requiresCompatibilityReview;
  final String mappingVersion;

  bool get canExportLosslessly =>
      auditEntries.every((ExportAuditEntry e) => !e.blocking);

  ScriptConvertResult toContractResult() => ScriptConvertResult(
        draftJson: draftJson,
        upstreamWarnings: upstreamWarnings,
        auditIssues: <ScriptAuditIssue>[
          for (final ExportAuditEntry e in auditEntries) e.toContractIssue(),
        ],
        verifiedBuild: !requiresCompatibilityReview,
      );
}

/// Projects a P5 [BattleTimeline] + [BattleScenario] into a `convertTeam`-ready
/// share payload without forging Chaldea `appBuild` numbers (`03-MODULES.md`
/// § P6.02 #2).
abstract final class TimelineToShareProjector {
  static const String kShebaCompatibilityTag = 'sheba-timeline-v1';

  static ({
    Map<String, Object?> sharePayload,
    List<int> waveTurns,
    List<String> actionIds,
    int attackTurnCount,
  }) project({
    required BattleTimeline timeline,
    required BattleScenario scenario,
    List<int>? explicitWaveTurns,
  }) {
    final BattleScenario projected = timeline.projectToScenario(scenario);
    final List<int> derivedWaveTurns = <int>[
      for (final TimelineWave w in timeline.waves)
        w.turns.where((TimelineTurn t) => t.orderedAttacks.isNotEmpty).length,
    ].where((int n) => n > 0).toList(growable: false);

    final List<int> resolvedWaveTurns = explicitWaveTurns ?? derivedWaveTurns;
    final int attackTurns = projected.actions
        .where((Map<String, Object?> a) => a['type'] == 'attack')
        .length;

    final Map<String, Object?> sharePayload = <String, Object?>{
      if (projected.rawEnginePayload != null) ...projected.rawEnginePayload!,
      'shebaCompatibilityTag': kShebaCompatibilityTag,
      'quest': <String, Object?>{
        'id': int.tryParse(projected.questId.value) ?? 0,
      },
      'actions': projected.actions,
      if (projected.delegateData != null) 'delegate': projected.delegateData,
    };

    // Ensure `team` key exists for `convertTeam` (upstream expects `team`, not
    // only `formation`).
    if (!sharePayload.containsKey('team') &&
        sharePayload['formation'] is Map<Object?, Object?>) {
      sharePayload['team'] = sharePayload['formation'];
    }

    return (
      sharePayload: sharePayload,
      waveTurns: resolvedWaveTurns,
      actionIds: projected.actionIds,
      attackTurnCount: attackTurns,
    );
  }
}

/// P6.02 BB script base converter (`03-MODULES.md` § P6.02).
///
/// Strictly export-only: converts P5 timelines or share payloads into BB JSON
/// drafts via the embedded JS converter port and runs independent
/// [ExportAuditEngine] verification. Never launches any external tool.
final class BbScriptConverter {
  const BbScriptConverter({required this.engine});

  final ScriptConvertEnginePort engine;

  /// Converts a raw share/team payload (`team, actions, delegate, quest, appBuild`)
  /// using an explicit region-scoped [mappingContext], explicit [server], and
  /// explicit [waveTurns].
  Future<BbScriptConversionReport> convertSharePayload({
    required RequestContext requestContext,
    required ConverterMappingContext mappingContext,
    required Map<String, Object?> sharePayload,
    required ScriptServerCode server,
    required List<int> waveTurns,
    required List<List<int>> waveSlots,
    List<String> actionIds = const <String>[],
    bool emitStrategy = true,
  }) async {
    mappingContext.assertMatchesServer(server);

    final List<Object?> rawActions =
        (sharePayload['actions'] as List<Object?>?) ?? const <Object?>[];
    final int attackTurns = rawActions
        .where((Object? a) => a is Map<Object?, Object?> && a['type'] == 'attack')
        .length;
    final int? sourceBuild = (sharePayload['appBuild'] as num?)?.toInt();
    final bool isShebaAuthored = sharePayload['shebaCompatibilityTag'] != null;

    // Validate contract invariants (empty actions, wave count <= 3,
    // sum(waveTurns) == attackTurnCount) via ScriptConvertRequest!
    final ScriptConvertRequest contractReq = ScriptConvertRequest(
      context: requestContext,
      server: server,
      waveTurns: waveTurns,
      waveSlots: waveSlots,
      attackTurnCount: attackTurns,
      emitStrategy: emitStrategy,
      sourceBuild: sourceBuild,
    );

    // Pre-check mapping table for missing servants/skills/mystic codes.
    final List<MappingValidationIssue> mappingIssues =
        mappingContext.validateTeamPayload(sharePayload);

    // Pre-check for unknown actions before calling JS converter so unknown
    // actions are always flagged deterministically even if upstream ignores them.
    final Map<String, Object?> rawOut = await engine.convertTeamRaw(
      mappingData: mappingContext.mappingData,
      team: sharePayload,
      server: contractReq.server,
      waveTurns: contractReq.waveTurns,
      waveSlots: contractReq.waveSlots,
      emitStrategy: contractReq.emitStrategy,
    );

    final Map<String, Object?> draftJson =
        rawOut['json'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(rawOut['json']! as Map<Object?, Object?>)
            : const <String, Object?>{};
    final List<String> upstreamWarnings = <String>[
      if (rawOut['warnings'] is List<Object?>)
        for (final Object? w in rawOut['warnings']! as List<Object?>) '$w',
    ];

    final List<ExportAuditEntry> auditEntries = <ExportAuditEntry>[
      for (final MappingValidationIssue m in mappingIssues)
        ExportAuditEntry(
          actionId: '${m.entityKind}_${m.entityId}',
          targetPaths: <String>[m.entityKind],
          expected: 'mapped ${m.entityKind}',
          actual: m.entityId,
          issueCode: 'unmapped_${m.entityKind}',
          blocking: true,
          summary: m.summary,
        ),
      ...ExportAuditEngine.audit(
        sourceTeamPayload: sharePayload,
        draftJson: draftJson,
        waveTurns: contractReq.waveTurns,
        actionIds: actionIds,
        upstreamWarnings: upstreamWarnings,
        sourceBuild: sourceBuild,
        isShebaAuthored: isShebaAuthored,
      ),
    ];

    return BbScriptConversionReport(
      draftJson: draftJson,
      upstreamWarnings: upstreamWarnings,
      auditEntries: auditEntries,
      server: contractReq.server,
      waveTurns: contractReq.waveTurns,
      requiresCompatibilityReview:
          contractReq.requiresCompatibilityReview || isShebaAuthored,
      mappingVersion: mappingContext.mappingVersion,
    );
  }

  /// Converts a P5 [BattleTimeline] + [BattleScenario] into an audited BB JSON
  /// draft.
  Future<BbScriptConversionReport> convertTimeline({
    required RequestContext requestContext,
    required ConverterMappingContext mappingContext,
    required BattleTimeline timeline,
    required BattleScenario scenario,
    required ScriptServerCode server,
    required List<List<int>> waveSlots,
    List<int>? explicitWaveTurns,
    bool emitStrategy = true,
  }) async {
    final projected = TimelineToShareProjector.project(
      timeline: timeline,
      scenario: scenario,
      explicitWaveTurns: explicitWaveTurns,
    );
    return convertSharePayload(
      requestContext: requestContext,
      mappingContext: mappingContext,
      sharePayload: projected.sharePayload,
      server: server,
      waveTurns: projected.waveTurns,
      waveSlots: waveSlots,
      actionIds: projected.actionIds,
      emitStrategy: emitStrategy,
    );
  }
}
