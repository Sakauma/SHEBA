// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import '../features/planner/planner_models.dart';

/// Top-level sections currently implemented in the desktop shell.
enum ShellRoute {
  workspace,
  roster,
  development,
  events,
  bond,
  summon,
  battle,
  accounts,
}

/// Object kinds supported by the desktop workspace tab strip.
enum WorkspaceObjectType {
  planDraft('plan_draft', '规划草稿'),
  accountArchive('account_archive', '账号档案');

  const WorkspaceObjectType(this.code, this.label);

  final String code;
  final String label;

  static WorkspaceObjectType fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return WorkspaceObjectType.planDraft;
  }
}

/// Standardized solver/evaluation lifecycle states (`04-UI-SPEC.md §3.3`).
enum WorkspaceJobStatus {
  waitingData,
  computing,
  currentBest,
  provenOptimal,
  conflict,
}

/// Planning preference modes exposed in the desktop inspector.
enum PlannerPreferenceMode {
  saveApples('save_apples', '节省苹果'),
  materialFirst('material_first', '素材优先'),
  balanced('balanced', '综合均衡'),
  bondFirst('bond_first', '羁绊优先');

  const PlannerPreferenceMode(this.code, this.label);

  final String code;
  final String label;

  static PlannerPreferenceMode fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return PlannerPreferenceMode.balanced;
  }
}

/// Single-axis chart metric selection.
enum ChartMetricKind {
  materialSatisfaction('material', '素材满足率'),
  effectiveBond('bond', '有效羁绊'),
  bondQuartz('quartz', '羁绊石');

  const ChartMetricKind(this.code, this.label);

  final String code;
  final String label;

  static ChartMetricKind fromCode(String code) {
    for (final value in values) {
      if (value.code == code) {
        return value;
      }
    }
    return ChartMetricKind.materialSatisfaction;
  }
}

/// Canonical deduplication key for a desktop workspace tab:
/// `(accountKey, objectType, instanceUuid, revisionOrDraftId)`.
final class WorkspaceTabKey {
  const WorkspaceTabKey({
    required this.accountKey,
    required this.objectType,
    required this.instanceUuid,
    this.revisionOrDraftId,
  });

  final AccountKey accountKey;
  final WorkspaceObjectType objectType;
  final String instanceUuid;
  final String? revisionOrDraftId;

  String get storageKey =>
      '${accountKey.value}|${objectType.code}|$instanceUuid|${revisionOrDraftId ?? ''}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceTabKey &&
          other.accountKey == accountKey &&
          other.objectType == objectType &&
          other.instanceUuid == instanceUuid &&
          other.revisionOrDraftId == revisionOrDraftId;

  @override
  int get hashCode =>
      Object.hash(accountKey, objectType, instanceUuid, revisionOrDraftId);

  @override
  String toString() => storageKey;
}

/// Selectable event scope entry bound to a plan draft.
final class PlanEventToggle {
  const PlanEventToggle({
    required this.eventId,
    required this.name,
    required this.selected,
    this.hasStats = true,
  });

  final String eventId;
  final String name;
  final bool selected;
  final bool hasStats;

  PlanEventToggle copyWith({bool? selected, bool? hasStats}) {
    return PlanEventToggle(
      eventId: eventId,
      name: name,
      selected: selected ?? this.selected,
      hasStats: hasStats ?? this.hasStats,
    );
  }

  Map<String, Object?> toJson() => {
    'eventId': eventId,
    'name': name,
    'selected': selected,
    'hasStats': hasStats,
  };

  factory PlanEventToggle.fromJson(Map<String, Object?> json) {
    return PlanEventToggle(
      eventId: json['eventId']! as String,
      name: json['name']! as String,
      selected: json['selected']! as bool,
      hasStats: (json['hasStats'] as bool?) ?? true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlanEventToggle &&
          other.eventId == eventId &&
          other.name == name &&
          other.selected == selected &&
          other.hasStats == hasStats;

  @override
  int get hashCode => Object.hash(eventId, name, selected, hasStats);
}

/// Target material line shown in the right inspector.
final class PlanTargetLine {
  const PlanTargetLine({
    required this.itemId,
    required this.name,
    required this.stock,
    required this.requested,
    required this.projectedGain,
    this.colorSlot = 0,
  });

  final String itemId;
  final String name;
  final DataPresence<int> stock;
  final int requested;
  final double projectedGain;
  final int colorSlot;

  double get satisfactionRatio =>
      requested <= 0 ? 1.0 : (projectedGain / requested).clamp(0.0, 1.0);

  PlanTargetLine copyWith({
    DataPresence<int>? stock,
    int? requested,
    double? projectedGain,
  }) {
    return PlanTargetLine(
      itemId: itemId,
      name: name,
      stock: stock ?? this.stock,
      requested: requested ?? this.requested,
      projectedGain: projectedGain ?? this.projectedGain,
      colorSlot: colorSlot,
    );
  }

  Map<String, Object?> toJson() => {
    'itemId': itemId,
    'name': name,
    'stockPresent': stock.isPresent || stock.isInherited,
    'stockValue': stock.valueOrNull,
    'requested': requested,
    'projectedGain': projectedGain,
    'colorSlot': colorSlot,
  };

  factory PlanTargetLine.fromJson(Map<String, Object?> json) {
    final stockPresent = (json['stockPresent'] as bool?) ?? false;
    final stockValue = json['stockValue'] as int?;
    return PlanTargetLine(
      itemId: json['itemId']! as String,
      name: json['name']! as String,
      stock: stockPresent && stockValue != null
          ? DataPresence<int>.present(stockValue)
          : const DataPresence<int>.missing(),
      requested: (json['requested'] as int?) ?? 0,
      projectedGain: ((json['projectedGain'] as num?) ?? 0).toDouble(),
      colorSlot: (json['colorSlot'] as int?) ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlanTargetLine &&
          other.itemId == itemId &&
          other.name == name &&
          other.stock == stock &&
          other.requested == requested &&
          other.projectedGain == projectedGain &&
          other.colorSlot == colorSlot;

  @override
  int get hashCode =>
      Object.hash(itemId, name, stock, requested, projectedGain, colorSlot);
}

/// Solved budget point for single-axis marginal charting.
final class PlanCurvePoint {
  const PlanCurvePoint({
    required this.budgetUnits,
    required this.totalRuns,
    required this.totalAp,
    required this.materialRate,
    required this.effectiveBond,
    required this.bondQuartz,
  });

  final int budgetUnits;
  final int totalRuns;
  final int totalAp;
  final double materialRate;
  final int effectiveBond;
  final int bondQuartz;
}

/// Farming schedule row rendered in the workspace schedule table.
final class PlanSegmentRow {
  const PlanSegmentRow({
    required this.eventName,
    required this.stageName,
    required this.teamName,
    required this.runs,
    required this.apCost,
    required this.effectiveBond,
  });

  final String eventName;
  final String stageName;
  final String teamName;
  final int runs;
  final int apCost;
  final int effectiveBond;
}

/// Immutable, version-stamped evaluation output returned by an evaluator port.
final class PlanEvaluationResult {
  const PlanEvaluationResult({
    required this.stamp,
    required this.status,
    this.curve = const [],
    this.rows = const [],
    this.targets = const [],
    this.naturalAp = const DataPresence<int>.missing(),
    this.actualSpent = const DataPresence<int>.missing(),
    this.remainingBudget = const DataPresence<int>.missing(),
    this.conflict,
    this.solverPayload,
    this.discarded = false,
  });

  final RequestContext stamp;
  final WorkspaceJobStatus status;
  final List<PlanCurvePoint> curve;
  final List<PlanSegmentRow> rows;
  final List<PlanTargetLine> targets;
  final DataPresence<int> naturalAp;
  final DataPresence<int> actualSpent;
  final DataPresence<int> remainingBudget;
  final ShebaError? conflict;
  final PlannerSolverPayload? solverPayload;
  final bool discarded;

  int get totalRuns => rows.fold<int>(0, (sum, row) => sum + row.runs);
  int get totalAp => rows.fold<int>(0, (sum, row) => sum + row.apCost);
  int get totalBond => rows.fold<int>(0, (sum, row) => sum + row.effectiveBond);

  PlanEvaluationResult withCurve(
    List<PlanCurvePoint> curve, {
    bool? curveFromCache,
  }) => PlanEvaluationResult(
    stamp: stamp,
    status: status,
    curve: List<PlanCurvePoint>.unmodifiable(curve),
    rows: rows,
    targets: targets,
    naturalAp: naturalAp,
    actualSpent: actualSpent,
    remainingBudget: remainingBudget,
    conflict: conflict,
    solverPayload: curveFromCache == null
        ? solverPayload
        : solverPayload?.withCurveFromCache(curveFromCache),
    discarded: discarded,
  );
}

/// Deeply immutable configuration of a single workspace plan draft tab.
final class PlanDraftConfig {
  PlanDraftConfig({
    this.mode = PlannerPreferenceMode.balanced,
    this.metric = ChartMetricKind.materialSatisfaction,
    this.stonesFirst = false,
    this.switchLoss = 0.0,
    this.budgetUnits = 0,
    this.maxBudgetUnits = 120,
    this.budgetStep = 1,
    this.budgetUnitLabel = '枚',
    List<PlanEventToggle> events = const [],
    List<PlanTargetLine> targets = const [],
    List<RunLockSpec> userLocks = const <RunLockSpec>[],
    Map<String, String> legacyChoiceIdAliases = const <String, String>{},
    Set<String> pendingLegacyChoiceIds = const <String>{},
    Map<String, PlannerExecutionChoicesEvidence>
        executionChoiceEvidenceByEventId =
        const <String, PlannerExecutionChoicesEvidence>{},
    this.baseSnapshotId,
    this.effectiveInputHash,
  }) : events = List<PlanEventToggle>.unmodifiable(events),
       targets = List<PlanTargetLine>.unmodifiable(targets),
       userLocks = List<RunLockSpec>.unmodifiable(userLocks),
       legacyChoiceIdAliases = Map<String, String>.unmodifiable(
         legacyChoiceIdAliases,
       ),
       pendingLegacyChoiceIds = Set<String>.unmodifiable(
         pendingLegacyChoiceIds,
       ),
       executionChoiceEvidenceByEventId =
           Map<String, PlannerExecutionChoicesEvidence>.unmodifiable(
             Map<String, PlannerExecutionChoicesEvidence>.of(
               executionChoiceEvidenceByEventId,
             ),
           );

  final PlannerPreferenceMode mode;
  final ChartMetricKind metric;
  final bool stonesFirst;
  final double switchLoss;
  final int budgetUnits;
  final int maxBudgetUnits;
  final int budgetStep;
  final String budgetUnitLabel;
  final List<PlanEventToggle> events;
  final List<PlanTargetLine> targets;

  /// User-created run-count locks bound to legal compiled choice ids of this
  /// draft. Persisted with the draft so save/reopen keeps the same locks.
  final List<RunLockSpec> userLocks;

  /// Proven canonical bindings of legacy choice ids (old id -> stable id).
  /// Kept independently of the current lock text so renaming/re-saving a lock
  /// never loses attribution of historical execution records.
  final Map<String, String> legacyChoiceIdAliases;

  /// Legacy bindings that were ambiguous and require explicit reselection.
  final Set<String> pendingLegacyChoiceIds;

  /// Per-execution evidence and player reconciliations for legacy history.
  /// Keyed by the immutable execution event id so lock edits and display
  /// renames never move or clear it.
  final Map<String, PlannerExecutionChoicesEvidence>
  executionChoiceEvidenceByEventId;
  final String? baseSnapshotId;
  final String? effectiveInputHash;

  int get selectedEventCount => events.where((e) => e.selected).length;

  /// Canonical deterministic input signature used in [RequestContext.inputHash].
  String computeInputSignature() {
    final evPart = events
        .map((e) => '${e.eventId}:${e.selected ? 1 : 0}:${e.hasStats ? 1 : 0}')
        .join(',');
    final tgtPart = targets.map((t) => '${t.itemId}:${t.requested}').join(',');
    final lockPart = userLocks
        .map(
          (l) =>
              '${l.lockId}:${l.minTotalRuns ?? ''}..${l.maxTotalRuns ?? ''}:${l.choiceIds.join('+')}',
        )
        .join(';');
    final evidenceEntries = executionChoiceEvidenceByEventId.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final evidencePart = evidenceEntries
        .map(
          (entry) =>
              '${entry.key}:${entry.value.sourceChoiceId}:${entry.value.possibleChoiceIds.join('+')}:${entry.value.confirmedChoiceId ?? ''}',
        )
        .join(',');
    return '${mode.code}|${metric.code}|${stonesFirst ? 1 : 0}|$switchLoss|$budgetUnits|$maxBudgetUnits|$budgetStep|$budgetUnitLabel|${baseSnapshotId ?? ''}|${effectiveInputHash ?? ''}|$evPart|$tgtPart|L$lockPart|E$evidencePart';
  }

  PlanDraftConfig deepCopy() {
    return PlanDraftConfig(
      mode: mode,
      metric: metric,
      stonesFirst: stonesFirst,
      switchLoss: switchLoss,
      budgetUnits: budgetUnits,
      maxBudgetUnits: maxBudgetUnits,
      budgetStep: budgetStep,
      budgetUnitLabel: budgetUnitLabel,
      events: [for (final e in events) e.copyWith()],
      targets: [for (final t in targets) t.copyWith()],
      userLocks: userLocks,
      legacyChoiceIdAliases: legacyChoiceIdAliases,
      pendingLegacyChoiceIds: pendingLegacyChoiceIds,
      executionChoiceEvidenceByEventId: executionChoiceEvidenceByEventId,
      baseSnapshotId: baseSnapshotId,
      effectiveInputHash: effectiveInputHash,
    );
  }

  PlanDraftConfig copyWith({
    PlannerPreferenceMode? mode,
    ChartMetricKind? metric,
    bool? stonesFirst,
    double? switchLoss,
    int? budgetUnits,
    int? maxBudgetUnits,
    int? budgetStep,
    String? budgetUnitLabel,
    List<PlanEventToggle>? events,
    List<PlanTargetLine>? targets,
    List<RunLockSpec>? userLocks,
    Map<String, String>? legacyChoiceIdAliases,
    Set<String>? pendingLegacyChoiceIds,
    Map<String, PlannerExecutionChoicesEvidence>?
    executionChoiceEvidenceByEventId,
    String? baseSnapshotId,
    String? effectiveInputHash,
    bool clearEffectiveInputHash = false,
  }) {
    return PlanDraftConfig(
      mode: mode ?? this.mode,
      metric: metric ?? this.metric,
      stonesFirst: stonesFirst ?? this.stonesFirst,
      switchLoss: switchLoss ?? this.switchLoss,
      budgetUnits: budgetUnits ?? this.budgetUnits,
      maxBudgetUnits: maxBudgetUnits ?? this.maxBudgetUnits,
      budgetStep: budgetStep ?? this.budgetStep,
      budgetUnitLabel: budgetUnitLabel ?? this.budgetUnitLabel,
      events: events ?? [for (final e in this.events) e.copyWith()],
      targets: targets ?? [for (final t in this.targets) t.copyWith()],
      userLocks: userLocks ?? this.userLocks,
      legacyChoiceIdAliases:
          legacyChoiceIdAliases ?? this.legacyChoiceIdAliases,
      pendingLegacyChoiceIds:
          pendingLegacyChoiceIds ?? this.pendingLegacyChoiceIds,
      executionChoiceEvidenceByEventId:
          executionChoiceEvidenceByEventId ??
          this.executionChoiceEvidenceByEventId,
      baseSnapshotId: baseSnapshotId ?? this.baseSnapshotId,
      effectiveInputHash: clearEffectiveInputHash
          ? null
          : (effectiveInputHash ?? this.effectiveInputHash),
    );
  }

  Map<String, Object?> toJson() => {
    'mode': mode.code,
    'metric': metric.code,
    'stonesFirst': stonesFirst,
    'switchLoss': switchLoss,
    'budgetUnits': budgetUnits,
    'maxBudgetUnits': maxBudgetUnits,
    'budgetStep': budgetStep,
    'budgetUnitLabel': budgetUnitLabel,
    'events': [for (final e in events) e.toJson()],
    'targets': [for (final t in targets) t.toJson()],
    'userLocks': [
      for (final lock in userLocks)
        <String, Object?>{
          'lockId': lock.lockId,
          'choiceIds': lock.choiceIds,
          if (lock.minTotalRuns != null) 'minTotalRuns': lock.minTotalRuns,
          if (lock.maxTotalRuns != null) 'maxTotalRuns': lock.maxTotalRuns,
          if (lock.label != null) 'label': lock.label,
          if (lock.completedRuns != 0) 'completedRuns': lock.completedRuns,
        },
    ],
    if (legacyChoiceIdAliases.isNotEmpty)
      'legacyChoiceIdAliases': <String, Object?>{
        for (final entry in legacyChoiceIdAliases.entries)
          entry.key: entry.value,
      },
    if (pendingLegacyChoiceIds.isNotEmpty)
      'pendingLegacyChoiceIds': pendingLegacyChoiceIds.toList()..sort(),
    if (executionChoiceEvidenceByEventId.isNotEmpty)
      'executionChoiceEvidence': <String, Object?>{
        for (final entry
            in (executionChoiceEvidenceByEventId.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key))))
          entry.key: entry.value.toJson(),
      },
    'baseSnapshotId': baseSnapshotId,
    'effectiveInputHash': effectiveInputHash,
  };

  factory PlanDraftConfig.fromJson(Map<String, Object?> json) {
    final rawEvents = (json['events'] as List<Object?>?) ?? const [];
    final rawTargets = (json['targets'] as List<Object?>?) ?? const [];
    return PlanDraftConfig(
      mode: PlannerPreferenceMode.fromCode(
        (json['mode'] as String?) ?? PlannerPreferenceMode.balanced.code,
      ),
      metric: ChartMetricKind.fromCode(
        (json['metric'] as String?) ??
            ChartMetricKind.materialSatisfaction.code,
      ),
      stonesFirst: (json['stonesFirst'] as bool?) ?? false,
      switchLoss: ((json['switchLoss'] as num?) ?? 0.0).toDouble(),
      budgetUnits: (json['budgetUnits'] as int?) ?? 0,
      maxBudgetUnits: (json['maxBudgetUnits'] as int?) ?? 120,
      budgetStep: (json['budgetStep'] as int?) ?? 1,
      budgetUnitLabel: (json['budgetUnitLabel'] as String?) ?? '枚',
      events: [
        for (final item in rawEvents)
          PlanEventToggle.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
      ],
      targets: [
        for (final item in rawTargets)
          PlanTargetLine.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
      ],
      userLocks: <RunLockSpec>[
        for (final raw in (json['userLocks'] as List<Object?>?) ?? const [])
          _runLockSpecFromJson(
            Map<String, Object?>.from(raw! as Map<Object?, Object?>),
          ),
      ],
      legacyChoiceIdAliases: <String, String>{
        for (final entry
            in ((json['legacyChoiceIdAliases'] as Map?) ?? const {}).entries)
          '${entry.key}': '${entry.value}',
      },
      pendingLegacyChoiceIds: <String>{
        for (final raw
            in (json['pendingLegacyChoiceIds'] as List<Object?>?) ??
                const <Object?>[])
          '$raw',
      },
      executionChoiceEvidenceByEventId: _executionChoiceEvidenceFromJson(
        json['executionChoiceEvidence'],
      ),
      baseSnapshotId: json['baseSnapshotId'] as String?,
      effectiveInputHash: json['effectiveInputHash'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! PlanDraftConfig) {
      return false;
    }
    if (mode != other.mode ||
        metric != other.metric ||
        stonesFirst != other.stonesFirst ||
        switchLoss != other.switchLoss ||
        budgetUnits != other.budgetUnits ||
        maxBudgetUnits != other.maxBudgetUnits ||
        budgetStep != other.budgetStep ||
        budgetUnitLabel != other.budgetUnitLabel ||
        baseSnapshotId != other.baseSnapshotId ||
        effectiveInputHash != other.effectiveInputHash ||
        events.length != other.events.length ||
        targets.length != other.targets.length ||
        userLocks.length != other.userLocks.length ||
        legacyChoiceIdAliases.length != other.legacyChoiceIdAliases.length ||
        pendingLegacyChoiceIds.length != other.pendingLegacyChoiceIds.length ||
        executionChoiceEvidenceByEventId.length !=
            other.executionChoiceEvidenceByEventId.length) {
      return false;
    }
    for (var i = 0; i < events.length; i++) {
      if (events[i] != other.events[i]) {
        return false;
      }
    }
    for (var i = 0; i < targets.length; i++) {
      if (targets[i] != other.targets[i]) {
        return false;
      }
    }
    for (var i = 0; i < userLocks.length; i++) {
      if (!_sameRunLock(userLocks[i], other.userLocks[i])) {
        return false;
      }
    }
    for (final entry in legacyChoiceIdAliases.entries) {
      if (other.legacyChoiceIdAliases[entry.key] != entry.value) {
        return false;
      }
    }
    if (!pendingLegacyChoiceIds.containsAll(other.pendingLegacyChoiceIds)) {
      return false;
    }
    for (final entry in executionChoiceEvidenceByEventId.entries) {
      if (other.executionChoiceEvidenceByEventId[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    mode,
    metric,
    stonesFirst,
    switchLoss,
    budgetUnits,
    maxBudgetUnits,
    budgetStep,
    budgetUnitLabel,
    baseSnapshotId,
    effectiveInputHash,
    Object.hashAll(events),
    Object.hashAll(targets),
    Object.hashAll(
      userLocks.map(
        (l) => Object.hash(
          l.lockId,
          l.minTotalRuns,
          l.maxTotalRuns,
          Object.hashAll(l.choiceIds),
        ),
      ),
    ),
    Object.hashAll(
      (legacyChoiceIdAliases.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
          .map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(pendingLegacyChoiceIds.toList()..sort()),
    Object.hashAll(
      (executionChoiceEvidenceByEventId.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
          .map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

RunLockSpec _runLockSpecFromJson(Map<String, Object?> json) => RunLockSpec(
  lockId: (json['lockId'] as String?) ?? '',
  choiceIds: <String>[
    for (final c in (json['choiceIds'] as List<Object?>?) ?? const <Object?>[])
      '$c',
  ],
  minTotalRuns: (json['minTotalRuns'] as num?)?.toInt(),
  maxTotalRuns: (json['maxTotalRuns'] as num?)?.toInt(),
  completedRuns: (json['completedRuns'] as num?)?.toInt() ?? 0,
  label: json['label'] as String?,
);

Map<String, PlannerExecutionChoicesEvidence> _executionChoiceEvidenceFromJson(
  Object? raw,
) {
  final result = <String, PlannerExecutionChoicesEvidence>{};
  if (raw is! Map) {
    return result;
  }
  for (final entry in raw.entries) {
    final evidence = PlannerExecutionChoicesEvidence.fromJson(entry.value);
    if (evidence != null) {
      result['${entry.key}'] = evidence;
    }
  }
  return result;
}

bool _sameRunLock(RunLockSpec a, RunLockSpec b) {
  if (a.lockId != b.lockId ||
      a.minTotalRuns != b.minTotalRuns ||
      a.maxTotalRuns != b.maxTotalRuns ||
      a.choiceIds.length != b.choiceIds.length) {
    return false;
  }
  for (var i = 0; i < a.choiceIds.length; i++) {
    if (a.choiceIds[i] != b.choiceIds[i]) {
      return false;
    }
  }
  return true;
}

/// Open object tab in the desktop workspace.
final class WorkspaceTab {
  WorkspaceTab({
    required this.key,
    required this.title,
    this.planDraft,
    this.isDirty = false,
    this.scrollOffset = 0,
    this.jobStatus = WorkspaceJobStatus.waitingData,
    this.evaluation,
    this.activeRequestId = 0,
    this.saveError,
    this.pendingCloseAfterSave = false,
  });

  final WorkspaceTabKey key;
  final String title;
  final PlanDraftConfig? planDraft;
  final bool isDirty;
  final double scrollOffset;
  final WorkspaceJobStatus jobStatus;
  final PlanEvaluationResult? evaluation;
  final int activeRequestId;
  final ShebaError? saveError;
  final bool pendingCloseAfterSave;

  WorkspaceTab copyWith({
    String? title,
    PlanDraftConfig? planDraft,
    bool? isDirty,
    double? scrollOffset,
    WorkspaceJobStatus? jobStatus,
    PlanEvaluationResult? evaluation,
    bool clearEvaluation = false,
    int? activeRequestId,
    ShebaError? saveError,
    bool clearSaveError = false,
    bool? pendingCloseAfterSave,
  }) {
    return WorkspaceTab(
      key: key,
      title: title ?? this.title,
      planDraft: planDraft ?? this.planDraft,
      isDirty: isDirty ?? this.isDirty,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      jobStatus: jobStatus ?? this.jobStatus,
      evaluation: clearEvaluation ? null : (evaluation ?? this.evaluation),
      activeRequestId: activeRequestId ?? this.activeRequestId,
      saveError: clearSaveError ? null : (saveError ?? this.saveError),
      pendingCloseAfterSave:
          pendingCloseAfterSave ?? this.pendingCloseAfterSave,
    );
  }

  /// Creates an independent draft copy with deep-cloned configuration and
  /// reset scroll offset so edits never leak across tabs.
  WorkspaceTab duplicateAsDraft({
    required String newInstanceUuid,
    required String newDraftId,
    required String newTitle,
  }) {
    return WorkspaceTab(
      key: WorkspaceTabKey(
        accountKey: key.accountKey,
        objectType: key.objectType,
        instanceUuid: newInstanceUuid,
        revisionOrDraftId: newDraftId,
      ),
      title: newTitle,
      planDraft: planDraft?.deepCopy(),
      isDirty: true,
      scrollOffset: 0,
      jobStatus: WorkspaceJobStatus.waitingData,
      activeRequestId: 0,
    );
  }
}

/// Snapshot kept on the per-account undo stack when a tab is closed.
final class ClosedTabRecord {
  const ClosedTabRecord({
    required this.tab,
    required this.closedIndex,
    required this.closedAtUtc,
  });

  final WorkspaceTab tab;
  final int closedIndex;
  final DateTime closedAtUtc;
}

/// Evaluator port invoked when a plan draft needs recalculation.
abstract interface class WorkspaceEvaluatorPort {
  Future<PlanEvaluationResult> evaluate({
    required RequestContext context,
    required PlanDraftConfig draft,
  });
}

/// Honest production default evaluator used before game catalog / solver data
/// is bound: reports `waitingData` with zero fabricated figures.
final class EmptyWorkspaceEvaluator implements WorkspaceEvaluatorPort {
  const EmptyWorkspaceEvaluator();

  @override
  Future<PlanEvaluationResult> evaluate({
    required RequestContext context,
    required PlanDraftConfig draft,
  }) async {
    return PlanEvaluationResult(
      stamp: context,
      status: WorkspaceJobStatus.waitingData,
      targets: draft.targets,
    );
  }
}

/// Persistence port for saving/loading workspace drafts and split-pane layout.
abstract interface class WorkspaceDraftPersistencePort {
  Future<void> saveDraft(WorkspaceTab tab);
  List<WorkspaceTab> loadDraftsForAccount(AccountKey accountKey);
  void saveInspectorWidth({
    required AccountKey accountKey,
    required double width,
  });
  double? loadInspectorWidth(AccountKey accountKey);
}

/// Persistence port for remembering the user's selected catalog server region.
abstract interface class CatalogRegionPreferencePort {
  Region loadCatalogRegion();
  void saveCatalogRegion(Region region);
}

/// Persistence port for user-configured standalone FGOCapture executable path
/// and one-time environment readiness confirmation (P1.04).
abstract interface class CapturePreferencesPort {
  String? loadCaptureExecutablePath();
  void saveCaptureExecutablePath(String? executablePath);
  bool loadCaptureEnvConfirmed();
  void saveCaptureEnvConfirmed(bool confirmed);
}
