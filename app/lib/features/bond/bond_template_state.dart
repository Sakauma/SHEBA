// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Per-account Layer-3 persisted TeamTemplate, BondPlanningPolicy, event-drop
/// CE tags, and quest preview parameters (`account_plan_revisions`,
/// `plan_id = 'bond_team_templates'`).
///
/// Layer-2 snapshot syncs NEVER overwrite user templates or servant policies,
/// and CN/JP accounts stay strictly isolated by `AccountKey`.
final class BondTemplateState {
  BondTemplateState({
    TeamTemplate? template,
    BondPlanningPolicy? policy,
    this.previewQuestId = 'quest_preview_default',
    this.previewBaseBond = 1318,
    this.previewApCost = 40,
    Set<DecimalId> eventDropCeIds = const <DecimalId>{},
    this.revision = 0,
  })  : template = template ?? defaultTemplate(),
        policy = policy ?? BondPlanningPolicy(),
        eventDropCeIds = Set<DecimalId>.unmodifiable(eventDropCeIds);

  static const String planId = 'bond_team_templates';
  static const String ruleVersion = 'p3.02-v1';

  final TeamTemplate template;
  final BondPlanningPolicy policy;
  final String previewQuestId;
  final int previewBaseBond;
  final int previewApCost;
  final Set<DecimalId> eventDropCeIds;
  final int revision;

  static TeamTemplate defaultTemplate() => TeamTemplate(
        templateId: 'tpl_primary',
        revision: 1,
        name: '主力周回编队',
        questIds: const <String>{},
        maxPartyCost: 114,
        approved: true,
        slots: <TeamSlotSpec>[
          TeamSlotSpec(
            slotIndex: 0,
            role: SlotRole.fixedOwned,
            lockServant: true,
            lockCe: false,
          ),
          TeamSlotSpec(
            slotIndex: 1,
            role: SlotRole.support,
            lockServant: false,
            lockCe: false,
          ),
          TeamSlotSpec(
            slotIndex: 2,
            role: SlotRole.adjustableBond,
            lockServant: false,
            lockCe: false,
          ),
          TeamSlotSpec(
            slotIndex: 3,
            role: SlotRole.adjustableBond,
            lockServant: false,
            lockCe: false,
          ),
          TeamSlotSpec(
            slotIndex: 4,
            role: SlotRole.adjustableBond,
            lockServant: false,
            lockCe: false,
          ),
          TeamSlotSpec(
            slotIndex: 5,
            role: SlotRole.adjustableBond,
            lockServant: false,
            lockCe: false,
          ),
        ],
      );

  BondQuestContext toPreviewQuestContext() => BondQuestContext(
        questId: previewQuestId,
        apCost: previewApCost,
        baseBond: previewBaseBond,
        maxCost: template.maxPartyCost,
      );

  BondTemplateState copyWith({
    TeamTemplate? template,
    BondPlanningPolicy? policy,
    String? previewQuestId,
    int? previewBaseBond,
    int? previewApCost,
    Set<DecimalId>? eventDropCeIds,
    int? revision,
  }) =>
      BondTemplateState(
        template: template ?? this.template,
        policy: policy ?? this.policy,
        previewQuestId: previewQuestId ?? this.previewQuestId,
        previewBaseBond: previewBaseBond ?? this.previewBaseBond,
        previewApCost: previewApCost ?? this.previewApCost,
        eventDropCeIds: eventDropCeIds ?? this.eventDropCeIds,
        revision: revision ?? this.revision,
      );

  String toInputsJson() => jsonEncode(<String, Object?>{
        'template': template.toJson(),
        'policy': policy.toJson(),
        'previewQuestId': previewQuestId,
        'previewBaseBond': previewBaseBond,
        'previewApCost': previewApCost,
        'eventDropCeIds': <String>[
          for (final DecimalId id in eventDropCeIds) id.value,
        ]..sort(),
      });

  factory BondTemplateState.fromInputsJson(
    String rawJson, {
    required int revision,
  }) {
    final Object? decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      return BondTemplateState(revision: revision);
    }
    final Map<String, Object?> map = Map<String, Object?>.from(decoded);
    final Object? rawTpl = map['template'];
    final Object? rawPolicy = map['policy'];
    final Object? rawDropCes = map['eventDropCeIds'];

    return BondTemplateState(
      template: rawTpl is Map<Object?, Object?>
          ? TeamTemplate.fromJson(Map<String, Object?>.from(rawTpl))
          : defaultTemplate(),
      policy: rawPolicy is Map<Object?, Object?>
          ? BondPlanningPolicy.fromJson(Map<String, Object?>.from(rawPolicy))
          : BondPlanningPolicy(),
      previewQuestId: map['previewQuestId'] as String? ?? 'quest_preview_default',
      previewBaseBond: (map['previewBaseBond'] as num?)?.toInt() ?? 1318,
      previewApCost: (map['previewApCost'] as num?)?.toInt() ?? 40,
      eventDropCeIds: rawDropCes is List<Object?>
          ? <DecimalId>{for (final Object? v in rawDropCes) DecimalId('$v')}
          : const <DecimalId>{},
      revision: revision,
    );
  }
}
