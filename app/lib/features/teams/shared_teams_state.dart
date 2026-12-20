// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Per-account isolated state for P6.01 Shared Teams search, import, and
/// side-by-side `原配 / 我的账号` diffing, persisted to Layer-3
/// `account_plan_revisions` (`planId = '__shared_teams__'`).
final class SharedTeamsAccountState {
  SharedTeamsAccountState({
    this.persistedRevision = 0,
    List<SharedTeamRecord> records = const <SharedTeamRecord>[],
    this.selectedRecordId,
    this.searchQuery = '',
    this.filterOrderChangeOnly = false,
    this.filterRequireActions = false,
    this.lastImportError,
  }) : provider = LocalSharedTeamProvider(initialRecords: records);

  static const String planId = '__shared_teams__';
  static const String ruleVersion = 'p6.01.v1';

  int persistedRevision;
  final LocalSharedTeamProvider provider;
  String? selectedRecordId;
  String searchQuery;
  bool filterOrderChangeOnly;
  bool filterRequireActions;
  ShebaError? lastImportError;

  List<SharedTeamRecord> get records => provider.allRecords;

  SharedTeamRecord? get selectedRecord {
    final List<SharedTeamRecord> all = records;
    if (all.isEmpty) return null;
    if (selectedRecordId != null) {
      for (final SharedTeamRecord r in all) {
        if (r.recordId == selectedRecordId) return r;
      }
    }
    return all.first;
  }

  String toInputsJson() => jsonEncode(<String, Object?>{
        'selectedRecordId': selectedRecordId,
        'records': <Object?>[
          for (final SharedTeamRecord r in records)
            <String, Object?>{
              'recordId': r.recordId,
              'rawJson': jsonEncode(r.rawPayload),
            },
        ],
      });

  void hydrateFromInputsJson(String rawJson, {required int revision}) {
    persistedRevision = revision;
    try {
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! Map<Object?, Object?>) return;
      final Object? rawList = decoded['records'];
      if (rawList is List<Object?>) {
        const BattleShareParser parser = BattleShareParser();
        for (final Object? item in rawList) {
          if (item is! Map<Object?, Object?>) continue;
          final String? recId = item['recordId'] as String?;
          final String? rawPayloadText = item['rawJson'] as String?;
          if (rawPayloadText == null || rawPayloadText.isEmpty) continue;
          try {
            final SharedTeamRecord parsed =
                parser.parse(rawPayloadText, recordId: recId);
            provider.addOrUpdate(parsed);
          } catch (_) {
            // Skip malformed legacy entry gracefully.
          }
        }
      }
      final String? savedSel = decoded['selectedRecordId'] as String?;
      if (savedSel != null) {
        selectedRecordId = savedSel;
      }
    } catch (_) {
      // Ignore corrupt Layer-3 payload gracefully.
    }
  }
}
