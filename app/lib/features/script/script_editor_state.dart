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
    this.lastError,
  });

  static const String planId = '__bb_script_docs__';
  static const String ruleVersion = 'p6.03.v1';

  int persistedRevision;
  BbScriptDocument? document;
  BbRoundTripReport? lastRoundTripReport;
  ShebaError? lastError;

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
    } catch (_) {
      // Ignore corrupt legacy payload gracefully.
    }
  }
}
