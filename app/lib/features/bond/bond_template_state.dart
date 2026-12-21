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
    List<TeamTemplate>? templates,
    BondPlanningPolicy? policy,
    this.previewQuestId = 'quest_preview_default',
    this.previewBaseBond = 1318,
    this.previewApCost = 40,
    Set<DecimalId> eventDropCeIds = const <DecimalId>{},
    this.revision = 0,
  }) : templates = List<TeamTemplate>.unmodifiable(
         templates != null && templates.isNotEmpty
             ? templates
             : <TeamTemplate>[template ?? defaultTemplate()],
       ),
       policy = policy ?? BondPlanningPolicy(),
       eventDropCeIds = Set<DecimalId>.unmodifiable(eventDropCeIds);

  static const String planId = 'bond_team_templates';
  static const String ruleVersion = 'p3.02-v1';

  /// Ordered account templates. The first entry is the compatibility
  /// [template] view; controller resolvers may reorder a copy so the actively
  /// selected template is first for editing and candidate preview.
  final List<TeamTemplate> templates;
  TeamTemplate get template => templates.first;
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
    List<TeamTemplate>? templates,
    BondPlanningPolicy? policy,
    String? previewQuestId,
    int? previewBaseBond,
    int? previewApCost,
    Set<DecimalId>? eventDropCeIds,
    int? revision,
  }) => BondTemplateState(
    templates:
        templates ??
        (template == null
            ? this.templates
            : <TeamTemplate>[template, ...this.templates.skip(1)]),
    policy: policy ?? this.policy,
    previewQuestId: previewQuestId ?? this.previewQuestId,
    previewBaseBond: previewBaseBond ?? this.previewBaseBond,
    previewApCost: previewApCost ?? this.previewApCost,
    eventDropCeIds: eventDropCeIds ?? this.eventDropCeIds,
    revision: revision ?? this.revision,
  );

  String toInputsJson() => jsonEncode(<String, Object?>{
    'template': template.toJson(),
    'templates': <Object?>[
      for (final TeamTemplate item in templates) item.toJson(),
    ],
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
    final Object? rawTpls = map['templates'];
    final Object? rawPolicy = map['policy'];
    final Object? rawDropCes = map['eventDropCeIds'];

    return BondTemplateState(
      templates: rawTpls is List<Object?> && rawTpls.isNotEmpty
          ? <TeamTemplate>[
              for (final Object? raw in rawTpls)
                if (raw is Map<Object?, Object?>)
                  TeamTemplate.fromJson(Map<String, Object?>.from(raw)),
            ]
          : rawTpl is Map<Object?, Object?>
          ? <TeamTemplate>[
              TeamTemplate.fromJson(Map<String, Object?>.from(rawTpl)),
            ]
          : null,
      policy: rawPolicy is Map<Object?, Object?>
          ? BondPlanningPolicy.fromJson(Map<String, Object?>.from(rawPolicy))
          : BondPlanningPolicy(),
      previewQuestId:
          map['previewQuestId'] as String? ?? 'quest_preview_default',
      previewBaseBond: (map['previewBaseBond'] as num?)?.toInt() ?? 1318,
      previewApCost: (map['previewApCost'] as num?)?.toInt() ?? 40,
      eventDropCeIds: rawDropCes is List<Object?>
          ? <DecimalId>{for (final Object? v in rawDropCes) DecimalId('$v')}
          : const <DecimalId>{},
      revision: revision,
    );
  }
}
