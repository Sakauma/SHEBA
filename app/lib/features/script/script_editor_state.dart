// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_script/sheba_script.dart';

/// Per-account isolated lossless BB script editor state (`03-MODULES.md` P6.03),
/// persisted in Layer-3 `account_plan_revisions` (`planId = '__bb_script_docs__'`).
final class ScriptEditorAccountState {
  ScriptEditorAccountState({
    this.persistedRevision = 0,
    this.document,
    this.lastRoundTripReport,
    this.lastExportResult,
    this.lastError,
    BbCompatibilityLedger? compatibilityLedger,
  }) : compatibilityLedger = compatibilityLedger ?? BbCompatibilityLedger();

  static const String planId = '__bb_script_docs__';
  static const String ruleVersion = 'p6.04.v1';
  static const String defaultBbVersion = '3.87';

  int persistedRevision;
  BbScriptDocument? document;
  BbRoundTripReport? lastRoundTripReport;
  BbExportResult? lastExportResult;
  ShebaError? lastError;
  final BbCompatibilityLedger compatibilityLedger;

  static final BbScriptTemplate defaultTurnTemplate = BbScriptTemplate(
    templateId: 'tpl_np_arts_buster',
    version: 1,
    name: '宝具优先+防同人补刀模板',
    scope: BbScriptTemplateScope.turn,
    patchEntries: const <String, Object?>{
      'breakpoint': <bool>[false, true],
      'colorFirst': true,
    },
  );

  String toInputsJson() => jsonEncode(<String, Object?>{
        if (document != null) 'scriptJson': document!.toJsonString(),
        if (document != null)
          'compatProfileVersion': document!.compatProfileVersion,
        'compatibilityLedger': compatibilityLedger.toJson(),
      });

  void hydrateFromInputsJson(String rawJson, {required int revision}) {
    persistedRevision = revision;
    try {
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! Map<Object?, Object?>) return;
      final String? scriptJson = decoded['scriptJson'] as String?;
      if (scriptJson != null && scriptJson.isNotEmpty) {
        document = BbScriptDocument.parseString(
          scriptJson,
          compatProfileVersion: (decoded['compatProfileVersion'] as String?) ??
              BbScriptDocument.kDefaultCompatProfileVersion,
        );
      }
      final Object? rawLedger = decoded['compatibilityLedger'];
      if (rawLedger is Map<Object?, Object?>) {
        final BbCompatibilityLedger restored = BbCompatibilityLedger.fromJson(
          Map<String, Object?>.from(rawLedger),
        );
        for (final BbCompatibilityRecord r in restored.allRecords) {
          compatibilityLedger.recordAutomatedCheck(
            region: r.region,
            bbVersion: r.bbVersion,
            syntheticParsePassed:
                r.syntheticParse == BbCompatTrackStatus.passed,
            losslessRoundTripPassed:
                r.losslessRoundTrip == BbCompatTrackStatus.passed,
          );
          if (r.userImportConfirmation == BbCompatTrackStatus.passed ||
              r.realRunFeedback == BbCompatTrackStatus.passed) {
            compatibilityLedger.recordUserExternalConfirmation(
              region: r.region,
              bbVersion: r.bbVersion,
              importConfirmed:
                  r.userImportConfirmation == BbCompatTrackStatus.passed,
              realRunConfirmed:
                  r.realRunFeedback == BbCompatTrackStatus.passed,
              confirmedAtUtc: r.userConfirmedAtUtc,
              note: r.userNote,
            );
          }
        }
      }
    } catch (_) {
      // Ignore corrupt legacy payload gracefully.
    }
  }
}
