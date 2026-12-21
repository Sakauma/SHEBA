// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

import 'models.dart';
import 'validator.dart';

/// Per-apple-kind spendable stock, immutable reserve, and optional gross limit.
final class AppleBudgetSpec {
  const AppleBudgetSpec({
    required this.stock,
    this.reserve = 0,
    this.limit,
  });

  final int stock;
  final int reserve;
  final int? limit;
}

/// Chronological time window specification supplied to [OptimizerInputBuilder].
final class CompilerWindowSpec {
  const CompilerWindowSpec({
    required this.windowId,
    required this.naturalAp,
    required this.maxRuns,
    this.carryCap,
    this.teaCount = 0,
    this.teaUntilWindowId,
    this.appleMinByCode = const <String, int>{},
    this.appleMaxByCode = const <String, int>{},
  });

  final String windowId;
  final int naturalAp;
  final int maxRuns;
  final int? carryCap;
  final int teaCount;
  final String? teaUntilWindowId;
  final Map<String, int> appleMinByCode;
  final Map<String, int> appleMaxByCode;
}

/// Single candidate pairing a verified P2.03 [QuestProfile] with an approved
/// P3.02 [CandidateSegment] inside a target chronological window.
final class CompilerQuestCandidate {
  CompilerQuestCandidate({
    required this.choiceId,
    required this.windowId,
    required this.questProfile,
    required this.segment,
    required this.approved,
    Map<String, int> trackIncrements = const <String, int>{},
    List<DecimalId> requireRoomGroupIds = const <DecimalId>[],
    Map<DecimalId, int> minBondByGroup = const <DecimalId, int>{},
    Map<DecimalId, int> beforeBondByGroup = const <DecimalId, int>{},
  })  : trackIncrements = Map<String, int>.unmodifiable(trackIncrements),
        requireRoomGroupIds = List<DecimalId>.unmodifiable(requireRoomGroupIds),
        minBondByGroup = Map<DecimalId, int>.unmodifiable(minBondByGroup),
        beforeBondByGroup = Map<DecimalId, int>.unmodifiable(beforeBondByGroup);

  final String choiceId;
  final String windowId;
  final QuestProfile questProfile;
  final CandidateSegment segment;

  /// Explicit user approval flag; unapproved templates are rejected immediately
  /// (never silently auto-approved or invented).
  final bool approved;

  final Map<String, int> trackIncrements;
  final List<DecimalId> requireRoomGroupIds;
  final Map<DecimalId, int> minBondByGroup;
  final Map<DecimalId, int> beforeBondByGroup;
}

/// Complete domain input bundle compiled by [OptimizerInputBuilder.compile].
final class OptimizerCompileInput {
  OptimizerCompileInput({
    required this.accountKey,
    required this.region,
    required this.planRevision,
    required this.dataVersion,
    this.ruleVersion = 'p4.01-v1',
    this.baseSnapshotId,
    required Set<DecimalId> selectedEventIds,
    required List<DemandLine> demandLines,
    Map<DecimalId, int> remainingNeedByItemId = const <DecimalId, int>{},
    required Map<DecimalId, BondServantCatalog> bondCatalogBySvtId,
    required List<BondAccountServantInput> bondServants,
    Map<DecimalId, int> bondWeightByGroupId = const <DecimalId, int>{},
    Set<String> alreadyClaimedBondRewardIds = const <String>{},
    required Map<AppleKind, AppleBudgetSpec> appleBudgets,
    AppleApValues? appleApValues,
    required List<CompilerWindowSpec> windows,
    required List<CompilerQuestCandidate> candidates,
    List<SolverTrack> tracks = const <SolverTrack>[],
    List<SolverReward> rewards = const <SolverReward>[],
    List<SolverLock> locks = const <SolverLock>[],
    this.fallbackItemScale = kDefaultFallbackItemScale,
  })  : selectedEventIds = Set<DecimalId>.unmodifiable(selectedEventIds),
        demandLines = List<DemandLine>.unmodifiable(demandLines),
        remainingNeedByItemId =
            Map<DecimalId, int>.unmodifiable(remainingNeedByItemId),
        bondCatalogBySvtId =
            Map<DecimalId, BondServantCatalog>.unmodifiable(bondCatalogBySvtId),
        bondServants = List<BondAccountServantInput>.unmodifiable(bondServants),
        bondWeightByGroupId =
            Map<DecimalId, int>.unmodifiable(bondWeightByGroupId),
        alreadyClaimedBondRewardIds =
            Set<String>.unmodifiable(alreadyClaimedBondRewardIds),
        appleBudgets = Map<AppleKind, AppleBudgetSpec>.unmodifiable(appleBudgets),
        appleApValues = appleApValues ?? AppleApValues(),
        windows = List<CompilerWindowSpec>.unmodifiable(windows),
        candidates = List<CompilerQuestCandidate>.unmodifiable(candidates),
        tracks = List<SolverTrack>.unmodifiable(tracks),
        rewards = List<SolverReward>.unmodifiable(rewards),
        locks = List<SolverLock>.unmodifiable(locks);

  final AccountKey accountKey;
  final Region region;
  final String? baseSnapshotId;
  final int planRevision;
  final String dataVersion;
  final String ruleVersion;
  final Set<DecimalId> selectedEventIds;
  final List<DemandLine> demandLines;

  /// Optional S02-reconciled remaining need overrides keyed by [DecimalId].
  /// When absent for a [DemandLine], `line.requested` is used.
  final Map<DecimalId, int> remainingNeedByItemId;

  final Map<DecimalId, BondServantCatalog> bondCatalogBySvtId;
  final List<BondAccountServantInput> bondServants;
  final Map<DecimalId, int> bondWeightByGroupId;
  final Set<String> alreadyClaimedBondRewardIds;
  final Map<AppleKind, AppleBudgetSpec> appleBudgets;
  final AppleApValues appleApValues;
  final List<CompilerWindowSpec> windows;
  final List<CompilerQuestCandidate> candidates;
  final List<SolverTrack> tracks;
  final List<SolverReward> rewards;
  final List<SolverLock> locks;
  final int fallbackItemScale;
}

/// Real-input compiler translating verified P1–P3 domain records into a
/// deterministic, schema-v1 [CompiledSolverBundle] (`02-OPTIMIZER.md` § P4.01).
abstract final class OptimizerInputBuilder {
  static const int _maxExactLcmDenominator = 1000000;

  /// Compiles real P1–P3 domain records into a validated [CompiledSolverBundle]
  /// with deterministic canonical JSON, SHA-256 `inputHash`, per-item
  /// [FixedScaleTable], off-solver [ByproductProjection], and bidirectional
  /// [SolverIdLookupTable].
  static CompiledSolverBundle compile(OptimizerCompileInput input) {
    if (input.fallbackItemScale <= 0 ||
        input.fallbackItemScale > kJsMaxSafeInteger) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '定点数回退倍率必须为正安全整数（${input.fallbackItemScale}）。',
        causeCode: 'optimizer.invalid_scale',
      );
    }

    // 1. Canonical sorted selectedEvents.
    final List<DecimalId> sortedEvents = input.selectedEventIds.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final List<String> selectedEventIds = <String>[
      for (final DecimalId id in sortedEvents) id.value,
    ];
    final Map<String, DecimalId> eventLookup = <String, DecimalId>{
      for (final DecimalId id in sortedEvents) id.value: id,
    };

    // 2. Partition demand lines into scored targets (need > 0) vs zero-need
    // off-solver entries (never scored in `targets`).
    final Map<DecimalId, _CompiledTargetSpec> targetSpecByItemId =
        <DecimalId, _CompiledTargetSpec>{};
    final Set<DecimalId> zeroDemandItemIds = <DecimalId>{};
    for (final DemandLine line in input.demandLines) {
      if (!line.enabled) {
        continue;
      }
      final int remainingNeed =
          input.remainingNeedByItemId[line.itemId] ?? line.requested;
      if (remainingNeed < 0) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '素材 ${line.itemId.value} 剩余需求不能为负（$remainingNeed）。',
          causeCode: 'optimizer.negative_need',
        );
      }
      if (remainingNeed == 0) {
        zeroDemandItemIds.add(line.itemId);
        continue;
      }
      final _CompiledTargetSpec? prev = targetSpecByItemId[line.itemId];
      if (prev != null) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '重复的素材需求条目：${line.itemId.value}。',
          causeCode: 'optimizer.duplicate_target_item',
        );
      }
      targetSpecByItemId[line.itemId] = _CompiledTargetSpec(
        itemId: line.itemId,
        rawNeed: remainingNeed,
        priority: line.priority,
        hard: line.hard,
      );
    }

    // 3. Filter candidates strictly: reject unapproved teams; skip unselected
    // events, non-Chaldea stats, or zero-sample quests into diagnostics.
    final List<CompilerQuestCandidate> eligibleCandidates =
        <CompilerQuestCandidate>[];
    final List<SkippedChoiceDiagnostic> skippedChoices =
        <SkippedChoiceDiagnostic>[];

    for (final CompilerQuestCandidate c in input.candidates) {
      if (!c.approved) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '候选项 ${c.choiceId}（模板 ${c.segment.templateId}）未经用户认可，禁止纳入规划。',
          causeCode: 'optimizer.unapproved_team',
        );
      }
      final QuestProfile qp = c.questProfile;
      final DropStatProvenance prov = qp.dropStatProvenance;
      if (!input.selectedEventIds.contains(qp.eventId)) {
        skippedChoices.add(
          SkippedChoiceDiagnostic(
            choiceId: c.choiceId,
            eventId: qp.eventId,
            questId: qp.questId,
            reason: 'event_not_selected',
            detail: '所属活动 ${qp.eventId.value} 未被用户勾选。',
          ),
        );
        continue;
      }
      if (prov.source != 'chaldea') {
        skippedChoices.add(
          SkippedChoiceDiagnostic(
            choiceId: c.choiceId,
            eventId: qp.eventId,
            questId: qp.questId,
            reason: 'non_chaldea_source',
            detail: '掉落统计来源为 ${prov.source}，非 Chaldea 验证统计。',
          ),
        );
        continue;
      }
      if (prov.runs <= 0) {
        skippedChoices.add(
          SkippedChoiceDiagnostic(
            choiceId: c.choiceId,
            eventId: qp.eventId,
            questId: qp.questId,
            reason: 'non_positive_samples',
            detail: '掉落统计样本场次为 ${prov.runs}（需 > 0）。',
          ),
        );
        continue;
      }
      eligibleCandidates.add(c);
    }

    // 4. Compute horizon upper bound for overflow safety checks during scaling.
    int totalHorizonRuns = 0;
    for (final CompilerWindowSpec w in input.windows) {
      totalHorizonRuns += math.max<int>(0, w.maxRuns);
    }

    // 5. Compute per-item FixedScaleTable (exact LCM when safe, else fallback).
    final List<DecimalId> sortedTargetIds = targetSpecByItemId.keys.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final Map<String, FixedScaleEntry> scaleEntries =
        <String, FixedScaleEntry>{};
    final List<SolverTarget> solverTargets = <SolverTarget>[];
    final Map<String, DecimalId> itemLookup = <String, DecimalId>{};

    for (final DecimalId itemId in sortedTargetIds) {
      final _CompiledTargetSpec spec = targetSpecByItemId[itemId]!;
      final List<RationalQuantity> rates = <RationalQuantity>[
        for (final CompilerQuestCandidate c in eligibleCandidates)
          if (c.questProfile.effectiveRatesByItem.containsKey(itemId))
            c.questProfile.effectiveRatesByItem[itemId]!.effectivePerRun,
      ];
      final FixedScaleEntry scaleEntry = _chooseItemScale(
        itemId: itemId,
        rawNeed: spec.rawNeed,
        rates: rates,
        horizonRuns: totalHorizonRuns,
        fallbackScale: input.fallbackItemScale,
      );
      scaleEntries[itemId.value] = scaleEntry;
      itemLookup[itemId.value] = itemId;
      solverTargets.add(
        SolverTarget(
          id: itemId.value,
          need: scaleEntry.scaleNeed(spec.rawNeed),
          priority: spec.priority,
          hard: spec.hard,
        ),
      );
    }

    // 6. Compile deduplicated shared bond groups (`people`) strictly within
    // verified unlocked caps (NEVER reading speculative dreamfire stock and
    // excluding DataMissing bond entries).
    final Map<DecimalId, BondAccountServantInput> dedupBondByGroup =
        <DecimalId, BondAccountServantInput>{};
    final List<ExcludedBondDiagnostic> excludedBonds =
        <ExcludedBondDiagnostic>[];

    for (final BondAccountServantInput svt in input.bondServants) {
      if (dedupBondByGroup.containsKey(svt.bondGroupId)) {
        // Shared bond group appears once even when multiple instances exist.
        continue;
      }
      dedupBondByGroup[svt.bondGroupId] = svt;
    }

    final List<DecimalId> sortedBondGroups = dedupBondByGroup.keys.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final List<SolverPerson> solverPeople = <SolverPerson>[];
    final Map<String, DecimalId> bondGroupLookup = <String, DecimalId>{};
    final Set<DecimalId> eligibleBondGroups = <DecimalId>{};

    for (final DecimalId groupId in sortedBondGroups) {
      final BondAccountServantInput svt = dedupBondByGroup[groupId]!;
      final BondServantCatalog? cat = input.bondCatalogBySvtId[svt.svtId];
      if (cat == null) {
        excludedBonds.add(
          ExcludedBondDiagnostic(
            bondGroupId: groupId,
            svtId: svt.svtId,
            reason: 'missing_bond_catalog',
          ),
        );
        continue;
      }
      final int? curPoints = svt.points.valueOrNull;
      final int? curRank = svt.rank.valueOrNull;
      final int? exceed = svt.exceedCount.valueOrNull;
      if (curPoints == null || curRank == null || exceed == null) {
        excludedBonds.add(
          ExcludedBondDiagnostic(
            bondGroupId: groupId,
            svtId: svt.svtId,
            reason: 'missing_bond_snapshot_data',
          ),
        );
        continue;
      }
      final int derivedUnlocked = math.min<int>(
        BondConstants.maxBondRank,
        math.max<int>(curRank, cat.baseUnlockedCap + exceed),
      );
      final int unlockedCapRank = svt.unlockedMaxRank.valueOrNull != null
          ? math.min<int>(derivedUnlocked, svt.unlockedMaxRank.valueOrNull!)
          : derivedUnlocked;
      final int effectiveCapRank = svt.personalTargetRank == null
          ? unlockedCapRank
          : math.min<int>(unlockedCapRank, svt.personalTargetRank!);
      final int? capPoints = cat.thresholdForRank(effectiveCapRank);
      if (capPoints == null) {
        excludedBonds.add(
          ExcludedBondDiagnostic(
            bondGroupId: groupId,
            svtId: svt.svtId,
            reason: 'missing_growth_curve',
          ),
        );
        continue;
      }
      final int remaining = math.max<int>(0, capPoints - curPoints);
      if (remaining <= 0) {
        excludedBonds.add(
          ExcludedBondDiagnostic(
            bondGroupId: groupId,
            svtId: svt.svtId,
            reason: 'already_at_verified_cap',
          ),
        );
        continue;
      }

      // Emit ONLY verified, strictly increasing, uncrossed SQ milestones <= remaining.
      final List<SolverStoneMilestone> stones = <SolverStoneMilestone>[];
      int prevAt = 0;
      for (int r = curRank + 1; r <= effectiveCapRank; r++) {
        if (r < 6) {
          continue;
        }
        final int? reqPts = cat.thresholdForRank(r);
        if (reqPts == null || reqPts <= curPoints) {
          continue;
        }
        final int deltaPts = reqPts - curPoints;
        if (deltaPts <= prevAt || deltaPts > remaining) {
          continue;
        }
        final String canonicalId = BondRewardRuleTable.rewardIdFor(groupId, r);
        if (input.alreadyClaimedBondRewardIds.contains(canonicalId)) {
          continue;
        }
        final BondThresholdPayout payout = BondRewardRuleTable.payoutForRank(
          servant: cat,
          rank: r,
        );
        if (payout.freeStone > 0) {
          stones.add(
            SolverStoneMilestone(
              at: deltaPts,
              amount: payout.freeStone,
              rewardId: canonicalId,
            ),
          );
          prevAt = deltaPts;
        }
      }

      final int weight = input.bondWeightByGroupId[groupId] ?? 1;
      solverPeople.add(
        SolverPerson(
          id: groupId.value,
          remaining: remaining,
          weight: weight,
          stones: stones,
        ),
      );
      bondGroupLookup[groupId.value] = groupId;
      eligibleBondGroups.add(groupId);
    }

    // 7. Compile apples (deterministic enum order; zero SQ refill).
    final List<SolverApple> solverApples = <SolverApple>[];
    final Map<String, AppleKind> appleLookup = <String, AppleKind>{};
    for (final AppleKind kind in AppleKind.values) {
      final AppleBudgetSpec? budget = input.appleBudgets[kind];
      if (budget == null) {
        continue;
      }
      solverApples.add(
        SolverApple(
          id: kind.code,
          ap: input.appleApValues.apFor(kind),
          stock: budget.stock,
          reserve: budget.reserve,
          limit: budget.limit,
        ),
      );
      appleLookup[kind.code] = kind;
    }

    // 8. Compile chronological windows (preserving exact business order).
    final List<SolverWindow> solverWindows = <SolverWindow>[
      for (final CompilerWindowSpec w in input.windows)
        SolverWindow(
          id: w.windowId,
          ap: w.naturalAp,
          maxRuns: w.maxRuns,
          carryCap: w.carryCap,
          tea: w.teaCount,
          teaUntil: w.teaUntilWindowId,
          appleMin: w.appleMinByCode,
          appleMax: w.appleMaxByCode,
        ),
    ];

    // 9. Compile eligible choices + off-solver byproducts table.
    final List<SolverChoice> solverChoices = <SolverChoice>[];
    final Map<String, DecimalId> questLookup = <String, DecimalId>{};
    final Map<String, String> templateLookup = <String, String>{};
    final Map<DecimalId, Map<String, RationalQuantity>> byproductRates =
        <DecimalId, Map<String, RationalQuantity>>{};

    for (final DecimalId zeroItem in zeroDemandItemIds) {
      byproductRates.putIfAbsent(zeroItem, () => <String, RationalQuantity>{});
    }

    for (final CompilerQuestCandidate c in eligibleCandidates) {
      final QuestProfile qp = c.questProfile;
      final CandidateSegment seg = c.segment;
      questLookup[qp.questId.value] = qp.questId;
      templateLookup[c.choiceId] = '${seg.templateId}@${seg.templateRevision}';

      final Map<String, int> scaledItems = <String, int>{};
      for (final MapEntry<DecimalId, EffectiveDropRate> dropEntry
          in qp.effectiveRatesByItem.entries) {
        final DecimalId itemId = dropEntry.key;
        final RationalQuantity rate = dropEntry.value.effectivePerRun;
        final FixedScaleEntry? scaleEntry = scaleEntries[itemId.value];
        if (scaleEntry != null) {
          final int scaled = scaleEntry.scaleRate(rate);
          if (scaled > 0) {
            scaledItems[itemId.value] = scaled;
          }
        } else {
          // 0-need or untargeted drop -> record as off-solver byproduct only.
          byproductRates.putIfAbsent(
            itemId,
            () => <String, RationalQuantity>{},
          )[c.choiceId] = rate;
        }
      }

      final Map<String, int> bondMap = <String, int>{};
      for (final MapEntry<DecimalId, int> b in seg.bondByGroup.entries) {
        if (eligibleBondGroups.contains(b.key) && b.value > 0) {
          bondMap[b.key.value] = b.value;
        }
      }

      final List<String> requireRoom = <String>[
        for (final DecimalId gid in c.requireRoomGroupIds)
          if (eligibleBondGroups.contains(gid)) gid.value,
      ];
      final Map<String, int> minBond = <String, int>{
        for (final MapEntry<DecimalId, int> e in c.minBondByGroup.entries)
          if (eligibleBondGroups.contains(e.key)) e.key.value: e.value,
      };
      final Map<String, int> beforeBond = <String, int>{
        for (final MapEntry<DecimalId, int> e in c.beforeBondByGroup.entries)
          if (eligibleBondGroups.contains(e.key)) e.key.value: e.value,
      };

      solverChoices.add(
        SolverChoice(
          id: c.choiceId,
          event: qp.eventId.value,
          window: c.windowId,
          quest: qp.questId.value,
          team: '${seg.templateId}@${seg.templateRevision}',
          setup: seg.formationFingerprint,
          source: qp.dropStatProvenance.source,
          samples: qp.dropStatProvenance.runs,
          approved: true,
          ap: qp.apCost,
          items: scaledItems,
          tracks: c.trackIncrements,
          bond: bondMap,
          tea: seg.teaBatchId != null && seg.teaMultiplier > 1,
          requireRoom: requireRoom,
          minBond: minBond,
          beforeBond: beforeBond,
        ),
      );
    }

    // 10. Scale reward item amounts using the same per-item FixedScaleTable
    // (dropping untargeted items from reward payloads so unknown target keys
    // never enter `sheba.js`).
    final List<SolverReward> scaledRewards = <SolverReward>[
      for (final SolverReward r in input.rewards)
        SolverReward(
          id: r.id,
          track: r.track,
          first: r.first,
          every: r.every,
          limit: r.limit,
          items: <String, int>{
            for (final MapEntry<String, int> e in r.items.entries)
              if (scaleEntries.containsKey(e.key))
                e.key: scaleEntries[e.key]!.scaleNeed(e.value),
          },
          apples: r.apples,
        ),
    ];

    final SolverRequest request = SolverRequest(
      version: kSolverSchemaVersion,
      selectedEvents: selectedEventIds,
      targets: solverTargets,
      people: solverPeople,
      apples: solverApples,
      windows: solverWindows,
      choices: solverChoices,
      locks: input.locks,
      tracks: input.tracks,
      rewards: scaledRewards,
    );

    // 11. Strict schema pre-validation BEFORE returning bundle.
    SolverSchemaValidator.validateRequest(request);

    final String canonicalJson = request.toCanonicalJson();
    final String inputHash =
        crypto.sha256.convert(utf8.encode(canonicalJson)).toString();

    final Map<DecimalId, ByproductProjection> byproducts =
        <DecimalId, ByproductProjection>{
      for (final MapEntry<DecimalId, Map<String, RationalQuantity>> e
          in byproductRates.entries)
        e.key: ByproductProjection(
          itemId: e.key,
          zeroDemandLine: zeroDemandItemIds.contains(e.key),
          ratePerRunByChoiceId: e.value,
        ),
    };

    return CompiledSolverBundle(
      accountKey: input.accountKey,
      region: input.region,
      baseSnapshotId: input.baseSnapshotId,
      planRevision: input.planRevision,
      dataVersion: input.dataVersion,
      ruleVersion: input.ruleVersion,
      request: request,
      canonicalJson: canonicalJson,
      inputHash: inputHash,
      scaleTable: FixedScaleTable(scaleEntries),
      lookupTable: SolverIdLookupTable(
        itemBySolverId: itemLookup,
        bondGroupBySolverId: bondGroupLookup,
        eventBySolverId: eventLookup,
        questBySolverId: questLookup,
        appleBySolverId: appleLookup,
        templateByChoiceId: templateLookup,
      ),
      byproductsByItemId: byproducts,
      skippedChoices: skippedChoices,
      excludedBonds: excludedBonds,
    );
  }

  static FixedScaleEntry _chooseItemScale({
    required DecimalId itemId,
    required int rawNeed,
    required List<RationalQuantity> rates,
    required int horizonRuns,
    required int fallbackScale,
  }) {
    BigInt lcm = BigInt.one;
    bool exactPossible = true;
    final BigInt maxExactDen = BigInt.from(_maxExactLcmDenominator);
    final BigInt maxSafe = BigInt.from(kJsMaxSafeInteger);

    for (final RationalQuantity r in rates) {
      final BigInt d = BigInt.from(r.denominator);
      final BigInt g = lcm.gcd(d);
      lcm = (lcm ~/ g) * d;
      if (lcm > maxExactDen) {
        exactPossible = false;
        break;
      }
    }

    if (exactPossible) {
      final BigInt scaledNeed = BigInt.from(rawNeed) * lcm;
      if (scaledNeed > maxSafe) {
        exactPossible = false;
      } else {
        for (final RationalQuantity r in rates) {
          final BigInt perRun =
              (BigInt.from(r.numerator) * lcm) ~/ BigInt.from(r.denominator);
          if (perRun * BigInt.from(horizonRuns) > maxSafe) {
            exactPossible = false;
            break;
          }
        }
      }
    }

    if (exactPossible) {
      return FixedScaleEntry(
        solverItemId: itemId.value,
        itemId: itemId,
        scale: lcm.toInt(),
        isExact: true,
        maxPerRunRoundingError: RationalQuantity(0, 1),
      );
    }

    final int scale = fallbackScale;
    if (BigInt.from(rawNeed) * BigInt.from(scale) > maxSafe) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '素材 ${itemId.value} 需求量乘以缩放倍率后超出安全整数上限。',
        causeCode: 'optimizer.unsafe_integer_overflow',
      );
    }
    return FixedScaleEntry(
      solverItemId: itemId.value,
      itemId: itemId,
      scale: scale,
      isExact: false,
      maxPerRunRoundingError: RationalQuantity(1, 2 * scale),
    );
  }
}

final class _CompiledTargetSpec {
  const _CompiledTargetSpec({
    required this.itemId,
    required this.rawNeed,
    required this.priority,
    required this.hard,
  });

  final DecimalId itemId;
  final int rawNeed;
  final int priority;
  final bool hard;
}
