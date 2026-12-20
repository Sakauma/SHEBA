// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';

/// Semantic role of one ordered slot (`0..5`) in a user-approved [TeamTemplate].
enum SlotRole {
  fixedOwned('fixed_owned', '指定自有'),
  support('support', '助战'),
  adjustableBond('adjustable_bond', '可调羁绊位'),
  explicitEmpty('explicit_empty', '明确留空');

  const SlotRole(this.code, this.label);

  final String code;
  final String label;

  static SlotRole fromCode(String code) {
    for (final SlotRole r in values) {
      if (r.code == code) {
        return r;
      }
    }
    return SlotRole.adjustableBond;
  }
}

/// Servant preference classification separated cleanly into four disjoint policies.
enum ServantBondPolicy {
  required('required', '指定参战'),
  preferred('preferred', '优先'),
  normal('normal', '普通'),
  excluded('excluded', '排除');

  const ServantBondPolicy(this.code, this.label);

  final String code;
  final String label;

  static ServantBondPolicy fromCode(String code) {
    for (final ServantBondPolicy p in values) {
      if (p.code == code) {
        return p;
      }
    }
    return ServantBondPolicy.normal;
  }
}

/// Detailed local friend-support requirement preserved by [TeamTemplate] even
/// though upstream `engine.js` only models support slot position and CE.
final class SupportRequirementSpec {
  SupportRequirementSpec({
    this.svtId,
    this.label,
    this.requiredForm,
    this.minNpLevel,
    List<int>? minSkillLevels,
    this.requiredCeId,
    this.requireMlbCe = true,
    this.ceLabel,
  }) : minSkillLevels = minSkillLevels == null
            ? null
            : List<int>.unmodifiable(minSkillLevels);

  final DecimalId? svtId;
  final String? label;
  final int? requiredForm;
  final int? minNpLevel;
  final List<int>? minSkillLevels;
  final DecimalId? requiredCeId;
  final bool requireMlbCe;
  final String? ceLabel;

  Map<String, Object?> toJson() => <String, Object?>{
        if (svtId != null) 'svtId': svtId!.value,
        if (label != null) 'label': label,
        if (requiredForm != null) 'requiredForm': requiredForm,
        if (minNpLevel != null) 'minNpLevel': minNpLevel,
        if (minSkillLevels != null) 'minSkillLevels': minSkillLevels,
        if (requiredCeId != null) 'requiredCeId': requiredCeId!.value,
        'requireMlbCe': requireMlbCe,
        if (ceLabel != null) 'ceLabel': ceLabel,
      };

  factory SupportRequirementSpec.fromJson(Map<String, Object?> json) {
    final Object? rawSkills = json['minSkillLevels'];
    return SupportRequirementSpec(
      svtId: json['svtId'] is String ? DecimalId(json['svtId']! as String) : null,
      label: json['label'] as String?,
      requiredForm: (json['requiredForm'] as num?)?.toInt(),
      minNpLevel: (json['minNpLevel'] as num?)?.toInt(),
      minSkillLevels: rawSkills is List<Object?>
          ? <int>[for (final Object? s in rawSkills) (s! as num).toInt()]
          : null,
      requiredCeId: json['requiredCeId'] is String
          ? DecimalId(json['requiredCeId']! as String)
          : null,
      requireMlbCe: json['requireMlbCe'] as bool? ?? true,
      ceLabel: json['ceLabel'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SupportRequirementSpec &&
          other.svtId == svtId &&
          other.label == label &&
          other.requiredForm == requiredForm &&
          other.minNpLevel == minNpLevel &&
          other.requiredCeId == requiredCeId &&
          other.requireMlbCe == requireMlbCe &&
          other.ceLabel == ceLabel &&
          _listEq(other.minSkillLevels, minSkillLevels);

  @override
  int get hashCode => Object.hash(
        svtId,
        label,
        requiredForm,
        minNpLevel,
        requiredCeId,
        requireMlbCe,
        ceLabel,
        minSkillLevels == null ? null : Object.hashAll(minSkillLevels!),
      );
}

bool _listEq<T>(List<T>? a, List<T>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Ordered slot (`0..5`) inside a [TeamTemplate] with independent servant and
/// CE lock flags, Order-Change anchor protection, and explicit empty support.
final class TeamSlotSpec {
  TeamSlotSpec({
    required this.slotIndex,
    required this.role,
    bool? lockServant,
    this.lockCe = false,
    this.isOrderChangeAnchor = false,
    this.servantId,
    this.reservedCombatCost = 0,
    this.ceId,
    this.ceMlb = false,
    this.isEventDropCe = false,
    this.form,
    this.isGrand = false,
    this.rewardCeId,
    this.supportSpec,
  }) : lockServant = lockServant ??
            (role == SlotRole.fixedOwned ||
                role == SlotRole.explicitEmpty ||
                isOrderChangeAnchor) {
    if (slotIndex < 0 || slotIndex > 5) {
      throw RangeError.range(slotIndex, 0, 5, 'slotIndex');
    }
    if (reservedCombatCost < 0) {
      throw RangeError.value(
        reservedCombatCost,
        'reservedCombatCost',
        'must be >= 0',
      );
    }
  }

  final int slotIndex;
  final SlotRole role;
  final bool lockServant;
  final bool lockCe;

  /// True for combat/Order-Change anchor slots that must stay locked.
  final bool isOrderChangeAnchor;
  final DecimalId? servantId;

  /// Optional COST reservation when the user budgets a partial combat slot
  /// without selecting a specific servant yet (never treated as blank bond).
  final int reservedCombatCost;
  final DecimalId? ceId;
  final bool ceMlb;

  /// Marks an event-drop bonus CE that stays eligible even with 0 bond bonus.
  final bool isEventDropCe;
  final int? form;
  final bool isGrand;
  final DecimalId? rewardCeId;
  final SupportRequirementSpec? supportSpec;

  bool get isLockedCombatAnchor =>
      isOrderChangeAnchor || (role == SlotRole.fixedOwned && lockServant);

  TeamSlotSpec copyWith({
    SlotRole? role,
    bool? lockServant,
    bool? lockCe,
    bool? isOrderChangeAnchor,
    DecimalId? servantId,
    bool clearServantId = false,
    int? reservedCombatCost,
    DecimalId? ceId,
    bool clearCeId = false,
    bool? ceMlb,
    bool? isEventDropCe,
    int? form,
    bool clearForm = false,
    bool? isGrand,
    DecimalId? rewardCeId,
    bool clearRewardCeId = false,
    SupportRequirementSpec? supportSpec,
    bool clearSupportSpec = false,
  }) {
    final SlotRole nextRole = role ?? this.role;
    final bool nextAnchor = isOrderChangeAnchor ?? this.isOrderChangeAnchor;
    return TeamSlotSpec(
      slotIndex: slotIndex,
      role: nextRole,
      lockServant: lockServant ??
          (nextAnchor ||
              nextRole == SlotRole.fixedOwned ||
              nextRole == SlotRole.explicitEmpty ||
              this.lockServant),
      lockCe: lockCe ?? this.lockCe,
      isOrderChangeAnchor: nextAnchor,
      servantId: clearServantId ? null : (servantId ?? this.servantId),
      reservedCombatCost: reservedCombatCost ?? this.reservedCombatCost,
      ceId: clearCeId ? null : (ceId ?? this.ceId),
      ceMlb: ceMlb ?? this.ceMlb,
      isEventDropCe: isEventDropCe ?? this.isEventDropCe,
      form: clearForm ? null : (form ?? this.form),
      isGrand: isGrand ?? this.isGrand,
      rewardCeId: clearRewardCeId ? null : (rewardCeId ?? this.rewardCeId),
      supportSpec: clearSupportSpec ? null : (supportSpec ?? this.supportSpec),
    );
  }

  /// Projects a non-empty slot to a formal `engine.js` slot specification
  /// (`allowFixed15: false` enforced; `explicitEmpty` and cost-reserved combat
  /// slots must NEVER be converted into blank adjustable bond slots).
  BondFormationSlotSpec? toFormalEngineSlot() {
    if (role == SlotRole.explicitEmpty) {
      return null;
    }
    if (role == SlotRole.fixedOwned && servantId == null) {
      return null;
    }
    final String? lockedCeKey = (lockCe && ceId != null)
        ? '${ceId!.value}:${ceMlb ? 1 : 0}'
        : null;
    return BondFormationSlotSpec(
      lockedServantId:
          role == SlotRole.fixedOwned && lockServant ? servantId : null,
      isSupport: role == SlotRole.support,
      isGrand: isGrand,
      ceKey: lockedCeKey,
      rewardCeKey: rewardCeId == null ? null : '${rewardCeId!.value}:1',
      form: form,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'slotIndex': slotIndex,
        'role': role.code,
        'lockServant': lockServant,
        'lockCe': lockCe,
        'isOrderChangeAnchor': isOrderChangeAnchor,
        if (servantId != null) 'servantId': servantId!.value,
        'reservedCombatCost': reservedCombatCost,
        if (ceId != null) 'ceId': ceId!.value,
        'ceMlb': ceMlb,
        'isEventDropCe': isEventDropCe,
        if (form != null) 'form': form,
        'isGrand': isGrand,
        if (rewardCeId != null) 'rewardCeId': rewardCeId!.value,
        if (supportSpec != null) 'supportSpec': supportSpec!.toJson(),
      };

  factory TeamSlotSpec.fromJson(Map<String, Object?> json) => TeamSlotSpec(
        slotIndex: (json['slotIndex']! as num).toInt(),
        role: SlotRole.fromCode(json['role']! as String),
        lockServant: json['lockServant'] as bool?,
        lockCe: json['lockCe'] as bool? ?? false,
        isOrderChangeAnchor: json['isOrderChangeAnchor'] as bool? ?? false,
        servantId: json['servantId'] is String
            ? DecimalId(json['servantId']! as String)
            : null,
        reservedCombatCost: (json['reservedCombatCost'] as num?)?.toInt() ?? 0,
        ceId: json['ceId'] is String ? DecimalId(json['ceId']! as String) : null,
        ceMlb: json['ceMlb'] as bool? ?? false,
        isEventDropCe: json['isEventDropCe'] as bool? ?? false,
        form: (json['form'] as num?)?.toInt(),
        isGrand: json['isGrand'] as bool? ?? false,
        rewardCeId: json['rewardCeId'] is String
            ? DecimalId(json['rewardCeId']! as String)
            : null,
        supportSpec: json['supportSpec'] is Map<Object?, Object?>
            ? SupportRequirementSpec.fromJson(
                Map<String, Object?>.from(
                  json['supportSpec']! as Map<Object?, Object?>,
                ),
              )
            : null,
      );
}

/// User-approved reusable combat & backline template (`03-MODULES.md` § P3.02).
///
/// Tracks stable [templateId] and monotonic [revision] so P4 plans and P5
/// battle timelines always reference an immutable template revision.
final class TeamTemplate {
  TeamTemplate({
    required this.templateId,
    required this.revision,
    required this.name,
    required Set<String> questIds,
    required List<TeamSlotSpec> slots,
    this.mysticCodeId,
    this.maxPartyCost = 114,
    this.approved = true,
  })  : questIds = Set<String>.unmodifiable(questIds),
        slots = List<TeamSlotSpec>.unmodifiable(slots) {
    if (templateId.trim().isEmpty) {
      throw const FormatException('templateId must not be empty');
    }
    if (revision <= 0) {
      throw RangeError.value(revision, 'revision', 'revision must be >= 1');
    }
    if (maxPartyCost <= 0) {
      throw RangeError.value(maxPartyCost, 'maxPartyCost', 'must be > 0');
    }
    if (slots.isEmpty || slots.length > 6) {
      throw RangeError.range(slots.length, 1, 6, 'slots.length');
    }
  }

  final String templateId;
  final int revision;
  final String name;
  final Set<String> questIds;
  final List<TeamSlotSpec> slots;
  final DecimalId? mysticCodeId;
  final int maxPartyCost;
  final bool approved;

  bool appliesToQuest(String questId) =>
      questIds.isEmpty || questIds.contains(questId);

  TeamTemplate copyWith({
    int? revision,
    String? name,
    Set<String>? questIds,
    List<TeamSlotSpec>? slots,
    DecimalId? mysticCodeId,
    bool clearMysticCode = false,
    int? maxPartyCost,
    bool? approved,
  }) =>
      TeamTemplate(
        templateId: templateId,
        revision: revision ?? this.revision,
        name: name ?? this.name,
        questIds: questIds ?? this.questIds,
        slots: slots ?? this.slots,
        mysticCodeId:
            clearMysticCode ? null : (mysticCodeId ?? this.mysticCodeId),
        maxPartyCost: maxPartyCost ?? this.maxPartyCost,
        approved: approved ?? this.approved,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'templateId': templateId,
        'revision': revision,
        'name': name,
        'questIds': questIds.toList()..sort(),
        'slots': <Object?>[for (final TeamSlotSpec s in slots) s.toJson()],
        if (mysticCodeId != null) 'mysticCodeId': mysticCodeId!.value,
        'maxPartyCost': maxPartyCost,
        'approved': approved,
      };

  factory TeamTemplate.fromJson(Map<String, Object?> json) {
    final List<Object?> rawSlots =
        (json['slots'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> rawQuests =
        (json['questIds'] as List<Object?>?) ?? const <Object?>[];
    return TeamTemplate(
      templateId: json['templateId']! as String,
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      name: json['name'] as String? ?? '默认编队',
      questIds: <String>{for (final Object? q in rawQuests) '$q'},
      slots: <TeamSlotSpec>[
        for (final Object? s in rawSlots)
          TeamSlotSpec.fromJson(
            Map<String, Object?>.from(s! as Map<Object?, Object?>),
          ),
      ],
      mysticCodeId: json['mysticCodeId'] is String
          ? DecimalId(json['mysticCodeId']! as String)
          : null,
      maxPartyCost: (json['maxPartyCost'] as num?)?.toInt() ?? 114,
      approved: json['approved'] as bool? ?? true,
    );
  }
}

/// Account-scoped servant inclusion/priority/exclusion & switch-loss policy.
final class BondPlanningPolicy {
  BondPlanningPolicy({
    Set<DecimalId> requiredServants = const <DecimalId>{},
    Set<DecimalId> preferredServants = const <DecimalId>{},
    Set<DecimalId> excludedServants = const <DecimalId>{},
    Map<DecimalId, int> personalTargetRanks = const <DecimalId, int>{},
    this.switchLossTolerance = 0.0,
  })  : requiredServants = Set<DecimalId>.unmodifiable(requiredServants),
        preferredServants = Set<DecimalId>.unmodifiable(preferredServants),
        excludedServants = Set<DecimalId>.unmodifiable(excludedServants),
        personalTargetRanks =
            Map<DecimalId, int>.unmodifiable(personalTargetRanks) {
    if (switchLossTolerance < 0.0 || switchLossTolerance > 1.0) {
      throw RangeError(
        'switchLossTolerance must be within [0.0, 1.0], got $switchLossTolerance',
      );
    }
  }

  final Set<DecimalId> requiredServants;
  final Set<DecimalId> preferredServants;
  final Set<DecimalId> excludedServants;
  final Map<DecimalId, int> personalTargetRanks;

  /// Explicit fractional loss tolerance (`0.0` = zero loss; `0.01` = up to 1%)
  /// permitted when reducing switches while re-verifying all hard constraints.
  final double switchLossTolerance;

  ServantBondPolicy policyFor(DecimalId svtId) {
    if (requiredServants.contains(svtId)) return ServantBondPolicy.required;
    if (excludedServants.contains(svtId)) return ServantBondPolicy.excluded;
    if (preferredServants.contains(svtId)) return ServantBondPolicy.preferred;
    return ServantBondPolicy.normal;
  }

  BondPlanningPolicy copyWith({
    Set<DecimalId>? requiredServants,
    Set<DecimalId>? preferredServants,
    Set<DecimalId>? excludedServants,
    Map<DecimalId, int>? personalTargetRanks,
    double? switchLossTolerance,
  }) =>
      BondPlanningPolicy(
        requiredServants: requiredServants ?? this.requiredServants,
        preferredServants: preferredServants ?? this.preferredServants,
        excludedServants: excludedServants ?? this.excludedServants,
        personalTargetRanks: personalTargetRanks ?? this.personalTargetRanks,
        switchLossTolerance: switchLossTolerance ?? this.switchLossTolerance,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'requiredServants': <String>[
          for (final DecimalId id in requiredServants) id.value,
        ]..sort(),
        'preferredServants': <String>[
          for (final DecimalId id in preferredServants) id.value,
        ]..sort(),
        'excludedServants': <String>[
          for (final DecimalId id in excludedServants) id.value,
        ]..sort(),
        'personalTargetRanks': <String, int>{
          for (final MapEntry<DecimalId, int> e in personalTargetRanks.entries)
            e.key.value: e.value,
        },
        'switchLossTolerance': switchLossTolerance,
      };

  factory BondPlanningPolicy.fromJson(Map<String, Object?> json) {
    Set<DecimalId> readSet(String key) {
      final Object? raw = json[key];
      if (raw is! List<Object?>) return const <DecimalId>{};
      return <DecimalId>{for (final Object? v in raw) DecimalId('$v')};
    }

    final Map<DecimalId, int> targets = <DecimalId, int>{};
    final Object? rawTargets = json['personalTargetRanks'];
    if (rawTargets is Map<Object?, Object?>) {
      for (final MapEntry<Object?, Object?> e in rawTargets.entries) {
        if (e.key is String && e.value is num) {
          targets[DecimalId(e.key! as String)] = (e.value! as num).toInt();
        }
      }
    }

    return BondPlanningPolicy(
      requiredServants: readSet('requiredServants'),
      preferredServants: readSet('preferredServants'),
      excludedServants: readSet('excludedServants'),
      personalTargetRanks: targets,
      switchLossTolerance:
          (json['switchLossTolerance'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
