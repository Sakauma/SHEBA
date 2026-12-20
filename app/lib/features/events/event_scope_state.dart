// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

/// Per-account Layer-3 persisted event selection, CE drop bonuses, and
/// reversible drop overrides (`account_plan_revisions`, `plan_id = 'event_drop_scope'`).
///
/// Catalog updates NEVER auto-select newly added events, and Layer-2 snapshot
/// syncs NEVER overwrite user event selections or reversible drop corrections.
final class EventScopeState {
  EventScopeState({
    Set<DecimalId> selectedEventIds = const {},
    Map<DecimalId, List<ItemDropBonus>> bonusesByEventId = const {},
    Map<DecimalId, List<ItemDropBonus>> bonusesByQuestId = const {},
    Map<DecimalId, List<DropStatOverride>> overridesByQuestId = const {},
    Map<DecimalId, List<String>> approvedTemplatesByQuestId = const {},
    this.revision = 0,
  })  : selectedEventIds = Set<DecimalId>.unmodifiable(selectedEventIds),
        bonusesByEventId = Map<DecimalId, List<ItemDropBonus>>.unmodifiable({
          for (final e in bonusesByEventId.entries)
            e.key: List<ItemDropBonus>.unmodifiable(e.value),
        }),
        bonusesByQuestId = Map<DecimalId, List<ItemDropBonus>>.unmodifiable({
          for (final e in bonusesByQuestId.entries)
            e.key: List<ItemDropBonus>.unmodifiable(e.value),
        }),
        overridesByQuestId = Map<DecimalId, List<DropStatOverride>>.unmodifiable({
          for (final e in overridesByQuestId.entries)
            e.key: List<DropStatOverride>.unmodifiable(e.value),
        }),
        approvedTemplatesByQuestId =
            Map<DecimalId, List<String>>.unmodifiable({
          for (final e in approvedTemplatesByQuestId.entries)
            e.key: List<String>.unmodifiable(e.value),
        });

  static const String planId = 'event_drop_scope';
  static const String ruleVersion = 'p2.03-v1';

  final Set<DecimalId> selectedEventIds;
  final Map<DecimalId, List<ItemDropBonus>> bonusesByEventId;
  final Map<DecimalId, List<ItemDropBonus>> bonusesByQuestId;
  final Map<DecimalId, List<DropStatOverride>> overridesByQuestId;
  final Map<DecimalId, List<String>> approvedTemplatesByQuestId;
  final int revision;

  int get totalOverrideCount => overridesByQuestId.values
      .fold<int>(0, (sum, list) => sum + list.length);

  EventScopeState copyWith({
    Set<DecimalId>? selectedEventIds,
    Map<DecimalId, List<ItemDropBonus>>? bonusesByEventId,
    Map<DecimalId, List<ItemDropBonus>>? bonusesByQuestId,
    Map<DecimalId, List<DropStatOverride>>? overridesByQuestId,
    Map<DecimalId, List<String>>? approvedTemplatesByQuestId,
    int? revision,
  }) {
    return EventScopeState(
      selectedEventIds: selectedEventIds ?? this.selectedEventIds,
      bonusesByEventId: bonusesByEventId ?? this.bonusesByEventId,
      bonusesByQuestId: bonusesByQuestId ?? this.bonusesByQuestId,
      overridesByQuestId: overridesByQuestId ?? this.overridesByQuestId,
      approvedTemplatesByQuestId:
          approvedTemplatesByQuestId ?? this.approvedTemplatesByQuestId,
      revision: revision ?? this.revision,
    );
  }

  String toInputsJson() => jsonEncode({
        'selectedEventIds': [for (final id in selectedEventIds) id.value],
        'bonusesByEventId': {
          for (final e in bonusesByEventId.entries)
            e.key.value: [for (final b in e.value) b.toJson()],
        },
        'bonusesByQuestId': {
          for (final e in bonusesByQuestId.entries)
            e.key.value: [for (final b in e.value) b.toJson()],
        },
        'overridesByQuestId': {
          for (final e in overridesByQuestId.entries)
            e.key.value: [for (final o in e.value) o.toJson()],
        },
        'approvedTemplatesByQuestId': {
          for (final e in approvedTemplatesByQuestId.entries)
            e.key.value: e.value,
        },
      });

  factory EventScopeState.fromInputsJson(
    String rawJson, {
    required int revision,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      return EventScopeState(revision: revision);
    }
    final map = Map<String, Object?>.from(decoded);
    final rawSelected =
        (map['selectedEventIds'] as List<Object?>?) ?? const [];

    Map<DecimalId, List<ItemDropBonus>> readBonusMap(Object? raw) {
      if (raw is! Map<Object?, Object?>) {
        return const {};
      }
      final out = <DecimalId, List<ItemDropBonus>>{};
      for (final entry in raw.entries) {
        if (entry.value is List<Object?>) {
          out[DecimalId(entry.key.toString())] = [
            for (final b in entry.value! as List<Object?>)
              ItemDropBonus.fromJson(
                Map<String, Object?>.from(b! as Map<Object?, Object?>),
              ),
          ];
        }
      }
      return out;
    }

    final overrides = <DecimalId, List<DropStatOverride>>{};
    final rawOverrides = map['overridesByQuestId'];
    if (rawOverrides is Map<Object?, Object?>) {
      for (final entry in rawOverrides.entries) {
        if (entry.value is List<Object?>) {
          overrides[DecimalId(entry.key.toString())] = [
            for (final o in entry.value! as List<Object?>)
              DropStatOverride.fromJson(
                Map<String, Object?>.from(o! as Map<Object?, Object?>),
              ),
          ];
        }
      }
    }

    final templates = <DecimalId, List<String>>{};
    final rawTemplates = map['approvedTemplatesByQuestId'];
    if (rawTemplates is Map<Object?, Object?>) {
      for (final entry in rawTemplates.entries) {
        if (entry.value is List<Object?>) {
          templates[DecimalId(entry.key.toString())] = [
            for (final id in entry.value! as List<Object?>) id.toString(),
          ];
        }
      }
    }

    return EventScopeState(
      selectedEventIds: {for (final id in rawSelected) DecimalId(id.toString())},
      bonusesByEventId: readBonusMap(map['bonusesByEventId']),
      bonusesByQuestId: readBonusMap(map['bonusesByQuestId']),
      overridesByQuestId: overrides,
      approvedTemplatesByQuestId: templates,
      revision: revision,
    );
  }
}
