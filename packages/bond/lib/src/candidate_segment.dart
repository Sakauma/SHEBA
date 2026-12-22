// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'catalog.dart';
import 'formation.dart';
import 'reward.dart';
import 'session.dart';
import 'validator.dart';

/// Expiring bond-boost teapot batch (星见之茶壶) tracked by UTC expiry.
final class TeaBatch {
  TeaBatch({
    required this.batchId,
    required this.quantity,
    required this.expiresAtUtc,
    this.multiplier = 2,
  }) {
    if (batchId.trim().isEmpty) {
      throw const FormatException('batchId must not be empty');
    }
    if (quantity < 0) {
      throw RangeError.value(quantity, 'quantity', 'must be >= 0');
    }
    if (multiplier < 2) {
      throw RangeError.value(multiplier, 'multiplier', 'must be >= 2');
    }
    if (!expiresAtUtc.isUtc) {
      throw const FormatException('expiresAtUtc must be UTC');
    }
  }

  final String batchId;
  final int quantity;
  final DateTime expiresAtUtc;
  final int multiplier;

  /// Returns true ONLY when remaining quantity > 0 AND [atUtc] has not passed
  /// [expiresAtUtc]. Expired tea batches NEVER enter subsequent runs.
  bool isUsableAt(DateTime atUtc) {
    final DateTime utc = atUtc.toUtc();
    return quantity > 0 && !utc.isAfter(expiresAtUtc);
  }

  TeaBatch consume(int used) {
    if (used < 0 || used > quantity) {
      throw RangeError.range(used, 0, quantity, 'used');
    }
    return TeaBatch(
      batchId: batchId,
      quantity: quantity - used,
      expiresAtUtc: expiresAtUtc,
      multiplier: multiplier,
    );
  }
}

/// Event that splits a candidate segment into the next re-evaluated phase.
enum SegmentBoundaryKind {
  nextBondRank,
  personalTargetCap,
  unlockedCap,
  teaExpiry,
  runLimit,
}

/// Exact run-count boundary at which the next P4/bond segment must re-evaluate.
final class SegmentBoundary {
  const SegmentBoundary({
    required this.kind,
    required this.runsUntilBoundary,
    required this.description,
    this.triggerServantId,
    this.triggerRank,
  });

  final SegmentBoundaryKind kind;
  final int runsUntilBoundary;
  final String description;
  final DecimalId? triggerServantId;
  final int? triggerRank;
}

/// Aggregated event-drop & point bonus profile contributed by a candidate's CEs.
final class CandidateMaterialProfile {
  const CandidateMaterialProfile({
    this.eventDropBonusPerStack = 0,
    this.eventPointBonusPercent = 0,
  });

  final int eventDropBonusPerStack;
  final int eventPointBonusPercent;
}

/// Comparable, Pareto-undominated single-quest candidate segment delivered to
/// P4 (`03-MODULES.md` § P3.02 item 4).
final class CandidateSegment {
  CandidateSegment({
    required this.segmentId,
    required this.questRef,
    required this.templateId,
    required this.templateRevision,
    required List<DecimalId?> members,
    required List<CePlacement> ceInstances,
    this.support,
    required this.cost,
    required this.materialProfile,
    required Map<DecimalId, int> bondByGroup,
    required Map<DecimalId, int> overflowBondByGroup,
    this.teaBatchId,
    this.teaMultiplier = 1,
    required this.nextBoundary,
    required this.projectedQuartzAtBoundary,
    required List<String> crossedRewardIdsAtBoundary,
    required List<String> constraints,
    required this.provenance,
  })  : members = List<DecimalId?>.unmodifiable(members),
        ceInstances = List<CePlacement>.unmodifiable(ceInstances),
        bondByGroup = Map<DecimalId, int>.unmodifiable(bondByGroup),
        overflowBondByGroup =
            Map<DecimalId, int>.unmodifiable(overflowBondByGroup),
        crossedRewardIdsAtBoundary =
            List<String>.unmodifiable(crossedRewardIdsAtBoundary),
        constraints = List<String>.unmodifiable(constraints);

  final String segmentId;
  final String questRef;
  final String templateId;
  final int templateRevision;

  /// Exact 6-slot member vector preserving `explicitEmpty` & `support` positions.
  final List<DecimalId?> members;
  final List<CePlacement> ceInstances;
  final SupportRequirementSpec? support;
  final int cost;
  final CandidateMaterialProfile materialProfile;

  /// Effective per-run bond gain by shared `bondGroupId`, truncated strictly
  /// within `min(unlockedMaxRank, personalTargetRank)`.
  final Map<DecimalId, int> bondByGroup;

  /// Per-run excess bond earned by locked core servants already past their
  /// personal target (tracked separately without dropping their core slot).
  final Map<DecimalId, int> overflowBondByGroup;

  final String? teaBatchId;
  final int teaMultiplier;
  final SegmentBoundary nextBoundary;
  final int projectedQuartzAtBoundary;
  final List<String> crossedRewardIdsAtBoundary;
  final List<String> constraints;
  final String provenance;

  int get totalEffectiveBondPerRun =>
      bondByGroup.values.fold<int>(0, (int a, int b) => a + b);

  int get totalOverflowBondPerRun =>
      overflowBondByGroup.values.fold<int>(0, (int a, int b) => a + b);

  /// Stable fingerprint distinguishing two teams for switch counting (changes
  /// in servants, slot positions, or CEs count as a team switch; tea toggle alone
  /// is tracked separately via [teaBatchId]).
  String get formationFingerprint {
    final String memberKey =
        members.map((DecimalId? id) => id?.value ?? '_').join(',');
    final List<String> ceKeys = <String>[
      for (final CePlacement c in ceInstances)
        '${c.slotIndex}:${c.ceId.value}:${c.isMlb ? 1 : 0}:${c.isSupport ? 'S' : 'O'}',
    ]..sort();
    return '$templateId@$templateRevision|$memberKey|${ceKeys.join(';')}';
  }
}

/// Output of [CandidateSegmentGenerator.generateCandidates].
final class CandidateGenerationResult {
  CandidateGenerationResult({
    required this.templateValidation,
    required List<CandidateSegment> candidates,
    required List<FormationValidationIssue> diagnostics,
    this.truncated = false,
    this.truncationReason,
  })  : candidates = List<CandidateSegment>.unmodifiable(candidates),
        diagnostics = List<FormationValidationIssue>.unmodifiable(diagnostics);

  final FormationValidationResult templateValidation;
  final List<CandidateSegment> candidates;
  final List<FormationValidationIssue> diagnostics;
  /// True when an explicit resource bound, pool bound, or cancellation stopped
  /// exhaustive candidate enumeration. Callers may only present feasible
  /// candidates as provisional, never proven-optimal or proven-infeasible.
  final bool truncated;
  final String? truncationReason;

  bool get hasValidCandidates =>
      templateValidation.isValid && candidates.isNotEmpty;
}

/// Stateful simulation snapshot carried across sequential quest segments so
/// cross-quest bond milestones count strictly once and expired teas drop out.
final class BondSimulationState {
  BondSimulationState({
    required Map<DecimalId, int> pointsByGroup,
    required Map<DecimalId, int> rankByGroup,
    required Map<DecimalId, int> unlockedCapByGroup,
    required Set<String> claimedRewardIds,
    required List<TeaBatch> teaBatches,
  })  : pointsByGroup = Map<DecimalId, int>.unmodifiable(pointsByGroup),
        rankByGroup = Map<DecimalId, int>.unmodifiable(rankByGroup),
        unlockedCapByGroup =
            Map<DecimalId, int>.unmodifiable(unlockedCapByGroup),
        claimedRewardIds = Set<String>.unmodifiable(claimedRewardIds),
        teaBatches = List<TeaBatch>.unmodifiable(teaBatches);

  factory BondSimulationState.fromOverview(
    BondAccountOverview overview, {
    List<TeaBatch> teaBatches = const <TeaBatch>[],
  }) {
    final Map<DecimalId, int> pts = <DecimalId, int>{};
    final Map<DecimalId, int> rnks = <DecimalId, int>{};
    final Map<DecimalId, int> caps = <DecimalId, int>{};
    for (final ResolvedServantBond s in overview.servants) {
      final int? p = s.points.valueOrNull;
      final int? r = s.rank.valueOrNull;
      final int? c = s.unlockedMaxRank.valueOrNull;
      if (p != null && r != null && c != null) {
        pts[s.bondGroupId] = p;
        rnks[s.bondGroupId] = r;
        caps[s.bondGroupId] = c;
      }
    }
    return BondSimulationState(
      pointsByGroup: pts,
      rankByGroup: rnks,
      unlockedCapByGroup: caps,
      claimedRewardIds: const <String>{},
      teaBatches: teaBatches,
    );
  }

  final Map<DecimalId, int> pointsByGroup;
  final Map<DecimalId, int> rankByGroup;
  final Map<DecimalId, int> unlockedCapByGroup;
  final Set<String> claimedRewardIds;
  final List<TeaBatch> teaBatches;
}

/// Result of applying one segment for [runs] against [BondSimulationState].
final class SegmentApplicationResult {
  SegmentApplicationResult({
    required this.nextState,
    required this.effectiveBondGained,
    required this.quartzEarned,
    required List<ProjectedBondRewardEvent> newlyClaimedRewards,
  }) : newlyClaimedRewards =
            List<ProjectedBondRewardEvent>.unmodifiable(newlyClaimedRewards);

  final BondSimulationState nextState;
  final int effectiveBondGained;
  final int quartzEarned;
  final List<ProjectedBondRewardEvent> newlyClaimedRewards;
}

/// Generates Pareto-undominated [CandidateSegment]s for a quest & template
/// enforcing locked combat slots, explicit empty slots, instance-level CE
/// multisets, COST cap, non-bond event-drop CEs, and tea batch validity.
final class CandidateSegmentGenerator {
  const CandidateSegmentGenerator({
    this.validator = const FormationValidator(),
  });

  final FormationValidator validator;

  /// Generates multiple comparable Pareto-undominated [CandidateSegment]s.
  CandidateGenerationResult generateCandidates({
    required TeamTemplate template,
    required BondPlanningPolicy policy,
    required BondCatalog catalog,
    required BondAccountOverview overview,
    required BondQuestContext quest,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required DateTime runAtUtc,
    BondSimulationState? currentState,
    List<TeaBatch> teaBatches = const <TeaBatch>[],
    int maxRunsInWindow = 50,
    int? maxCandidateServantsPool,
    int? maxCombinations,
    int? maxCandidateSegments,
    bool Function()? shouldCancel,
  }) {
    if (!runAtUtc.isUtc) {
      throw const FormatException('runAtUtc must be UTC');
    }

    final FormationValidationResult preValidation = validator.validateTemplate(
      template: template,
      policy: policy,
      catalog: catalog,
      overview: overview,
      ceRules: ceRules,
      ceStockById: ceStockById,
      quest: quest,
    );

    if (!preValidation.isValid) {
      return CandidateGenerationResult(
        templateValidation: preValidation,
        candidates: const <CandidateSegment>[],
        diagnostics: preValidation.issues,
      );
    }

    final BondSimulationState simState = currentState ??
        BondSimulationState.fromOverview(overview, teaBatches: teaBatches);
    final List<TeaBatch> activeTeas = (currentState?.teaBatches ?? teaBatches)
        .where((TeaBatch b) => b.isUsableAt(runAtUtc))
        .toList(growable: false)
      ..sort((a, b) => a.expiresAtUtc.compareTo(b.expiresAtUtc));

    final Map<DecimalId, ResolvedServantBond> bondById =
        <DecimalId, ResolvedServantBond>{
      for (final ResolvedServantBond s in overview.servants) s.svtId: s,
    };

    // Identify locked slots, adjustable slots, support slot, and free CE slots.
    final Set<DecimalId> lockedServantIds = <DecimalId>{};
    final List<int> adjustableSlotIndices = <int>[];
    final List<int> freeOwnedCeSlots = <int>[];
    final List<CePlacement> baseCePlacements = <CePlacement>[];
    SupportRequirementSpec? supportSpec;

    for (final TeamSlotSpec slot in template.slots) {
      if (slot.role == SlotRole.support) {
        supportSpec = slot.supportSpec;
        if (slot.ceId != null) {
          baseCePlacements.add(
            CePlacement(
              slotIndex: slot.slotIndex,
              ceId: slot.ceId!,
              isMlb: slot.ceMlb,
              isSupport: true,
            ),
          );
        } else if (slot.supportSpec?.requiredCeId != null) {
          baseCePlacements.add(
            CePlacement(
              slotIndex: slot.slotIndex,
              ceId: slot.supportSpec!.requiredCeId!,
              isMlb: slot.supportSpec!.requireMlbCe,
              isSupport: true,
            ),
          );
        }
        continue;
      }
      if (slot.role == SlotRole.explicitEmpty) {
        continue;
      }
      if (slot.role == SlotRole.fixedOwned && slot.servantId != null) {
        lockedServantIds.add(slot.servantId!);
      } else if (slot.role == SlotRole.adjustableBond) {
        adjustableSlotIndices.add(slot.slotIndex);
      }

      if (slot.lockCe && slot.ceId != null) {
        baseCePlacements.add(
          CePlacement(
            slotIndex: slot.slotIndex,
            ceId: slot.ceId!,
            isMlb: slot.ceMlb,
            isSupport: false,
          ),
        );
      } else if (slot.role == SlotRole.adjustableBond ||
          (slot.role == SlotRole.fixedOwned &&
              slot.servantId != null &&
              !slot.lockCe)) {
        if (slot.ceId != null && slot.lockCe) {
          // handled above
        } else if (slot.ceId != null && !slot.lockCe) {
          freeOwnedCeSlots.add(slot.slotIndex);
        } else if (!slot.lockCe) {
          freeOwnedCeSlots.add(slot.slotIndex);
        }
      }
    }

    // Build ranked pool of eligible adjustable servants (required first, then
    // preferred, then closest-to-SQ-threshold / highest remaining room).
    final List<DecimalId> requiredUnlocked = policy.requiredServants
        .where((DecimalId id) => !lockedServantIds.contains(id))
        .toList()
      ..sort();

    final List<ResolvedServantBond> optionalPool = overview.servants
        .where((ResolvedServantBond s) {
          if (lockedServantIds.contains(s.svtId)) return false;
          if (requiredUnlocked.contains(s.svtId)) return false;
          if (policy.excludedServants.contains(s.svtId)) return false;
          if (s.inStorage && s.svtId != BondConstants.mashSvtId) return false;
          if (s.hasMissingData) return false;
          final BondServantCatalog? meta = catalog.servantsById[s.svtId];
          if (meta == null) return false;
          if (quest.allowedClassIds.isNotEmpty &&
              !quest.allowedClassIds.contains(meta.classId)) {
            return false;
          }
          // Keep servants with positive remaining effective room under current state.
          return _remainingEffectiveRoom(
                svtId: s.svtId,
                bond: s,
                catalog: catalog,
                policy: policy,
                state: simState,
              ) >
              0;
        })
        .toList();

    optionalPool.sort((ResolvedServantBond a, ResolvedServantBond b) {
      final int prefA = policy.preferredServants.contains(a.svtId) ? 0 : 1;
      final int prefB = policy.preferredServants.contains(b.svtId) ? 0 : 1;
      if (prefA != prefB) return prefA.compareTo(prefB);
      final int nextRemA = a.nextUnlockedQuartzReward?.remainingPoints ?? 1 << 30;
      final int nextRemB = b.nextUnlockedQuartzReward?.remainingPoints ?? 1 << 30;
      if (nextRemA != nextRemB) return nextRemA.compareTo(nextRemB);
      return a.svtId.compareTo(b.svtId);
    });

    final bool poolTruncated =
        maxCandidateServantsPool != null &&
        optionalPool.length > maxCandidateServantsPool;
    bool truncated = poolTruncated;
    String? truncationReason = poolTruncated ? 'servant_pool_limit' : null;
    bool stopBuilding = false;
    int processedCombinations = 0;
    final List<DecimalId> boundedOptionalIds = (maxCandidateServantsPool == null
            ? optionalPool
            : optionalPool.take(maxCandidateServantsPool))
        .map((ResolvedServantBond s) => s.svtId)
        .toList(growable: false);

    // Stream valid adjustable combinations through one processor instead of
    // materializing every combination first. Required servants stay in the
    // configured adjustable positions; only open adjustable slots are searched.
    final int remainingFillSlots =
        adjustableSlotIndices.length - requiredUnlocked.length;
    final int effectiveMaxCost = template.maxPartyCost < quest.maxCost
        ? template.maxPartyCost
        : quest.maxCost;
    final List<CandidateSegment> rawCandidates = <CandidateSegment>[];
    final List<FormationValidationIssue> diagnostics =
        <FormationValidationIssue>[];
    int serial = 0;
    final Map<String, List<List<CePlacement>>> loadoutCache =
        <String, List<List<CePlacement>>>{};

    void processAdjustableCombo(List<DecimalId?> adjCombo) {
      if (stopBuilding) return;
      if (shouldCancel?.call() == true) {
        truncated = true;
        truncationReason = 'cancelled';
        stopBuilding = true;
        return;
      }
      if (maxCombinations != null &&
          processedCombinations >= maxCombinations) {
        truncated = true;
        truncationReason = 'combination_limit';
        stopBuilding = true;
        return;
      }
      processedCombinations++;
      final List<DecimalId?> members = List<DecimalId?>.filled(
        template.slots.length,
        null,
      );
      int adjCursor = 0;
      int memberCost = 0;
      for (int i = 0; i < template.slots.length; i++) {
        final TeamSlotSpec slot = template.slots[i];
        switch (slot.role) {
          case SlotRole.fixedOwned:
            members[i] = slot.servantId;
            if (slot.servantId != null) {
              memberCost += catalog.servantsById[slot.servantId!]?.cost ?? 0;
            } else {
              memberCost += slot.reservedCombatCost;
            }
            break;
          case SlotRole.support:
          case SlotRole.explicitEmpty:
            members[i] = null;
            break;
          case SlotRole.adjustableBond:
            final DecimalId? picked =
                adjCursor < adjCombo.length ? adjCombo[adjCursor++] : null;
            members[i] = picked;
            if (picked != null) {
              memberCost += catalog.servantsById[picked]?.cost ?? 0;
            }
            break;
        }
      }

      // Never equip an owned CE on an empty adjustable slot (members[idx] == null).
      final List<int> activeFreeCeSlots = freeOwnedCeSlots
          .where((int idx) => idx < members.length && members[idx] != null)
          .toList(growable: false);
      int baseOwnedCeCost = 0;
      for (final CePlacement p in baseCePlacements) {
        if (!p.isSupport) {
          baseOwnedCeCost += ceRules[p.ceId]?.cost ?? 0;
        }
      }
      final int remainingCeBudget =
          effectiveMaxCost - memberCost - baseOwnedCeCost;
      if (remainingCeBudget < 0) {
        // Preserve the validator's actionable cost diagnostic without doing
        // useless CE-loadout search for an already over-budget servant combo.
        final FormationValidationResult invalidCost =
            validator.validateMaterializedTeam(
          template: template,
          policy: policy,
          members: members,
          cePlacements: baseCePlacements,
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: ceStockById,
          quest: quest,
        );
        diagnostics.addAll(invalidCost.errors);
        return;
      }

      // CE loadouts depend only on the active free slot geometry and remaining
      // CE COST budget. Reuse the identical subproblem across servant combos.
      final String loadoutCacheKey =
          '${activeFreeCeSlots.join(',')}|$remainingCeBudget';
      final List<List<CePlacement>> ceLoadouts = loadoutCache.putIfAbsent(
        loadoutCacheKey,
        () => _buildDistinctCeLoadouts(
          freeSlots: activeFreeCeSlots,
          basePlacements: baseCePlacements,
          template: template,
          remainingCostBudget: remainingCeBudget,
          ceRules: ceRules,
          ceStockById: ceStockById,
        ),
      );

      for (final List<CePlacement> cePlacements in ceLoadouts) {
        final FormationValidationResult postCheck =
            validator.validateMaterializedTeam(
          template: template,
          policy: policy,
          members: members,
          cePlacements: cePlacements,
          catalog: catalog,
          overview: overview,
          ceRules: ceRules,
          ceStockById: ceStockById,
          quest: quest,
        );
        if (!postCheck.isValid) {
          diagnostics.addAll(postCheck.errors);
          continue;
        }

        // Compute no-tea candidate + valid non-expired tea candidate (only when
        // effective bond > 0; NEVER consume tea on zero effective gain!).
        final List<TeaBatch?> teaChoices = <TeaBatch?>[
          null,
          if (activeTeas.isNotEmpty) activeTeas.first,
        ];

        for (final TeaBatch? tea in teaChoices) {
          final CandidateSegment? seg = _buildSegment(
            segmentId: '${template.templateId}_r${template.revision}_c${++serial}',
            quest: quest,
            template: template,
            policy: policy,
            members: members,
            cePlacements: cePlacements,
            supportSpec: supportSpec,
            totalCost: postCheck.totalCost,
            catalog: catalog,
            bondById: bondById,
            ceRules: ceRules,
            state: simState,
            tea: tea,
            maxRunsInWindow: maxRunsInWindow,
          );
          if (seg != null) {
            if (maxCandidateSegments != null &&
                rawCandidates.length >= maxCandidateSegments) {
              truncated = true;
              truncationReason = 'candidate_segment_limit';
              stopBuilding = true;
              return;
            }
            rawCandidates.add(seg);
          }
        }
      }
    }

    if (remainingFillSlots <= 0) {
      processAdjustableCombo(
        requiredUnlocked.take(adjustableSlotIndices.length).toList(),
      );
    } else if (boundedOptionalIds.length < remainingFillSlots) {
      final List<DecimalId?> partial = <DecimalId?>[
        ...requiredUnlocked,
        ...boundedOptionalIds,
      ];
      while (partial.length < adjustableSlotIndices.length) {
        partial.add(null);
      }
      processAdjustableCombo(partial);
    } else {
      final List<DecimalId> chosen = <DecimalId>[...requiredUnlocked];
      void visit(int start, int left) {
        if (stopBuilding) return;
        if (left == 0) {
          processAdjustableCombo(chosen);
          return;
        }
        for (int i = start; i <= boundedOptionalIds.length - left; i++) {
          chosen.add(boundedOptionalIds[i]);
          visit(i + 1, left - 1);
          chosen.removeLast();
          if (stopBuilding) break;
        }
      }

      visit(0, remainingFillSlots);
    }

    final List<CandidateSegment> frontier =
        filterParetoUndominated(rawCandidates);

    return CandidateGenerationResult(
      templateValidation: preValidation,
      candidates: frontier,
      diagnostics: diagnostics,
      truncated: truncated,
      truncationReason: truncationReason,
    );
  }

  /// Retains all feasible candidates whose continuation state is distinct.
  ///
  /// Two teams may have the same current total bond yet different beneficiary
  /// groups, remaining room, reward thresholds, CE identities or future switch
  /// fingerprints. They are therefore NOT interchangeable for later runs.
  /// Dominance is only evaluated inside a proven continuation-equivalence
  /// class (same ordered formation/CE instances/tea/bond-group vector/boundary);
  /// across classes every candidate is retained and the discrete optimizer
  /// decides using the account's real remaining caps, weights and locks.
  static List<CandidateSegment> filterParetoUndominated(
    List<CandidateSegment> candidates,
  ) {
    final List<CandidateSegment> unique = <CandidateSegment>[];
    final Set<String> seenExact = <String>{};
    for (final CandidateSegment cand in candidates) {
      if (seenExact.add(_exactCandidateKey(cand))) {
        unique.add(cand);
      }
    }
    final Map<String, List<CandidateSegment>> equivalenceGroups =
        <String, List<CandidateSegment>>{};
    for (final CandidateSegment cand in unique) {
      equivalenceGroups
          .putIfAbsent(_continuationEquivalenceKey(cand),
              () => <CandidateSegment>[])
          .add(cand);
    }
    final List<CandidateSegment> kept = <CandidateSegment>[];
    for (final List<CandidateSegment> group in equivalenceGroups.values) {
      if (group.length == 1) {
        kept.add(group.first);
        continue;
      }
      for (int i = 0; i < group.length; i++) {
        final CandidateSegment cand = group[i];
        bool dominated = false;
        for (int j = 0; j < group.length; j++) {
          if (i == j) continue;
          final CandidateSegment other = group[j];
          if (j < i && _sameContinuationMetrics(other, cand)) {
            // Identical future state and metrics: keep the deterministic first.
            dominated = true;
            break;
          }
          final bool otherAtLeastAsGood =
              other.totalEffectiveBondPerRun >= cand.totalEffectiveBondPerRun &&
                  other.projectedQuartzAtBoundary >=
                      cand.projectedQuartzAtBoundary &&
                  other.materialProfile.eventDropBonusPerStack >=
                      cand.materialProfile.eventDropBonusPerStack &&
                  other.materialProfile.eventPointBonusPercent >=
                      cand.materialProfile.eventPointBonusPercent &&
                  other.cost <= cand.cost;
          final bool otherStrictlyBetter =
              other.totalEffectiveBondPerRun > cand.totalEffectiveBondPerRun ||
                  other.projectedQuartzAtBoundary >
                      cand.projectedQuartzAtBoundary ||
                  other.materialProfile.eventDropBonusPerStack >
                      cand.materialProfile.eventDropBonusPerStack ||
                  other.materialProfile.eventPointBonusPercent >
                      cand.materialProfile.eventPointBonusPercent ||
                  other.cost < cand.cost;
          if (otherAtLeastAsGood && otherStrictlyBetter) {
            dominated = true;
            break;
          }
        }
        if (!dominated) {
          kept.add(cand);
        }
      }
    }

    kept.sort((CandidateSegment a, CandidateSegment b) {
      final int sqCmp =
          b.projectedQuartzAtBoundary.compareTo(a.projectedQuartzAtBoundary);
      if (sqCmp != 0) return sqCmp;
      final int bondCmp =
          b.totalEffectiveBondPerRun.compareTo(a.totalEffectiveBondPerRun);
      if (bondCmp != 0) return bondCmp;
      final int dropCmp = b.materialProfile.eventDropBonusPerStack
          .compareTo(a.materialProfile.eventDropBonusPerStack);
      if (dropCmp != 0) return dropCmp;
      return a.cost.compareTo(b.cost);
    });

    return List<CandidateSegment>.unmodifiable(kept);
  }

  static String _bondMapKey(Map<DecimalId, int> map) {
    final List<MapEntry<DecimalId, int>> entries =
        map.entries.where((e) => e.value != 0).toList()
          ..sort((a, b) => a.key.value.compareTo(b.key.value));
    return entries.map((e) => '${e.key.value}=${e.value}').join(',');
  }

  static String _exactCandidateKey(CandidateSegment c) {
    final SegmentBoundary b = c.nextBoundary;
    return <Object?>[
      c.formationFingerprint,
      c.teaBatchId ?? '<no_tea>',
      c.teaMultiplier,
      c.cost,
      _bondMapKey(c.bondByGroup),
      _bondMapKey(c.overflowBondByGroup),
      c.materialProfile.eventDropBonusPerStack,
      c.materialProfile.eventPointBonusPercent,
      b.kind.name,
      b.runsUntilBoundary,
      b.triggerServantId?.value ?? '',
      b.triggerRank ?? '',
      c.projectedQuartzAtBoundary,
      c.crossedRewardIdsAtBoundary.join(','),
      c.questRef,
    ].join('|');
  }

  static String _continuationEquivalenceKey(CandidateSegment c) {
    final SegmentBoundary b = c.nextBoundary;
    return <Object?>[
      c.questRef,
      c.formationFingerprint,
      c.teaBatchId ?? '<no_tea>',
      c.teaMultiplier,
      _bondMapKey(c.bondByGroup),
      _bondMapKey(c.overflowBondByGroup),
      b.kind.name,
      b.runsUntilBoundary,
      b.triggerServantId?.value ?? '',
      b.triggerRank ?? '',
    ].join('|');
  }

  static bool _sameContinuationMetrics(CandidateSegment a, CandidateSegment b) =>
      a.totalEffectiveBondPerRun == b.totalEffectiveBondPerRun &&
      a.projectedQuartzAtBoundary == b.projectedQuartzAtBoundary &&
      a.materialProfile.eventDropBonusPerStack ==
          b.materialProfile.eventDropBonusPerStack &&
      a.materialProfile.eventPointBonusPercent ==
          b.materialProfile.eventPointBonusPercent &&
      a.cost == b.cost;

  /// Applies [runs] executions of [segment] onto [state], advancing shared bond
  /// points/ranks, consuming tea if used, and recording canonical `rewardId`s
  /// so cross-quest bond milestones NEVER trigger twice!
  static SegmentApplicationResult applySegmentRuns({
    required CandidateSegment segment,
    required int runs,
    required BondSimulationState state,
    required BondCatalog catalog,
    required DateTime executedAtUtc,
  }) {
    if (runs <= 0) {
      throw RangeError.value(runs, 'runs', 'runs must be > 0');
    }
    if (!executedAtUtc.isUtc) {
      throw const FormatException('executedAtUtc must be UTC');
    }

    final Map<DecimalId, int> nextPoints =
        Map<DecimalId, int>.from(state.pointsByGroup);
    final Map<DecimalId, int> nextRanks =
        Map<DecimalId, int>.from(state.rankByGroup);
    final Set<String> nextClaimed = Set<String>.from(state.claimedRewardIds);
    final List<ProjectedBondRewardEvent> newlyClaimed =
        <ProjectedBondRewardEvent>[];
    int totalEffectiveGain = 0;

    // Validate tea batch is still valid and non-expired at execution time.
    final List<TeaBatch> nextTeas = <TeaBatch>[];
    if (segment.teaBatchId != null) {
      bool consumed = false;
      for (final TeaBatch batch in state.teaBatches) {
        if (batch.batchId == segment.teaBatchId) {
          if (!batch.isUsableAt(executedAtUtc) || batch.quantity < runs) {
            throw ShebaError(
              kind: ShebaFailureKind.inputConflict,
              summary: '茶壶批次 ${batch.batchId} 已过期或余量不足，不可用于本段执行。',
              causeCode: 'bond.tea_expired_or_insufficient',
            );
          }
          nextTeas.add(batch.consume(runs));
          consumed = true;
        } else {
          nextTeas.add(batch);
        }
      }
      if (!consumed) {
        throw ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '找不到茶壶批次 ${segment.teaBatchId}。',
          causeCode: 'bond.tea_batch_missing',
        );
      }
    } else {
      nextTeas.addAll(state.teaBatches);
    }

    for (final MapEntry<DecimalId, int> entry in segment.bondByGroup.entries) {
      final DecimalId groupId = entry.key;
      final int perRun = entry.value;
      if (perRun <= 0) continue;
      final BondServantCatalog? meta = catalog.servantsById[groupId];
      final int? startPts = nextPoints[groupId];
      final int? startRank = nextRanks[groupId];
      final int? unlockedCap = state.unlockedCapByGroup[groupId];
      if (meta == null ||
          startPts == null ||
          startRank == null ||
          unlockedCap == null) {
        continue;
      }
      final int? capThreshold = meta.thresholdForRank(unlockedCap);
      if (capThreshold == null) continue;

      final int rawEnd = startPts + perRun * runs;
      final int clampedEnd = rawEnd > capThreshold ? capThreshold : rawEnd;
      final int actualGain = clampedEnd > startPts ? clampedEnd - startPts : 0;
      totalEffectiveGain += actualGain;
      nextPoints[groupId] = clampedEnd;

      // Advance current rank up to unlockedCap.
      int updatedRank = startRank;
      for (int r = startRank + 1; r <= unlockedCap; r++) {
        final int? mark = meta.thresholdForRank(r);
        if (mark != null && clampedEnd >= mark) {
          updatedRank = r;
        } else {
          break;
        }
      }
      nextRanks[groupId] = updatedRank;

      final List<ProjectedBondRewardEvent> crossed =
          BondRewardCalculator.computeCrossedUnlockedRewards(
        servant: meta,
        startRank: startRank,
        startPoints: startPts,
        endPoints: clampedEnd,
        unlockedMaxRank: unlockedCap,
        sourceSegmentId: segment.segmentId,
      );
      for (final ProjectedBondRewardEvent ev in crossed) {
        if (nextClaimed.add(ev.rewardId)) {
          newlyClaimed.add(ev);
        }
      }
    }

    final int sqEarned =
        newlyClaimed.fold<int>(0, (int s, ProjectedBondRewardEvent e) => s + e.freeStone);

    return SegmentApplicationResult(
      nextState: BondSimulationState(
        pointsByGroup: nextPoints,
        rankByGroup: nextRanks,
        unlockedCapByGroup: state.unlockedCapByGroup,
        claimedRewardIds: nextClaimed,
        teaBatches: nextTeas,
      ),
      effectiveBondGained: totalEffectiveGain,
      quartzEarned: sqEarned,
      newlyClaimedRewards: newlyClaimed,
    );
  }

  List<List<CePlacement>> _buildDistinctCeLoadouts({
    required List<int> freeSlots,
    required List<CePlacement> basePlacements,
    required TeamTemplate template,
    required int remainingCostBudget,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
  }) {
    if (freeSlots.isEmpty) {
      return <List<CePlacement>>[basePlacements];
    }

    // Subtract locked owned CEs from remaining stock multiset.
    final Map<(DecimalId, bool), int> remainingStock = <(DecimalId, bool), int>{};
    for (final MapEntry<DecimalId, BondCraftEssenceStockInput> e
        in ceStockById.entries) {
      if (e.value.mlbCount > 0) {
        remainingStock[(e.key, true)] = e.value.mlbCount;
      }
      if (e.value.nonMlbCount > 0) {
        remainingStock[(e.key, false)] = e.value.nonMlbCount;
      }
    }
    final Set<String> usedGroups = <String>{};
    for (final CePlacement p in basePlacements) {
      if (p.isSupport) continue;
      final (DecimalId, bool) k = (p.ceId, p.isMlb);
      if (remainingStock.containsKey(k)) {
        remainingStock[k] = remainingStock[k]! - 1;
      }
      final String? grp = ceRules[p.ceId]?.mutualExclusionGroup;
      if (grp != null) usedGroups.add(grp);
    }

    List<CePlacement> greedyAssign(
      int Function((DecimalId, bool) a, (DecimalId, bool) b) compare,
      bool Function(CeRuleSpec rule) predicate,
    ) {
      final List<(DecimalId, bool)> pool = <(DecimalId, bool)>[];
      for (final MapEntry<(DecimalId, bool), int> e in remainingStock.entries) {
        if (e.value <= 0) continue;
        final CeRuleSpec? rule = ceRules[e.key.$1];
        if (rule == null || rule.supportOnly || !predicate(rule)) continue;
        for (int c = 0; c < e.value; c++) {
          pool.add(e.key);
        }
      }
      pool.sort(compare);

      final List<CePlacement> result = List<CePlacement>.from(basePlacements);
      final Set<String> localGroups = Set<String>.from(usedGroups);
      int slotIdx = 0;
      int budgetLeft = remainingCostBudget;
      for (final (DecimalId ceId, bool isMlb) in pool) {
        if (slotIdx >= freeSlots.length) break;
        final CeRuleSpec? rule = ceRules[ceId];
        if (rule == null || rule.cost > budgetLeft) continue;
        final String? grp = rule.mutualExclusionGroup;
        if (grp != null && !localGroups.add(grp)) continue;
        budgetLeft -= rule.cost;
        result.add(
          CePlacement(
            slotIndex: freeSlots[slotIdx++],
            ceId: ceId,
            isMlb: isMlb,
            isSupport: false,
          ),
        );
      }
      return result;
    }

    final List<CePlacement> bondLoadout = greedyAssign(
      (a, b) {
        final CeRuleSpec ra = ceRules[a.$1]!;
        final CeRuleSpec rb = ceRules[b.$1]!;
        final int rateCmp =
            rb.bondRatePercent(b.$2).compareTo(ra.bondRatePercent(a.$2));
        if (rateCmp != 0) return rateCmp;
        final int flatCmp = rb.bondFlat(b.$2).compareTo(ra.bondFlat(a.$2));
        if (flatCmp != 0) return flatCmp;
        return ra.cost.compareTo(rb.cost);
      },
      (CeRuleSpec r) => r.hasAnyBondBonus,
    );

    final List<CePlacement> dropLoadout = greedyAssign(
      (a, b) {
        final CeRuleSpec ra = ceRules[a.$1]!;
        final CeRuleSpec rb = ceRules[b.$1]!;
        final int dropCmp = rb
            .dropBonusPerStack(b.$2)
            .compareTo(ra.dropBonusPerStack(a.$2));
        if (dropCmp != 0) return dropCmp;
        final int ptCmp = rb
            .pointBonusPercent(b.$2)
            .compareTo(ra.pointBonusPercent(a.$2));
        if (ptCmp != 0) return ptCmp;
        return rb.bondRatePercent(b.$2).compareTo(ra.bondRatePercent(a.$2));
      },
      (CeRuleSpec r) => r.hasAnyEventBonus,
    );

    // Also retain user's unlocked pre-filled CEs on active free slots as one option.
    final Set<int> activeSet = freeSlots.toSet();
    final List<CePlacement> prefilledLoadout = List<CePlacement>.from(basePlacements);
    for (final TeamSlotSpec slot in template.slots) {
      if (activeSet.contains(slot.slotIndex) &&
          !slot.lockCe &&
          slot.ceId != null) {
        prefilledLoadout.add(
          CePlacement(
            slotIndex: slot.slotIndex,
            ceId: slot.ceId!,
            isMlb: slot.ceMlb,
            isSupport: false,
          ),
        );
      }
    }

    final List<List<CePlacement>> distinct = <List<CePlacement>>[
      basePlacements,
      prefilledLoadout,
      bondLoadout,
      dropLoadout,
    ];
    final List<List<CePlacement>> deduped = <List<CePlacement>>[];
    final Set<String> seen = <String>{};
    for (final List<CePlacement> loadout in distinct) {
      final List<String> keys = <String>[
        for (final CePlacement c in loadout)
          '${c.slotIndex}:${c.ceId.value}:${c.isMlb}:${c.isSupport}',
      ]..sort();
      if (seen.add(keys.join('|'))) {
        deduped.add(loadout);
      }
    }
    return deduped;
  }

  CandidateSegment? _buildSegment({
    required String segmentId,
    required BondQuestContext quest,
    required TeamTemplate template,
    required BondPlanningPolicy policy,
    required List<DecimalId?> members,
    required List<CePlacement> cePlacements,
    required SupportRequirementSpec? supportSpec,
    required int totalCost,
    required BondCatalog catalog,
    required Map<DecimalId, ResolvedServantBond> bondById,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required BondSimulationState state,
    required TeaBatch? tea,
    required int maxRunsInWindow,
  }) {
    int totalRatePercent = 0;
    int totalFlat = 0;
    int totalDropBonus = 0;
    int totalPointBonus = 0;

    for (final CePlacement p in cePlacements) {
      final CeRuleSpec? rule = ceRules[p.ceId];
      if (rule == null) continue;
      totalRatePercent += rule.bondRatePercent(p.isMlb);
      totalFlat += rule.bondFlat(p.isMlb);
      totalDropBonus += rule.dropBonusPerStack(p.isMlb);
      totalPointBonus += rule.pointBonusPercent(p.isMlb);
    }

    final int teaMult = tea?.multiplier ?? 1;
    final int perServantBase =
        ((quest.baseBond * (100 + totalRatePercent)) ~/ 100) + totalFlat;
    final int perServantGain = perServantBase * teaMult;

    final Map<DecimalId, int> effectiveBondByGroup = <DecimalId, int>{};
    final Map<DecimalId, int> overflowBondByGroup = <DecimalId, int>{};
    final Map<DecimalId, int> personalCapByGroup = <DecimalId, int>{};

    int minBoundaryRuns = maxRunsInWindow;
    SegmentBoundaryKind boundaryKind = SegmentBoundaryKind.runLimit;
    DecimalId? boundarySvt;
    int? boundaryRank;
    String boundaryDesc = '窗口局数上限 $maxRunsInWindow 场';

    if (tea != null && tea.quantity < minBoundaryRuns) {
      minBoundaryRuns = tea.quantity;
      boundaryKind = SegmentBoundaryKind.teaExpiry;
      boundaryDesc = '茶壶批次 ${tea.batchId} 余量用尽（${tea.quantity} 场）';
    }

    // Multiple members may share one bondGroupId. Their per-run gains belong
    // to that single shared group and are summed before applying the group's
    // remaining cap and boundary, never counted as independent resources.
    final Map<
      DecimalId,
      List<
        ({
          DecimalId svtId,
          BondServantCatalog meta,
          ResolvedServantBond bond,
        })
      >
    > membersByGroup = <
      DecimalId,
      List<
        ({
          DecimalId svtId,
          BondServantCatalog meta,
          ResolvedServantBond bond,
        })
      >
    >{};
    for (final DecimalId? svtId in members) {
      if (svtId == null) continue;
      final BondServantCatalog? meta = catalog.servantsById[svtId];
      final ResolvedServantBond? resolved = bondById[svtId];
      if (meta == null || resolved == null || resolved.hasMissingData) {
        continue;
      }
      membersByGroup
          .putIfAbsent(
            resolved.bondGroupId,
            () => <
              ({
                DecimalId svtId,
                BondServantCatalog meta,
                ResolvedServantBond bond,
              })
            >[],
          )
          .add((svtId: svtId, meta: meta, bond: resolved));
    }
    for (final MapEntry<
          DecimalId,
          List<
            ({
              DecimalId svtId,
              BondServantCatalog meta,
              ResolvedServantBond bond,
            })
          >
        >
        entry in membersByGroup.entries) {
      final DecimalId groupId = entry.key;
      final DecimalId svtId = entry.value.first.svtId;
      final BondServantCatalog meta = entry.value.first.meta;
      final int? pts = state.pointsByGroup[groupId];
      final int? rnk = state.rankByGroup[groupId];
      final int? unlockedCap = state.unlockedCapByGroup[groupId];
      if (pts == null || rnk == null || unlockedCap == null) continue;
      final int? unlockedThresh = meta.thresholdForRank(unlockedCap);
      if (unlockedThresh == null) continue;

      int? personalCap;
      for (final member in entry.value) {
        final int? candidateCap =
            policy.personalTargetRanks[member.svtId] ??
            policy.personalTargetRanks[groupId];
        if (candidateCap != null &&
            (personalCap == null || candidateCap < personalCap)) {
          personalCap = candidateCap;
        }
      }
      if (personalCap != null) {
        personalCapByGroup[groupId] = personalCap;
      }
      final int effectiveCap =
          (personalCap != null && personalCap < unlockedCap)
              ? personalCap
              : unlockedCap;
      final int effectiveThresh =
          meta.thresholdForRank(effectiveCap) ?? unlockedThresh;
      final int remEffective =
          effectiveThresh > pts ? effectiveThresh - pts : 0;
      final int remUnlocked = unlockedThresh > pts ? unlockedThresh - pts : 0;
      final int groupGainPerRun = perServantGain * entry.value.length;

      if (remEffective > 0) {
        final int effGain =
            groupGainPerRun > remEffective ? remEffective : groupGainPerRun;
        effectiveBondByGroup[groupId] = effGain;

        if (groupGainPerRun > 0) {
          // Check next rank crossing strictly within effectiveCap.
          for (int r = rnk + 1; r <= effectiveCap; r++) {
            final int? mark = meta.thresholdForRank(r);
            if (mark != null && mark > pts) {
              final int runsToRank =
                  (mark - pts + groupGainPerRun - 1) ~/ groupGainPerRun;
              if (runsToRank < minBoundaryRuns) {
                minBoundaryRuns = runsToRank;
                boundaryKind = r == effectiveCap
                    ? (personalCap != null && personalCap < unlockedCap
                        ? SegmentBoundaryKind.personalTargetCap
                        : SegmentBoundaryKind.unlockedCap)
                    : SegmentBoundaryKind.nextBondRank;
                boundarySvt = svtId;
                boundaryRank = r;
                boundaryDesc = '${meta.name} 到达 Lv.$r（$runsToRank 场）';
              }
              break;
            }
          }
        }
      } else if (remUnlocked > 0 && groupGainPerRun > 0) {
        // Core locked servant past personal target keeps slot; overflow is
        // tracked separately from effective bond at group granularity.
        overflowBondByGroup[groupId] =
            groupGainPerRun > remUnlocked ? remUnlocked : groupGainPerRun;
      }
    }

    final int totalEffPerRun =
        effectiveBondByGroup.values.fold<int>(0, (int a, int b) => a + b);

    // NEVER consume a tea batch when effective bond gain == 0!
    if (tea != null && totalEffPerRun <= 0) {
      return null;
    }

    // Compute verified SQ crossed at minBoundaryRuns (strictly excluding
    // alreadyClaimedRewardIds so cross-quest milestones never double-count!).
    int projectedSq = 0;
    final List<String> crossedIds = <String>[];
    for (final MapEntry<DecimalId, int> e in effectiveBondByGroup.entries) {
      final BondServantCatalog? meta = catalog.servantsById[e.key];
      final int? pts = state.pointsByGroup[e.key];
      final int? rnk = state.rankByGroup[e.key];
      final int? cap = state.unlockedCapByGroup[e.key];
      if (meta == null || pts == null || rnk == null || cap == null) continue;
      final List<ProjectedBondRewardEvent> crossed =
          BondRewardCalculator.computeCrossedUnlockedRewards(
        servant: meta,
        startRank: rnk,
        startPoints: pts,
        endPoints: pts + e.value * minBoundaryRuns,
        unlockedMaxRank: cap,
        personalTargetRank: personalCapByGroup[e.key],
        sourceSegmentId: segmentId,
      );
      for (final ProjectedBondRewardEvent ev in crossed) {
        if (!state.claimedRewardIds.contains(ev.rewardId)) {
          projectedSq += ev.freeStone;
          crossedIds.add(ev.rewardId);
        }
      }
    }

    return CandidateSegment(
      segmentId: segmentId,
      questRef: quest.questId,
      templateId: template.templateId,
      templateRevision: template.revision,
      members: members,
      ceInstances: cePlacements,
      support: supportSpec,
      cost: totalCost,
      materialProfile: CandidateMaterialProfile(
        eventDropBonusPerStack: totalDropBonus,
        eventPointBonusPercent: totalPointBonus,
      ),
      bondByGroup: effectiveBondByGroup,
      overflowBondByGroup: overflowBondByGroup,
      teaBatchId: tea?.batchId,
      teaMultiplier: teaMult,
      nextBoundary: SegmentBoundary(
        kind: boundaryKind,
        runsUntilBoundary: minBoundaryRuns,
        description: boundaryDesc,
        triggerServantId: boundarySvt,
        triggerRank: boundaryRank,
      ),
      projectedQuartzAtBoundary: projectedSq,
      crossedRewardIdsAtBoundary: crossedIds,
      constraints: <String>[
        'cost<=${template.maxPartyCost}',
        'ce_multiset_verified',
        if (tea != null) 'tea=${tea.batchId}',
      ],
      provenance: 'p3.02:${template.templateId}@r${template.revision}',
    );
  }

  int _remainingEffectiveRoom({
    required DecimalId svtId,
    required ResolvedServantBond bond,
    required BondCatalog catalog,
    required BondPlanningPolicy policy,
    required BondSimulationState state,
  }) {
    final BondServantCatalog? meta = catalog.servantsById[svtId];
    final int? pts = state.pointsByGroup[bond.bondGroupId];
    final int? cap = state.unlockedCapByGroup[bond.bondGroupId];
    if (meta == null || pts == null || cap == null) return 0;
    final int? personal = policy.personalTargetRanks[svtId];
    final int effCap = (personal != null && personal < cap) ? personal : cap;
    final int? thresh = meta.thresholdForRank(effCap);
    if (thresh == null || thresh <= pts) return 0;
    return thresh - pts;
  }
}

/// Evaluates switch counts across sequential [CandidateSegment]s and verifies
/// reduced-switch proposals strictly against ALL original hard constraints.
final class TeamSwitchReducer {
  const TeamSwitchReducer({
    this.validator = const FormationValidator(),
  });

  final FormationValidator validator;

  /// Counts switches across [segments] (any change in servants, slot order, or CEs).
  int countSwitches(List<CandidateSegment> segments) {
    if (segments.length <= 1) return 0;
    int switches = 0;
    for (int i = 1; i < segments.length; i++) {
      if (segments[i].formationFingerprint !=
          segments[i - 1].formationFingerprint) {
        switches++;
      }
    }
    return switches;
  }

  /// Attempts to unify a frequent-switching sequence onto a single candidate
  /// [unifiedCandidate] ONLY when:
  /// 1. Yield loss `<= policy.switchLossTolerance`, AND
  /// 2. [FormationValidator.validateMaterializedTeam] passes ALL hard
  ///    constraints (COST, CE multiset, locked slots, required/excluded policy).
  ({
    bool accepted,
    int originalSwitches,
    int reducedSwitches,
    double relativeLoss,
    FormationValidationResult hardValidation,
  }) verifyReducedSwitchCandidate({
    required List<CandidateSegment> originalSequence,
    required CandidateSegment unifiedCandidate,
    required TeamTemplate template,
    required BondPlanningPolicy policy,
    required BondCatalog catalog,
    required BondAccountOverview overview,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required BondQuestContext quest,
  }) {
    final FormationValidationResult hardCheck =
        validator.validateMaterializedTeam(
      template: template,
      policy: policy,
      members: unifiedCandidate.members,
      cePlacements: unifiedCandidate.ceInstances,
      catalog: catalog,
      overview: overview,
      ceRules: ceRules,
      ceStockById: ceStockById,
      quest: quest,
    );

    final int originalSwitches = countSwitches(originalSequence);
    final int origTotalBond = originalSequence.fold<int>(
      0,
      (int s, CandidateSegment seg) => s + seg.totalEffectiveBondPerRun,
    );
    final int unifiedTotalBond =
        unifiedCandidate.totalEffectiveBondPerRun * originalSequence.length;

    final double loss = origTotalBond <= 0
        ? 0.0
        : (origTotalBond - unifiedTotalBond) / origTotalBond;

    final bool withinTolerance = loss <= policy.switchLossTolerance + 1e-12;
    final bool actuallyReduces = originalSwitches > 0;
    final bool accepted =
        hardCheck.isValid && withinTolerance && actuallyReduces;

    return (
      accepted: accepted,
      originalSwitches: originalSwitches,
      reducedSwitches: accepted ? 0 : originalSwitches,
      relativeLoss: loss < 0 ? 0.0 : loss,
      hardValidation: hardCheck,
    );
  }
}
