// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';
import 'formation.dart';
import 'session.dart';

/// Severity of a formation / CE / policy validation issue.
enum FormationIssueSeverity {
  warning,
  error,
}

/// Structured, actionable validation finding emitted by [FormationValidator].
final class FormationValidationIssue {
  const FormationValidationIssue({
    required this.code,
    required this.severity,
    required this.summary,
    this.slotIndex,
    this.relatedId,
  });

  final String code;
  final FormationIssueSeverity severity;
  final String summary;
  final int? slotIndex;
  final DecimalId? relatedId;
}

/// Craft essence definition with both bond and event-drop bonus metadata plus
/// mutual-exclusion series key (`03-MODULES.md` § P3.02 item 3).
final class CeRuleSpec {
  const CeRuleSpec({
    required this.ceId,
    required this.name,
    required this.cost,
    this.bondRatePercentNonMlb = 0,
    this.bondRatePercentMlb = 0,
    this.bondFlatNonMlb = 0,
    this.bondFlatMlb = 0,
    this.isEventDropCe = false,
    this.dropBonusPerStackNonMlb = 0,
    this.dropBonusPerStackMlb = 0,
    this.pointBonusPercentNonMlb = 0,
    this.pointBonusPercentMlb = 0,
    this.supportOnly = false,
    this.mutualExclusionGroup,
  });

  final DecimalId ceId;
  final String name;
  final int cost;
  final int bondRatePercentNonMlb;
  final int bondRatePercentMlb;
  final int bondFlatNonMlb;
  final int bondFlatMlb;

  /// True for event-drop / event-point bonus CEs that must remain selectable
  /// even when their bond bonus is 0.
  final bool isEventDropCe;
  final int dropBonusPerStackNonMlb;
  final int dropBonusPerStackMlb;
  final int pointBonusPercentNonMlb;
  final int pointBonusPercentMlb;
  final bool supportOnly;
  final String? mutualExclusionGroup;

  int bondRatePercent(bool isMlb) =>
      isMlb ? bondRatePercentMlb : bondRatePercentNonMlb;

  int bondFlat(bool isMlb) => isMlb ? bondFlatMlb : bondFlatNonMlb;

  int dropBonusPerStack(bool isMlb) =>
      isMlb ? dropBonusPerStackMlb : dropBonusPerStackNonMlb;

  int pointBonusPercent(bool isMlb) =>
      isMlb ? pointBonusPercentMlb : pointBonusPercentNonMlb;

  bool get hasAnyBondBonus =>
      bondRatePercentNonMlb > 0 ||
      bondRatePercentMlb > 0 ||
      bondFlatNonMlb > 0 ||
      bondFlatMlb > 0;

  bool get hasAnyEventBonus =>
      isEventDropCe ||
      dropBonusPerStackNonMlb > 0 ||
      dropBonusPerStackMlb > 0 ||
      pointBonusPercentNonMlb > 0 ||
      pointBonusPercentMlb > 0;
}

/// Concrete CE placement inside a 6-slot team (instance-level tracking).
final class CePlacement {
  const CePlacement({
    required this.slotIndex,
    required this.ceId,
    required this.isMlb,
    required this.isSupport,
  });

  final int slotIndex;
  final DecimalId ceId;
  final bool isMlb;
  final bool isSupport;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CePlacement &&
          other.slotIndex == slotIndex &&
          other.ceId == ceId &&
          other.isMlb == isMlb &&
          other.isSupport == isSupport;

  @override
  int get hashCode => Object.hash(slotIndex, ceId, isMlb, isSupport);
}

/// Result returned by [FormationValidator] before or after candidate synthesis.
final class FormationValidationResult {
  FormationValidationResult({
    required this.totalCost,
    required this.maxPartyCost,
    required List<FormationValidationIssue> issues,
  }) : issues = List<FormationValidationIssue>.unmodifiable(issues);

  final int totalCost;
  final int maxPartyCost;
  final List<FormationValidationIssue> issues;

  List<FormationValidationIssue> get errors => issues
      .where((i) => i.severity == FormationIssueSeverity.error)
      .toList(growable: false);

  List<FormationValidationIssue> get warnings => issues
      .where((i) => i.severity == FormationIssueSeverity.warning)
      .toList(growable: false);

  bool get isValid => errors.isEmpty;
}

/// Strict pre- and post-generation validator for P3.02 team templates, servant
/// policies, COST limits, quest restrictions, and instance-level CE multisets.
///
/// Fixes upstream `engine.js` `readCapture`'s `Set<0|1>` inventory collapse by
/// validating exact owned MLB & non-MLB copy counts per `(ceId, isMlb)`!
final class FormationValidator {
  const FormationValidator();

  /// Validates a [TeamTemplate] + [BondPlanningPolicy] BEFORE candidate
  /// generation, surfacing conflicts explicitly (never silently overriding!).
  FormationValidationResult validateTemplate({
    required TeamTemplate template,
    required BondPlanningPolicy policy,
    required BondCatalog catalog,
    required BondAccountOverview overview,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required BondQuestContext quest,
  }) {
    final List<FormationValidationIssue> issues = <FormationValidationIssue>[];

    if (!template.approved) {
      issues.add(
        const FormationValidationIssue(
          code: 'formation.template_not_approved',
          severity: FormationIssueSeverity.error,
          summary: '编队模板尚未经用户认可，禁止自动进入候选。',
        ),
      );
    }

    if (!template.appliesToQuest(quest.questId)) {
      issues.add(
        FormationValidationIssue(
          code: 'formation.quest_not_applicable',
          severity: FormationIssueSeverity.error,
          summary: '当前编队模板未绑定至所选关卡 ${quest.questId}。',
        ),
      );
    }

    // 1. Policy conflict: required ∩ excluded MUST be surfaced explicitly!
    for (final DecimalId id in policy.requiredServants) {
      if (policy.excludedServants.contains(id)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.policy_required_excluded_conflict',
            severity: FormationIssueSeverity.error,
            summary: '从者 ${id.value} 同时处于「指定参战」与「排除」列表，请手动解除冲突。',
            relatedId: id,
          ),
        );
      }
    }

    // 2. Slot ordering, explicitEmpty integrity, support uniqueness, anchor lock.
    int supportCount = 0;
    int adjustableSlots = 0;
    final Set<DecimalId> lockedServants = <DecimalId>{};
    final List<CePlacement> lockedOwnedCes = <CePlacement>[];
    int fixedCost = 0;

    final Map<DecimalId, ResolvedServantBond> bondById =
        <DecimalId, ResolvedServantBond>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s,
    };

    for (int idx = 0; idx < template.slots.length; idx++) {
      final TeamSlotSpec slot = template.slots[idx];
      if (slot.slotIndex != idx) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.slot_order_invalid',
            severity: FormationIssueSeverity.error,
            summary: '槽位顺序编号不一致（第 ${idx + 1} 位声明为 ${slot.slotIndex}）。',
            slotIndex: idx,
          ),
        );
      }

      if (slot.isOrderChangeAnchor &&
          (slot.role != SlotRole.fixedOwned || !slot.lockServant)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.anchor_must_be_locked',
            severity: FormationIssueSeverity.error,
            summary: '第 ${idx + 1} 位为换人/核心锚点，必须锁定自有从者。',
            slotIndex: idx,
          ),
        );
      }

      switch (slot.role) {
        case SlotRole.support:
          supportCount++;
          if (slot.servantId != null) {
            issues.add(
              FormationValidationIssue(
                code: 'formation.support_owns_servant_id',
                severity: FormationIssueSeverity.error,
                summary: '第 ${idx + 1} 位助战槽位不得填入自有从者 ID。',
                slotIndex: idx,
              ),
            );
          }
          break;
        case SlotRole.explicitEmpty:
          if (slot.servantId != null || slot.ceId != null) {
            issues.add(
              FormationValidationIssue(
                code: 'formation.explicit_empty_not_blank',
                severity: FormationIssueSeverity.error,
                summary: '第 ${idx + 1} 位标记为「明确留空」，不得同时配置从者或礼装。',
                slotIndex: idx,
              ),
            );
          }
          break;
        case SlotRole.adjustableBond:
          adjustableSlots++;
          if (slot.ceId != null) {
            lockedOwnedCes.add(
              CePlacement(
                slotIndex: idx,
                ceId: slot.ceId!,
                isMlb: slot.ceMlb,
                isSupport: false,
              ),
            );
          }
          break;
        case SlotRole.fixedOwned:
          if (slot.servantId != null) {
            final DecimalId svtId = slot.servantId!;
            if (!lockedServants.add(svtId)) {
              issues.add(
                FormationValidationIssue(
                  code: 'formation.duplicate_servant',
                  severity: FormationIssueSeverity.error,
                  summary: '从者 ${svtId.value} 在同一编队中重复出现。',
                  slotIndex: idx,
                  relatedId: svtId,
                ),
              );
            }
            if (policy.excludedServants.contains(svtId)) {
              issues.add(
                FormationValidationIssue(
                  code: 'formation.locked_servant_excluded_conflict',
                  severity: FormationIssueSeverity.error,
                  summary: '第 ${idx + 1} 位锁定的从者 ${svtId.value} 被列入排除名单，无法静默解除。',
                  slotIndex: idx,
                  relatedId: svtId,
                ),
              );
            }
            final BondServantCatalog? meta = catalog.servantsById[svtId];
            final ResolvedServantBond? bond = bondById[svtId];
            if (meta == null) {
              issues.add(
                FormationValidationIssue(
                  code: 'formation.unknown_servant',
                  severity: FormationIssueSeverity.error,
                  summary: '第 ${idx + 1} 位锁定从者 ${svtId.value} 不在当前游戏资料目录中。',
                  slotIndex: idx,
                  relatedId: svtId,
                ),
              );
            } else {
              fixedCost += meta.cost;
              if (quest.allowedClassIds.isNotEmpty &&
                  !quest.allowedClassIds.contains(meta.classId)) {
                issues.add(
                  FormationValidationIssue(
                    code: 'formation.quest_class_restricted',
                    severity: FormationIssueSeverity.error,
                    summary: '${meta.name} 不符合该关卡职阶限制。',
                    slotIndex: idx,
                    relatedId: svtId,
                  ),
                );
              }
            }
            if (bond != null &&
                bond.inStorage &&
                svtId != BondConstants.mashSvtId) {
              issues.add(
                FormationValidationIssue(
                  code: 'formation.servant_in_storage',
                  severity: FormationIssueSeverity.error,
                  summary: '第 ${idx + 1} 位从者 ${svtId.value} 位于灵基保管室，默认不可直接部署。',
                  slotIndex: idx,
                  relatedId: svtId,
                ),
              );
            }
          } else {
            // Partial planning: user reserved combat cost without picking a servant.
            fixedCost += slot.reservedCombatCost;
          }

          if (slot.ceId != null) {
            lockedOwnedCes.add(
              CePlacement(
                slotIndex: idx,
                ceId: slot.ceId!,
                isMlb: slot.ceMlb,
                isSupport: false,
              ),
            );
          }
          break;
      }
    }

    if (supportCount > 1) {
      issues.add(
        const FormationValidationIssue(
          code: 'formation.multiple_support_slots',
          severity: FormationIssueSeverity.error,
          summary: '每套编队至多允许 1 个助战槽位。',
        ),
      );
    }

    // Check required servants not already locked fit within adjustable slots.
    final int unlockedRequiredCount = policy.requiredServants
        .where((DecimalId id) => !lockedServants.contains(id))
        .length;
    if (unlockedRequiredCount > adjustableSlots) {
      issues.add(
        FormationValidationIssue(
          code: 'formation.required_servants_exceed_slots',
          severity: FormationIssueSeverity.error,
          summary:
              '指定参战从者需占用 $unlockedRequiredCount 个可调位，但模板仅提供 $adjustableSlots 个可调位。',
        ),
      );
    }

    // 3. Instance-level CE multiset & mutual-exclusion check for locked CEs.
    final int ceCost = _validateOwnedCePlacements(
      placements: lockedOwnedCes,
      ceRules: ceRules,
      ceStockById: ceStockById,
      issues: issues,
    );

    final int totalFixedCost = fixedCost + ceCost;
    final int effectiveMaxCost = template.maxPartyCost < quest.maxCost
        ? template.maxPartyCost
        : quest.maxCost;
    if (totalFixedCost > effectiveMaxCost) {
      issues.add(
        FormationValidationIssue(
          code: 'formation.cost_exceeded',
          severity: FormationIssueSeverity.error,
          summary: '锁定编队 COST 已达 $totalFixedCost，超过上限 $effectiveMaxCost。',
        ),
      );
    }

    return FormationValidationResult(
      totalCost: totalFixedCost,
      maxPartyCost: effectiveMaxCost,
      issues: issues,
    );
  }

  /// Validates a fully materialized 6-slot candidate (members + CEs) AFTER
  /// candidate construction or switch-reduction, enforcing exact owned CE
  /// multiset counts, mutual exclusions, COST, policy locks, and slot order.
  FormationValidationResult validateMaterializedTeam({
    required TeamTemplate template,
    required BondPlanningPolicy policy,
    required List<DecimalId?> members,
    required List<CePlacement> cePlacements,
    required BondCatalog catalog,
    required BondAccountOverview overview,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required BondQuestContext quest,
  }) {
    final List<FormationValidationIssue> issues = <FormationValidationIssue>[];

    if (members.length != template.slots.length) {
      issues.add(
        FormationValidationIssue(
          code: 'formation.slot_count_mismatch',
          severity: FormationIssueSeverity.error,
          summary: '候选阵容长度 ${members.length} 与模板槽位数 ${template.slots.length} 不一致。',
        ),
      );
    }

    final Map<DecimalId, ResolvedServantBond> bondById =
        <DecimalId, ResolvedServantBond>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s,
    };

    final Set<DecimalId> seenOwned = <DecimalId>{};
    int servantCost = 0;

    final int count = members.length < template.slots.length
        ? members.length
        : template.slots.length;
    for (int i = 0; i < count; i++) {
      final TeamSlotSpec slot = template.slots[i];
      final DecimalId? member = members[i];

      if (slot.role == SlotRole.explicitEmpty) {
        if (member != null) {
          issues.add(
            FormationValidationIssue(
              code: 'formation.explicit_empty_violated',
              severity: FormationIssueSeverity.error,
              summary: '明确留空的第 ${i + 1} 位被填入从者 ${member.value}。',
              slotIndex: i,
              relatedId: member,
            ),
          );
        }
        continue;
      }

      if (slot.role == SlotRole.support) {
        if (member != null) {
          issues.add(
            FormationValidationIssue(
              code: 'formation.support_slot_violated',
              severity: FormationIssueSeverity.error,
              summary: '助战槽位（第 ${i + 1} 位）不得填入自有从者。',
              slotIndex: i,
              relatedId: member,
            ),
          );
        }
        continue;
      }

      if (slot.role == SlotRole.fixedOwned) {
        if (slot.servantId != null && member != slot.servantId) {
          issues.add(
            FormationValidationIssue(
              code: 'formation.locked_slot_mutated',
              severity: FormationIssueSeverity.error,
              summary: '第 ${i + 1} 位锁定从者 ${slot.servantId!.value} 被擅自替换。',
              slotIndex: i,
              relatedId: slot.servantId,
            ),
          );
        }
        if (slot.servantId == null) {
          if (member != null) {
            issues.add(
              FormationValidationIssue(
                code: 'formation.reserved_combat_slot_filled',
                severity: FormationIssueSeverity.error,
                summary: '第 ${i + 1} 位为预留战斗位，不可被当作空白羁绊位自动填人。',
                slotIndex: i,
                relatedId: member,
              ),
            );
          } else {
            servantCost += slot.reservedCombatCost;
          }
          continue;
        }
      }

      if (member == null) continue;

      if (!seenOwned.add(member)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.duplicate_servant',
            severity: FormationIssueSeverity.error,
            summary: '从者 ${member.value} 在同一队伍中出现多次。',
            slotIndex: i,
            relatedId: member,
          ),
        );
      }

      if (policy.excludedServants.contains(member)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.excluded_servant_deployed',
            severity: FormationIssueSeverity.error,
            summary: '已排除从者 ${member.value} 不得编入候选队伍。',
            slotIndex: i,
            relatedId: member,
          ),
        );
      }

      final BondServantCatalog? meta = catalog.servantsById[member];
      if (meta == null) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.unknown_servant',
            severity: FormationIssueSeverity.error,
            summary: '从者 ${member.value} 不在当前资料目录中。',
            slotIndex: i,
            relatedId: member,
          ),
        );
      } else {
        servantCost += meta.cost;
        if (quest.allowedClassIds.isNotEmpty &&
            !quest.allowedClassIds.contains(meta.classId)) {
          issues.add(
            FormationValidationIssue(
              code: 'formation.quest_class_restricted',
              severity: FormationIssueSeverity.error,
              summary: '${meta.name} 不符合关卡职阶限制。',
              slotIndex: i,
              relatedId: member,
            ),
          );
        }
      }

      final ResolvedServantBond? bond = bondById[member];
      if (bond != null &&
          bond.inStorage &&
          member != BondConstants.mashSvtId) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.servant_in_storage',
            severity: FormationIssueSeverity.error,
            summary: '保管室从者 ${member.value} 不得自动编入可部署阵容。',
            slotIndex: i,
            relatedId: member,
          ),
        );
      }
    }

    // Verify every required servant is present in the materialized team.
    for (final DecimalId reqId in policy.requiredServants) {
      if (!seenOwned.contains(reqId)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.required_servant_missing',
            severity: FormationIssueSeverity.error,
            summary: '指定参战从者 ${reqId.value} 未出现在候选队伍中。',
            relatedId: reqId,
          ),
        );
      }
    }

    // Verify locked CEs on template slots are preserved intact.
    final Map<int, CePlacement> placementBySlot = <int, CePlacement>{
      for (final CePlacement p in cePlacements) p.slotIndex: p,
    };
    for (final TeamSlotSpec slot in template.slots) {
      final CePlacement? placed = placementBySlot[slot.slotIndex];
      if (slot.role == SlotRole.explicitEmpty && placed != null) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.explicit_empty_ce_violated',
            severity: FormationIssueSeverity.error,
            summary: '明确留空的第 ${slot.slotIndex + 1} 位不得装备礼装。',
            slotIndex: slot.slotIndex,
          ),
        );
      }
      if (slot.role == SlotRole.adjustableBond &&
          slot.slotIndex < members.length &&
          members[slot.slotIndex] == null &&
          placed != null) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.ce_on_empty_slot',
            severity: FormationIssueSeverity.error,
            summary: '未配置从者的第 ${slot.slotIndex + 1} 位不得单独装备礼装。',
            slotIndex: slot.slotIndex,
          ),
        );
      }
      if (slot.lockCe && slot.ceId != null) {
        if (placed == null ||
            placed.ceId != slot.ceId ||
            placed.isMlb != slot.ceMlb) {
          issues.add(
            FormationValidationIssue(
              code: 'formation.locked_ce_mutated',
              severity: FormationIssueSeverity.error,
              summary: '第 ${slot.slotIndex + 1} 位锁定礼装 ${slot.ceId!.value} 未保持原配置。',
              slotIndex: slot.slotIndex,
              relatedId: slot.ceId,
            ),
          );
        }
      }
    }

    // Validate owned CE multiset counts (support CEs stay independent!).
    final List<CePlacement> ownedCes = cePlacements
        .where((CePlacement p) => !p.isSupport)
        .toList(growable: false);
    final int ceCost = _validateOwnedCePlacements(
      placements: ownedCes,
      ceRules: ceRules,
      ceStockById: ceStockById,
      issues: issues,
    );

    final int totalCost = servantCost + ceCost;
    final int effectiveMaxCost = template.maxPartyCost < quest.maxCost
        ? template.maxPartyCost
        : quest.maxCost;
    if (totalCost > effectiveMaxCost) {
      issues.add(
        FormationValidationIssue(
          code: 'formation.cost_exceeded',
          severity: FormationIssueSeverity.error,
          summary: '队伍总 COST $totalCost 超过上限 $effectiveMaxCost。',
        ),
      );
    }

    return FormationValidationResult(
      totalCost: totalCost,
      maxPartyCost: effectiveMaxCost,
      issues: issues,
    );
  }

  int _validateOwnedCePlacements({
    required List<CePlacement> placements,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required List<FormationValidationIssue> issues,
  }) {
    final Map<(DecimalId, bool), int> usedCounts = <(DecimalId, bool), int>{};
    final Set<String> usedExclusionGroups = <String>{};
    int totalCeCost = 0;

    for (final CePlacement placement in placements) {
      final CeRuleSpec? rule = ceRules[placement.ceId];
      if (rule == null) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.unknown_ce',
            severity: FormationIssueSeverity.error,
            summary: '第 ${placement.slotIndex + 1} 位礼装 ${placement.ceId.value} 缺少目录定义。',
            slotIndex: placement.slotIndex,
            relatedId: placement.ceId,
          ),
        );
        continue;
      }
      if (rule.supportOnly) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.support_only_ce_on_owned',
            severity: FormationIssueSeverity.error,
            summary: '礼装 ${rule.name} 仅限助战位，不可配置于自有槽位。',
            slotIndex: placement.slotIndex,
            relatedId: placement.ceId,
          ),
        );
      }
      totalCeCost += rule.cost;

      if (rule.mutualExclusionGroup != null &&
          !usedExclusionGroups.add(rule.mutualExclusionGroup!)) {
        issues.add(
          FormationValidationIssue(
            code: 'formation.ce_mutual_exclusion_conflict',
            severity: FormationIssueSeverity.error,
            summary: '礼装 ${rule.name} 与同队已有礼装属于互斥系列（${rule.mutualExclusionGroup}）。',
            slotIndex: placement.slotIndex,
            relatedId: placement.ceId,
          ),
        );
      }

      final (DecimalId, bool) key = (placement.ceId, placement.isMlb);
      usedCounts[key] = (usedCounts[key] ?? 0) + 1;
    }

    for (final MapEntry<(DecimalId, bool), int> entry in usedCounts.entries) {
      final (DecimalId ceId, bool isMlb) = entry.key;
      final int needed = entry.value;
      final BondCraftEssenceStockInput? stock = ceStockById[ceId];
      final int available = stock == null
          ? 0
          : (isMlb ? stock.mlbCount : stock.nonMlbCount);
      if (needed > available) {
        final String stateLabel = isMlb ? '满破' : '未满破';
        final String name = ceRules[ceId]?.name ?? ceId.value;
        issues.add(
          FormationValidationIssue(
            code: 'formation.ce_instance_insufficient',
            severity: FormationIssueSeverity.error,
            summary:
                '同队需要 $needed 张$stateLabel「$name」，但当前账号仅持有 $available 张（不可同队重复占用）。',
            relatedId: ceId,
          ),
        );
      }
    }

    return totalCeCost;
  }
}
