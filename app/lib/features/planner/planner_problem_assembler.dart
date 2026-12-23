// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

import '../bond/bond_snapshot_mapper.dart';
import '../bond/bond_template_state.dart';
import '../events/event_scope_state.dart';
import '../material/material_state.dart';
import 'planner_lock_accounting.dart';
import 'planner_models.dart';

/// One actionable reason why the production planner input is incomplete or a
/// candidate could not be admitted. Never silently repaired with fake data.
final class PlannerAssemblyIssue {
  const PlannerAssemblyIssue({
    required this.code,
    required this.summary,
    this.entityId,
  });

  final String code;
  final String summary;
  final String? entityId;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'summary': summary,
    if (entityId != null) 'entityId': entityId,
  };
}

/// Traceable output of the single production planner assembly path.
final class PlannerAssemblyResult {
  PlannerAssemblyResult({
    required this.problem,
    required List<PlannerAssemblyIssue> issues,
    required this.eligibleQuestCount,
    required this.generatedSegmentCount,
    required this.choiceCount,
    required this.targetCount,
    required this.selectedEventCount,
    this.templateId,
    this.templateRevision,
    this.templateApproved = false,
    this.windowCount = 0,
  }) : issues = List<PlannerAssemblyIssue>.unmodifiable(issues),
       assert(generatedSegmentCount >= choiceCount),
       assert(choiceCount >= 0);

  final PlannerProblemContext? problem;
  final List<PlannerAssemblyIssue> issues;
  final int eligibleQuestCount;
  final int generatedSegmentCount;
  final int choiceCount;
  final int targetCount;
  final int selectedEventCount;
  final String? templateId;
  final int? templateRevision;
  final bool templateApproved;
  final int windowCount;

  bool get hasProblem => problem != null;
}

final class _WindowGroup {
  _WindowGroup({
    required this.id,
    required this.startUtc,
    required this.endUtc,
    required this.effectiveStartUtc,
    required this.naturalAp,
  });

  final String id;
  final DateTime startUtc;
  final DateTime endUtc;
  final DateTime effectiveStartUtc;
  int naturalAp;
}

/// Single production assembly path from P1 account facts, P2 demand/event data
/// and P3 approved template candidates to a schema-validated P4 request.
///
/// It never invents stages, templates, AP, apple stock, bond caps or reward
/// baselines. Missing prerequisites are returned as [PlannerAssemblyIssue]s.
abstract final class PlannerProblemAssembler {
  /// Explicit per quest/template/window resource guard for the interactive
  /// planner. Exhaustive enumeration remains available in the pure bond API;
  /// reaching this bound is always surfaced as provisional/truncated.
  static const int maxAutoCandidateCombinations = 8192;
  static const int maxAutoCandidateSegments = 8192;

  static String _profileKey(QuestProfile profile) =>
      '${profile.eventId.value}|${profile.questId.value}|${profile.phase}|${profile.enemyVersion}';

  static DecimalId _profileEventId(String key) =>
      DecimalId(key.split('|').first);

  static PlannerAssemblyResult assemble({
    required AccountKey accountKey,
    required Region region,
    required int planRevision,
    required String? baseSnapshotId,
    required DataCatalog? catalog,
    required BondTemplateState bondState,
    required EventDropResolution eventResolution,
    required EventScopeState eventScopeState,
    required MaterialDevelopmentState materialState,
    required List<DemandProgressProjection> demandProjections,
    required Map<DecimalId, DataPresence<int>> currentStockByItemId,
    required int? actMax,
    required BondAccountInput? bondAccount,
    required BondAccountOverview? bondOverview,
    required Map<DecimalId, CeRuleSpec> ceRules,
    required Map<DecimalId, BondCraftEssenceStockInput> ceStockById,
    required Map<DecimalId, RewardState> rewardBaselines,
    Map<DecimalId, int>? remainingNeedOverrideByItemId,
    Set<String> alreadyClaimedBondRewardIds = const <String>{},
    List<SolverLock> preservedLocks = const <SolverLock>[],
    List<RunLockSpec> preservedUserLocks = const <RunLockSpec>[],
    Map<String, int>? completedRunsByLockId,
    List<ExecutionProgressEvent> executionEvents =
        const <ExecutionProgressEvent>[],
    Map<String, String> preservedLegacyChoiceIdAliases =
        const <String, String>{},
    Set<String> preservedPendingLegacyChoiceIds = const <String>{},
    Map<String, PlannerExecutionChoicesEvidence>
        preservedExecutionChoiceEvidence =
        const <String, PlannerExecutionChoicesEvidence>{},
    List<PlanScriptAttachment> preservedScriptAttachments =
        const <PlanScriptAttachment>[],
    DateTime? runAtUtc,
  }) {
    final issues = <PlannerAssemblyIssue>[];
    void addIssue(String code, String summary, {String? entityId}) {
      if (issues.any(
        (issue) => issue.code == code && issue.entityId == entityId,
      )) {
        return;
      }
      issues.add(
        PlannerAssemblyIssue(code: code, summary: summary, entityId: entityId),
      );
    }

    final template = bondState.template;
    final templates = bondState.templates;
    final selectedIds = eventScopeState.selectedEventIds.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final targetLines = <DemandLine>[
      for (final line in materialState.demandLines)
        if (line.enabled) line,
    ];
    final projectionsByItem = <DecimalId, DemandProgressProjection>{
      for (final projection in demandProjections)
        projection.line.itemId: projection,
    };
    final remainingNeedByItemId = <DecimalId, int>{};
    for (final line in targetLines) {
      final projection = projectionsByItem[line.itemId];
      remainingNeedByItemId[line.itemId] =
          projection?.remaining ?? line.requested;
      final override = remainingNeedOverrideByItemId?[line.itemId];
      if (override != null && override >= 0) {
        remainingNeedByItemId[line.itemId] = override;
      }
    }
    final positiveTargetIds = <DecimalId>{
      for (final line in targetLines)
        if ((remainingNeedByItemId[line.itemId] ?? 0) > 0) line.itemId,
    };

    PlannerAssemblyResult result({
      PlannerProblemContext? problem,
      int eligibleQuestCount = 0,
      int generatedSegmentCount = 0,
      int choiceCount = 0,
      int windowCount = 0,
    }) => PlannerAssemblyResult(
      problem: problem,
      issues: issues,
      eligibleQuestCount: eligibleQuestCount,
      generatedSegmentCount: generatedSegmentCount,
      choiceCount: choiceCount,
      targetCount: positiveTargetIds.length,
      selectedEventCount: selectedIds.length,
      templateId: template.templateId,
      templateRevision: template.revision,
      templateApproved: templates.any((t) => t.approved),
      windowCount: windowCount,
    );

    if (catalog == null) {
      addIssue('catalog_missing', '当前区服尚未加载游戏资料，请先在资料页刷新目录。');
      return result();
    }
    if (baseSnapshotId == null || bondAccount == null) {
      addIssue('snapshot_missing', '当前账号尚无可用快照，请先导入账号数据。');
      return result();
    }
    if (selectedIds.isEmpty) {
      addIssue('events_not_selected', '尚未在活动页勾选参与活动。');
    }
    if (positiveTargetIds.isEmpty) {
      addIssue('targets_missing', '尚未在素材页设置本轮需要新增的素材目标。');
    }

    final viewsById = <DecimalId, EventCatalogView>{
      for (final view in eventResolution.eventViews) view.event.eventId: view,
    };
    final selectedProfiles =
        <QuestProfile>[
          for (final profile in eventResolution.eligibleQuestProfiles)
            if (selectedIds.contains(profile.eventId)) profile,
        ]..sort((a, b) {
          final byEvent = a.eventId.value.compareTo(b.eventId.value);
          if (byEvent != 0) return byEvent;
          final byQuest = a.questId.value.compareTo(b.questId.value);
          if (byQuest != 0) return byQuest;
          final byPhase = a.phase.compareTo(b.phase);
          if (byPhase != 0) return byPhase;
          return a.enemyVersion.compareTo(b.enemyVersion);
        });

    // Business windows are first cut from every selected event/quest-phase
    // ORIGINAL open/close boundary into stable UTC [start,end) intervals. Only
    // afterwards is each interval clipped/filtered to the explicit planning
    // instant. The persistent window identity therefore never depends on
    // "now", list position or a temporary w_cn_N number.
    final asOfUtc = (runAtUtc ?? DateTime.now()).toUtc();
    final configuredNaturalApByEvent = <DecimalId, int>{};
    final originalEventWindowByEvent =
        <DecimalId, ({DateTime start, DateTime end})>{};
    for (final eventId in selectedIds) {
      final view = viewsById[eventId];
      final window =
          view?.window ?? catalog.findEvent(eventId)?.windowFor(region);
      if (window == null ||
          window.farmingStartUtc == null ||
          window.farmingEndUtc == null) {
        addIssue(
          'event_window_missing',
          '活动 ${eventId.value} 缺少当前区服可排期的起止时间窗。',
          entityId: eventId.value,
        );
        continue;
      }
      final start = window.farmingStartUtc!;
      final end = window.farmingEndUtc!;
      if (!end.isAfter(start)) {
        addIssue(
          'event_window_invalid',
          '活动 ${eventId.value} 的可刷时间窗起止无效。',
          entityId: eventId.value,
        );
        continue;
      }
      final configuredNaturalAp = eventScopeState
          .rewardConfigFor(eventId)
          .previewStartingNaturalAp;
      configuredNaturalApByEvent[eventId] = math.max(0, configuredNaturalAp);
      originalEventWindowByEvent[eventId] = (start: start, end: end);
      if (!end.isAfter(asOfUtc)) {
        addIssue(
          'event_window_expired',
          '活动 ${eventId.value} 的可刷时间窗已在规划时点之前结束。',
          entityId: eventId.value,
        );
        continue;
      }
    }
    final questVariantByKey = <String, CatalogQuest>{
      for (final quest in catalog.questVariants) quest.variantKey: quest,
    };
    final originalQuestIntervalByProfile =
        <String, ({DateTime start, DateTime end})>{};
    for (final profile in selectedProfiles) {
      final quest =
          questVariantByKey['${profile.questId.value}#p${profile.phase}#${profile.enemyVersion}'];
      if (quest == null) {
        continue;
      }
      final originalInterval = EventScopeFilter.futureFarmingInterval(
        window: profile.window,
        quest: quest,
      );
      if (originalInterval == null) {
        continue;
      }
      final key = _profileKey(profile);
      originalQuestIntervalByProfile[key] = (
        start: originalInterval.startUtc,
        end: originalInterval.endUtc,
      );
    }
    // Original business boundaries are collected from the catalog for every
    // statically eligible quest of every selected event BEFORE any "open at
    // planning instant" filtering. A quest that closed naturally (or has not
    // opened yet) therefore still preserves the historical cut that gives
    // other still-valid windows their stable identity, while only currently
    // eligible profiles ever contribute candidates.
    final boundaryQuestIntervals = <({DateTime start, DateTime end})>[];
    for (final eventId in selectedIds) {
      final event = catalog.findEvent(eventId);
      final window = viewsById[eventId]?.window ?? event?.windowFor(region);
      if (event == null || window == null) {
        continue;
      }
      for (final quest in catalog.questVariants) {
        if (quest.eventId != event.eventId &&
            !event.warIds.contains(quest.warId)) {
          continue;
        }
        if (!quest.isRepeatable ||
            (quest.apCost <= 0 && !quest.hasNonApEntryCost)) {
          continue;
        }
        final stat = catalog.dropStatForQuest(quest);
        if (stat == null || !stat.hasValidPositiveSamples) {
          continue;
        }
        final interval = EventScopeFilter.futureFarmingInterval(
          window: window,
          quest: quest,
        );
        if (interval != null) {
          boundaryQuestIntervals.add((
            start: interval.startUtc,
            end: interval.endUtc,
          ));
        }
      }
    }
    final cutTimes = <DateTime>{
      for (final w in originalEventWindowByEvent.values) ...<DateTime>[
        w.start,
        w.end,
      ],
      for (final interval
          in originalQuestIntervalByProfile.values) ...<DateTime>[
        interval.start,
        interval.end,
      ],
      for (final interval in boundaryQuestIntervals) ...<DateTime>[
        interval.start,
        interval.end,
      ],
    }.toList()..sort();
    final allAtomic =
        <
          ({
            String id,
            DateTime start,
            DateTime end,
            Set<DecimalId> activeEventIds,
            Set<String> activeProfileKeys,
          })
        >[];
    for (var i = 0; i + 1 < cutTimes.length; i++) {
      final start = cutTimes[i];
      final end = cutTimes[i + 1];
      if (!end.isAfter(start)) {
        continue;
      }
      final activeEvents = <DecimalId>{};
      final activeProfiles = <String>{};
      for (final entry in originalQuestIntervalByProfile.entries) {
        final interval = entry.value;
        if (!interval.start.isAfter(start) && !interval.end.isBefore(end)) {
          activeProfiles.add(entry.key);
          activeEvents.add(_profileEventId(entry.key));
        }
      }
      if (activeEvents.isEmpty) {
        continue;
      }
      allAtomic.add((
        id: PlannerWindowIdentity.stableId(
          region: region,
          startUtc: start,
          endUtc: end,
        ),
        start: start,
        end: end,
        activeEventIds: Set<DecimalId>.unmodifiable(activeEvents),
        activeProfileKeys: Set<String>.unmodifiable(activeProfiles),
      ));
    }
    // Original business boundaries are fixed above; only now drop windows
    // that have already ended and clip the still-active window to "now".
    final atomic =
        <
          ({
            String id,
            DateTime start,
            DateTime end,
            Set<DecimalId> activeEventIds,
            Set<String> activeProfileKeys,
          })
        >[
          for (final interval in allAtomic)
            if (interval.end.isAfter(asOfUtc)) interval,
        ];
    final windows = <_WindowGroup>[
      for (final interval in atomic)
        _WindowGroup(
          id: interval.id,
          startUtc: interval.start,
          endUtc: interval.end,
          effectiveStartUtc: interval.start.isBefore(asOfUtc)
              ? asOfUtc
              : interval.start,
          naturalAp: 0,
        ),
    ];
    final activeProfilesByWindowId = <String, Set<String>>{
      for (final interval in atomic)
        interval.id: Set<String>.unmodifiable(interval.activeProfileKeys),
    };
    if (atomic.isNotEmpty) {
      var componentStart = 0;
      final componentRanges = <({int startIndex, int endIndex})>[];
      for (var i = 1; i < atomic.length; i++) {
        final sharesActiveEvent = atomic[i - 1].activeEventIds
            .intersection(atomic[i].activeEventIds)
            .isNotEmpty;
        if (!sharesActiveEvent) {
          componentRanges.add((startIndex: componentStart, endIndex: i - 1));
          componentStart = i;
        }
      }
      componentRanges.add((
        startIndex: componentStart,
        endIndex: atomic.length - 1,
      ));
      for (final range in componentRanges) {
        final eventIds = <DecimalId>{
          for (var i = range.startIndex; i <= range.endIndex; i++)
            ...atomic[i].activeEventIds,
        };
        final naturalValues = <int>{
          for (final eventId in eventIds)
            configuredNaturalApByEvent[eventId] ?? 0,
        };
        final naturalAp = naturalValues.reduce(math.min);
        final firstWindow = windows[range.startIndex];
        firstWindow.naturalAp = naturalAp;
        if (naturalValues.length > 1) {
          addIssue(
            'window_natural_ap_conflict',
            '重叠时间窗 ${firstWindow.id} 的活动自然 AP 配置不一致，按较小值 $naturalAp 合并为一份，避免重复增加自然 AP。',
            entityId: firstWindow.id,
          );
        }
      }
    }
    final orderedWindows = windows;
    final questWindowsByProfileKey = <String, List<_WindowGroup>>{
      for (final profile in selectedProfiles)
        _profileKey(profile): <_WindowGroup>[
          for (final window in orderedWindows)
            if (activeProfilesByWindowId[window.id]?.contains(
                  _profileKey(profile),
                ) ??
                false)
              window,
        ],
    };
    // Every selected event must explain why it contributed zero candidates.
    for (final eventId in selectedIds) {
      if (selectedProfiles.any((p) => p.eventId == eventId)) {
        continue;
      }
      final view = viewsById[eventId];
      final reason = view?.exclusionReason;
      addIssue(
        'event_has_no_eligible_quest',
        '活动 ${eventId.value} 没有可进入候选的关卡（${reason?.name ?? 'unknown'}）。',
        entityId: eventId.value,
      );
    }

    // P1 facts: four apples and exact AP-per-apple from the account max AP.
    // Missing actMax may not be replaced by an assumed 140: golden/silver
    // restore values are unknown and are excluded from the discrete request.
    // Fixed-face cobalt/bronze and natural AP remain calculable independently.
    final hasActMax = actMax != null && actMax > 0;
    var missingActMaxAffectsPlan = false;
    if (!hasActMax) {
      addIssue(
        'missing_act_max',
        '快照缺少有效的 AP 上限，黄金/白银果实的恢复量未知，不能按假设的 140 核算或采纳依赖该值的方案。',
      );
    }
    final appleApValues = AppleApValues(maxAp: hasActMax ? actMax : 140);
    final appleBudgets = <AppleKind, AppleBudgetSpec>{};
    var totalAppleAp = 0;
    for (final kind in AppleKind.values) {
      final presence = currentStockByItemId[kind.itemId];
      final value = presence?.valueOrNull;
      if (value == null) {
        addIssue(
          'missing_apple_stock',
          '快照缺少${kind.label}库存事实，不能假定有库存。',
          entityId: kind.code,
        );
      }
      final stock = math.max(0, value ?? 0);
      if (!hasActMax &&
          (kind == AppleKind.golden || kind == AppleKind.silver)) {
        if (stock > 0) {
          missingActMaxAffectsPlan = true;
        }
        continue;
      }
      appleBudgets[kind] = AppleBudgetSpec(stock: stock);
      totalAppleAp += stock * appleApValues.apFor(kind);
    }
    final minApCost = selectedProfiles.fold<int?>(
      null,
      (min, profile) =>
          profile.apCost > 0 && (min == null || profile.apCost < min)
          ? profile.apCost
          : min,
    );
    final totalNaturalAp = orderedWindows.fold<int>(
      0,
      (sum, window) => sum + window.naturalAp,
    );
    final maxRunsUpperBound = minApCost == null
        ? 0
        : (totalAppleAp + totalNaturalAp) ~/ minApCost;

    // P3 approved templates + open backline / CE search.
    for (final candidateTemplate in templates) {
      if (!candidateTemplate.approved) {
        addIssue(
          'template_not_approved',
          '编队模板「${candidateTemplate.name}」尚未在羁绊页确认认可，不能自动纳入候选。',
          entityId: candidateTemplate.templateId,
        );
      }
    }
    final bondCatalog = mapCatalogToBondCatalog(catalog);
    if (bondOverview == null) {
      addIssue('bond_overview_missing', '当前账号羁绊概览尚未解析，请先同步有效快照与羁绊曲线。');
    } else if (bondOverview.eligibleServants.isEmpty) {
      addIssue(
        'bond_no_eligible_servant',
        '当前账号没有可正式参与规划的羁绊从者（缺少羁绊点数/等级/成长曲线或已满羁绊）。',
      );
    }
    final bondServants = <BondAccountServantInput>[
      for (final servant in bondAccount.servants)
        BondAccountServantInput(
          bondGroupId: servant.bondGroupId,
          svtId: servant.svtId,
          points: servant.points,
          rank: servant.rank,
          exceedCount: servant.exceedCount,
          unlockedMaxRank: servant.unlockedMaxRank,
          unlockedRankSource: servant.unlockedRankSource,
          inStorage: servant.inStorage,
          isGrand: servant.isGrand,
          ascension: servant.ascension,
          personalTargetRank:
              bondState.policy.personalTargetRanks[servant.svtId] ??
              bondState.policy.personalTargetRanks[servant.bondGroupId],
          instanceCount: servant.instanceCount,
          costumeIds: servant.costumeIds,
        ),
    ];

    // P2.04/P4.104 reward branches: compile only from confirmed baseline state,
    // combine the legal branch space across selected events, and keep every
    // branch for unified production evaluation (never silently take the first).
    List<CompiledRewardBranch> combinedBranches = <CompiledRewardBranch>[
      CompiledRewardBranch(
        branchId: 'branch_0',
        description: '',
        tracks: const <SolverTrack>[],
        rewards: const <SolverReward>[],
        immediateShopItems: const <DecimalId, int>{},
        immediateShopApples: const <AppleKind, int>{},
        immediateShopPurchasesByShopId: const <DecimalId, int>{},
        trackIdByItemId: const <DecimalId, String>{},
      ),
    ];
    var rewardBranchesTruncated = false;
    for (final eventId in selectedIds) {
      final event = catalog.findEvent(eventId);
      final baseline = rewardBaselines[eventId];
      if (event == null || baseline == null) {
        if (event?.hasRewardsCatalog ?? false) {
          addIssue(
            'reward_baseline_missing',
            '活动 ${eventId.value} 缺少已确认的奖励基线，不能推算商店/抽箱/点数奖励。',
            entityId: eventId.value,
          );
        }
        continue;
      }
      final config = eventScopeState.rewardConfigFor(eventId);
      final enabledShopIds = <DecimalId>{
        for (final entry in event.shopEntries)
          if (!config.disabledShopIds.contains(entry.shopId)) entry.shopId,
      };
      final compilation = RewardCompiler.compileEventBranches(
        event: event,
        baselineState: baseline,
        enabledShopIds: enabledShopIds,
      );
      if (compilation.wasTruncated) {
        rewardBranchesTruncated = true;
        addIssue(
          'reward_branches_truncated',
          '活动 ${eventId.value} 的商店/抽箱奖励分支超过枚举上限，当前请求只保留已枚举分支。',
          entityId: eventId.value,
        );
      }
      if (compilation.branches.isEmpty) {
        continue;
      }
      final nextCombined = <CompiledRewardBranch>[];
      for (final base in combinedBranches) {
        for (final eventBranch in compilation.branches) {
          if (nextCombined.length >= RewardCompiler.defaultMaxBranches) {
            if (!rewardBranchesTruncated) {
              rewardBranchesTruncated = true;
              addIssue(
                'reward_branches_truncated',
                '跨活动互斥奖励分支组合超过枚举上限，当前请求只保留已枚举分支。',
              );
            }
            break;
          }
          final tracksById = <String, SolverTrack>{
            for (final t in base.tracks) t.id: t,
            for (final t in eventBranch.tracks) t.id: t,
          };
          final immediateItems = <DecimalId, int>{...base.immediateShopItems};
          for (final entry in eventBranch.immediateShopItems.entries) {
            immediateItems[entry.key] =
                (immediateItems[entry.key] ?? 0) + entry.value;
          }
          final immediateApples = <AppleKind, int>{...base.immediateShopApples};
          for (final entry in eventBranch.immediateShopApples.entries) {
            immediateApples[entry.key] =
                (immediateApples[entry.key] ?? 0) + entry.value;
          }
          final immediatePurchases = <DecimalId, int>{
            ...base.immediateShopPurchasesByShopId,
          };
          for (final entry
              in eventBranch.immediateShopPurchasesByShopId.entries) {
            immediatePurchases[entry.key] =
                (immediatePurchases[entry.key] ?? 0) + entry.value;
          }
          final desc = <String>[
            if (base.description.isNotEmpty) base.description,
            if (eventBranch.description.isNotEmpty) eventBranch.description,
          ].join(' | ');
          nextCombined.add(
            CompiledRewardBranch(
              branchId: eventBranch.branchId,
              description: desc,
              tracks: tracksById.values.toList(),
              rewards: <SolverReward>[...base.rewards, ...eventBranch.rewards],
              immediateShopItems: immediateItems,
              immediateShopApples: immediateApples,
              immediateShopPurchasesByShopId: immediatePurchases,
              trackIdByItemId: <DecimalId, String>{
                ...base.trackIdByItemId,
                ...eventBranch.trackIdByItemId,
              },
            ),
          );
        }
      }
      combinedBranches = nextCombined;
    }
    for (int i = 0; i < combinedBranches.length; i++) {
      final branch = combinedBranches[i];
      combinedBranches[i] = CompiledRewardBranch(
        branchId: 'branch_${i + 1}',
        description: branch.description,
        tracks: branch.tracks,
        rewards: branch.rewards,
        immediateShopItems: branch.immediateShopItems,
        immediateShopApples: branch.immediateShopApples,
        immediateShopPurchasesByShopId: branch.immediateShopPurchasesByShopId,
        trackIdByItemId: branch.trackIdByItemId,
      );
    }
    if (!hasActMax) {
      bool isUnknownApKind(AppleKind kind) =>
          kind == AppleKind.golden || kind == AppleKind.silver;
      for (var i = 0; i < combinedBranches.length; i++) {
        final branch = combinedBranches[i];
        final immediateApples = <AppleKind, int>{};
        for (final entry in branch.immediateShopApples.entries) {
          if (entry.value <= 0) {
            continue;
          }
          if (isUnknownApKind(entry.key)) {
            missingActMaxAffectsPlan = true;
            continue;
          }
          immediateApples[entry.key] = entry.value;
        }
        final rewards = <SolverReward>[];
        for (final reward in branch.rewards) {
          final filteredApples = <String, int>{};
          var droppedUnknown = false;
          for (final entry in reward.apples.entries) {
            final kind = AppleKind.fromCode(entry.key);
            if (kind != null && isUnknownApKind(kind)) {
              if (entry.value > 0) {
                droppedUnknown = true;
                missingActMaxAffectsPlan = true;
              }
              continue;
            }
            filteredApples[entry.key] = entry.value;
          }
          rewards.add(
            droppedUnknown
                ? SolverReward(
                    id: reward.id,
                    track: reward.track,
                    first: reward.first,
                    every: reward.every,
                    limit: reward.limit,
                    items: reward.items,
                    apples: filteredApples,
                  )
                : reward,
          );
        }
        combinedBranches[i] = CompiledRewardBranch(
          branchId: branch.branchId,
          description: branch.description,
          tracks: branch.tracks,
          rewards: rewards,
          immediateShopItems: branch.immediateShopItems,
          immediateShopApples: immediateApples,
          immediateShopPurchasesByShopId: branch.immediateShopPurchasesByShopId,
          trackIdByItemId: branch.trackIdByItemId,
        );
      }
    }
    final defaultBranch = combinedBranches.first;
    final tracksById = <String, SolverTrack>{
      for (final t in defaultBranch.tracks) t.id: t,
    };
    final rewards = <SolverReward>[...defaultBranch.rewards];
    final trackMapByEventId = <DecimalId, Map<DecimalId, String>>{};
    for (final eventId in selectedIds) {
      final branch = defaultBranch;
      trackMapByEventId[eventId] = <DecimalId, String>{
        for (final entry in branch.trackIdByItemId.entries)
          if (entry.value.contains('/${eventId.value}/'))
            entry.key: entry.value,
      };
    }

    final runAt = asOfUtc;
    final candidates = <CompilerQuestCandidate>[];
    final candidateMeta =
        <
          ({
            CompilerQuestCandidate candidate,
            CandidateSegment segment,
            QuestProfile profile,
            String windowId,
          })
        >[];
    var generatedSegmentCount = 0;
    var candidateGenerationTruncated = false;
    String? candidateGenerationTruncationReason;
    for (final profile in selectedProfiles) {
      final eventWindows =
          questWindowsByProfileKey[_profileKey(profile)] ?? const [];
      if (eventWindows.isEmpty || bondOverview == null) {
        continue;
      }
      final approvedList =
          eventScopeState.approvedTemplatesByQuestId[profile.questId];
      final eligibleTemplates = <TeamTemplate>[];
      for (final candidateTemplate in templates) {
        if (!candidateTemplate.approved ||
            !candidateTemplate.appliesToQuest(profile.questId.value)) {
          continue;
        }
        final templateRevisionKey =
            '${candidateTemplate.templateId}@${candidateTemplate.revision}';
        if (approvedList != null &&
            !approvedList.contains(candidateTemplate.templateId) &&
            !approvedList.contains(templateRevisionKey)) {
          addIssue(
            'template_not_approved_for_quest',
            approvedList.isEmpty
                ? '关卡 ${profile.questId.value} 已显式取消全部模板许可，不包含 ${candidateTemplate.name} r${candidateTemplate.revision}。'
                : '关卡 ${profile.questId.value} 已认可模板列表不包含 ${candidateTemplate.name} r${candidateTemplate.revision}。',
            entityId:
                '${profile.questId.value}:${candidateTemplate.templateId}',
          );
          continue;
        }
        eligibleTemplates.add(candidateTemplate);
      }
      if (eligibleTemplates.isEmpty) {
        if (templates.any((t) => t.approved)) {
          addIssue(
            'no_approved_template_for_quest',
            '关卡 ${profile.questId.value} 没有适用于该关卡的已认可模板。',
            entityId: profile.questId.value,
          );
        }
        continue;
      }
      for (final window in eventWindows) {
        for (final currentTemplate in eligibleTemplates) {
          final templateEntity =
              '${profile.questId.value}:${currentTemplate.templateId}';
          final questContext = BondQuestContext(
            questId: profile.questId.value,
            apCost: profile.apCost,
            baseBond: profile.baseBond,
            maxCost: currentTemplate.maxPartyCost,
          );
          CandidateGenerationResult generated;
          try {
            generated = const CandidateSegmentGenerator().generateCandidates(
              template: currentTemplate,
              policy: bondState.policy,
              catalog: bondCatalog,
              overview: bondOverview,
              quest: questContext,
              ceRules: ceRules,
              ceStockById: ceStockById,
              runAtUtc: runAt,
              maxRunsInWindow: math.max(1, maxRunsUpperBound),
              maxCandidateServantsPool: math.max(
                1,
                bondOverview.servants.length,
              ),
              maxCombinations: maxAutoCandidateCombinations,
              maxCandidateSegments: maxAutoCandidateSegments,
            );
          } catch (error) {
            addIssue(
              'candidate_generation_failed',
              '关卡 ${profile.questId.value} / ${currentTemplate.name} 编队候选计算失败：${error.runtimeType}',
              entityId: templateEntity,
            );
            continue;
          }
          for (final diagnostic in generated.diagnostics) {
            addIssue(
              'formation_${diagnostic.code.replaceAll('.', '_')}',
              diagnostic.summary,
              entityId: templateEntity,
            );
          }
          if (generated.truncated) {
            candidateGenerationTruncated = true;
            candidateGenerationTruncationReason ??=
                generated.truncationReason ?? 'candidate_generation_truncated';
            addIssue(
              'candidate_generation_truncated',
              '关卡 ${profile.questId.value} / ${currentTemplate.name} 的编队候选达到资源上限（${generated.truncationReason ?? 'resource_limit'}），仅保留部分可行候选，不能视为已证明最优或不可行。',
              entityId: templateEntity,
            );
          }
          if (generated.candidates.isEmpty) {
            if (!generated.truncated) {
              addIssue(
                'no_legal_team_for_quest',
                '关卡 ${profile.questId.value} / ${currentTemplate.name} 没有满足锁定/Cost/礼装/羁绊硬约束的合法组合。',
                entityId: templateEntity,
              );
            }
            continue;
          }
          generatedSegmentCount += generated.candidates.length;
          final trackMap = trackMapByEventId[profile.eventId] ?? const {};
          for (var i = 0; i < generated.candidates.length; i++) {
            final segment = generated.candidates[i];
            final trackIncrements = <String, int>{};
            for (final entry in trackMap.entries) {
              final rate =
                  profile.effectiveRatesByItem[entry.key]?.effectivePerRun;
              if (rate == null || rate.numerator <= 0) {
                continue;
              }
              if (rate.denominator != 1) {
                addIssue(
                  'fractional_track_increment',
                  '关卡 ${profile.questId.value} 的轨道 ${entry.value} 每场期望 ${rate.numerator}/${rate.denominator} 不是整数，未擅自取整。',
                  entityId: '${profile.questId.value}:${entry.value}',
                );
                continue;
              }
              trackIncrements[entry.value] = rate.numerator;
            }
            // Business identity, never a candidate-array index: the same
            // quest/window/template revision/actual formation/tea binding keeps
            // the same id even if another template or candidate changes the
            // enumeration order. Changing a slot, servant, CE instance,
            // template revision, stage or window intentionally changes it.
            final choiceId = PlannerChoiceIdentity.stableId(
              windowId: window.id,
              eventId: profile.eventId.value,
              questId: profile.questId.value,
              phase: profile.phase,
              enemyVersion: profile.enemyVersion,
              templateId: segment.templateId,
              templateRevision: segment.templateRevision,
              formationFingerprint: segment.formationFingerprint,
              teaBatchId: segment.teaBatchId,
              teaMultiplier: segment.teaMultiplier,
            );
            final candidate = CompilerQuestCandidate(
              choiceId: choiceId,
              windowId: window.id,
              questProfile: profile,
              segment: segment,
              approved: true,
              trackIncrements: trackIncrements,
            );
            candidates.add(candidate);
            candidateMeta.add((
              candidate: candidate,
              segment: segment,
              profile: profile,
              windowId: window.id,
            ));
          }
        }
      }
    }

    // P4.305: carry the real slot/role/servant/CE configuration of every
    // compiled candidate, keyed by the same stable choiceId used by the solver
    // plan steps. UI detail comes from this identity, never from bond deltas.
    final templateByRevisionKey = <String, TeamTemplate>{
      for (final t in templates) '${t.templateId}@${t.revision}': t,
    };
    final choiceFormationById = <String, PlannerChoiceFormation>{};
    final choicePhaseById = <String, int>{};
    final choiceEnemyVersionById = <String, String>{};
    final choiceQuestNameById = <String, String>{};
    String? formationLabel(String? name, String? id) => name ?? id;
    for (final entry in candidateMeta) {
      final segment = entry.segment;
      choicePhaseById[entry.candidate.choiceId] = entry.profile.phase;
      choiceEnemyVersionById[entry.candidate.choiceId] =
          entry.profile.enemyVersion;
      choiceQuestNameById[entry.candidate.choiceId] = entry.profile.questName;
      final template =
          templateByRevisionKey['${segment.templateId}@${segment.templateRevision}'];
      final ceBySlot = <int, CePlacement>{
        for (final ce in segment.ceInstances) ce.slotIndex: ce,
      };
      final slots = <PlannerFormationSlotState>[];
      for (var slot = 0; slot < 6; slot++) {
        final role = template != null && slot < template.slots.length
            ? template.slots[slot].role
            : SlotRole.explicitEmpty;
        final member = slot < segment.members.length
            ? segment.members[slot]
            : null;
        final ce = ceBySlot[slot];
        final hasContent = member != null || ce != null;
        final isOpenRole =
            role == SlotRole.adjustableBond || role == SlotRole.support;
        if (!hasContent && !isOpenRole) {
          continue;
        }
        final servantName = member == null
            ? null
            : (catalog.findServant(member)?.name ?? member.value);
        final ceName = ce == null
            ? null
            : (catalog.craftEssencesById[ce.ceId]?.name ?? ce.ceId.value);
        slots.add(
          PlannerFormationSlotState(
            slotIndex: slot,
            roleCode: role.code,
            roleLabel: role.label,
            servantId: member?.value,
            servantName: formationLabel(servantName, member?.value),
            ceId: ce?.ceId.value,
            ceName: ceName,
            ceIsMlb: ce?.isMlb ?? false,
            ceIsSupport: ce?.isSupport ?? false,
          ),
        );
      }
      choiceFormationById[entry.candidate.choiceId] = PlannerChoiceFormation(
        templateId: segment.templateId,
        templateRevision: segment.templateRevision,
        templateName: template?.name ?? segment.templateId,
        slots: slots,
        formationFingerprint: segment.formationFingerprint,
      );
    }

    for (final itemId in positiveTargetIds) {
      final hasSource = candidateMeta.any(
        (entry) =>
            (entry
                    .profile
                    .effectiveRatesByItem[itemId]
                    ?.effectivePerRun
                    .numerator ??
                0) >
            0,
      );
      if (!hasSource) {
        addIssue(
          'target_source_missing',
          '目标「${catalog.findItem(itemId)?.name ?? itemId.value}」在当前已选活动、已认可模板和合法编队中没有可用掉落来源。',
          entityId: itemId.value,
        );
      }
    }

    if (orderedWindows.isEmpty) {
      addIssue('windows_empty', '没有可用于排期的活动时间窗，无法生成求解请求。');
      return result(
        eligibleQuestCount: selectedProfiles.length,
        generatedSegmentCount: generatedSegmentCount,
      );
    }

    // Every solve path (first solve, edits, snapshot/replan, all reward
    // branches, comparisons and curves) receives the same remaining locks
    // derived from the current draft specs and actual completion ledger.
    // Locks are never silently dropped or narrowed when a bound choice
    // disappears; that blocks evaluation until the user resolves it.
    final legalChoiceIds = <String>{
      for (final candidate in candidates) candidate.choiceId,
    };
    final compiledLocks = <SolverLock>[];
    final resolvedUserLocks = <RunLockSpec>[];
    final legacyChoiceIdAliases = <String, String>{
      ...preservedLegacyChoiceIdAliases,
    };
    final pendingLegacyChoiceIds = <String>{...preservedPendingLegacyChoiceIds};
    final expiredUserLockIds = <String>{};
    ShebaError? hardConstraintError;
    String? choiceProfileKey(String choiceId) {
      String? eventId;
      String? questId;
      String? phase;
      String? enemyVersion;
      for (final token in choiceId.split('|')) {
        if (token.startsWith('e:')) {
          eventId = token.substring(2);
        } else if (token.startsWith('q:')) {
          questId = token.substring(2);
        } else if (token.startsWith('p:')) {
          phase = token.substring(2);
        } else if (token.startsWith('v:')) {
          enemyVersion = token.substring(2);
        }
      }
      if (eventId == null ||
          questId == null ||
          phase == null ||
          enemyVersion == null) {
        return null;
      }
      return '$eventId|$questId|$phase|$enemyVersion';
    }

    List<String> possibleLegacyTargets(String choiceId) {
      final legacyWindow = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
      final legacy = legacyWindow == null
          ? null
          : PlannerWindowIdentity.parseLegacy(legacyWindow);
      if (legacy == null) {
        return const <String>[];
      }
      final profileKey = choiceProfileKey(choiceId);
      if (profileKey == null) {
        return const <String>[];
      }
      final candidateIndices = <int>[];
      for (var i = 0; i < allAtomic.length; i++) {
        final index = i + 1;
        if (index < legacy.number) {
          continue;
        }
        final window = allAtomic[i];
        final parsed = PlannerWindowIdentity.parse(window.id);
        if (parsed == null || parsed.region != legacy.region) {
          continue;
        }
        if (!window.activeProfileKeys.contains(profileKey)) {
          continue;
        }
        candidateIndices.add(i);
      }
      return <String>{
        for (final index in candidateIndices)
          PlannerChoiceIdentity.withWindowId(choiceId, allAtomic[index].id),
      }.toList()..sort();
    }

    // A stable execution recorded on an earlier whole window keeps every
    // business configuration token. When the selected event scope later
    // splits that original interval along effective boundaries, each piece is
    // a possible factual time window for the same execution. Expired pieces
    // and pieces outside the current lock remain in the candidate set: the
    // split boundary changes the window identity, not what configuration was
    // played.
    List<String> possibleStableTargets(String choiceId) {
      final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
      final parsed = windowId == null
          ? null
          : PlannerWindowIdentity.parse(windowId);
      if (parsed == null) {
        return <String>[choiceId];
      }
      final points = <DateTime>{
        parsed.startUtc,
        parsed.endUtc,
        for (final cut in cutTimes)
          if (cut.isAfter(parsed.startUtc) && cut.isBefore(parsed.endUtc)) cut,
      }.toList()..sort();
      final result = <String>{};
      for (var i = 0; i + 1 < points.length; i++) {
        if (!points[i + 1].isAfter(points[i])) {
          continue;
        }
        final pieceId = PlannerWindowIdentity.stableId(
          region: parsed.region,
          startUtc: points[i],
          endUtc: points[i + 1],
        );
        result.add(PlannerChoiceIdentity.withWindowId(choiceId, pieceId));
      }
      if (result.isEmpty) {
        result.add(choiceId);
      }
      return result.toList()..sort();
    }

    String? proveLegacyTarget(String choiceId) {
      final targets = possibleLegacyTargets(choiceId);
      return targets.length == 1 ? targets.single : null;
    }

    ({
      String? stableChoiceId,
      bool expired,
      bool legacyAmbiguous,
      bool missing,
      String? aliasFrom,
      String? aliasTo,
    })
    resolveLockChoice(String choiceId) {
      final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
      if (windowId == null) {
        return (
          stableChoiceId: null,
          expired: false,
          legacyAmbiguous: false,
          missing: true,
          aliasFrom: null,
          aliasTo: null,
        );
      }
      final parsedWindow = PlannerWindowIdentity.parse(windowId);
      if (parsedWindow != null) {
        final businessWindow = allAtomic
            .where((window) => window.id == windowId)
            .firstOrNull;
        final expired = businessWindow != null
            ? !businessWindow.end.isAfter(asOfUtc)
            : !parsedWindow.endUtc.isAfter(asOfUtc);
        return (
          stableChoiceId: choiceId,
          expired: expired,
          legacyAmbiguous: false,
          missing: !expired && !legalChoiceIds.contains(choiceId),
          aliasFrom: null,
          aliasTo: null,
        );
      }
      if (pendingLegacyChoiceIds.contains(choiceId)) {
        return (
          stableChoiceId: null,
          expired: false,
          legacyAmbiguous: true,
          missing: false,
          aliasFrom: null,
          aliasTo: null,
        );
      }
      final persistedAlias = legacyChoiceIdAliases[choiceId];
      if (persistedAlias != null && persistedAlias.isNotEmpty) {
        final targetWindowId = PlannerChoiceIdentity.windowIdFromChoiceId(
          persistedAlias,
        );
        final parsedTarget = targetWindowId == null
            ? null
            : PlannerWindowIdentity.parse(targetWindowId);
        final expiredByTime =
            parsedTarget != null && !parsedTarget.endUtc.isAfter(asOfUtc);
        final targetWindow = targetWindowId == null
            ? null
            : allAtomic
                  .where((window) => window.id == targetWindowId)
                  .firstOrNull;
        if (targetWindow == null && !expiredByTime) {
          // The proven original interval no longer exists after the player
          // changed the selected business range (split or merge). Never
          // silently transfer the old proof to a different interval.
          pendingLegacyChoiceIds.add(choiceId);
          return (
            stableChoiceId: null,
            expired: false,
            legacyAmbiguous: true,
            missing: false,
            aliasFrom: null,
            aliasTo: null,
          );
        }
        final expired = targetWindow != null
            ? !targetWindow.end.isAfter(asOfUtc)
            : expiredByTime;
        final legal = legalChoiceIds.contains(persistedAlias);
        return (
          stableChoiceId: persistedAlias,
          expired: expired,
          legacyAmbiguous: false,
          missing: !expired && !legal,
          aliasFrom: null,
          aliasTo: null,
        );
      }
      final legacy = PlannerWindowIdentity.parseLegacy(windowId);
      if (legacy == null) {
        return (
          stableChoiceId: null,
          expired: false,
          legacyAmbiguous: false,
          missing: true,
          aliasFrom: null,
          aliasTo: null,
        );
      }
      final proven = proveLegacyTarget(choiceId);
      if (proven == null) {
        pendingLegacyChoiceIds.add(choiceId);
        return (
          stableChoiceId: null,
          expired: false,
          legacyAmbiguous: true,
          missing: false,
          aliasFrom: null,
          aliasTo: null,
        );
      }
      final targetWindowId = PlannerChoiceIdentity.windowIdFromChoiceId(proven);
      final targetWindow = allAtomic
          .where((window) => window.id == targetWindowId)
          .first;
      legacyChoiceIdAliases[choiceId] = proven;
      final expired = !targetWindow.end.isAfter(asOfUtc);
      final legal = legalChoiceIds.contains(proven);
      return (
        stableChoiceId: proven,
        expired: expired,
        legacyAmbiguous: false,
        missing: !expired && !legal,
        aliasFrom: choiceId,
        aliasTo: proven,
      );
    }

    // Keep every evidenced attribution target for legacy execution rows. The
    // set only grows when the current scope provides additional candidates;
    // narrowing the current selection never proves an old event into a
    // smaller domain.
    final executionEvidence = <String, PlannerExecutionChoicesEvidence>{
      ...preservedExecutionChoiceEvidence,
    };
    final distinctIdentitiesByEventId = <String, Set<String>>{};
    for (final event in executionEvents) {
      distinctIdentitiesByEventId
          .putIfAbsent(event.eventId, () => <String>{})
          .add(PlannerExecutionKeys.encode(event.stepId, event.eventId));
    }
    for (final event in executionEvents) {
      if (event.runsDelta <= 0) {
        continue;
      }
      final raw = event.actualChoiceId.trim();
      if (raw.isEmpty) {
        continue;
      }
      final identityKey = PlannerExecutionKeys.encode(
        event.stepId,
        event.eventId,
      );
      final exactRaw = executionEvidence[identityKey];
      final plainRaw = executionEvidence[event.eventId];
      final duplicateEventId =
          (distinctIdentitiesByEventId[event.eventId]?.length ?? 0) > 1;
      PlannerExecutionChoicesEvidence? existing;
      var ambiguousLegacyEvidence = false;
      if (exactRaw != null && exactRaw.sourceChoiceId.trim() == raw) {
        existing = exactRaw;
        if (duplicateEventId &&
            identityKey != event.eventId &&
            plainRaw != null &&
            (exactRaw.confirmedChoiceId == null ||
                exactRaw.confirmedChoiceId!.isEmpty)) {
          ambiguousLegacyEvidence = true;
        }
      } else if (plainRaw != null) {
        if (!duplicateEventId) {
          if (plainRaw.sourceChoiceId.trim() == raw) {
            existing = plainRaw;
          }
        } else {
          // A legacy single-event-id entry cannot say which step's row it was
          // about. Never apply it to the first row or copy it to every row.
          ambiguousLegacyEvidence = true;
        }
      }
      final computed = <String>[
        if (PlannerLockAccounting.isLegacyChoiceId(raw))
          ...possibleLegacyTargets(raw)
        else
          ...possibleStableTargets(raw),
      ];
      if (existing == null &&
          !PlannerLockAccounting.isLegacyChoiceId(raw) &&
          computed.length <= 1 &&
          !ambiguousLegacyEvidence) {
        continue;
      }
      final mergedPossible = <String>{
        ...?existing?.possibleChoiceIds,
        ...computed,
      }.toList()..sort();
      final confirmed = existing?.confirmedChoiceId;
      final storageKey = exactRaw != null && identityKey != event.eventId
          ? identityKey
          : (duplicateEventId || ambiguousLegacyEvidence
                ? identityKey
                : event.eventId);
      executionEvidence[storageKey] = PlannerExecutionChoicesEvidence(
        sourceChoiceId: raw,
        possibleChoiceIds: mergedPossible,
        confirmedChoiceId:
            confirmed != null && mergedPossible.contains(confirmed)
            ? confirmed
            : null,
      );
    }

    PlannerExecutionSettlement settlement =
        const PlannerExecutionSettlement.empty();
    if (preservedUserLocks.isEmpty) {
      compiledLocks.addAll(preservedLocks);
      settlement = PlannerLockAccounting.settle(
        locks: const <RunLockSpec>[],
        events: executionEvents,
        evidenceByEventId: executionEvidence,
      );
    } else {
      final lockResolutions =
          <
            ({
              RunLockSpec spec,
              List<String> resolvedIds,
              List<String> activeIds,
              List<String> missing,
              bool hasExpiredBinding,
              bool hasLegacyAmbiguity,
            })
          >[];
      for (final spec in preservedUserLocks) {
        final resolvedIds = <String>[];
        final activeIds = <String>[];
        final missing = <String>[];
        var hasExpiredBinding = false;
        var hasLegacyAmbiguity = false;
        for (final choiceId in spec.choiceIds) {
          final resolved = resolveLockChoice(choiceId);
          if (resolved.aliasFrom != null && resolved.aliasTo != null) {
            legacyChoiceIdAliases[resolved.aliasFrom!] = resolved.aliasTo!;
          }
          if (resolved.legacyAmbiguous) {
            hasLegacyAmbiguity = true;
            resolvedIds.add(choiceId);
            continue;
          }
          final stableId = resolved.stableChoiceId;
          if (stableId != null && !resolvedIds.contains(stableId)) {
            resolvedIds.add(stableId);
          }
          if (resolved.expired) {
            hasExpiredBinding = true;
            continue;
          }
          if (resolved.missing) {
            missing.add(choiceId);
            continue;
          }
          if (stableId != null) {
            activeIds.add(stableId);
          }
        }
        lockResolutions.add((
          spec: spec,
          resolvedIds: resolvedIds,
          activeIds: activeIds,
          missing: missing,
          hasExpiredBinding: hasExpiredBinding,
          hasLegacyAmbiguity: hasLegacyAmbiguity,
        ));
      }
      for (final resolution in lockResolutions) {
        final spec = resolution.spec;
        final effectiveUserChoiceIds = resolution.resolvedIds.isEmpty
            ? spec.choiceIds
            : resolution.resolvedIds;
        try {
          resolvedUserLocks.add(
            RunLockSpec(
              lockId: spec.lockId,
              choiceIds: effectiveUserChoiceIds,
              minTotalRuns: spec.minTotalRuns,
              maxTotalRuns: spec.maxTotalRuns,
              completedRuns: spec.completedRuns,
              label: spec.label,
            ),
          );
        } on ShebaError {
          resolvedUserLocks.add(spec);
        }
      }
      settlement = PlannerLockAccounting.settle(
        locks: resolvedUserLocks,
        events: executionEvents,
        evidenceByEventId: executionEvidence,
      );
      if (executionEvents.isEmpty && completedRunsByLockId != null) {
      settlement = PlannerExecutionSettlement(
        completedByLockId: completedRunsByLockId,
        decisionsByExecutionKey: settlement.decisionsByExecutionKey,
        pendingReviewExecutionKeys: settlement.pendingReviewExecutionKeys,
        evidenceByExecutionKey: settlement.evidenceByExecutionKey,
        evidenceByStorageKey: settlement.evidenceByStorageKey,
      );
      }
      final completedByLock = executionEvents.isNotEmpty
          ? settlement.completedByLockId
          : (completedRunsByLockId ??
                <String, int>{
                  for (final spec in preservedUserLocks)
                    spec.lockId: spec.completedRuns,
                });
      for (final resolution in lockResolutions) {
        final spec = resolution.spec;
        final activeIds = resolution.activeIds;
        final missing = resolution.missing;
        final hasExpiredBinding = resolution.hasExpiredBinding;
        final hasLegacyAmbiguity = resolution.hasLegacyAmbiguity;
        final completed = completedByLock[spec.lockId] ?? 0;
        if (hasLegacyAmbiguity) {
          hardConstraintError ??= ShebaError(
            kind: ShebaFailureKind.inputConflict,
            summary:
                '锁「${spec.label ?? spec.lockId}」绑定的时段来自旧版编号，无法唯一确认对应时间窗，请重新选择该锁对应的起止时段并保存。',
            causeCode: 'optimizer.lock_legacy_window_reselect_required',
            diagnosticDetail: '${spec.lockId}: ${spec.choiceIds.join(', ')}',
          );
          continue;
        }
        if (activeIds.isEmpty) {
          if (missing.isNotEmpty) {
            if (candidateGenerationTruncated) {
              hardConstraintError ??= ShebaError(
                kind: ShebaFailureKind.noFeasibleFoundYet,
                summary:
                    '锁「${spec.label ?? spec.lockId}」绑定的候选当前未出现在截断后的候选域中，不能据此证明不可行，请放宽条件重算或重选锁。',
                causeCode: 'optimizer.lock_choice_unverified_due_truncation',
                diagnosticDetail: '${spec.lockId}: ${missing.join(', ')}',
              );
            } else {
              hardConstraintError ??= ShebaError(
                kind: ShebaFailureKind.inputConflict,
                summary:
                    '锁「${spec.label ?? spec.lockId}」绑定的配置已不在当前合法候选中，请重新选择锁定的关卡/模板/编成配置。',
                causeCode: 'optimizer.lock_choice_unavailable',
                diagnosticDetail: '${spec.lockId}: ${missing.join(', ')}',
              );
            }
          } else if (hasExpiredBinding) {
            // The entire bound configuration belongs to an already-ended
            // business window. Preserve the lock and execution facts, but it
            // is no longer part of the current request and never transfers to
            // a successor window.
            expiredUserLockIds.add(spec.lockId);
          }
          continue;
        }
        if (missing.isNotEmpty) {
          if (candidateGenerationTruncated) {
            hardConstraintError ??= ShebaError(
              kind: ShebaFailureKind.noFeasibleFoundYet,
              summary:
                  '锁「${spec.label ?? spec.lockId}」绑定的候选当前未出现在截断后的候选域中，不能据此证明不可行，请放宽条件重算或重选锁。',
              causeCode: 'optimizer.lock_choice_unverified_due_truncation',
              diagnosticDetail: '${spec.lockId}: ${missing.join(', ')}',
            );
          } else {
            hardConstraintError ??= ShebaError(
              kind: ShebaFailureKind.inputConflict,
              summary:
                  '锁「${spec.label ?? spec.lockId}」绑定的配置已不在当前合法候选中，请重新选择锁定的关卡/模板/编成配置。',
              causeCode: 'optimizer.lock_choice_unavailable',
              diagnosticDetail: '${spec.lockId}: ${missing.join(', ')}',
            );
          }
          continue;
        }
        if (spec.maxTotalRuns != null && completed > spec.maxTotalRuns!) {
          hardConstraintError ??= ShebaError(
            kind: ShebaFailureKind.inputConflict,
            summary:
                '锁「${spec.label ?? spec.lockId}」已完成 $completed 场，已超过上限 ${spec.maxTotalRuns} 场，请核对实际进度或编辑上限。',
            causeCode: 'optimizer.completed_exceeds_lock_max',
          );
          continue;
        }
        try {
          final effective = RunLockSpec(
            lockId: spec.lockId,
            choiceIds: activeIds,
            minTotalRuns: spec.minTotalRuns,
            maxTotalRuns: spec.maxTotalRuns,
            completedRuns: completed,
            label: spec.label,
          );
          compiledLocks.add(effective.toSolverLock());
        } on ShebaError catch (error) {
          hardConstraintError ??= error;
        }
      }
      final hasBlockingExecutionReview =
          settlement.pendingReviewExecutionKeys.any((key) {
            final decision = settlement.decisionsByExecutionKey[key];
            if (decision == null) {
              return false;
            }
            return decision.byLockId.entries.any(
              (lockEntry) =>
                  lockEntry.value ==
                      PlannerExecutionLockCoverage.reviewRequired &&
                  !expiredUserLockIds.contains(lockEntry.key),
            );
          });
      if (hasBlockingExecutionReview) {
        hardConstraintError ??= ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: '存在尚未核对的旧执行记录，可能影响次数锁上限。请按当时实际发生的配置与时段核对后再采用方案或继续记账。',
          causeCode: 'optimizer.execution_attribution_review_required',
          diagnosticDetail: settlement.pendingReviewEventIds.join(', '),
        );
      }
      final activeUnresolvedLocks = settlement.unresolvedLockIds.where(
        (lockId) => !expiredUserLockIds.contains(lockId),
      );
      if (settlement.reversalConflict || activeUnresolvedLocks.isNotEmpty) {
        hardConstraintError ??= ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary: settlement.reversalConflict
              ? '历史撤销记录存在无效链或超额冲销，无法证明当前锁的净完成数；请先核对原始执行记录。'
              : '历史撤销来源不唯一且会影响次数锁「${activeUnresolvedLocks.join('、')}」的净完成数，无法证明该锁的真实进度；请先核对原始执行记录。',
          causeCode: 'optimizer.execution_net_impact_unresolved',
          diagnosticDetail: settlement.reversalConflict
              ? 'reversal_conflict'
              : activeUnresolvedLocks.join(', '),
        );
      }
    }
    pendingLegacyChoiceIds.removeWhere(
      (id) => !preservedUserLocks.any((spec) => spec.choiceIds.contains(id)),
    );
    // Keep locked configurations early in the deterministic request order so
    // the solver's reconstructed step list presents mandatory segments before
    // optional filler segments. This changes no feasible solution or score;
    // it only makes execution progress entry target the user's locked step
    // first when several equivalent material-producing choices are present.
    if (compiledLocks.isNotEmpty) {
      final lockedChoices = <String>{
        for (final lock in compiledLocks) ...lock.choices,
      };
      final originalIndex = <String, int>{
        for (var i = 0; i < candidates.length; i++) candidates[i].choiceId: i,
      };
      candidates.sort((a, b) {
        final aLocked = lockedChoices.contains(a.choiceId) ? 0 : 1;
        final bLocked = lockedChoices.contains(b.choiceId) ? 0 : 1;
        final byLock = aLocked.compareTo(bLocked);
        if (byLock != 0) {
          return byLock;
        }
        return (originalIndex[a.choiceId] ?? 0).compareTo(
          originalIndex[b.choiceId] ?? 0,
        );
      });
    }

    final compileWindows = <CompilerWindowSpec>[
      for (final window in orderedWindows)
        CompilerWindowSpec(
          windowId: window.id,
          naturalAp: window.naturalAp,
          maxRuns: maxRunsUpperBound,
        ),
    ];

    OptimizerCompileInput buildInput() => OptimizerCompileInput(
      accountKey: accountKey,
      region: region,
      planRevision: planRevision,
      dataVersion: catalog.dataVersion,
      ruleVersion: 'p4.101-assembly-v1',
      baseSnapshotId: baseSnapshotId,
      selectedEventIds: selectedIds.toSet(),
      demandLines: targetLines,
      remainingNeedByItemId: remainingNeedByItemId,
      bondCatalogBySvtId: bondCatalog.servantsById,
      bondServants: bondServants,
      appleBudgets: appleBudgets,
      appleApValues: appleApValues,
      windows: compileWindows,
      candidates: candidates,
      tracks: tracksById.values.toList(),
      rewards: rewards,
      locks: compiledLocks,
      alreadyClaimedBondRewardIds: alreadyClaimedBondRewardIds,
    );

    final CompiledSolverBundle bundle;
    try {
      bundle = OptimizerInputBuilder.compile(buildInput());
    } on ShebaError catch (error) {
      addIssue(
        'optimizer_input_invalid',
        '求解请求组装被校验拒绝：${error.summary}',
        entityId: error.causeCode,
      );
      return result(
        eligibleQuestCount: selectedProfiles.length,
        generatedSegmentCount: generatedSegmentCount,
        windowCount: orderedWindows.length,
      );
    }

    CompiledSolverBundle compileRewardBranch(CompiledRewardBranch branch) {
      final identityImmediateItems = branch.immediateShopItems.entries.every(
        (e) => e.value == 0,
      );
      final identityImmediateApples = branch.immediateShopApples.entries.every(
        (e) => e.value == 0,
      );
      if (branch.tracks.isEmpty &&
          branch.rewards.isEmpty &&
          identityImmediateItems &&
          identityImmediateApples) {
        // An identity reward branch compiles to exactly the base request
        // (same targets, budgets and candidates). Reuse the already compiled
        // base bundle instead of rebuilding thousands of choices twice.
        return bundle;
      }
      final branchTrackMap = branch.trackIdByItemId;
      final branchCandidates = <CompilerQuestCandidate>[
        for (final entry in candidateMeta)
          () {
            final trackIncrements = <String, int>{};
            for (final trackEntry in branchTrackMap.entries) {
              final rate = entry
                  .profile
                  .effectiveRatesByItem[trackEntry.key]
                  ?.effectivePerRun;
              if (rate == null ||
                  rate.numerator <= 0 ||
                  rate.denominator != 1) {
                continue;
              }
              trackIncrements[trackEntry.value] = rate.numerator;
            }
            final base = entry.candidate;
            return CompilerQuestCandidate(
              choiceId: base.choiceId,
              windowId: base.windowId,
              questProfile: base.questProfile,
              segment: base.segment,
              approved: base.approved,
              trackIncrements: trackIncrements,
              requireRoomGroupIds: base.requireRoomGroupIds,
              minBondByGroup: base.minBondByGroup,
              beforeBondByGroup: base.beforeBondByGroup,
            );
          }(),
      ];
      final branchNeed = Map<DecimalId, int>.of(remainingNeedByItemId);
      for (final entry in branch.immediateShopItems.entries) {
        var current = branchNeed[entry.key];
        if (current == null) {
          for (final line in targetLines) {
            if (line.itemId == entry.key) {
              current = line.requested;
              break;
            }
          }
        }
        branchNeed[entry.key] = math.max(0, (current ?? 0) - entry.value);
      }
      final branchApples = Map<AppleKind, AppleBudgetSpec>.of(appleBudgets);
      for (final entry in branch.immediateShopApples.entries) {
        final previous =
            branchApples[entry.key] ?? const AppleBudgetSpec(stock: 0);
        branchApples[entry.key] = AppleBudgetSpec(
          stock: previous.stock + entry.value,
          reserve: previous.reserve,
          limit: previous.limit,
        );
      }
      return OptimizerInputBuilder.compile(
        OptimizerCompileInput(
          accountKey: accountKey,
          region: region,
          planRevision: planRevision,
          dataVersion: catalog.dataVersion,
          ruleVersion: 'p4.104-assembly-v1',
          baseSnapshotId: baseSnapshotId,
          selectedEventIds: selectedIds.toSet(),
          demandLines: targetLines,
          remainingNeedByItemId: branchNeed,
          bondCatalogBySvtId: bondCatalog.servantsById,
          bondServants: bondServants,
          appleBudgets: branchApples,
          appleApValues: appleApValues,
          windows: compileWindows,
          candidates: branchCandidates,
          tracks: branch.tracks,
          rewards: branch.rewards,
          locks: compiledLocks,
          alreadyClaimedBondRewardIds: alreadyClaimedBondRewardIds,
        ),
      );
    }

    final rewardBranchOptions = <PlannerRewardBranchOption>[];
    if (combinedBranches.isNotEmpty) {
      final profilesByChoiceId = <String, QuestProfile>{
        for (final entry in candidateMeta)
          entry.candidate.choiceId: entry.profile,
      };
      for (final branch in combinedBranches) {
        try {
          rewardBranchOptions.add(
            PlannerRewardBranchOption(
              branch: branch,
              bundle: compileRewardBranch(branch),
              questProfilesByChoiceId: profilesByChoiceId,
            ),
          );
        } on ShebaError catch (error) {
          addIssue(
            'optimizer_reward_branch_invalid',
            '奖励分支 ${branch.branchId} 的求解输入被校验拒绝：${error.summary}',
            entityId: branch.branchId,
          );
        }
      }
    }

    final itemScaleById = <String, int>{
      for (final entry in bundle.scaleTable.entriesBySolverId.values)
        entry.itemId.value: entry.scale,
    };
    final itemNames = <String, String>{
      for (final item in catalog.itemsById.values) item.itemId.value: item.name,
    };
    final eventNames = <String, String>{
      for (final event in catalog.eventsById.values)
        event.eventId.value: event.name,
    };
    final questNames = <String, String>{
      for (final entry in candidateMeta)
        entry.profile.questId.value: entry.profile.questName,
    };
    final templateNameByKey = <String, String>{
      for (final item in templates)
        '${item.templateId}@${item.revision}': item.name,
    };
    final teamNames = <String, String>{
      for (final entry in candidateMeta)
        '${entry.segment.templateId}@${entry.segment.templateRevision}':
            templateNameByKey['${entry.segment.templateId}@${entry.segment.templateRevision}'] ??
            entry.segment.templateId,
    };
    final personNames = <String, String>{
      for (final servant
          in bondOverview?.servants ?? const <ResolvedServantBond>[])
        servant.bondGroupId.value: servant.name,
    };
    final windowDateUtcById = <String, DateTime>{
      for (final window in orderedWindows) window.id: window.effectiveStartUtc,
    };
    final windowRangeById = <String, PlannerWindowRange>{
      for (final window in orderedWindows)
        window.id: PlannerWindowRange(
          id: window.id,
          region: region,
          startUtc: window.startUtc,
          endUtc: window.endUtc,
          effectiveStartUtc: window.effectiveStartUtc,
        ),
    };
    final choiceIdBySignature = <String, String>{
      for (final entry in candidateMeta)
        '${entry.windowId}|${entry.segment.formationFingerprint}':
            entry.candidate.choiceId,
    };
    final materialBaselines = <ReplanMaterialBaseline>[
      for (final line in targetLines)
        if ((remainingNeedByItemId[line.itemId] ?? 0) > 0)
          ReplanMaterialBaseline(
            targetId: line.itemId.value,
            requestedQuantity: line.requested,
            baselineStock:
                line.baseStock.valueOrNull ??
                projectionsByItem[line.itemId]?.currentStock.valueOrNull ??
                0,
            scale: itemScaleById[line.itemId.value] ?? 1,
            priority: line.priority,
            hard: line.hard,
          ),
    ];

    var planningValidUntilUtc = RegionCalendar.nextDailyLoginRolloverAfter(
      region,
      asOfUtc,
    );
    for (final boundary in cutTimes) {
      if (boundary.isAfter(asOfUtc) &&
          boundary.isBefore(planningValidUntilUtc)) {
        planningValidUntilUtc = boundary;
      }
    }

    final problem = PlannerProblemContext(
      request: rewardBranchOptions.isNotEmpty
          ? rewardBranchOptions.first.bundle.request
          : bundle.request,
      evaluationTimeUtc: asOfUtc,
      planningValidUntilUtc: planningValidUntilUtc,
      appleUnitAp: appleApValues.apFor(AppleKind.golden),
      beam: 0,
      maxNodes: 100000,
      dataVersion: catalog.dataVersion,
      ruleVersion: 'p4.101-v1',
      planRevision: planRevision,
      itemScaleById: itemScaleById,
      itemNames: itemNames,
      eventNames: eventNames,
      questNames: questNames,
      teamNames: teamNames,
      personNames: personNames,
      windowDateUtcById: windowDateUtcById,
      windowRangeById: windowRangeById,
      legacyChoiceIdAliases: legacyChoiceIdAliases,
      pendingLegacyChoiceIds: pendingLegacyChoiceIds,
      expiredUserLockIds: expiredUserLockIds,
      byproducts: bundle.byproductsByItemId.values.toList(growable: false),
      choiceIdBySignature: choiceIdBySignature,
      choiceFormationById: choiceFormationById,
      choicePhaseById: choicePhaseById,
      choiceEnemyVersionById: choiceEnemyVersionById,
      choiceQuestNameById: choiceQuestNameById,
      materialBaselines: materialBaselines,
      userLocks: resolvedUserLocks,
      scriptAttachments: preservedScriptAttachments,
      rewardBranches: rewardBranchOptions,
      rewardBranchesTruncated: rewardBranchesTruncated,
      restrictedByMissingActMax: !hasActMax && missingActMaxAffectsPlan,
      candidateGenerationTruncated: candidateGenerationTruncated,
      candidateGenerationTruncationReason: candidateGenerationTruncationReason,
      hardConstraintError: hardConstraintError,
      executionSettlement: settlement,
    );
    return result(
      problem: problem,
      eligibleQuestCount: selectedProfiles.length,
      generatedSegmentCount: generatedSegmentCount,
      choiceCount: bundle.request.choices.length,
      windowCount: orderedWindows.length,
    );
  }
}
