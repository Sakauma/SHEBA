// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:sheba_quartz/sheba_quartz.dart';
import 'package:sheba_script/sheba_script.dart';

import '../design/sheba_theme.dart';
import '../features/battle/battle_editor_state.dart';
import '../features/bond/bond_snapshot_mapper.dart';
import '../features/bond/bond_template_state.dart';
import '../features/events/event_scope_state.dart';
import '../features/import/catalog_import_classifier.dart';
import '../features/material/material_state.dart';
import '../features/planner/optimizer_workspace_evaluator.dart';
import '../features/planner/planner_input_identity.dart';
import '../features/planner/planner_lock_accounting.dart';
import '../features/planner/planner_models.dart';
import '../features/planner/planner_problem_assembler.dart';
import '../features/quartz/quartz_plan_state.dart';
import '../features/quartz/quartz_snapshot_mapper.dart';
import '../features/roster/roster_snapshot_mapper.dart';
import '../features/script/script_editor_state.dart';
import '../features/teams/shared_teams_state.dart';
import 'workspace_models.dart';

/// UI-facing view of a single located & validated FGOCapture export candidate
/// awaiting explicit per-account confirmation (never "latest wins").
final class CaptureBridgeCandidate {
  const CaptureBridgeCandidate({
    required this.candidateId,
    required this.taskId,
    required this.locatedFile,
    this.validationReport,
    this.error,
    this.committed = false,
    this.committedSnapshotId,
  });

  final String candidateId;
  final String taskId;
  final LocatedExportFile locatedFile;
  final ImportValidationReport? validationReport;
  final ShebaError? error;
  final bool committed;
  final String? committedSnapshotId;

  bool get isValid =>
      validationReport != null && validationReport!.isValid && error == null;

  CaptureBridgeCandidate copyWith({
    bool? committed,
    String? committedSnapshotId,
  }) => CaptureBridgeCandidate(
    candidateId: candidateId,
    taskId: taskId,
    locatedFile: locatedFile,
    validationReport: validationReport,
    error: error,
    committed: committed ?? this.committed,
    committedSnapshotId: committedSnapshotId ?? this.committedSnapshotId,
  );
}

/// Per-account isolated desktop workspace snapshot (tabs, active index,
/// scroll positions, resizable inspector width, and close-undo stack).
final class _AccountWorkspaceBucket {
  _AccountWorkspaceBucket({
    required this.tabs,
    required this.activeTabIndex,
    required this.inspectorWidth,
  });

  final List<WorkspaceTab> tabs;
  int activeTabIndex;
  double inspectorWidth;
  final List<ClosedTabRecord> closedUndoStack = [];
  ClosedTabRecord? lastClosedNotice;
  final Map<WorkspaceTabKey, List<PlanDraftConfig>> editUndoStacks = {};
  final Map<WorkspaceTabKey, List<PlanDraftConfig>> editRedoStacks = {};
  bool loadedFromDisk = false;
}

/// Single [ChangeNotifier] state & routing controller for the SHEBA desktop
/// workspace (`04-UI-SPEC.md §4.1`).
///
/// Enforces:
/// - Strict per-account workspace isolation (CN/JP accounts never mix).
/// - Tab deduplication by `(accountKey, objectType, instanceUuid, revisionOrDraftId)`.
/// - Deep-copied copy-as-draft tabs.
/// - Monotonic [requestSeq] version gating discarding stale async responses.
/// - Dirty-tab save-before-close, save-failure recovery (`重试`/`放弃更改`), and
///   closed-tab undo (`Ctrl+Shift+T`).
final class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    required this._accountSummaries,
    required this._preferences,
    required this._draftPersistence,
    required this._evaluator,
    this._accountStore,
    this._catalogRegionPreferences,
    this._capturePreferences,
    this._catalogStore,
    this._catalogParser,
    this._catalogTransport,
    this._imageCache,
    ImageFetchPort? imageFetcher,
    this._captureRunner,
    this._captureLocator,
    this._captureTasksRootDir,
    BattleEnginePort? battleEngine,
    this._storage,
    this._databasePath,
    List<StorageMigration> storageMigrations = const <StorageMigration>[],
    this._startupError,
  }) : _imageFetcher = imageFetcher ?? const OfflineImageFetchPort(),
       _storageMigrations = List<StorageMigration>.unmodifiable(
         storageMigrations,
       ),
       _battleVerifier = BattleTurnVerifier(
         coordinator: BattleSessionCoordinator(
           engine: battleEngine ?? const UnboundOfflineBattleEngine(),
         ),
       ) {
    if (_evaluator is OptimizerWorkspaceEvaluator) {
      _evaluator.setProblemProvider(
        (context, draft) => _problemForEvaluation(context, draft),
      );
    }
    if (_startupError == null) {
      _loadInitialState();
    }
  }

  static const int _maxUndoDepth = 40;

  final AccountSummaryPort _accountSummaries;
  final AccountStore? _accountStore;
  final AppPreferencesPort _preferences;
  final WorkspaceDraftPersistencePort _draftPersistence;
  final WorkspaceEvaluatorPort _evaluator;
  final CatalogRegionPreferencePort? _catalogRegionPreferences;
  final CapturePreferencesPort? _capturePreferences;
  final GameDataCatalogStore? _catalogStore;
  final CatalogParserPort? _catalogParser;
  final CatalogTransportPort? _catalogTransport;
  final LazyImageCache? _imageCache;
  final ImageFetchPort _imageFetcher;
  final FgoCaptureRunnerPort? _captureRunner;
  final FgoCaptureOutputLocator? _captureLocator;
  final String? _captureTasksRootDir;
  final StoragePort? _storage;
  final String? _databasePath;
  final List<StorageMigration> _storageMigrations;
  final ShebaError? _startupError;

  PortableArchiveManifest? _lastPortabilityExport;
  RestoreConflictPreview? _pendingRestorePreview;
  String? _pendingRestoreDir;
  ShebaError? _portabilityError;
  String? _portabilityNotice;

  PortableArchiveManifest? get lastPortabilityExport => _lastPortabilityExport;
  RestoreConflictPreview? get pendingRestorePreview => _pendingRestorePreview;
  ShebaError? get portabilityError => _portabilityError;
  String? get portabilityNotice => _portabilityNotice;

  final Map<AccountKey, _AccountWorkspaceBucket> _buckets = {};
  final Map<AccountKey, MaterialDevelopmentState> _materialStates = {};
  final Set<AccountKey> _materialStatesLoaded = {};
  ShebaError? _materialError;
  UpgradeCostBreakdown _activeUpgradeCostBreakdown =
      UpgradeCostBreakdown.empty();
  List<DemandProgressProjection> _activeDemandProjections = const [];

  final Map<AccountKey, EventScopeState> _eventScopeStates = {};
  final Set<AccountKey> _eventScopeStatesLoaded = {};
  ShebaError? _eventScopeError;
  DateTime? _eventEvaluationTimeUtc;
  DateTime Function()? _evaluationClock;
  EventDropResolution _activeEventDropResolution = EventDropResolution.empty(
    region: Region.cn,
  );
  AccountKey? _eventDropAccountKey;
  DateTime? _eventDropNextBoundaryUtc;
  Timer? _timeBoundaryTimer;
  bool _timeBoundaryWatchAttached = false;
  bool _appForeground = true;

  ShellRoute _route = ShellRoute.workspace;
  ThemePreference _themePreference = ThemePreference.system;
  Region _selectedCatalogRegion = Region.cn;
  DataCatalogMetadata? _activeCatalogMetadata;
  final Map<Region, DataCatalog?> _loadedCatalogsByRegion = {};
  AccountSnapshotRecord? _activeAccountSnapshot;
  RosterDataset _activeRosterDataset = RosterDataset(region: Region.cn);
  bool _canRollbackCatalog = false;
  bool _isUpdatingCatalog = false;
  ShebaError? _catalogError;
  List<AccountSummary> _accounts = const [];
  List<AccountProfile> _accountProfiles = const [];
  ShebaError? _accountError;
  ImportValidationReport? _pendingImportPreview;
  ShebaError? _importError;
  SnapshotCommitResult? _lastImportCommit;
  SnapshotDiff? _conflictPreviewDiff;
  List<AccountSnapshotRecord> _activeAccountSnapshots = const [];
  AccountReport? _activeAccountReport;
  String? _diffOlderSnapshotId;
  String? _diffNewerSnapshotId;
  SnapshotDiff? _selectedSnapshotDiff;
  AccountKey? _activeAccountKey;
  int _snapshotSerial = 0;

  String? _captureExecutablePath;
  bool _captureEnvConfirmed = false;
  FgoCaptureSyncCoordinator<ImportValidationReport, ImportValidationReport>?
  _captureCoordinator;
  CaptureSyncState _captureSyncState = CaptureSyncState.idle;
  String? _activeCaptureTaskId;
  int? _lastCaptureExitCode;
  ShebaError? _captureError;
  List<CaptureBridgeCandidate> _captureCandidates = const [];
  int _captureTaskSerial = 0;

  static const BondSessionService _bondService = BondSessionService();
  static const CandidateSegmentGenerator _bondCandidateGenerator =
      CandidateSegmentGenerator();
  static const BannerTimelineEngine _bannerTimelineEngine =
      BannerTimelineEngine();
  static const BondQuartzLinker _bondQuartzLinker = BondQuartzLinker();
  static const SummonSimulator _summonSimulator = SummonSimulator();
  BondAccountOverview? _activeBondOverview;
  BondAccountInput? _activeBondAccountInput;
  BondDreamfireRecommendation? _activeBondAdvisory;
  final Map<AccountKey, BondTemplateState> _bondTemplateStates = {};
  final Map<AccountKey, String> _activeBondTemplateIdByAccount = {};
  final Set<AccountKey> _bondTemplateStatesLoaded = {};
  CandidateGenerationResult? _activeBondCandidateResult;
  Map<DecimalId, CeRuleSpec> _activeBondCeRules = const {};
  Map<DecimalId, BondCraftEssenceStockInput> _activeBondCeStockById = const {};

  final Map<AccountKey, QuartzPlanState> _quartzPlanStates = {};
  final Set<AccountKey> _quartzPlanStatesLoaded = {};
  final Map<AccountKey, BattleAccountState> _battleStates = {};
  final Set<AccountKey> _battleStatesLoaded = {};
  final Map<AccountKey, SharedTeamsAccountState> _sharedTeamsStates = {};
  final Set<AccountKey> _sharedTeamsStatesLoaded = {};
  final Map<AccountKey, ScriptEditorAccountState> _scriptEditorStates = {};
  final Set<AccountKey> _scriptEditorStatesLoaded = {};
  final BattleTurnVerifier _battleVerifier;
  int _battleActionSerial = 0;
  int _battleDraftSerial = 0;
  int _battleSessionSerial = 0;
  QuartzSnapshotBaseline? _activeQuartzBaseline;
  BannerTimelineResult? _activeQuartzTimeline;
  List<BondLinkAssessment> _activeQuartzBondAssessments = const [];
  BondQuartzTargetRequest? _pendingBondTargetRequest;
  List<ProjectedBondRewardEvent> _pendingReverseBondCandidates = const [];
  ShebaError? _quartzError;

  AccountKey? _summonSimAccountKey;
  int _summonSimSeed = 20260701;
  int _summonSimTrials = 200;
  final Map<String, int> _summonTargetCopiesByBanner = {};
  SummonReplayResult? _lastSummonReplay;
  SummonMonteCarloSummary? _lastSummonMonteCarlo;

  int _requestSeq = 0;
  int _draftSerial = 0;
  bool _disposed = false;

  final Map<AccountKey, PlannerProblemContext> _plannerProblems = {};
  final Set<AccountKey> _manualPlannerAccounts = <AccountKey>{};
  final Map<AccountKey, PlannerAssemblyResult> _plannerAssemblies = {};

  /// Per-plan compiled problems. A draft is an independent planning problem:
  /// its selected events determine windows, rewards, tracks, shop branches, AP
  /// and locks. Only account-level immutable facts are shared.
  final Map<String, PlannerProblemContext> _draftProblemsByPlanId = {};
  final Map<String, PlannerAssemblyResult> _draftAssembliesByPlanId = {};
  final Map<String, String> _draftSelectionByPlanId = {};
  final Map<String, int> _draftEpochByPlanId = {};
  final Map<String, DateTime> _draftAssemblyAnchorByPlanId = {};
  final Map<String, DateTime> _draftAssemblyValidUntilByPlanId = {};
  int _plannerFactsEpoch = 0;
  final Set<WorkspaceTabKey> _adoptedPlanTabs = {};
  final Map<WorkspaceTabKey, Set<int>> _adoptedStepsByTab = {};
  bool _comparisonVisible = false;
  PlannerPreferenceMode? _comparisonMode;
  WorkspaceTabKey? _comparisonTabKey;
  PlannerComparisonSnapshot? _comparisonSnapshot;
  bool _isLoadingComparison = false;
  int _comparisonRequestSeq = 0;

  final ExecutionProgressLedger _executionLedger = ExecutionProgressLedger();
  final Set<AccountKey> _executionLedgerHydrated = <AccountKey>{};
  final Map<AccountKey, ReplanCompilationResult> _lastReplanByAccount = {};
  final Map<AccountKey, TemplateInvalidationNotice> _lastInvalidationByAccount =
      {};
  int _execEventSerial = 0;
  final Map<
    String,
    ({String accountKey, String planId, int planRevision, String? inputHash})
  >
  _allocatedExecutionOperations =
      <
        String,
        ({
          String accountKey,
          String planId,
          int planRevision,
          String? inputHash,
        })
      >{};

  bool get comparisonVisible => _comparisonVisible;
  PlannerPreferenceMode? get comparisonMode => _comparisonMode;
  WorkspaceTabKey? get comparisonTabKey => _comparisonTabKey;
  PlannerComparisonSnapshot? get comparisonSnapshot => _comparisonSnapshot;
  bool get isLoadingComparison => _isLoadingComparison;

  ReplanCompilationResult? get lastReplanCompilation =>
      _activeAccountKey == null
      ? null
      : _lastReplanByAccount[_activeAccountKey];

  TemplateInvalidationNotice? get lastTemplateInvalidation =>
      _activeAccountKey == null
      ? null
      : _lastInvalidationByAccount[_activeAccountKey];

  int get activePlanCompletedRuns {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return 0;
    }
    final problem = _problemForActiveDraft(key);
    final settlement = problem?.executionSettlement;
    if (settlement != null) {
      return settlement.rawNetRuns;
    }
    final planId = tab.key.instanceUuid;
    final store = _accountStore;
    if (store != null) {
      return math.max<int>(
        0,
        store.sumExecutedRuns(accountKey: key, planId: planId),
      );
    }
    return _executionLedger.netCompletedRuns(accountKey: key, planId: planId);
  }

  void _hydrateExecutionLedger(AccountKey key) {
    if (!_executionLedgerHydrated.add(key)) {
      return;
    }
    final store = _accountStore;
    if (store == null || _startupError != null) {
      return;
    }
    for (final event in store.listAllExecutions(key)) {
      _noteExecutionSerial(event.eventId);
      _executionLedger.record(
        ExecutionProgressEvent(
          accountKey: event.accountKey,
          planId: event.planId,
          stepId: event.stepId,
          eventId: event.eventId,
          runsDelta: event.runsDelta,
          recordedAtUtc: event.recordedAtUtc,
          revertedEventId: event.revertedEventId,
          planRevision: event.planRevision,
          actualChoiceId: event.actualChoiceId,
          applicableLockIds: event.applicableLockIds,
        ),
      );
    }
  }

  void _noteExecutionSerial(String eventId) {
    final match = RegExp(r'(\d+)$').firstMatch(eventId);
    if (match == null) return;
    final value = int.tryParse(match.group(1)!);
    if (value != null && value > _execEventSerial) {
      _execEventSerial = value;
    }
  }

  /// Execution progress is part of the assembled problem's settlement. Drop
  /// only this plan's cached assembly after the ledger changes so the next
  /// read compiles the latest ledger once, while still keeping the current
  /// plan revision and script attachments as assembly inputs.
  void _invalidateDraftAssemblyAfterLedgerChange(String planId) {
    _draftAssembliesByPlanId.remove(planId);
    _draftSelectionByPlanId.remove(planId);
    _draftEpochByPlanId.remove(planId);
    _draftAssemblyAnchorByPlanId.remove(planId);
    _draftAssemblyValidUntilByPlanId.remove(planId);
  }

  /// Allocates a fresh persisted-monotonic execution operation id. Callers
  /// performing a retry of the same operation MUST pass this same id back to
  /// [recordActivePlanProgress]; a new user operation allocates a new id.
  String allocateExecutionOperationId() {
    final key = _activeAccountKey;
    if (key != null) {
      _hydrateExecutionLedger(key);
    }
    final id = 'exec_${++_execEventSerial}';
    final tab = activeTab;
    if (key != null && tab != null && tab.planDraft != null) {
      final problem = _problemForActiveDraft(key);
      final inputHash = _currentEffectiveInputHash(tab);
      if (problem != null) {
        _allocatedExecutionOperations[id] = (
          accountKey: key.value,
          planId: tab.key.instanceUuid,
          planRevision: problem.planRevision,
          inputHash: inputHash,
        );
      }
    }
    return id;
  }

  /// Per-lock net completed runs for the active tab, keyed by the lock IDs
  /// declared on the current problem. An event with multiple applicable
  /// overlapping locks contributes its full run count to each covering lock.
  Map<String, int> get activeCompletedRunsByLockId {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return const <String, int>{};
    }
    _hydrateExecutionLedger(key);
    final problem = _problemForActiveDraft(key);
    final settlement = problem?.executionSettlement;
    if (settlement != null) {
      return settlement.completedByLockId;
    }
    return _completedRunsByLocks(
      key,
      tab.key.instanceUuid,
      problem?.userLocks ?? const <RunLockSpec>[],
      legacyChoiceIdAliases:
          problem?.legacyChoiceIdAliases ?? const <String, String>{},
    );
  }

  /// Legacy execution rows without a stable actual choice cannot prove which
  /// current lock binding they belonged to (display lock IDs are reusable).
  /// Keep those rows intact and surface them for review without guessing them
  /// into any current lock's completed count.
  List<String> get activeUnreconciledExecutionEventIds {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return const <String>[];
    }
    _hydrateExecutionLedger(key);
    final problem = _problemForActiveDraft(key);
    final lockIds = <String>{
      for (final lock in problem?.userLocks ?? const <RunLockSpec>[])
        lock.lockId,
    };
    if (lockIds.isEmpty) {
      return const <String>[];
    }
    final settlement = problem?.executionSettlement;
    if (settlement != null) {
      return settlement.pendingReviewEventIds;
    }
    final events = _executionLedger.listForPlan(
      accountKey: key,
      planId: tab.key.instanceUuid,
    );
    final revertedEventIds = <String>{
      for (final event in events)
        if (event.revertedEventId != null) event.revertedEventId!,
    };
    return <String>[
      for (final event in events)
        if (event.actualChoiceId.trim().isEmpty &&
            event.runsDelta > 0 &&
            !revertedEventIds.contains(event.eventId) &&
            event.applicableLockIds.any(lockIds.contains))
          event.eventId,
    ];
  }

  /// Player-facing reconciliation rows derived from the same settlement that
  /// compiles the solver request. Each row identifies the original execution,
  /// its quest/configuration and every evidenced local server time window.
  List<PlannerExecutionReviewItem> get activeLegacyExecutionReviews {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return const <PlannerExecutionReviewItem>[];
    }
    _hydrateExecutionLedger(key);
    final problem = _problemForActiveDraft(key);
    final settlement = problem?.executionSettlement;
    if (problem == null ||
        settlement == null ||
        settlement.pendingReviewExecutionKeys.isEmpty) {
      return const <PlannerExecutionReviewItem>[];
    }
    final planEvents = _executionLedger.listForPlan(
      accountKey: key,
      planId: tab.key.instanceUuid,
    );
    final eventByIdentity = <String, ExecutionProgressEvent>{};
    final identitiesByEventId = <String, Set<String>>{};
    for (final event in planEvents) {
      final identityKey = PlannerExecutionKeys.encode(
        event.stepId,
        event.eventId,
      );
      eventByIdentity.putIfAbsent(identityKey, () => event);
      identitiesByEventId
          .putIfAbsent(event.eventId, () => <String>{})
          .add(identityKey);
    }
    final optionById = <String, PlannerLegalChoiceOption>{
      for (final option in plannerLegalChoiceOptions(problem))
        option.choiceId: option,
    };
    final items = <PlannerExecutionReviewItem>[];
    for (final executionKey in settlement.pendingReviewExecutionKeys) {
      final event = eventByIdentity[executionKey];
      final decision = settlement.decisionsByExecutionKey[executionKey];
      if (event == null || decision == null) {
        continue;
      }
      final choices = <PlannerExecutionReviewChoice>[];
      for (final choiceId in decision.possibleChoiceIds) {
        final option = optionById[choiceId];
        final label = option != null
            ? '${option.groupLabel} · ${option.label}'
            : _legacyReviewChoiceFallbackLabel(problem, choiceId);
        choices.add(
          PlannerExecutionReviewChoice(choiceId: choiceId, label: label),
        );
      }
      final firstChoiceId = decision.possibleChoiceIds.isEmpty
          ? ''
          : decision.possibleChoiceIds.first;
      final firstOption = optionById[firstChoiceId];
      final questName =
          firstOption?.questId ??
          problem.choiceQuestNameById[firstChoiceId] ??
          _legacyChoiceToken(firstChoiceId, 'q') ??
          '旧执行配置';
      final teamName =
          problem.choiceFormationById[firstChoiceId]?.templateName ??
          _legacyChoiceTemplate(firstChoiceId) ??
          '配置待核对';
      items.add(
        PlannerExecutionReviewItem(
          eventId: event.eventId,
          stepId: event.stepId,
          runsDelta: event.runsDelta,
          recordedAtUtc: event.recordedAtUtc,
          sourceChoiceId: event.actualChoiceId,
          questName: problem.labelForQuest(questName),
          teamName: teamName,
          choices: choices,
          affectedLockIds: decision.reviewLockIds,
          reviewKey:
              (identitiesByEventId[event.eventId]?.length ?? 1) <= 1
              ? event.eventId
              : executionKey,
        ),
      );
    }
    return List<PlannerExecutionReviewItem>.unmodifiable(items);
  }

  String? _legacyChoiceToken(String choiceId, String prefix) {
    for (final token in choiceId.split('|')) {
      if (token.startsWith('$prefix:')) {
        final value = token.substring(prefix.length + 1);
        return value.isEmpty ? null : value;
      }
    }
    return null;
  }

  String? _legacyChoiceTemplate(String choiceId) {
    final raw = _legacyChoiceToken(choiceId, 't');
    if (raw == null) return null;
    final at = raw.lastIndexOf('@r');
    return at > 0 ? raw.substring(0, at) : raw;
  }

  String _legacyReviewChoiceFallbackLabel(
    PlannerProblemContext problem,
    String choiceId,
  ) {
    final questId = _legacyChoiceToken(choiceId, 'q');
    final questName = questId == null
        ? '旧执行配置'
        : problem.labelForQuest(questId);
    final teamName = _legacyChoiceTemplate(choiceId) ?? '配置待核对';
    final windowLabel =
        PlannerWindowIdentity.labelForChoiceWindow(choiceId) ?? '原时段当前不可用';
    return '$questName · $teamName · $windowLabel';
  }

  /// Persists an explicit player statement about which evidenced historical
  /// choice actually happened. The original execution row is never modified.
  Future<bool> confirmLegacyExecutionAttribution({
    required String eventId,
    String? stepId,
    required String choiceId,
  }) async {
    final key = _activeAccountKey;
    final initialTab = activeTab;
    if (key == null || initialTab == null || initialTab.planDraft == null) {
      return false;
    }
    _hydrateExecutionLedger(key);
    final problem = _problemForActiveDraft(key);
    final settlement = problem?.executionSettlement;
    final tab = activeTab;
    if (tab == null || tab.planDraft == null) {
      return false;
    }
    final events = _executionLedger.listForPlan(
      accountKey: key,
      planId: tab.key.instanceUuid,
    );
    final identityCounts = <String, Set<String>>{};
    for (final candidate in events) {
      identityCounts
          .putIfAbsent(candidate.eventId, () => <String>{})
          .add(
            PlannerExecutionKeys.encode(
              candidate.stepId,
              candidate.eventId,
            ),
          );
    }
    final matches = events
        .where(
          (candidate) =>
              candidate.eventId == eventId &&
              (stepId == null || candidate.stepId == stepId) &&
              candidate.runsDelta > 0,
        )
        .toList();
    if (matches.length != 1) {
      return false;
    }
    final event = matches.single;
    final identityKey = PlannerExecutionKeys.encode(
      event.stepId,
      event.eventId,
    );
    PlannerExecutionChoicesEvidence? evidence = settlement?.evidenceFor(
      event.stepId,
      event.eventId,
    );
    if (evidence == null) {
      final decision = settlement?.decisionFor(event.stepId, event.eventId);
      if (decision != null &&
          decision.possibleChoiceIds.isNotEmpty &&
          decision.sourceChoiceId.trim() == event.actualChoiceId.trim()) {
        evidence = PlannerExecutionChoicesEvidence(
          sourceChoiceId: decision.sourceChoiceId,
          possibleChoiceIds: decision.possibleChoiceIds,
        );
      }
    }
    if (evidence == null) {
      final draftEvidence = tab.planDraft!.executionChoiceEvidenceByEventId;
      final exact = draftEvidence[identityKey];
      final plain = draftEvidence[event.eventId];
      if (exact != null) {
        evidence = exact;
      } else if ((identityCounts[event.eventId]?.length ?? 0) <= 1) {
        evidence = plain;
      }
    }
    if (evidence == null || evidence.sourceChoiceId.trim().isEmpty) {
      return false;
    }
    final chosen = choiceId.trim();
    final selectable = PlannerLockAccounting.selectableChoicesFor(
      sourceChoiceId: event.actualChoiceId,
      evidence: evidence,
    );
    if (chosen.isEmpty || !selectable.contains(chosen)) {
      return false;
    }
    if (event.actualChoiceId.trim() != evidence.sourceChoiceId.trim()) {
      return false;
    }
    if (evidence.confirmedChoiceId == chosen) {
      return true;
    }
    final confirmedEvidence = evidence.copyWith(confirmedChoiceId: chosen);
    await updateActivePlanDraft((draft) {
      final current = draft.executionChoiceEvidenceByEventId;
      final storageKey = current.containsKey(identityKey)
          ? identityKey
          : PlannerExecutionKeys.storageKeyFor(
              stepId: event.stepId,
              eventId: event.eventId,
              events: events,
            );
      return draft.copyWith(
        executionChoiceEvidenceByEventId: <String,
            PlannerExecutionChoicesEvidence>{
          ...current,
          storageKey: confirmedEvidence,
        },
      );
    });
    return true;
  }

  /// Auditable idempotent progress groups for the active plan. Useful for UI
  /// diagnostics and persistence/replay verification.
  List<ExecutionProgressAggregate> get activeExecutionProgressAggregates {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return const <ExecutionProgressAggregate>[];
    }
    _hydrateExecutionLedger(key);
    return _executionLedger.aggregateByRevisionStepChoiceAndLocks(
      accountKey: key,
      planId: tab.key.instanceUuid,
    );
  }

  bool get canRevertActivePlanProgress {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return false;
    }
    _hydrateExecutionLedger(key);
    final events = _executionLedger.listForPlan(
      accountKey: key,
      planId: tab.key.instanceUuid,
    );
    return PlannerLockAccounting.lastRevertableSourceIndex(
          events.map(PlannerLockAccounting.identityFact).toList(growable: false),
        ) !=
        null;
  }

  List<PlanScriptAttachment> get activeScriptAttachments {
    final key = _activeAccountKey;
    if (key == null) {
      return const <PlanScriptAttachment>[];
    }
    return _problemForActiveDraft(key)?.scriptAttachments ??
        const <PlanScriptAttachment>[];
  }

  /// Records an idempotent execution progress event into Layer-3
  /// `plan_executions` (never mutating Layer-2 snapshots) and triggers replan.
  Future<bool> recordActivePlanProgress({
    String? operationId,
    String stepId = 'step_0',
    int runsDelta = 1,
    String? eventId,
    String? actualChoiceId,
    String? choiceId,
    Iterable<String>? applicableLockIds,
    int? planRevision,
    String? expectedAccountKey,
    String? expectedPlanId,
    String? expectedInputHash,
  }) async {
    final key = _activeAccountKey;
    final tab = activeTab;
    final draft = tab?.planDraft;
    if (key == null || tab == null || draft == null || runsDelta <= 0) {
      return false;
    }
    if (operationId != null && eventId != null && operationId != eventId) {
      return false;
    }
    final planId = tab.key.instanceUuid;
    if (expectedAccountKey != null &&
        expectedAccountKey.isNotEmpty &&
        expectedAccountKey != key.value) {
      return false;
    }
    if (expectedPlanId != null &&
        expectedPlanId.isNotEmpty &&
        expectedPlanId != planId) {
      return false;
    }
    _hydrateExecutionLedger(key);
    final resolvedEventId =
        eventId ?? operationId ?? 'exec_${++_execEventSerial}';
    _noteExecutionSerial(resolvedEventId);
    // An already-recorded operation id is always a dedupe/rejection, never a
    // second row. This check deliberately precedes current-plan validity so a
    // safe retry of a previously committed operation stays idempotent even
    // after the plan advanced to a newer revision.
    if (_executionLedger
        .listForPlan(accountKey: key, planId: planId)
        .any((event) => event.eventId == resolvedEventId)) {
      return false;
    }
    final allocation = _allocatedExecutionOperations[resolvedEventId];
    if (allocation != null &&
        (allocation.accountKey != key.value || allocation.planId != planId)) {
      return false;
    }
    final problem = _problemForActiveDraft(key);
    if (problem == null || problem.hardConstraintError != null) {
      return false;
    }
    final currentInputHash = _currentEffectiveInputHash(tab);
    if (currentInputHash == null ||
        draft.effectiveInputHash != currentInputHash) {
      return false;
    }
    if (expectedInputHash != null &&
        expectedInputHash.isNotEmpty &&
        expectedInputHash != currentInputHash) {
      return false;
    }
    if (allocation != null &&
        (allocation.planRevision != problem.planRevision ||
            (allocation.inputHash != null &&
                allocation.inputHash != currentInputHash))) {
      return false;
    }
    // Only a current, replay-valid, adoptable result produced for this exact
    // account/draft/snapshot/request can back a new progress event.
    if (!_isEvaluationCurrentForTab(tab)) {
      return false;
    }
    final payload = tab.evaluation!.solverPayload!;
    final steps = payload.stepBreakdowns;
    if (steps.isEmpty) {
      return false;
    }
    final matchedStep = steps
        .where((step) => stepId == 'step_${step.stepIndex}')
        .firstOrNull;
    if (matchedStep == null) {
      return false;
    }
    final resolvedRevision = planRevision ?? problem.planRevision;
    if (resolvedRevision < 1 || resolvedRevision != problem.planRevision) {
      return false;
    }
    final explicitChoice = actualChoiceId ?? choiceId;
    if (explicitChoice == null || explicitChoice.isEmpty) {
      return false;
    }
    final request = problem.request;
    final choice = request.choices
        .where((candidate) => candidate.id == explicitChoice)
        .firstOrNull;
    if (choice == null || !choice.approved) {
      return false;
    }
    if (!request.selectedEvents.contains(choice.event) ||
        !request.windows.any((window) => window.id == choice.window)) {
      return false;
    }
    if (!_executionChoiceMatchesStep(problem, matchedStep, choice)) {
      return false;
    }
    // Covering locks are derived exclusively from the actual compiled choice;
    // callers may not inject a lock that does not cover that choice.
    final coveringLocks = <String>{
      for (final lock in problem.userLocks)
        if (lock.choiceIds.contains(explicitChoice)) lock.lockId,
    };
    if (applicableLockIds != null) {
      for (final id in applicableLockIds) {
        if (id.trim().isNotEmpty && !coveringLocks.contains(id)) {
          return false;
        }
      }
    }
    final completedByLock =
        problem.executionSettlement?.completedByLockId ??
        _completedRunsByLocks(
          key,
          planId,
          problem.userLocks,
          legacyChoiceIdAliases: problem.legacyChoiceIdAliases,
        );
    for (final lock in problem.userLocks) {
      if (!coveringLocks.contains(lock.lockId) || lock.maxTotalRuns == null) {
        continue;
      }
      final alreadyCompleted = completedByLock[lock.lockId] ?? 0;
      if (alreadyCompleted + runsDelta > lock.maxTotalRuns!) {
        return false;
      }
    }
    // Recheck the live binding immediately before the synchronous DB write:
    // account, draft, revision, actual solve input, evaluation and exact step
    // must all still be the same values captured above.
    final liveTab = activeTab;
    if (liveTab == null ||
        liveTab.key != tab.key ||
        _activeAccountKey != key ||
        liveTab.planDraft == null ||
        liveTab.planDraft!.effectiveInputHash != currentInputHash) {
      return false;
    }
    final liveProblem = _problemForActiveDraft(key);
    if (liveProblem == null ||
        liveProblem.planRevision != problem.planRevision ||
        liveProblem.hardConstraintError != null ||
        _currentEffectiveInputHash(liveTab) != currentInputHash ||
        !_isEvaluationCurrentForTab(liveTab)) {
      return false;
    }
    final liveSteps =
        liveTab.evaluation?.solverPayload?.stepBreakdowns ??
        const <PlannerStepBreakdown>[];
    final liveStep = liveSteps
        .where((step) => stepId == 'step_${step.stepIndex}')
        .firstOrNull;
    if (liveStep == null || liveStep.choiceId != matchedStep.choiceId) {
      return false;
    }
    final liveChoice = liveProblem.request.choices
        .where((candidate) => candidate.id == explicitChoice)
        .firstOrNull;
    if (liveChoice == null ||
        liveChoice.approved != true ||
        !_executionChoiceMatchesStep(liveProblem, liveStep, liveChoice)) {
      return false;
    }
    final nowUtc = DateTime.now().toUtc();
    final resolvedLocks = coveringLocks.toList()..sort();
    final eventRecord = PlanExecutionEventRecord(
      accountKey: key,
      planId: planId,
      stepId: stepId,
      eventId: resolvedEventId,
      runsDelta: runsDelta,
      recordedAtUtc: nowUtc,
      planRevision: resolvedRevision,
      actualChoiceId: explicitChoice,
      applicableLockIds: resolvedLocks,
    );
    final store = _accountStore;
    if (store != null) {
      final inserted = store.recordExecution(
        event: eventRecord,
        requestContext: RequestContext(
          accountKey: key,
          requestId: ++_requestSeq,
          planId: planId,
        ),
      );
      if (!inserted) {
        return false;
      }
    }
    final memInserted = _executionLedger.record(
      ExecutionProgressEvent(
        accountKey: key,
        planId: planId,
        stepId: stepId,
        eventId: resolvedEventId,
        runsDelta: runsDelta,
        recordedAtUtc: nowUtc,
        planRevision: resolvedRevision,
        actualChoiceId: explicitChoice,
        applicableLockIds: resolvedLocks,
      ),
    );
    if (!memInserted) {
      return false;
    }
    _allocatedExecutionOperations.remove(resolvedEventId);
    _invalidateDraftAssemblyAfterLedgerChange(planId);
    await replanActiveTabFromLatestSnapshot();
    return true;
  }

  /// Reverts the most recent non-reverted execution event on the active plan
  /// via a compensating negative-delta event and replans.
  Future<bool> revertLastActivePlanProgress({String? stepId}) async {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return false;
    }
    final planId = tab.key.instanceUuid;
    final nowUtc = DateTime.now().toUtc();
    final store = _accountStore;
    _hydrateExecutionLedger(key);

    List<PlannerExecutionIdentityFact> factsOfRecords(
      List<PlanExecutionEventRecord> records,
    ) => <PlannerExecutionIdentityFact>[
      for (final event in records)
        (
          stepId: event.stepId,
          eventId: event.eventId,
          runsDelta: event.runsDelta,
          revertedEventId: event.revertedEventId,
        ),
    ];

    String nextRevertEventId(String targetEventId, Set<String> occupied) {
      String id;
      do {
        id = 'revert_${targetEventId}_${++_execEventSerial}';
      } while (occupied.contains(id));
      return id;
    }

    if (store != null) {
      final initialEvents = store.listExecutions(
        accountKey: key,
        planId: planId,
      );
      final initialIndex = PlannerLockAccounting.lastRevertableSourceIndex(
        factsOfRecords(initialEvents),
        stepId: stepId,
      );
      if (initialIndex == null) {
        return false;
      }
      final target = initialEvents[initialIndex];
      // Re-read and apply the exact same source/reversal rules immediately
      // before inserting the compensating row.
      final latestEvents = store.listExecutions(
        accountKey: key,
        planId: planId,
      );
      final latestIndex = PlannerLockAccounting.lastRevertableSourceIndex(
        factsOfRecords(latestEvents),
        stepId: stepId,
      );
      if (latestIndex == null) {
        return false;
      }
      final confirmed = latestEvents[latestIndex];
      if (confirmed.stepId != target.stepId ||
          confirmed.eventId != target.eventId ||
          confirmed.runsDelta != target.runsDelta) {
        return false;
      }
      final memoryEvents = _executionLedger.listForPlan(
        accountKey: key,
        planId: planId,
      );
      final memoryFacts = memoryEvents
          .map(PlannerLockAccounting.identityFact)
          .toList(growable: false);
      final memoryIndex = PlannerLockAccounting.lastRevertableSourceIndex(
        memoryFacts,
        stepId: stepId,
      );
      if (memoryIndex == null) {
        return false;
      }
      final memoryTarget = memoryEvents[memoryIndex];
      if (memoryTarget.stepId != confirmed.stepId ||
          memoryTarget.eventId != confirmed.eventId ||
          memoryTarget.runsDelta != confirmed.runsDelta) {
        return false;
      }
      final occupied = <String>{
        for (final event in latestEvents) event.eventId,
        for (final event in memoryEvents) event.eventId,
      };
      final revId = nextRevertEventId(confirmed.eventId, occupied);
      final inserted = store.recordExecution(
        event: PlanExecutionEventRecord(
          accountKey: key,
          planId: planId,
          stepId: confirmed.stepId,
          eventId: revId,
          runsDelta: -confirmed.runsDelta,
          recordedAtUtc: nowUtc,
          revertedEventId: confirmed.eventId,
          planRevision: confirmed.planRevision,
          actualChoiceId: confirmed.actualChoiceId,
          applicableLockIds: confirmed.applicableLockIds,
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: ++_requestSeq,
          planId: planId,
        ),
      );
      if (!inserted) {
        return false;
      }
      final memoryReverted = _executionLedger.revert(
        accountKey: key,
        planId: planId,
        stepId: confirmed.stepId,
        originalEventId: confirmed.eventId,
        revertEventId: revId,
        recordedAtUtc: nowUtc,
      );
      if (!memoryReverted) {
        // The persisted row is authoritative. Rebuild the in-memory view from
        // it so a stale cache can never remain half-updated after the write.
        _executionLedgerHydrated.remove(key);
        _hydrateExecutionLedger(key);
      }
    } else {
      final events = _executionLedger.listForPlan(
        accountKey: key,
        planId: planId,
      );
      final facts = events
          .map(PlannerLockAccounting.identityFact)
          .toList(growable: false);
      final targetIndex = PlannerLockAccounting.lastRevertableSourceIndex(
        facts,
        stepId: stepId,
      );
      if (targetIndex == null) {
        return false;
      }
      final target = events[targetIndex];
      final occupied = <String>{
        for (final event in events) event.eventId,
      };
      final revertEventId = nextRevertEventId(target.eventId, occupied);
      final ok = _executionLedger.revert(
        accountKey: key,
        planId: planId,
        stepId: target.stepId,
        originalEventId: target.eventId,
        revertEventId: revertEventId,
        recordedAtUtc: nowUtc,
      );
      if (!ok) {
        return false;
      }
    }

    _invalidateDraftAssemblyAfterLedgerChange(planId);
    await replanActiveTabFromLatestSnapshot();
    return true;
  }

  /// Replans the active tab against the latest Layer-2 snapshot and Layer-3
  /// execution progress without mutating snapshots, user `requested` targets,
  /// or user hard locks, persisting the new Layer-3 revision.
  Future<ReplanCompilationResult?> replanActiveTabFromLatestSnapshot({
    Map<String, int>? snapshotStockOverride,
    Map<String, int>? snapshotApplesOverride,
    Set<String> claimedRewardIds = const <String>{},
    String? snapshotIdOverride,
  }) async {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null) {
      return null;
    }
    final problem = _problemForActiveDraft(key);
    if (problem == null) {
      return null;
    }
    _hydrateExecutionLedger(key);
    final planId = tab.key.instanceUuid;
    final store = _accountStore;
    var nextRevision = problem.planRevision + 1;
    if (store != null) {
      final persistedRevisions = store.listPlanRevisions(
        accountKey: key,
        planId: planId,
      );
      for (final revision in persistedRevisions) {
        if (revision.revision >= nextRevision) {
          nextRevision = revision.revision + 1;
        }
      }
    }
    final latestSnapId =
        snapshotIdOverride ?? _activeAccountSnapshot?.snapshotId;

    // Derive latest stock map from active Layer-2 snapshot if no override given.
    final stockMap = <String, int>{};
    if (snapshotStockOverride != null) {
      stockMap.addAll(snapshotStockOverride);
    } else if (_activeAccountSnapshot != null) {
      for (final entry in _activeAccountSnapshot!.inventory) {
        final val = entry.quantity.valueOrNull;
        if (val != null) {
          stockMap[entry.itemId.value] = val;
        }
      }
    }

    final completedRuns = activePlanCompletedRuns;
    final completedByLock =
        problem.executionSettlement?.completedByLockId ??
        _completedRunsByLocks(
          key,
          planId,
          problem.userLocks,
          legacyChoiceIdAliases: problem.legacyChoiceIdAliases,
        );
    final effectiveClaimedRewardIds = _collectClaimedRewardIds(
      key,
      problem,
      claimedRewardIds,
    );

    final compiled = ExecutionReplanEngine.replan(
      accountKey: key,
      planId: planId,
      newPlanRevision: nextRevision,
      baseRequest: problem.request,
      latestSnapshotId: latestSnapId,
      materialBaselines: problem.materialBaselines,
      latestSnapshotStockByTargetId: stockMap,
      latestSnapshotApplesById: snapshotApplesOverride ?? const <String, int>{},
      claimedCanonicalRewardIds: effectiveClaimedRewardIds,
      userLocks: problem.userLocks,
      completedRunsByLockId: completedByLock,
    );

    _lastReplanByAccount[key] = compiled;
    if (_manualPlannerAccounts.contains(key)) {
      final updatedProblem = problem.copyWith(
        request: compiled.replannedRequest,
        planRevision: nextRevision,
        clearRewardBranches: true,
      );
      _plannerProblems[key] = updatedProblem;
    } else {
      final stockOverrideByItemId = <DecimalId, int>{
        if (snapshotStockOverride != null)
          for (final entry in snapshotStockOverride.entries)
            if (int.tryParse(entry.key) != null)
              DecimalId(entry.key): entry.value,
      };
      final remainingOverride = <DecimalId, int>{
        for (final entry in compiled.remainingByTargetId.entries)
          if (int.tryParse(entry.key) != null)
            DecimalId(entry.key): entry.value,
      };
      _ensureAutoPlannerAssembly(
        key,
        forceRebuild: true,
        replan: _AutoReplanAssemblyOverlay(
          planRevision: nextRevision,
          baseSnapshotId: latestSnapId,
          stockOverrideByItemId: stockOverrideByItemId,
          claimedRewardIds: Set<String>.of(effectiveClaimedRewardIds),
          remainingNeedOverrideByItemId: remainingOverride,
          locks: compiled.replannedRequest.locks,
        ),
      );
    }

    // Persist Layer-3 revision metadata in SQLite when AccountStore is present.
    if (store != null) {
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: planId,
          revision: nextRevision,
          ruleVersion: problem.ruleVersion,
          dataVersion: problem.dataVersion,
          baseSnapshotId: latestSnapId,
          inputsJson: jsonEncode(<String, Object?>{
            'requestedByTargetId': compiled.requestedByTargetId,
            'remainingByTargetId': compiled.remainingByTargetId,
            'completedRuns': completedRuns,
            'completedRunsByLockId': completedByLock,
            'claimedRewardIds': effectiveClaimedRewardIds.toList()..sort(),
          }),
          locksJson: jsonEncode(<Object?>[
            for (final l in problem.userLocks)
              <String, Object?>{
                'lockId': l.lockId,
                'min': l.minTotalRuns,
                'max': l.maxTotalRuns,
              },
          ]),
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: ++_requestSeq,
          snapshotId: latestSnapId,
          planId: planId,
        ),
      );
    }

    await _evaluateTab(tab.key);
    return compiled;
  }

  Set<String> _collectClaimedRewardIds(
    AccountKey key,
    PlannerProblemContext? problem,
    Set<String> explicit,
  ) {
    final claimed = <String>{...explicit};
    _ensureQuartzPlanStateLoaded(key);
    final quartzState = _quartzPlanStates[key];
    for (final event
        in quartzState?.adoptedBondEvents ??
            const <ProjectedBondRewardEvent>[]) {
      if (event.isConfirmedUnlocked) {
        claimed.add(event.rewardId);
      }
    }
    final snapshot = _activeAccountSnapshot;
    final catalog = activeRosterCatalog;
    if (snapshot == null || problem == null || catalog == null) {
      return claimed;
    }
    final bondCatalog = mapCatalogToBondCatalog(catalog);
    final personById = <String, SolverPerson>{
      for (final person in problem.request.people) person.id: person,
    };
    for (final bond in snapshot.bonds) {
      final person = personById[bond.bondGroupId.value];
      if (person == null) {
        continue;
      }
      final points = bond.points.valueOrNull;
      final rank = bond.rank.valueOrNull;
      final meta = bondCatalog.servantsById[bond.svtId];
      for (final milestone in person.stones) {
        final rewardId = milestone.rewardId;
        if (rewardId == null || rewardId.isEmpty) {
          continue;
        }
        final targetRank = int.tryParse(rewardId.split('/').last);
        if (targetRank == null) {
          continue;
        }
        final threshold = meta?.thresholdForRank(targetRank);
        final crossedByPoints =
            points != null && threshold != null && points >= threshold;
        final crossedByRank = rank != null && rank >= targetRank;
        if (crossedByPoints || crossedByRank) {
          claimed.add(rewardId);
        }
      }
    }
    return claimed;
  }

  /// Evaluates whether a frontline template edit invalidated dependent battle
  /// timelines for the active account.
  TemplateInvalidationNotice? checkActiveTemplateInvalidation({
    required Map<String, int> previousFrontlineRevisionsByTeamId,
    required Map<String, int> nextFrontlineRevisionsByTeamId,
    required Map<String, String> timelineTeamIdByTimelineId,
  }) {
    final key = _activeAccountKey;
    if (key == null) {
      return null;
    }
    final notice = ExecutionReplanEngine.detectTemplateInvalidation(
      previousFrontlineRevisionsByTeamId: previousFrontlineRevisionsByTeamId,
      nextFrontlineRevisionsByTeamId: nextFrontlineRevisionsByTeamId,
      timelineTeamIdByTimelineId: timelineTeamIdByTimelineId,
    );
    _lastInvalidationByAccount[key] = notice;
    notifyListeners();
    return notice;
  }

  OptimizerWorkspaceEvaluator? get optimizerEvaluator =>
      _evaluator is OptimizerWorkspaceEvaluator ? _evaluator : null;

  bool isTabAdopted(WorkspaceTabKey key) => _adoptedPlanTabs.contains(key);

  Set<int> adoptedStepsForTab(WorkspaceTabKey key) =>
      Set<int>.unmodifiable(_adoptedStepsByTab[key] ?? const <int>{});

  PlannerProblemContext? plannerProblemForAccount(AccountKey accountKey) {
    if (_manualPlannerAccounts.contains(accountKey)) {
      return _plannerProblems[accountKey];
    }
    if (accountKey == _activeAccountKey) {
      return _problemForActiveDraft(accountKey);
    }
    return _plannerProblems[accountKey];
  }

  /// Latest production assembly trace (including actionable missing-data or
  /// excluded-candidate reasons) for [accountKey].
  PlannerAssemblyResult? plannerAssemblyForAccount(AccountKey accountKey) {
    if (_manualPlannerAccounts.contains(accountKey)) {
      return _plannerAssemblies[accountKey];
    }
    if (accountKey == _activeAccountKey) {
      _ensureAutoPlannerAssembly(accountKey);
    }
    return _plannerAssemblies[accountKey];
  }

  void _invalidateAdoptionsForAccount(AccountKey key) {
    final bucket = _buckets[key];
    if (bucket == null) {
      return;
    }
    for (final tab in bucket.tabs) {
      _adoptedPlanTabs.remove(tab.key);
      _adoptedStepsByTab.remove(tab.key);
    }
  }

  void _markAutoPlannerDirty(AccountKey key, {bool scheduleEvaluation = true}) {
    if (_manualPlannerAccounts.contains(key)) {
      return;
    }
    _plannerFactsEpoch++;
    _plannerAssemblies.remove(key);
    _invalidateAdoptionsForAccount(key);
    if (!scheduleEvaluation || key != _activeAccountKey || _disposed) {
      return;
    }
    final tab = activeTab;
    if (tab != null && tab.planDraft != null) {
      unawaited(_evaluateTab(tab.key));
    }
  }

  DecimalId? _eventIdOrNull(String raw) {
    if (!RegExp(r'^\d+$').hasMatch(raw)) {
      return null;
    }
    try {
      return DecimalId(raw);
    } on FormatException {
      return null;
    }
  }

  Set<DecimalId> _draftSelectedEventIds(Iterable<PlanEventToggle> events) {
    final result = <DecimalId>{};
    for (final event in events) {
      if (!event.selected) {
        continue;
      }
      final id = _eventIdOrNull(event.eventId);
      if (id != null) {
        result.add(id);
      }
    }
    return result;
  }

  Set<DecimalId> _selectedEventIdsForActiveDraft(
    AccountKey key,
    EventScopeState scope,
  ) {
    if (key != _activeAccountKey) {
      return scope.selectedEventIds;
    }
    final draft = activeTab?.planDraft;
    if (draft == null || draft.events.isEmpty) {
      return scope.selectedEventIds;
    }
    return _draftSelectedEventIds(draft.events);
  }

  /// Canonical selection identity of one draft. Drafts never inherit another
  /// draft's events; the account scope is only the default for empty drafts.
  String _draftSelectionSignature(
    PlanDraftConfig draft,
    EventScopeState scope,
  ) {
    final ids = draft.events.isEmpty
        ? scope.selectedEventIds
        : _draftSelectedEventIds(draft.events);
    final lockPart =
        (draft.userLocks.toList()..sort((a, b) => a.lockId.compareTo(b.lockId)))
            .map(
              (l) =>
                  '${l.lockId}:${l.minTotalRuns ?? ''}..${l.maxTotalRuns ?? ''}:${l.label ?? ''}:${(l.choiceIds.toList()..sort()).join('+')}',
            )
            .join(';');
    final evidencePart = _executionEvidenceSignature(
      draft.executionChoiceEvidenceByEventId,
    );
    return '${(ids.map((id) => id.value).toList()..sort()).join(',')}|L$lockPart|E$evidencePart';
  }

  String _executionEvidenceSignature(
    Map<String, PlannerExecutionChoicesEvidence> evidence,
  ) {
    final entries = evidence.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries
        .map(
          (entry) =>
              '${entry.key}:${entry.value.sourceChoiceId}:${entry.value.possibleChoiceIds.join('+')}:${entry.value.confirmedChoiceId ?? ''}',
        )
        .join(',');
  }

  EventDropResolution _resolveEventDropResolution({
    required DataCatalog catalog,
    required Region region,
    required Set<DecimalId> selectedEventIds,
    required EventScopeState scope,
    DateTime? planningNowUtc,
  }) {
    return EventDropEngine.resolve(
      catalog: catalog,
      region: region,
      selectedEventIds: selectedEventIds,
      checkFarmingWindowAtUtc:
          planningNowUtc ?? _effectiveEventEvaluationTimeUtc,
      bonusesByEventId: scope.bonusesByEventId,
      bonusesByQuestId: scope.bonusesByQuestId,
      overridesByQuestId: scope.overridesByQuestId,
      approvedTemplatesByQuestId: scope.approvedTemplatesByQuestId,
    );
  }

  PlannerAssemblyResult _ensureAutoPlannerAssembly(
    AccountKey key, {
    bool forceRebuild = false,
    _AutoReplanAssemblyOverlay? replan,
  }) {
    final tab = activeTab;
    if (key != _activeAccountKey || tab == null || tab.planDraft == null) {
      return _plannerAssemblies[key] ??
          PlannerAssemblyResult(
            problem: _plannerProblems[key],
            issues: const <PlannerAssemblyIssue>[],
            eligibleQuestCount: 0,
            generatedSegmentCount: 0,
            choiceCount: 0,
            targetCount: 0,
            selectedEventCount: 0,
          );
    }
    return _ensureDraftAssembly(
      key,
      tab.key.instanceUuid,
      tab.planDraft!,
      forceRebuild: forceRebuild,
      replan: replan,
    );
  }

  /// Compiles (or reuses) the independent solver problem of one draft.
  ///
  /// Every draft selects its own event scope *before* compiling windows, AP,
  /// legal choices, shops, reward tracks, rewards and locks. Only account-level
  /// immutable facts are shared between drafts.
  PlannerAssemblyResult _ensureDraftAssembly(
    AccountKey key,
    String planId,
    PlanDraftConfig draft, {
    bool forceRebuild = false,
    _AutoReplanAssemblyOverlay? replan,
  }) {
    _ensureMaterialStateLoaded(key);
    _ensureEventScopeStateLoaded(key);
    _ensureBondTemplateStateLoaded(key);
    _hydrateExecutionLedger(key);
    final scopeState = _eventScopeStates[key] ?? EventScopeState();
    final selectionSignature = _draftSelectionSignature(draft, scopeState);
    final cached = _draftAssembliesByPlanId[planId];
    final planningNow = _effectiveEventEvaluationTimeUtc;
    final cachedAnchor = _draftAssemblyAnchorByPlanId[planId];
    final cachedValidUntil = _draftAssemblyValidUntilByPlanId[planId];
    final planningTimeValid =
        cachedAnchor != null &&
        _isPlanningTimeValid(cachedAnchor, cachedValidUntil, planningNow);
    if (!forceRebuild &&
        replan == null &&
        cached != null &&
        _draftSelectionByPlanId[planId] == selectionSignature &&
        _draftEpochByPlanId[planId] == _plannerFactsEpoch &&
        planningTimeValid) {
      _publishDraftAssembly(key, planId, cached);
      return cached;
    }
    if (!planningTimeValid &&
        cached != null &&
        _draftSelectionByPlanId[planId] == selectionSignature &&
        _draftEpochByPlanId[planId] == _plannerFactsEpoch) {
      _invalidateAdoptionsForAccount(key);
    }
    if (key != _activeAccountKey) {
      return cached ??
          PlannerAssemblyResult(
            problem: _draftProblemsByPlanId[planId],
            issues: const <PlannerAssemblyIssue>[],
            eligibleQuestCount: 0,
            generatedSegmentCount: 0,
            choiceCount: 0,
            targetCount: 0,
            selectedEventCount: 0,
          );
    }
    final existing = _draftProblemsByPlanId[planId];
    final catalog = activeRosterCatalog;
    final materialState = _materialStates[key] ?? MaterialDevelopmentState();
    final bondState = _bondTemplateStates[key] ?? BondTemplateState();
    final planningSelected = draft.events.isEmpty
        ? scopeState.selectedEventIds
        : _draftSelectedEventIds(draft.events);
    final planningScope = scopeState.copyWith(
      selectedEventIds: planningSelected,
    );
    final planningResolution = catalog == null
        ? EventDropResolution.empty(region: activeRosterRegion)
        : _resolveEventDropResolution(
            catalog: catalog,
            region: activeRosterRegion,
            selectedEventIds: planningSelected,
            scope: scopeState,
            planningNowUtc: planningNow,
          );
    final effectiveStock = <DecimalId, DataPresence<int>>{
      ..._buildCurrentStockMap(),
    };
    final stockOverride = replan?.stockOverrideByItemId;
    if (stockOverride != null) {
      for (final entry in stockOverride.entries) {
        effectiveStock[entry.key] = DataPresence<int>.present(entry.value);
      }
    }
    final rewardBaselines = <DecimalId, RewardState>{};
    if (catalog != null) {
      final selectedIds = planningSelected.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final eventId in selectedIds) {
        final preview = buildEventRewardPreview(
          eventId,
          stockOverrideByItemId: replan?.stockOverrideByItemId,
          extraClaimedRewardIds: replan?.claimedRewardIds,
        );
        if (preview != null) {
          rewardBaselines[eventId] = preview.baselineState;
        }
      }
    }
    final result = PlannerProblemAssembler.assemble(
      accountKey: key,
      region: activeRosterRegion,
      planRevision: replan?.planRevision ?? existing?.planRevision ?? 1,
      baseSnapshotId:
          replan?.baseSnapshotId ?? _activeAccountSnapshot?.snapshotId,
      catalog: catalog,
      bondState: bondState,
      eventResolution: planningResolution,
      eventScopeState: planningScope,
      materialState: materialState,
      demandProjections: _activeDemandProjections,
      currentStockByItemId: effectiveStock,
      remainingNeedOverrideByItemId: replan?.remainingNeedOverrideByItemId,
      alreadyClaimedBondRewardIds: replan?.claimedRewardIds ?? const <String>{},
      actMax: _activeAccountSnapshot?.actMax.valueOrNull,
      bondAccount: _activeBondAccountInput,
      bondOverview: _activeBondOverview,
      ceRules: _activeBondCeRules,
      ceStockById: _activeBondCeStockById,
      rewardBaselines: rewardBaselines,
      // Auto-assembled problems always recompile their locks from the current
      // draft specs + actual ledger below. Never carry a previous problem's
      // compiled locks forward (deleting a lock must remove it immediately,
      // and editing it must not leave a stale bound behind).
      preservedLocks: const <SolverLock>[],
      // P4.306: draft-persisted user locks are the source of truth so locks
      // created in the UI survive edits, save/reopen and replans.
      preservedUserLocks: draft.userLocks,
      executionEvents: _executionLedger.listForPlan(
        accountKey: key,
        planId: planId,
      ),
      preservedLegacyChoiceIdAliases: draft.legacyChoiceIdAliases,
      preservedPendingLegacyChoiceIds: draft.pendingLegacyChoiceIds,
      preservedExecutionChoiceEvidence: draft.executionChoiceEvidenceByEventId,
      preservedScriptAttachments:
          existing?.scriptAttachments ?? const <PlanScriptAttachment>[],
      runAtUtc: planningNow,
    );
    _draftAssembliesByPlanId[planId] = result;
    _draftSelectionByPlanId[planId] = selectionSignature;
    _draftEpochByPlanId[planId] = _plannerFactsEpoch;
    _draftAssemblyAnchorByPlanId[planId] = planningNow;
    _draftAssemblyValidUntilByPlanId[planId] =
        result.problem?.planningValidUntilUtc ??
        RegionCalendar.nextDailyLoginRolloverAfter(
          activeRosterRegion,
          planningNow,
        );
    _scheduleTimeBoundaryCheck();
    if (result.problem == null) {
      _draftProblemsByPlanId.remove(planId);
    } else {
      _draftProblemsByPlanId[planId] = result.problem!;
    }
    _publishDraftAssembly(key, planId, result);
    _absorbDraftLockEvidence(key, planId, result.problem);
    return result;
  }

  bool _sameStringMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  bool _sameStringSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  /// Merges proven legacy bindings and unresolved ambiguity markers into the
  /// persisted draft. Pending markers only survive while a current lock still
  /// references the legacy id; explicit reselection or deletion clears them.
  PlanDraftConfig _withResolvedLockEvidence(
    PlanDraftConfig draft,
    PlannerProblemContext? problem,
  ) {
    if (problem == null) return draft;
    final aliases = <String, String>{
      ...draft.legacyChoiceIdAliases,
      ...problem.legacyChoiceIdAliases,
    };
    final referencedLegacy = <String>{
      for (final lock in draft.userLocks)
        for (final choiceId in lock.choiceIds)
          if (PlannerLockAccounting.isLegacyChoiceId(choiceId)) choiceId,
    };
    final pending = <String>{
      ...draft.pendingLegacyChoiceIds,
      ...problem.pendingLegacyChoiceIds,
    }..removeWhere((id) => !referencedLegacy.contains(id));
    final evidence = <String, PlannerExecutionChoicesEvidence>{
      ...draft.executionChoiceEvidenceByEventId,
    };
    for (final entry
        in (problem.executionSettlement?.evidenceByStorageKey ??
                const <String, PlannerExecutionChoicesEvidence>{})
            .entries) {
      final prior = evidence[entry.key];
      if (prior == null) {
        evidence[entry.key] = entry.value;
        continue;
      }
      final mergedPossible = <String>{
        ...prior.possibleChoiceIds,
        ...entry.value.possibleChoiceIds,
      }.toList()..sort();
      final confirmed =
          prior.confirmedChoiceId ?? entry.value.confirmedChoiceId;
      evidence[entry.key] = PlannerExecutionChoicesEvidence(
        sourceChoiceId: prior.sourceChoiceId.isNotEmpty
            ? prior.sourceChoiceId
            : entry.value.sourceChoiceId,
        possibleChoiceIds: mergedPossible,
        confirmedChoiceId:
            confirmed != null && mergedPossible.contains(confirmed)
            ? confirmed
            : null,
      );
    }
    if (_sameStringMap(aliases, draft.legacyChoiceIdAliases) &&
        _sameStringSet(pending, draft.pendingLegacyChoiceIds) &&
        _sameExecutionEvidence(
          evidence,
          draft.executionChoiceEvidenceByEventId,
        )) {
      return draft;
    }
    return draft.copyWith(
      legacyChoiceIdAliases: aliases,
      pendingLegacyChoiceIds: pending,
      executionChoiceEvidenceByEventId: evidence,
    );
  }

  bool _sameExecutionEvidence(
    Map<String, PlannerExecutionChoicesEvidence> a,
    Map<String, PlannerExecutionChoicesEvidence> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _absorbDraftLockEvidence(
    AccountKey key,
    String planId,
    PlannerProblemContext? problem,
  ) {
    if (problem == null) return;
    final bucket = _buckets[key];
    if (bucket == null) return;
    final idx = bucket.tabs.indexWhere((tab) => tab.key.instanceUuid == planId);
    if (idx < 0) return;
    final tab = bucket.tabs[idx];
    final draft = tab.planDraft;
    if (draft == null) return;
    final merged = _withResolvedLockEvidence(draft, problem);
    if (identical(merged, draft)) return;
    bucket.tabs[idx] = tab.copyWith(planDraft: merged);
  }

  /// Derives completion per current lock exclusively from the recorded stable
  /// actual choice and the lock's current coverage. Lock display IDs are
  /// reusable, so a stored historical ID can never override an explicit
  /// choice mismatch. Overlapping locks each receive one full count of the
  /// same event (never split and never double-counted within a lock).
  Map<String, int> _completedRunsByLocks(
    AccountKey key,
    String planId,
    List<RunLockSpec> locks, {
    Map<String, String> legacyChoiceIdAliases = const <String, String>{},
  }) {
    _hydrateExecutionLedger(key);
    return PlannerLockAccounting.completedByLock(
      locks: locks,
      events: _executionLedger.listForPlan(accountKey: key, planId: planId),
      aliases: legacyChoiceIdAliases,
    );
  }

  bool _executionChoiceMatchesStep(
    PlannerProblemContext problem,
    PlannerStepBreakdown step,
    SolverChoice choice,
  ) {
    final stepRef = problem.request.choices
        .where((candidate) => candidate.id == step.choiceId)
        .firstOrNull;
    if (stepRef == null) {
      return false;
    }
    final expectedWindow = step.windowId.isNotEmpty
        ? step.windowId
        : stepRef.window;
    final expectedEvent = step.eventId.isNotEmpty
        ? step.eventId
        : stepRef.event;
    final expectedQuest = step.questId.isNotEmpty
        ? step.questId
        : stepRef.quest;
    final expectedStage = (step.phase != null && step.enemyVersion != null)
        ? (phase: step.phase!, enemyVersion: step.enemyVersion!)
        : problem.stageForChoice(step.choiceId);
    final actualStage = problem.stageForChoice(choice.id);
    return PlannerExecutionCompatibility.matches(
      actualWindowId: choice.window,
      actualEventId: choice.event,
      actualQuestId: choice.quest,
      actualPhase: actualStage?.phase,
      actualEnemyVersion: actualStage?.enemyVersion,
      expectedWindowId: expectedWindow,
      expectedEventId: expectedEvent,
      expectedQuestId: expectedQuest,
      expectedPhase: expectedStage?.phase,
      expectedEnemyVersion: expectedStage?.enemyVersion,
    );
  }

  void _publishDraftAssembly(
    AccountKey key,
    String planId,
    PlannerAssemblyResult result,
  ) {
    if (key != _activeAccountKey || activeTab?.key.instanceUuid != planId) {
      return;
    }
    _plannerAssemblies[key] = result;
    final problem = result.problem;
    if (problem == null) {
      _plannerProblems.remove(key);
    } else {
      _plannerProblems[key] = problem;
    }
  }

  PlannerProblemContext? _problemForEvaluation(
    RequestContext context,
    PlanDraftConfig draft,
  ) {
    final key = context.accountKey;
    if (_manualPlannerAccounts.contains(key)) {
      return _plannerProblems[key];
    }
    if (key != _activeAccountKey) {
      return null;
    }
    final planId = context.planId ?? activeTab?.key.instanceUuid;
    if (planId == null) {
      return _ensureAutoPlannerAssembly(key).problem;
    }
    return _ensureDraftAssembly(key, planId, draft).problem;
  }

  PlannerProblemContext? _problemForActiveDraft(AccountKey key) {
    if (_manualPlannerAccounts.contains(key)) {
      return _plannerProblems[key];
    }
    final tab = activeTab;
    if (key != _activeAccountKey || tab == null || tab.planDraft == null) {
      return _plannerProblems[key];
    }
    return _ensureDraftAssembly(
      key,
      tab.key.instanceUuid,
      tab.planDraft!,
    ).problem;
  }

  List<PlanEventToggle> _planEventsFromScope() {
    final selected = _activeAccountKey == null
        ? const <DecimalId>{}
        : (_eventScopeStates[_activeAccountKey] ?? EventScopeState())
              .selectedEventIds;
    final events = <PlanEventToggle>[
      for (final view in _activeEventDropResolution.eventViews)
        PlanEventToggle(
          eventId: view.event.eventId.value,
          name: view.event.name,
          selected: selected.contains(view.event.eventId),
          hasStats: view.hasAnyValidStats,
        ),
    ]..sort((a, b) => a.eventId.compareTo(b.eventId));
    return events;
  }

  List<PlanTargetLine> _planTargetsFromDemand() {
    final stockMap = _buildCurrentStockMap();
    final targets = <PlanTargetLine>[];
    for (final projection in _activeDemandProjections) {
      final line = projection.line;
      if (!line.enabled || line.requested <= 0) {
        continue;
      }
      final itemId = line.itemId;
      final name =
          activeRosterCatalog?.findItem(itemId)?.name ??
          _activeRosterDataset.itemsById[itemId]?.displayName ??
          '素材 #${itemId.value}';
      targets.add(
        PlanTargetLine(
          itemId: itemId.value,
          name: name,
          stock: stockMap[itemId] ?? const DataPresence<int>.missing(),
          requested: projection.remaining,
          projectedGain: 0,
          colorSlot: targets.length,
        ),
      );
    }
    return targets;
  }

  List<PlanEventToggle> _refreshEventToggleMetadata(
    List<PlanEventToggle> events,
  ) {
    if (events.isEmpty) {
      return events;
    }
    final views = <String, EventCatalogView>{
      for (final view in _activeEventDropResolution.eventViews)
        view.event.eventId.value: view,
    };
    var changed = false;
    final next = <PlanEventToggle>[];
    for (final event in events) {
      final view = views[event.eventId];
      if (view == null || event.hasStats == view.hasAnyValidStats) {
        next.add(event);
        continue;
      }
      changed = true;
      next.add(event.copyWith(hasStats: view.hasAnyValidStats));
    }
    return changed ? next : events;
  }

  bool _sameEventSelections(
    List<PlanEventToggle> left,
    List<PlanEventToggle> right,
  ) {
    if (left.length != right.length) {
      return false;
    }
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) {
        return false;
      }
    }
    return true;
  }

  PlanDraftConfig _refreshDraftForEvaluation(
    AccountKey key,
    PlanDraftConfig draft,
  ) {
    var next = draft;
    final manual = _manualPlannerAccounts.contains(key);
    final currentSnapshotId = manual
        ? draft.baseSnapshotId
        : _activeAccountSnapshot?.snapshotId;
    if (!manual) {
      final events = _refreshEventToggleMetadata(draft.events);
      final targets = _planTargetsFromDemand();
      var maxBudget = draft.maxBudgetUnits;
      var budget = draft.budgetUnits;
      // Piece budget selectable range follows live account inventory. Growth
      // only raises the ceiling (never silently raises the chosen budget);
      // a shrinking inventory clamps an out-of-range choice down.
      if (draft.budgetUnitLabel.contains('枚') &&
          _activeAccountSnapshot != null) {
        maxBudget = _totalAppleStock();
        if (maxBudget < 0) {
          maxBudget = 0;
        }
        if (budget < 0) {
          budget = 0;
        }
        if (budget > maxBudget) {
          budget = maxBudget;
        }
      }
      next = draft.copyWith(
        events: events,
        targets: targets,
        baseSnapshotId: currentSnapshotId ?? draft.baseSnapshotId,
        maxBudgetUnits: maxBudget,
        budgetUnits: budget,
      );
    }
    return next;
  }

  String? _currentEffectiveInputHash(WorkspaceTab tab) {
    final key = tab.key.accountKey;
    final draft = tab.planDraft;
    if (draft == null || key != _activeAccountKey) {
      return null;
    }
    final manual = _manualPlannerAccounts.contains(key);
    final problem = manual
        ? _plannerProblems[key]
        : _ensureDraftAssembly(key, tab.key.instanceUuid, draft).problem;
    if (problem == null) {
      return null;
    }
    final snapshotId = manual
        ? draft.baseSnapshotId
        : _activeAccountSnapshot?.snapshotId;
    return PlannerInputIdentity.fingerprint(
      accountKey: key,
      planId: tab.key.instanceUuid,
      snapshotId: snapshotId,
      problem: problem,
      draft: draft,
    );
  }

  bool _evaluationNeedsRecompute(WorkspaceTab tab) {
    final draft = tab.planDraft;
    final key = tab.key.accountKey;
    if (draft == null || key != _activeAccountKey) {
      return false;
    }
    final manual = _manualPlannerAccounts.contains(key);
    final currentSnapshotId = manual
        ? draft.baseSnapshotId
        : _activeAccountSnapshot?.snapshotId;
    if (!manual && draft.baseSnapshotId != currentSnapshotId) {
      return true;
    }
    final currentHash = _currentEffectiveInputHash(tab);
    if (tab.jobStatus == WorkspaceJobStatus.computing &&
        currentHash != null &&
        draft.effectiveInputHash == currentHash) {
      return false;
    }
    if (currentHash == null) {
      return tab.evaluation != null &&
          tab.evaluation!.status != WorkspaceJobStatus.waitingData;
    }
    if (draft.effectiveInputHash != currentHash) {
      return true;
    }
    final evaluation = tab.evaluation;
    if (evaluation == null ||
        evaluation.discarded ||
        evaluation.stamp.accountKey != key ||
        evaluation.stamp.planId != tab.key.instanceUuid ||
        evaluation.stamp.snapshotId != currentSnapshotId ||
        evaluation.stamp.inputHash != draft.computeInputSignature()) {
      return true;
    }
    final payload = evaluation.solverPayload;
    if (payload != null &&
        (payload.solverInputHash != currentHash ||
            payload.solverSnapshotId != currentSnapshotId)) {
      return true;
    }
    return false;
  }

  int _totalAppleStock() {
    final stock = _buildCurrentStockMap();
    var total = 0;
    for (final kind in AppleKind.values) {
      total += math.max(0, stock[kind.itemId]?.valueOrNull ?? 0);
    }
    return total;
  }

  /// Binds or clears a compiled [PlannerProblemContext] for [accountKey]
  /// (strictly per-account isolated) and re-evaluates the active tab if it
  /// belongs to [accountKey].
  Future<void> setPlannerProblemForAccount(
    AccountKey accountKey,
    PlannerProblemContext? problem,
  ) async {
    if (problem == null) {
      _manualPlannerAccounts.remove(accountKey);
      _plannerProblems.remove(accountKey);
      _plannerAssemblies.remove(accountKey);
      _plannerFactsEpoch++;
    } else {
      _manualPlannerAccounts.add(accountKey);
      _plannerProblems[accountKey] = problem;
      _plannerAssemblies.remove(accountKey);
    }
    if (_activeAccountKey == accountKey) {
      final current = activeTab;
      if (current != null && current.planDraft != null) {
        await _evaluateTab(current.key);
      } else {
        notifyListeners();
      }
    }
  }

  /// True only when a solved result belongs to the tab's current account,
  /// draft identity, snapshot and input signature, and the solver response
  /// itself carries matching background-job metadata.
  bool _isEvaluationCurrentForTab(WorkspaceTab tab) {
    if (tab.jobStatus != WorkspaceJobStatus.currentBest &&
        tab.jobStatus != WorkspaceJobStatus.provenOptimal) {
      return false;
    }
    final evaluation = tab.evaluation;
    final draft = tab.planDraft;
    final key = tab.key.accountKey;
    if (evaluation == null ||
        evaluation.discarded ||
        draft == null ||
        evaluation.stamp.accountKey != key ||
        evaluation.stamp.planId != tab.key.instanceUuid ||
        evaluation.stamp.inputHash != draft.computeInputSignature()) {
      return false;
    }
    final manual = _manualPlannerAccounts.contains(key);
    final currentSnapshotId = manual
        ? draft.baseSnapshotId
        : (key == _activeAccountKey
              ? _activeAccountSnapshot?.snapshotId
              : null);
    if (draft.baseSnapshotId != currentSnapshotId ||
        evaluation.stamp.snapshotId != currentSnapshotId) {
      return false;
    }
    if (tab.activeRequestId != 0 &&
        evaluation.stamp.requestId != tab.activeRequestId) {
      return false;
    }
    final payload = evaluation.solverPayload;
    if (payload == null || !payload.canAdopt) {
      return false;
    }
    if (payload.solverAccountKey != null &&
        payload.solverAccountKey != key.value) {
      return false;
    }
    if (payload.solverSnapshotId != null &&
        payload.solverSnapshotId != currentSnapshotId) {
      return false;
    }
    final currentHash = _currentEffectiveInputHash(tab);
    if (currentHash == null ||
        draft.effectiveInputHash != currentHash ||
        payload.solverInputHash == null ||
        payload.solverInputHash != currentHash) {
      return false;
    }
    final problem = _manualPlannerAccounts.contains(key)
        ? _plannerProblems[key]
        : _ensureDraftAssembly(key, tab.key.instanceUuid, draft).problem;
    if (problem != null) {
      if (problem.hardConstraintError != null) {
        return false;
      }
      if (payload.solverDataVersion != null &&
          payload.solverDataVersion != problem.dataVersion) {
        return false;
      }
      if (payload.solverRuleVersion != null &&
          payload.solverRuleVersion != problem.ruleVersion) {
        return false;
      }
      if (payload.solverPlanRevision != null &&
          payload.solverPlanRevision != problem.planRevision) {
        return false;
      }
      if (!_payloadSatisfiesLocks(payload, problem.request.locks)) {
        return false;
      }
      if (!_payloadSatisfiesAuthoritativeSettlement(problem, payload)) {
        return false;
      }
    }
    return true;
  }

  /// Adoption must satisfy the original user lock bounds using the same
  /// immutable settlement that compiled the solver request. Checking only the
  /// already-deducted request locks would let a wrong settled count validate
  /// itself against its own wrong remaining bound.
  bool _payloadSatisfiesAuthoritativeSettlement(
    PlannerProblemContext problem,
    PlannerSolverPayload payload,
  ) {
    final settlement = problem.executionSettlement;
    if (settlement == null) {
      return true;
    }
    if (settlement.hasBlockingUncertainty) {
      return false;
    }
    final plannedRuns = <String, int>{};
    for (final step in payload.stepBreakdowns) {
      plannedRuns[step.choiceId] =
          (plannedRuns[step.choiceId] ?? 0) + step.runs;
    }
    for (final lock in problem.userLocks) {
      if (problem.expiredUserLockIds.contains(lock.lockId)) {
        continue;
      }
      final completed = settlement.completedByLockId[lock.lockId] ?? 0;
      var planned = 0;
      for (final entry in plannedRuns.entries) {
        if (lock.choiceIds.contains(entry.key)) {
          planned += entry.value;
        }
      }
      final total = completed + planned;
      if (lock.minTotalRuns != null && total < lock.minTotalRuns!) {
        return false;
      }
      if (lock.maxTotalRuns != null &&
          (completed > lock.maxTotalRuns! || total > lock.maxTotalRuns!)) {
        return false;
      }
    }
    return true;
  }

  bool _payloadSatisfiesLocks(
    PlannerSolverPayload payload,
    List<SolverLock> locks,
  ) {
    if (locks.isEmpty) {
      return true;
    }
    final counts = <String, int>{for (final lock in locks) lock.id: 0};
    for (final step in payload.stepBreakdowns) {
      for (final lock in locks) {
        if (lock.choices.contains(step.choiceId)) {
          counts[lock.id] = (counts[lock.id] ?? 0) + step.runs;
        }
      }
    }
    for (final lock in locks) {
      final count = counts[lock.id] ?? 0;
      if (count < lock.min || (lock.max != null && count > lock.max!)) {
        return false;
      }
    }
    return true;
  }

  /// Adopts the currently solved plan on the active tab. Strictly blocked while
  /// computing, stale, or when `plan == null` (`infeasible` / `unknown`).
  bool adoptActivePlan() {
    final tab = activeTab;
    if (tab == null || !_isEvaluationCurrentForTab(tab)) {
      return false;
    }
    _adoptedPlanTabs.add(tab.key);
    notifyListeners();
    return true;
  }

  /// Adopts a single step segment on the active tab. Strictly blocked while
  /// computing or when `plan == null`.
  bool adoptStepOnActiveTab(int stepIndex) {
    final tab = activeTab;
    if (tab == null || tab.jobStatus == WorkspaceJobStatus.computing) {
      return false;
    }
    if (!_isEvaluationCurrentForTab(tab)) {
      return false;
    }
    final set = _adoptedStepsByTab.putIfAbsent(tab.key, () => <int>{});
    set.add(stepIndex);
    notifyListeners();
    return true;
  }

  void toggleComparisonPanel() {
    _comparisonRequestSeq++;
    _comparisonVisible = !_comparisonVisible;
    if (!_comparisonVisible) {
      _comparisonMode = null;
      _comparisonTabKey = null;
      _comparisonSnapshot = null;
      _isLoadingComparison = false;
    }
    notifyListeners();
  }

  Future<void> selectComparisonMode(PlannerPreferenceMode mode) async {
    final tab = activeTab;
    final draft = tab?.planDraft;
    final evaluator = optimizerEvaluator;
    if (tab == null || draft == null || evaluator == null) {
      return;
    }
    final accountAtStart = _activeAccountKey;
    final seqAtStart = _requestSeq;
    final comparisonToken = ++_comparisonRequestSeq;
    final tabKeyAtStart = tab.key;
    final draftSignature = draft.computeInputSignature();
    _comparisonVisible = true;
    _comparisonMode = mode;
    _comparisonTabKey = null;
    _isLoadingComparison = true;
    notifyListeners();

    final stamp = RequestContext(
      accountKey: tab.key.accountKey,
      requestId: seqAtStart,
      snapshotId: draft.baseSnapshotId,
      planId: tab.key.instanceUuid,
      inputHash: draft.computeInputSignature(),
    );
    PlannerComparisonSnapshot? snap;
    try {
      snap = await evaluator.evaluateModeForComparison(
        context: stamp,
        draft: draft.deepCopy(),
        comparisonMode: mode,
      );
    } on ShebaError catch (error) {
      if (error.kind != ShebaFailureKind.userCanceled &&
          error.causeCode != 'solver_js.canceled') {
        rethrow;
      }
    }
    final currentTab = activeTab;
    if (_disposed ||
        _comparisonRequestSeq != comparisonToken ||
        _activeAccountKey != accountAtStart ||
        !_comparisonVisible) {
      return;
    }
    _isLoadingComparison = false;
    if (_requestSeq != seqAtStart ||
        currentTab == null ||
        currentTab.key != tabKeyAtStart ||
        currentTab.planDraft == null ||
        currentTab.planDraft!.computeInputSignature() != draftSignature) {
      _comparisonSnapshot = null;
      notifyListeners();
      return;
    }
    _comparisonSnapshot = snap;
    notifyListeners();
  }

  void selectComparisonTab(WorkspaceTabKey tabKey) {
    final bucket = _activeBucket;
    if (bucket == null) {
      return;
    }
    final idx = bucket.tabs.indexWhere((t) => t.key == tabKey);
    if (idx < 0) {
      return;
    }
    final otherTab = bucket.tabs[idx];
    _comparisonRequestSeq++;
    final payload = _isEvaluationCurrentForTab(otherTab)
        ? otherTab.evaluation?.solverPayload
        : null;
    _comparisonVisible = true;
    _comparisonMode = null;
    _comparisonTabKey = tabKey;
    _isLoadingComparison = false;
    _comparisonSnapshot = payload?.toComparisonSnapshot(otherTab.title);
    notifyListeners();
  }

  ShellRoute get route => _route;
  ThemePreference get themePreference => _themePreference;
  Region get selectedCatalogRegion => _selectedCatalogRegion;
  DataCatalogMetadata? get activeCatalogMetadata => _activeCatalogMetadata;
  Region get activeRosterRegion =>
      activeAccount?.region ?? _selectedCatalogRegion;
  DataCatalog? get activeRosterCatalog =>
      _loadedCatalogsByRegion[activeRosterRegion];
  DataCatalogMetadata? get activeRosterCatalogMetadata =>
      activeRosterCatalog?.metadata ??
      (_catalogStore != null && _catalogStore.isOpen
          ? _catalogStore.getActiveMetadata(activeRosterRegion)
          : null);
  AccountSnapshotRecord? get activeAccountSnapshot => _activeAccountSnapshot;
  RosterDataset get activeRosterDataset => _activeRosterDataset;
  BondAccountOverview? get activeBondOverview => _activeBondOverview;
  BondDreamfireRecommendation? get activeBondAdvisory => _activeBondAdvisory;
  BondTemplateState get activeBondTemplateState {
    final key = _activeAccountKey;
    if (key == null) {
      return BondTemplateState();
    }
    return _bondStateWithActiveTemplateFirst(key);
  }

  BondTemplateState _bondStateWithActiveTemplateFirst(AccountKey key) {
    final raw = _bondTemplateStates[key] ?? BondTemplateState();
    final selectedId = _activeBondTemplateIdByAccount[key];
    if (selectedId == null || raw.templates.isEmpty) {
      return raw;
    }
    final active = raw.templates.where((t) => t.templateId == selectedId);
    if (active.isEmpty) {
      _activeBondTemplateIdByAccount[key] = raw.templates.first.templateId;
      return raw;
    }
    final chosen = active.first;
    if (identical(chosen, raw.templates.first)) {
      return raw;
    }
    return raw.copyWith(
      templates: <TeamTemplate>[
        chosen,
        for (final template in raw.templates)
          if (template.templateId != chosen.templateId) template,
      ],
    );
  }

  CandidateGenerationResult? get activeBondCandidateResult =>
      _activeBondCandidateResult;
  Map<DecimalId, CeRuleSpec> get activeBondCeRules => _activeBondCeRules;
  Map<DecimalId, BondCraftEssenceStockInput> get activeBondCeStockById =>
      _activeBondCeStockById;
  QuartzPlanState get activeQuartzPlanState {
    final key = _activeAccountKey;
    if (key == null) {
      return QuartzPlanState();
    }
    return _quartzPlanStates[key] ?? QuartzPlanState();
  }

  BattleAccountState get activeBattleState {
    final key = _activeAccountKey;
    if (key == null) {
      return BattleAccountState();
    }
    _ensureBattleStateLoaded(key);
    return _battleStates[key] ?? BattleAccountState();
  }

  SharedTeamsAccountState get activeSharedTeamsState {
    final key = _activeAccountKey;
    if (key == null) {
      return SharedTeamsAccountState();
    }
    _ensureSharedTeamsStateLoaded(key);
    return _sharedTeamsStates[key] ?? SharedTeamsAccountState();
  }

  ScriptEditorAccountState get activeScriptEditorState {
    final key = _activeAccountKey;
    if (key == null) {
      return ScriptEditorAccountState();
    }
    _ensureScriptEditorStateLoaded(key);
    return _scriptEditorStates[key] ?? ScriptEditorAccountState();
  }

  List<SharedTeamRecord> get filteredSharedTeams {
    final state = activeSharedTeamsState;
    final q = state.searchQuery.trim().toLowerCase();
    return <SharedTeamRecord>[
      for (final SharedTeamRecord r in state.records)
        if ((!state.filterOrderChangeOnly || r.hasOrderChange) &&
            (!state.filterRequireActions || r.hasActions) &&
            (q.isEmpty ||
                r.name.toLowerCase().contains(q) ||
                r.tags.any((t) => t.toLowerCase().contains(q)) ||
                (r.questId?.value.toLowerCase().contains(q) ?? false)))
          r,
    ];
  }

  QuartzSnapshotBaseline? get activeQuartzBaseline => _activeQuartzBaseline;
  BannerTimelineResult? get activeQuartzTimeline => _activeQuartzTimeline;
  List<BondLinkAssessment> get activeQuartzBondAssessments =>
      _activeQuartzBondAssessments;
  BondQuartzTargetRequest? get pendingBondTargetRequest =>
      _pendingBondTargetRequest;
  List<ProjectedBondRewardEvent> get pendingReverseBondCandidates =>
      _pendingReverseBondCandidates;
  ShebaError? get quartzError => _quartzError;

  int get summonSimSeed => _summonSimSeed;
  int get summonSimTrials => _summonSimTrials;
  SummonReplayResult? get lastSummonReplay =>
      _summonSimAccountKey == _activeAccountKey ? _lastSummonReplay : null;
  SummonMonteCarloSummary? get lastSummonMonteCarlo =>
      _summonSimAccountKey == _activeAccountKey ? _lastSummonMonteCarlo : null;
  int summonTargetCopiesFor(String bannerId) =>
      _summonSimAccountKey == _activeAccountKey
      ? (_summonTargetCopiesByBanner[bannerId] ?? 1)
      : 1;
  MaterialDevelopmentState get activeMaterialState {
    final key = _activeAccountKey;
    if (key == null) {
      return MaterialDevelopmentState();
    }
    return _materialStates[key] ?? MaterialDevelopmentState();
  }

  UpgradeCostBreakdown get activeUpgradeCostBreakdown =>
      _activeUpgradeCostBreakdown;
  List<DemandProgressProjection> get activeDemandProjections =>
      _activeDemandProjections;
  ShebaError? get materialError => _materialError;
  Map<DecimalId, DataPresence<int>> get activeMaterialStockByItemId =>
      _buildCurrentStockMap();
  EventScopeState get activeEventScopeState {
    final key = _activeAccountKey;
    if (key == null) {
      return EventScopeState();
    }
    final scope = _eventScopeStates[key] ?? EventScopeState();
    final draft = activeTab?.planDraft;
    if (draft == null || draft.events.isEmpty) {
      return scope;
    }
    return scope.copyWith(
      selectedEventIds: _draftSelectedEventIds(draft.events),
    );
  }

  EventDropResolution get activeEventDropResolution =>
      _activeEventDropResolution;
  ShebaError? get eventScopeError => _eventScopeError;

  /// Explicit planning instant, or the authoritative snapshot clock. Never
  /// Uses an explicit planning instant when selected, otherwise the advancing
  /// production clock. Snapshot server/import times are observations of the
  /// past, never the default planning "now".
  DateTime get _effectiveEventEvaluationTimeUtc =>
      _eventEvaluationTimeUtc ?? _clockNowUtc;

  DateTime get _clockNowUtc {
    final raw = (_evaluationClock?.call() ?? DateTime.now()).toUtc();
    return DateTime.utc(
      raw.year,
      raw.month,
      raw.day,
      raw.hour,
      raw.minute,
      raw.second,
    );
  }

  bool _isPlanningTimeValid(
    DateTime anchor,
    DateTime? validUntil,
    DateTime planningNow,
  ) {
    final explicit = _eventEvaluationTimeUtc;
    if (explicit != null) {
      return anchor.toUtc() == planningNow.toUtc();
    }
    if (planningNow.isBefore(anchor)) {
      return false;
    }
    if (RegionCalendar.gameLoginDay(activeRosterRegion, planningNow) !=
        RegionCalendar.gameLoginDay(activeRosterRegion, anchor)) {
      return false;
    }
    if (validUntil != null && !planningNow.isBefore(validUntil)) {
      return false;
    }
    return true;
  }

  DateTime get eventEvaluationTimeUtc => _effectiveEventEvaluationTimeUtc;
  LazyImageCache? get imageCache => _imageCache;
  ImageFetchPort get imageFetcher => _imageFetcher;
  bool get canRollbackCatalog => _canRollbackCatalog;
  bool get isUpdatingCatalog => _isUpdatingCatalog;
  ShebaError? get catalogError => _catalogError;
  List<AccountSummary> get accounts => _accounts;
  List<AccountProfile> get accountProfiles => _accountProfiles;
  bool get canManageAccounts => _accountStore != null && _startupError == null;
  ShebaError? get accountError => _accountError;
  ImportValidationReport? get pendingImportPreview => _pendingImportPreview;
  ShebaError? get importError => _importError;
  SnapshotCommitResult? get lastImportCommit => _lastImportCommit;
  SnapshotDiff? get conflictPreviewDiff => _conflictPreviewDiff;
  List<AccountSnapshotRecord> get activeAccountSnapshots =>
      _activeAccountSnapshots;
  AccountReport? get activeAccountReport => _activeAccountReport;
  String? get diffOlderSnapshotId => _diffOlderSnapshotId;
  String? get diffNewerSnapshotId => _diffNewerSnapshotId;
  SnapshotDiff? get selectedSnapshotDiff => _selectedSnapshotDiff;
  AccountKey? get activeAccountKey => _activeAccountKey;
  ShebaError? get startupError => _startupError;
  String? get captureExecutablePath => _captureExecutablePath;
  bool get captureEnvConfirmed => _captureEnvConfirmed;
  CaptureSyncState get captureSyncState => _captureSyncState;
  String? get activeCaptureTaskId => _activeCaptureTaskId;
  int? get lastCaptureExitCode => _lastCaptureExitCode;
  ShebaError? get captureError => _captureError;
  List<CaptureBridgeCandidate> get captureCandidates => _captureCandidates;
  bool get isCaptureRunning =>
      _captureSyncState == CaptureSyncState.starting ||
      _captureSyncState == CaptureSyncState.waitingForExport ||
      _captureSyncState == CaptureSyncState.parsing;
  bool get canUseCaptureBridge =>
      _accountStore != null &&
      _captureRunner != null &&
      _captureLocator != null &&
      _startupError == null;

  AccountProfile? profileFor(AccountKey accountKey) {
    for (final profile in _accountProfiles) {
      if (profile.accountKey == accountKey) {
        return profile;
      }
    }
    return null;
  }

  AccountProfile? get activeAccountProfile {
    final key = _activeAccountKey;
    return key == null ? null : profileFor(key);
  }

  AccountSummary? get activeAccount {
    final key = _activeAccountKey;
    if (key == null) {
      return null;
    }
    for (final account in _accounts) {
      if (account.accountKey == key) {
        return account;
      }
    }
    return null;
  }

  bool get hasAccounts => _accounts.isNotEmpty;

  _AccountWorkspaceBucket? get _activeBucket {
    final key = _activeAccountKey;
    if (key == null) {
      return null;
    }
    return _bucketFor(key);
  }

  List<WorkspaceTab> get tabs =>
      List<WorkspaceTab>.unmodifiable(_activeBucket?.tabs ?? const []);

  int get activeTabIndex => _activeBucket?.activeTabIndex ?? -1;

  WorkspaceTab? get activeTab {
    final bucket = _activeBucket;
    if (bucket == null ||
        bucket.activeTabIndex < 0 ||
        bucket.activeTabIndex >= bucket.tabs.length) {
      return null;
    }
    return bucket.tabs[bucket.activeTabIndex];
  }

  double get inspectorWidth =>
      _activeBucket?.inspectorWidth ?? ShebaSpacing.inspectorWideDefault;

  ClosedTabRecord? get lastClosedNotice => _activeBucket?.lastClosedNotice;

  bool get canUndoClose => (_activeBucket?.closedUndoStack.isNotEmpty ?? false);

  bool get canUndoEdit {
    final bucket = _activeBucket;
    final current = activeTab;
    if (bucket == null || current == null) {
      return false;
    }
    return (bucket.editUndoStacks[current.key]?.isNotEmpty ?? false);
  }

  bool get canRedoEdit {
    final bucket = _activeBucket;
    final current = activeTab;
    if (bucket == null || current == null) {
      return false;
    }
    return (bucket.editRedoStacks[current.key]?.isNotEmpty ?? false);
  }

  void _loadInitialState() {
    _themePreference = _preferences.loadThemePreference();
    _selectedCatalogRegion =
        _catalogRegionPreferences?.loadCatalogRegion() ?? Region.cn;
    _captureExecutablePath = _capturePreferences?.loadCaptureExecutablePath();
    _captureEnvConfirmed =
        _capturePreferences?.loadCaptureEnvConfirmed() ?? false;
    _reloadCatalogMetadataOffline();
    _accounts = List<AccountSummary>.unmodifiable(
      _accountSummaries.listAccounts(),
    );
    _accountProfiles = _accountStore == null
        ? const []
        : List<AccountProfile>.unmodifiable(_accountStore.listProfiles());
    final savedKey = _accountSummaries.loadActiveAccountKey();
    if (savedKey != null && _accounts.any((a) => a.accountKey == savedKey)) {
      _activeAccountKey = savedKey;
    } else {
      _activeAccountKey = _accounts.isEmpty ? null : _accounts.first.accountKey;
    }
    if (_activeAccountKey != null) {
      _ensureBucketLoaded(_activeAccountKey!);
    }
    _reloadActiveAccountReport();
  }

  void _reloadCatalogMetadataOffline() {
    final store = _catalogStore;
    if (store == null || !store.isOpen) {
      _activeCatalogMetadata = null;
      _canRollbackCatalog = false;
      return;
    }
    _activeCatalogMetadata = store.getActiveMetadata(_selectedCatalogRegion);
    _canRollbackCatalog =
        store.getPreviousCatalogId(_selectedCatalogRegion) != null;
  }

  DataCatalog? _catalogForRegion(Region region) {
    if (_loadedCatalogsByRegion.containsKey(region)) {
      return _loadedCatalogsByRegion[region];
    }
    final store = _catalogStore;
    final parser = _catalogParser;
    if (store == null || !store.isOpen || parser == null) {
      return null;
    }
    try {
      final loaded = store.loadActiveCatalog(region: region, parser: parser);
      _loadedCatalogsByRegion[region] = loaded;
      return loaded;
    } catch (_) {
      _loadedCatalogsByRegion[region] = null;
      return null;
    }
  }

  Map<Region, ImportCatalogClassifier> _catalogClassifiersForPreviews() {
    return <Region, ImportCatalogClassifier>{
      for (final region in Region.values)
        if (_catalogForRegion(region) case final DataCatalog catalog)
          region: CatalogImportClassifier(catalog),
    };
  }

  ImportCatalogClassifier _classifierForRegion(Region region) {
    final catalog = _catalogForRegion(region);
    return catalog == null
        ? const CatalogIdSetClassifier()
        : CatalogImportClassifier(catalog);
  }

  /// Switches the active catalog region (`国服`/`日服`), persists the choice,
  /// and loads cached metadata offline without blocking local panels.
  void selectCatalogRegion(Region region) {
    if (_selectedCatalogRegion == region) {
      return;
    }
    _selectedCatalogRegion = region;
    _catalogError = null;
    if (_startupError == null) {
      _catalogRegionPreferences?.saveCatalogRegion(region);
    }
    _reloadCatalogMetadataOffline();
    _reloadActiveAccountReport();
    notifyListeners();
  }

  /// Refreshes the game catalog for [activeRosterRegion] so the Roster Dex view
  /// always updates the active account's server region directly.
  Future<bool> refreshRosterCatalog() async {
    final targetRegion = activeRosterRegion;
    if (_selectedCatalogRegion != targetRegion) {
      _selectedCatalogRegion = targetRegion;
      if (_startupError == null) {
        _catalogRegionPreferences?.saveCatalogRegion(targetRegion);
      }
      _reloadCatalogMetadataOffline();
    }
    return refreshCatalog();
  }

  /// Explicitly checks and downloads incremental catalog updates for the
  /// selected region. Network or validation failures keep previous local
  /// cache active and surface an actionable [catalogError].
  Future<bool> refreshCatalog() async {
    final store = _catalogStore;
    final parser = _catalogParser;
    final transport = _catalogTransport;
    if (store == null || !store.isOpen || parser == null || transport == null) {
      return false;
    }
    if (_isUpdatingCatalog) {
      return false;
    }
    final targetRegion = _selectedCatalogRegion;
    _isUpdatingCatalog = true;
    _catalogError = null;
    notifyListeners();

    try {
      await store.updateCatalog(
        region: targetRegion,
        transport: transport,
        parser: parser,
      );
      if (_disposed) {
        return false;
      }
      _reloadCatalogMetadataOffline();
      _reloadActiveAccountReport(invalidateCatalogRegion: targetRegion);
      return true;
    } catch (error) {
      if (_disposed) {
        return false;
      }
      _catalogError = error is ShebaError
          ? error
          : ShebaError(
              kind: ShebaFailureKind.externalSourceUnavailable,
              summary: '资料更新未完成，已保留原有本地版本',
              nextAction: '检查网络后手动重试',
              diagnosticDetail: 'catalog_refresh_failed: ${error.runtimeType}',
              causeCode: 'catalog_refresh_failed',
            );
      _reloadCatalogMetadataOffline();
      _reloadActiveAccountReport();
      return false;
    } finally {
      if (!_disposed) {
        _isUpdatingCatalog = false;
        notifyListeners();
      }
    }
  }

  /// Atomically rolls back the selected region's active catalog to its
  /// previous successful cached version.
  bool rollbackCatalog() {
    final store = _catalogStore;
    if (store == null || !store.isOpen) {
      return false;
    }
    try {
      store.rollback(_selectedCatalogRegion);
      _catalogError = null;
      _reloadCatalogMetadataOffline();
      _reloadActiveAccountReport(
        invalidateCatalogRegion: _selectedCatalogRegion,
      );
      notifyListeners();
      return true;
    } catch (error) {
      _catalogError = error is ShebaError
          ? error
          : ShebaError(
              kind: ShebaFailureKind.storageFailure,
              summary: '资料回滚失败，已维持当前版本',
              nextAction: '检查本地缓存后重试',
              diagnosticDetail: 'catalog_rollback_failed: ${error.runtimeType}',
              causeCode: 'catalog_rollback_failed',
            );
      notifyListeners();
      return false;
    }
  }

  _AccountWorkspaceBucket _bucketFor(AccountKey key) {
    return _buckets.putIfAbsent(
      key,
      () => _AccountWorkspaceBucket(
        tabs: [],
        activeTabIndex: -1,
        inspectorWidth: ShebaSpacing.inspectorWideDefault,
      ),
    );
  }

  void _ensureBucketLoaded(AccountKey key) {
    final bucket = _bucketFor(key);
    if (bucket.loadedFromDisk) {
      return;
    }
    bucket.loadedFromDisk = true;
    if (_startupError != null) {
      return;
    }
    final persistedWidth = _draftPersistence.loadInspectorWidth(key);
    if (persistedWidth != null) {
      bucket.inspectorWidth = persistedWidth.clamp(
        ShebaSpacing.inspectorMediumMin,
        ShebaSpacing.inspectorWideMax,
      );
    }
    final persistedTabs = _draftPersistence.loadDraftsForAccount(key);
    if (persistedTabs.isNotEmpty && bucket.tabs.isEmpty) {
      bucket.tabs.addAll(persistedTabs);
      bucket.activeTabIndex = 0;
      _reserveDraftSerials(persistedTabs);
    }
    _hydrateExecutionLedger(key);
  }

  void _reserveDraftSerials(Iterable<WorkspaceTab> tabs) {
    final suffix = RegExp(r'(\d+)$');
    for (final tab in tabs) {
      for (final value in <String?>[
        tab.key.instanceUuid,
        tab.key.revisionOrDraftId,
      ]) {
        if (value == null) {
          continue;
        }
        final match = suffix.firstMatch(value);
        final parsed = match == null ? null : int.tryParse(match.group(1)!);
        if (parsed != null && parsed > _draftSerial) {
          _draftSerial = parsed;
        }
      }
    }
  }

  int _allocateDraftSerial(AccountKey accountKey) {
    final bucket = _buckets[accountKey];
    while (true) {
      final next = ++_draftSerial;
      final used =
          bucket?.tabs.any((tab) {
            final key = tab.key;
            return key.instanceUuid == 'plan-$next' ||
                key.instanceUuid == 'copy-$next' ||
                key.instanceUuid.startsWith('plan-svt-') &&
                    key.instanceUuid.endsWith('-$next') ||
                key.revisionOrDraftId == 'draft-$next';
          }) ??
          false;
      if (!used) {
        return next;
      }
    }
  }

  void selectRoute(ShellRoute next) {
    final changed = _syncTimeBoundaryState();
    if (!changed && _route == next) {
      return;
    }
    _route = next;
    notifyListeners();
  }

  void setThemePreference(ThemePreference preference) {
    if (_themePreference == preference) {
      return;
    }
    _themePreference = preference;
    if (_startupError == null) {
      _preferences.saveThemePreference(preference);
    }
    notifyListeners();
  }

  void toggleBrightness({required bool currentlyDark}) {
    setThemePreference(
      currentlyDark ? ThemePreference.light : ThemePreference.dark,
    );
  }

  /// Switches active account, saving prior account workspace state in place,
  /// advancing the request sequence so late async results from the old account
  /// are rejected, and restoring the target account's tabs and pane layout.
  void selectAccount(AccountKey? accountKey) {
    if (_activeAccountKey == accountKey) {
      return;
    }
    if (accountKey != null &&
        !_accounts.any((account) => account.accountKey == accountKey)) {
      return;
    }
    _cancelTimeBoundaryTimer();
    // Bump request sequence so any in-flight evaluation for the prior account
    // is invalidated on arrival.
    _requestSeq++;
    _comparisonRequestSeq++;
    _activeAccountKey = accountKey;
    _comparisonVisible = false;
    _comparisonMode = null;
    _comparisonTabKey = null;
    _comparisonSnapshot = null;
    _isLoadingComparison = false;
    if (_evaluator is OptimizerWorkspaceEvaluator) {
      unawaited(_evaluator.cancelActive());
    }
    _materialError = null;
    _eventScopeError = null;
    _conflictPreviewDiff = null;
    _diffOlderSnapshotId = null;
    _diffNewerSnapshotId = null;
    if (accountKey != null) {
      _ensureBucketLoaded(accountKey);
    }
    _reloadActiveAccountReport();
    if (_startupError == null) {
      _accountSummaries.saveActiveAccountKey(accountKey);
    }
    _scheduleTimeBoundaryCheck();
    notifyListeners();
  }

  void refreshAccounts() {
    if (_startupError != null) {
      return;
    }
    _accounts = List<AccountSummary>.unmodifiable(
      _accountSummaries.listAccounts(),
    );
    _accountProfiles = _accountStore == null
        ? const []
        : List<AccountProfile>.unmodifiable(_accountStore.listProfiles());
    if (_activeAccountKey != null &&
        !_accounts.any((a) => a.accountKey == _activeAccountKey)) {
      _cancelTimeBoundaryTimer();
      _requestSeq++;
      _activeAccountKey = _accounts.isEmpty ? null : _accounts.first.accountKey;
      _diffOlderSnapshotId = null;
      _diffNewerSnapshotId = null;
    }
    if (_activeAccountKey != null) {
      _ensureBucketLoaded(_activeAccountKey!);
    }
    _reloadActiveAccountReport();
    _scheduleTimeBoundaryCheck();
    notifyListeners();
  }

  /// Registers or binds a canonical `(region, channel, gameUserId)` account
  /// profile in SQLite, activating its isolated workspace bucket.
  AccountProfile? registerAccount({
    required Region region,
    required AccountChannel channel,
    required String rawGameUserId,
    required String alias,
    String? rawAppUid,
  }) {
    final store = _accountStore;
    if (store == null || _startupError != null) {
      return null;
    }
    try {
      final gameUserId = AccountIdentityResolver.parseDecimalId(
        rawGameUserId,
        fieldLabel: '游戏 ID',
      );
      final appUid = rawAppUid == null || rawAppUid.trim().isEmpty
          ? null
          : AccountIdentityResolver.parseDecimalId(
              rawAppUid,
              fieldLabel: '渠道 UID',
            );
      final profile = store.registerAccount(
        region: region,
        channel: channel,
        gameUserId: gameUserId,
        alias: alias,
        appUid: appUid,
      );
      _accountError = null;
      _accounts = List<AccountSummary>.unmodifiable(
        _accountSummaries.listAccounts(),
      );
      _accountProfiles = List<AccountProfile>.unmodifiable(
        store.listProfiles(),
      );
      if (_activeAccountKey != profile.accountKey) {
        _cancelTimeBoundaryTimer();
        _requestSeq++;
        _activeAccountKey = profile.accountKey;
        _diffOlderSnapshotId = null;
        _diffNewerSnapshotId = null;
        _ensureBucketLoaded(profile.accountKey);
        _accountSummaries.saveActiveAccountKey(profile.accountKey);
      }
      _reloadActiveAccountReport();
      _scheduleTimeBoundaryCheck();
      notifyListeners();
      return profile;
    } on ShebaError catch (error) {
      _accountError = error;
      notifyListeners();
      return null;
    }
  }

  void clearAccountError() {
    if (_accountError == null) {
      return;
    }
    _accountError = null;
    notifyListeners();
  }

  /// Parses and validates a user-selected local export file without writing to
  /// SQLite, storing either [pendingImportPreview] or [importError].
  ImportValidationReport? previewExportFile({
    required String filePath,
    Region? confirmedRegion,
    AccountChannel? confirmedChannel,
  }) {
    if (_startupError != null) {
      return null;
    }
    try {
      final effectiveRegion =
          confirmedRegion ?? activeAccount?.region ?? _selectedCatalogRegion;
      final catalog = _catalogForRegion(effectiveRegion);
      final report = CaptureImportPipeline.parseFile(
        filePath,
        context: ImportParseContext(
          confirmedRegion: confirmedRegion,
          confirmedChannel: confirmedChannel,
          dataVersion:
              catalog?.dataVersion ??
              _activeCatalogMetadata?.dataVersion ??
              'unlinked',
          catalogClassifiersByRegion: _catalogClassifiersForPreviews(),
        ),
      );
      _pendingImportPreview = report;
      _importError = null;
      _conflictPreviewDiff = null;
      notifyListeners();
      return report;
    } on ShebaError catch (error) {
      _pendingImportPreview = null;
      _importError = error;
      _conflictPreviewDiff = null;
      notifyListeners();
      return null;
    }
  }

  /// Parses and validates raw export bytes without writing to SQLite.
  ImportValidationReport? previewExportBytes({
    required Uint8List bytes,
    String? sourceFileName,
    Region? confirmedRegion,
    AccountChannel? confirmedChannel,
  }) {
    if (_startupError != null) {
      return null;
    }
    try {
      final effectiveRegion =
          confirmedRegion ?? activeAccount?.region ?? _selectedCatalogRegion;
      final catalog = _catalogForRegion(effectiveRegion);
      final report = CaptureImportPipeline.parseBytes(
        bytes,
        context: ImportParseContext(
          confirmedRegion: confirmedRegion,
          confirmedChannel: confirmedChannel,
          dataVersion:
              catalog?.dataVersion ??
              _activeCatalogMetadata?.dataVersion ??
              'unlinked',
          catalogClassifiersByRegion: _catalogClassifiersForPreviews(),
          sourceFileName: sourceFileName,
        ),
      );
      _pendingImportPreview = report;
      _importError = null;
      _conflictPreviewDiff = null;
      notifyListeners();
      return report;
    } on ShebaError catch (error) {
      _pendingImportPreview = null;
      _importError = error;
      _conflictPreviewDiff = null;
      notifyListeners();
      return null;
    }
  }

  /// Commits the currently validated [pendingImportPreview] into SQLite under
  /// the explicitly confirmed `(region, channel, gameUserId)` identity.
  SnapshotCommitResult? commitPendingImport({
    required Region region,
    required AccountChannel channel,
    String? alias,
  }) {
    final store = _accountStore;
    final preview = _pendingImportPreview;
    if (store == null || preview == null || _startupError != null) {
      return null;
    }
    if (!preview.isValid) {
      _importError = ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: preview.errors.first.summary,
        causeCode: preview.errors.first.code,
      );
      notifyListeners();
      return null;
    }

    AccountProfile? profile;
    AccountSnapshotRecord? candidateSnapshot;
    try {
      final draft = preview.draft;
      final effectiveAlias = (alias != null && alias.trim().isNotEmpty)
          ? alias.trim()
          : (draft.masterName ?? 'ID ${draft.gameUserId.value}');
      profile = store.registerAccount(
        region: region,
        channel: channel,
        gameUserId: draft.gameUserId,
        alias: effectiveAlias,
        appUid: draft.appUid,
      );
      _snapshotSerial++;
      final snapshotId =
          'snap_${DateTime.now().toUtc().microsecondsSinceEpoch}_$_snapshotSerial';
      candidateSnapshot = projectSnapshotClassification(
        draft.toSnapshotRecord(
          accountKey: profile.accountKey,
          snapshotId: snapshotId,
        ),
        catalogClassifier: const CatalogIdSetClassifier(),
      );
      _requestSeq++;
      final commitResult = store.commitSnapshot(
        snapshot: candidateSnapshot,
        requestContext: RequestContext(
          accountKey: profile.accountKey,
          requestId: _requestSeq,
          dataVersion: draft.dataVersion,
        ),
      );
      _lastImportCommit = commitResult;
      _pendingImportPreview = null;
      _importError = null;
      _conflictPreviewDiff = null;
      _accounts = List<AccountSummary>.unmodifiable(
        _accountSummaries.listAccounts(),
      );
      _accountProfiles = List<AccountProfile>.unmodifiable(
        store.listProfiles(),
      );
      if (_activeAccountKey != profile.accountKey) {
        _activeAccountKey = profile.accountKey;
        _ensureBucketLoaded(profile.accountKey);
        _accountSummaries.saveActiveAccountKey(profile.accountKey);
      }
      _diffOlderSnapshotId = null;
      _diffNewerSnapshotId = null;
      _reloadActiveAccountReport();
      notifyListeners();
      return commitResult;
    } on ShebaError catch (error) {
      _importError = error;
      if (error.causeCode == 'snapshot.same_timestamp_conflict' &&
          profile != null &&
          candidateSnapshot != null &&
          candidateSnapshot.serverAtUtc != null) {
        final existing = store.findSameTimestampSnapshot(
          accountKey: profile.accountKey,
          serverAtUtc: candidateSnapshot.serverAtUtc!,
        );
        _conflictPreviewDiff = existing == null
            ? null
            : SnapshotDiffEngine.compare(
                older: existing,
                newer: candidateSnapshot,
              );
        _reloadActiveAccountReport();
      } else {
        _conflictPreviewDiff = null;
      }
      notifyListeners();
      return null;
    }
  }

  void clearImportPreview() {
    if (_pendingImportPreview == null &&
        _importError == null &&
        _lastImportCommit == null &&
        _conflictPreviewDiff == null) {
      return;
    }
    _pendingImportPreview = null;
    _importError = null;
    _lastImportCommit = null;
    _conflictPreviewDiff = null;
    notifyListeners();
  }

  /// Saves the user-configured path to an external standalone FGOCapture
  /// executable without bundling any third-party binary.
  void saveCaptureExecutablePath(String rawPath) {
    final trimmed = rawPath.trim();
    _captureExecutablePath = trimmed.isEmpty ? null : trimmed;
    _captureError = null;
    if (_startupError == null) {
      _capturePreferences?.saveCaptureExecutablePath(_captureExecutablePath);
    }
    notifyListeners();
  }

  /// Persists the user's one-time environment readiness confirmation prior to
  /// launching the external FGOCapture binary.
  void setCaptureEnvConfirmed(bool confirmed) {
    if (_captureEnvConfirmed == confirmed) {
      return;
    }
    _captureEnvConfirmed = confirmed;
    _captureError = null;
    if (_startupError == null) {
      _capturePreferences?.saveCaptureEnvConfirmed(confirmed);
    }
    notifyListeners();
  }

  /// Starts a user-initiated isolated FGOCapture file-bridge sync task.
  ///
  /// Uses a fresh per-task directory, fixed non-shell argv, 2-poll write
  /// stability, strict sensitive-file exclusions, and returns every valid
  /// export file separately for explicit per-account confirmation.
  Future<CaptureSyncState> startCaptureSync({
    int durationSeconds = 180,
    String? onlyServerKey,
  }) async {
    if (!canUseCaptureBridge) {
      return CaptureSyncState.failed;
    }
    if (isCaptureRunning) {
      return _captureSyncState;
    }
    final exePath = _captureExecutablePath?.trim();
    if (exePath == null || exePath.isEmpty) {
      _captureError = const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '请先配置外部 FGOCapture 可执行文件路径。',
        nextAction: '如无需运行采集工具，可直接使用「导入导出文件」。',
        causeCode: 'fgocapture.executable_unconfigured',
      );
      _captureSyncState = CaptureSyncState.failed;
      notifyListeners();
      return _captureSyncState;
    }
    if (!_captureEnvConfirmed) {
      _captureError = const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '请先完成一次性采集环境确认后再启动。',
        causeCode: 'fgocapture.env_not_confirmed',
      );
      _captureSyncState = CaptureSyncState.failed;
      notifyListeners();
      return _captureSyncState;
    }

    _captureTaskSerial++;
    final taskId =
        'sync_${DateTime.now().toUtc().microsecondsSinceEpoch}_$_captureTaskSerial';
    final tasksRoot =
        _captureTasksRootDir ??
        p.join(Directory.systemTemp.path, 'sheba_sync_tasks');
    final isolatedDir = p.join(tasksRoot, taskId);

    final coordinator =
        FgoCaptureSyncCoordinator<
          ImportValidationReport,
          ImportValidationReport
        >(
          runner: _captureRunner!,
          locator: _captureLocator!,
          parseFile: (file) {
            final classifiers = _catalogClassifiersForPreviews();
            return CaptureImportPipeline.parseFile(
              file.filePath,
              context: ImportParseContext(
                dataVersion: _activeCatalogMetadata?.dataVersion ?? 'unlinked',
                sourceKind: SnapshotSourceKind.fgocaptureBridge,
                sourceVersion: 'p1.04',
                catalogClassifiersByRegion: classifiers,
                sourceFileName: file.fileName,
              ),
            );
          },
          validateParsed: (_, report) {
            if (!report.isValid) {
              throw ShebaError(
                kind: ShebaFailureKind.invalidInput,
                summary: report.errors.first.summary,
                causeCode: report.errors.first.code,
              );
            }
            return report;
          },
          onStateChanged: (nextState) {
            if (!_disposed) {
              _captureSyncState = nextState;
              notifyListeners();
            }
          },
        );

    _captureCoordinator = coordinator;
    _activeCaptureTaskId = taskId;
    _lastCaptureExitCode = null;
    _captureError = null;
    _captureCandidates = const [];
    notifyListeners();

    final FgoCaptureLaunchSpec spec;
    try {
      spec = FgoCaptureLaunchSpec(
        taskId: taskId,
        executablePath: exePath,
        isolatedOutputDir: isolatedDir,
        durationSeconds: durationSeconds,
        autoStop: true,
        onlyServerKey: onlyServerKey,
      );
    } catch (error) {
      _captureError = ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '采集启动参数无效。',
        diagnosticDetail: error.toString(),
        causeCode: 'fgocapture.invalid_launch_spec',
      );
      _captureSyncState = CaptureSyncState.failed;
      notifyListeners();
      return _captureSyncState;
    }

    final result = await coordinator.runTask(spec);
    if (_disposed || !identical(_captureCoordinator, coordinator)) {
      return result.state;
    }

    _captureSyncState = result.state;
    _lastCaptureExitCode = result.processExitCode;
    _captureError = result.error;
    _captureCandidates = List<CaptureBridgeCandidate>.unmodifiable(
      result.candidates.map(
        (c) => CaptureBridgeCandidate(
          candidateId: c.candidateId,
          taskId: c.taskId,
          locatedFile: c.locatedFile,
          validationReport: c.validated,
          error: c.error,
          committed: c.committed,
        ),
      ),
    );
    notifyListeners();
    return _captureSyncState;
  }

  /// Cancels ONLY the currently active capture task and discards late outputs.
  Future<void> cancelCaptureSync() async {
    final coordinator = _captureCoordinator;
    final taskId = _activeCaptureTaskId;
    if (coordinator == null || taskId == null) {
      return;
    }
    await coordinator.cancel(taskId);
    if (!_disposed && identical(_captureCoordinator, coordinator)) {
      _captureCandidates = const [];
      _captureError = null;
      _captureSyncState = CaptureSyncState.canceled;
      notifyListeners();
    }
  }

  /// Commits ONE explicitly confirmed capture candidate into SQLite under its
  /// confirmed `(region, channel, gameUserId)` identity (never "latest wins").
  Future<SnapshotCommitResult?> commitCaptureCandidate({
    required String candidateId,
    required Region region,
    required AccountChannel channel,
    String? alias,
  }) async {
    final store = _accountStore;
    final coordinator = _captureCoordinator;
    if (store == null ||
        coordinator == null ||
        _startupError != null ||
        _captureSyncState == CaptureSyncState.canceled) {
      return null;
    }

    try {
      final result = await coordinator.commitCandidate<SnapshotCommitResult>(
        candidateId: candidateId,
        onCommit: (cand) {
          final report = cand.validated!;
          final draft = report.draft;
          final effectiveAlias = (alias != null && alias.trim().isNotEmpty)
              ? alias.trim()
              : (draft.masterName ?? 'ID ${draft.gameUserId.value}');
          final profile = store.registerAccount(
            region: region,
            channel: channel,
            gameUserId: draft.gameUserId,
            alias: effectiveAlias,
            appUid: draft.appUid,
          );
          _snapshotSerial++;
          final snapshotId =
              'snap_${DateTime.now().toUtc().microsecondsSinceEpoch}_$_snapshotSerial';
          final record = projectSnapshotClassification(
            draft.toSnapshotRecord(
              accountKey: profile.accountKey,
              snapshotId: snapshotId,
            ),
            catalogClassifier: const CatalogIdSetClassifier(),
          );
          _requestSeq++;
          final commitResult = store.commitSnapshot(
            snapshot: record,
            requestContext: RequestContext(
              accountKey: profile.accountKey,
              requestId: _requestSeq,
              dataVersion: draft.dataVersion,
            ),
          );
          _accounts = List<AccountSummary>.unmodifiable(
            _accountSummaries.listAccounts(),
          );
          _accountProfiles = List<AccountProfile>.unmodifiable(
            store.listProfiles(),
          );
          if (_activeAccountKey != profile.accountKey) {
            _activeAccountKey = profile.accountKey;
            _ensureBucketLoaded(profile.accountKey);
            _accountSummaries.saveActiveAccountKey(profile.accountKey);
          }
          _diffOlderSnapshotId = null;
          _diffNewerSnapshotId = null;
          _reloadActiveAccountReport();
          return commitResult;
        },
      );

      if (_disposed || !identical(_captureCoordinator, coordinator)) {
        return result;
      }
      if (result != null) {
        _captureError = null;
        _captureCandidates = List<CaptureBridgeCandidate>.unmodifiable(
          _captureCandidates.map(
            (c) => c.candidateId == candidateId
                ? c.copyWith(
                    committed: true,
                    committedSnapshotId: result.snapshotId,
                  )
                : c,
          ),
        );
        _captureSyncState = coordinator.state;
        notifyListeners();
      }
      return result;
    } on ShebaError catch (error) {
      _captureError = error;
      notifyListeners();
      return null;
    }
  }

  /// Resets inactive capture bridge dialog state without deleting user files.
  void resetCaptureBridge() {
    if (isCaptureRunning) {
      return;
    }
    _captureCoordinator = null;
    _activeCaptureTaskId = null;
    _lastCaptureExitCode = null;
    _captureError = null;
    _captureCandidates = const [];
    _captureSyncState = CaptureSyncState.idle;
    notifyListeners();
  }

  /// Selects two snapshots owned by the active account to compare in the diff
  /// view. Rejects cross-account or unknown IDs without mutating state.
  void selectDiffPair({
    required String olderSnapshotId,
    required String newerSnapshotId,
  }) {
    AccountSnapshotRecord? older;
    AccountSnapshotRecord? newer;
    for (final s in _activeAccountSnapshots) {
      if (s.snapshotId == olderSnapshotId) {
        older = s;
      }
      if (s.snapshotId == newerSnapshotId) {
        newer = s;
      }
    }
    if (older == null || newer == null) {
      return;
    }
    _diffOlderSnapshotId = olderSnapshotId;
    _diffNewerSnapshotId = newerSnapshotId;
    _selectedSnapshotDiff = SnapshotDiffEngine.compare(
      older: older,
      newer: newer,
    );
    notifyListeners();
  }

  /// Reverts the active account's `activeSnapshotId` to an existing historical
  /// snapshot, refreshing the report and diff view cleanly.
  bool revertActiveSnapshot(String targetSnapshotId) {
    final store = _accountStore;
    final accountKey = _activeAccountKey;
    if (store == null || accountKey == null || _startupError != null) {
      return false;
    }
    try {
      _requestSeq++;
      store.revertActiveSnapshot(
        accountKey: accountKey,
        targetSnapshotId: targetSnapshotId,
        requestContext: RequestContext(
          accountKey: accountKey,
          requestId: _requestSeq,
        ),
      );
      _accountError = null;
      _accounts = List<AccountSummary>.unmodifiable(
        _accountSummaries.listAccounts(),
      );
      _accountProfiles = List<AccountProfile>.unmodifiable(
        store.listProfiles(),
      );
      _diffOlderSnapshotId = null;
      _diffNewerSnapshotId = null;
      _reloadActiveAccountReport();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _accountError = error;
      notifyListeners();
      return false;
    }
  }

  /// Confirms pending Layer-3 execution progress events against a newer
  /// snapshot owned by the active account.
  int confirmPlanExecutions({
    required String planId,
    required String snapshotId,
    required List<String> eventIds,
  }) {
    final store = _accountStore;
    final accountKey = _activeAccountKey;
    if (store == null || accountKey == null || _startupError != null) {
      return 0;
    }
    _requestSeq++;
    final updated = store.confirmExecutionsCoveredBySnapshot(
      accountKey: accountKey,
      planId: planId,
      snapshotId: snapshotId,
      eventIds: eventIds,
      requestContext: RequestContext(
        accountKey: accountKey,
        requestId: _requestSeq,
      ),
    );
    _reloadActiveAccountReport();
    notifyListeners();
    return updated;
  }

  void _reloadActiveAccountReport({Region? invalidateCatalogRegion}) {
    final store = _accountStore;
    final key = _activeAccountKey;
    if (store == null || key == null || _startupError != null) {
      _activeAccountSnapshots = const [];
      _activeAccountReport = null;
      _diffOlderSnapshotId = null;
      _diffNewerSnapshotId = null;
      _selectedSnapshotDiff = null;
      _reloadRosterOffline(invalidateRegion: invalidateCatalogRegion);
      return;
    }

    final snapshots = store.listSnapshots(key);
    _activeAccountSnapshots = List<AccountSnapshotRecord>.unmodifiable(
      snapshots,
    );

    final validIds = {for (final s in snapshots) s.snapshotId};
    if (_diffOlderSnapshotId != null &&
        !validIds.contains(_diffOlderSnapshotId)) {
      _diffOlderSnapshotId = null;
    }
    if (_diffNewerSnapshotId != null &&
        !validIds.contains(_diffNewerSnapshotId)) {
      _diffNewerSnapshotId = null;
    }

    _reloadRosterOffline(invalidateRegion: invalidateCatalogRegion);
    final report = AccountReportBuilder.buildFromStore(
      store: store,
      accountKey: key,
      compareFromSnapshotId: _diffOlderSnapshotId,
      compareToSnapshotId: _diffNewerSnapshotId,
      catalogClassifier: _classifierForRegion(activeRosterRegion),
    );
    _activeAccountReport = report;
    _selectedSnapshotDiff = report?.latestDiff;
    if (_selectedSnapshotDiff != null) {
      _diffOlderSnapshotId = _selectedSnapshotDiff!.olderSnapshotId;
      _diffNewerSnapshotId = _selectedSnapshotDiff!.newerSnapshotId;
    }
  }

  void _reloadRosterOffline({Region? invalidateRegion}) {
    if (invalidateRegion != null) {
      _loadedCatalogsByRegion.remove(invalidateRegion);
    }
    final region = activeRosterRegion;
    final store = _catalogStore;
    final parser = _catalogParser;
    if (!_loadedCatalogsByRegion.containsKey(region) &&
        store != null &&
        store.isOpen &&
        parser != null) {
      try {
        _loadedCatalogsByRegion[region] = store.loadActiveCatalog(
          region: region,
          parser: parser,
        );
      } catch (error) {
        _loadedCatalogsByRegion[region] = null;
        _catalogError = error is ShebaError
            ? error
            : ShebaError(
                kind: ShebaFailureKind.storageFailure,
                summary: '读取本地游戏资料缓存失败，已降级为只读浏览',
                nextAction: '尝试回滚资料版本或重新检查更新',
                diagnosticDetail: 'catalog_load_failed: ${error.runtimeType}',
                causeCode: 'catalog_load_failed',
              );
      }
    }

    AccountSnapshotRecord? activeSnapshot;
    final acctStore = _accountStore;
    final acctSummary = activeAccount;
    if (acctStore != null &&
        acctSummary != null &&
        acctSummary.activeSnapshotId != null &&
        _startupError == null) {
      activeSnapshot = acctStore.getSnapshot(
        accountKey: acctSummary.accountKey,
        snapshotId: acctSummary.activeSnapshotId!,
      );
    }
    final DataCatalog? catalog = _loadedCatalogsByRegion[region];
    final classifier = catalog == null
        ? const CatalogIdSetClassifier()
        : CatalogImportClassifier(catalog);
    _activeAccountSnapshot = activeSnapshot == null
        ? null
        : projectSnapshotClassification(
            activeSnapshot,
            catalogClassifier: classifier,
          );

    _activeRosterDataset = RosterViewBuilder.build(
      region: region,
      catalog: catalog,
      account: _activeAccountSnapshot == null
          ? null
          : mapSnapshotToRosterInput(
              snapshot: _activeAccountSnapshot!,
              region: region,
            ),
    );
    _recomputeMaterialViews();
    _recomputeBondOverview();
  }

  void _ensureBondTemplateStateLoaded(AccountKey key) {
    if (_bondTemplateStatesLoaded.contains(key)) {
      return;
    }
    _bondTemplateStatesLoaded.add(key);
    final store = _accountStore;
    if (store == null || _startupError != null) {
      _bondTemplateStates.putIfAbsent(key, BondTemplateState.new);
      return;
    }
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: BondTemplateState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      _bondTemplateStates[key] = BondTemplateState.fromInputsJson(
        latest.inputsJson,
        revision: latest.revision,
      );
    } else {
      _bondTemplateStates.putIfAbsent(key, BondTemplateState.new);
    }
  }

  void _persistBondTemplateState(AccountKey key, BondTemplateState nextState) {
    final nextRev = nextState.revision + 1;
    final persisted = nextState.copyWith(revision: nextRev);
    _bondTemplateStates[key] = persisted;
    _bondTemplateStatesLoaded.add(key);

    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: BondTemplateState.planId,
          revision: nextRev,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: BondTemplateState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: persisted.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  void _recomputeBondOverview() {
    final snapshot = _activeAccountSnapshot;
    final catalog = activeRosterCatalog;
    final acct = activeAccount;
    if (acct != null) {
      _ensureBondTemplateStateLoaded(acct.accountKey);
    }
    if (snapshot == null || catalog == null || acct == null) {
      _activeBondOverview = null;
      _activeBondAccountInput = null;
      _activeBondAdvisory = null;
      _activeBondCandidateResult = null;
      _activeBondCeRules = const {};
      _activeBondCeStockById = const {};
      _recomputeQuartzLedger();
      if (acct != null) {
        _markAutoPlannerDirty(acct.accountKey);
      }
      return;
    }
    final bondCatalog = mapCatalogToBondCatalog(catalog);
    final bondAccount = mapSnapshotToBondInput(
      snapshot: snapshot,
      region: acct.region,
    );
    _activeBondAccountInput = bondAccount;
    final overview = _bondService.resolveAccountBonds(
      account: bondAccount,
      catalog: bondCatalog,
    );
    _activeBondOverview = overview;
    _activeBondAdvisory = _bondService.buildStaticDreamfireAdvisory(
      recommendationId: 'advisory_${snapshot.snapshotId}',
      overview: overview,
    );

    final state = _bondStateWithActiveTemplateFirst(acct.accountKey);
    final ceRules = buildBondCeRuleMap(
      catalog,
      eventDropCeIds: state.eventDropCeIds,
    );
    final ceStock = buildBondCeStockMap(bondAccount);
    _activeBondCeRules = ceRules;
    _activeBondCeStockById = ceStock;

    _activeBondCandidateResult = _bondCandidateGenerator.generateCandidates(
      template: state.template,
      policy: state.policy,
      catalog: bondCatalog,
      overview: overview,
      quest: state.toPreviewQuestContext(),
      ceRules: ceRules,
      ceStockById: ceStock,
      runAtUtc: DateTime.now().toUtc(),
      maxCombinations: PlannerProblemAssembler.maxAutoCandidateCombinations,
      maxCandidateSegments: PlannerProblemAssembler.maxAutoCandidateSegments,
    );
    _recomputeQuartzLedger();
    _markAutoPlannerDirty(acct.accountKey);
  }

  void _ensureQuartzPlanStateLoaded(AccountKey key) {
    if (_quartzPlanStatesLoaded.contains(key)) {
      return;
    }
    _quartzPlanStatesLoaded.add(key);
    final store = _accountStore;
    if (store == null || _startupError != null) {
      _quartzPlanStates.putIfAbsent(key, QuartzPlanState.new);
      return;
    }
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: QuartzPlanState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      _quartzPlanStates[key] = QuartzPlanState.fromInputsJson(
        latest.inputsJson,
        revision: latest.revision,
      );
    } else {
      _quartzPlanStates.putIfAbsent(key, QuartzPlanState.new);
    }
  }

  void _persistQuartzPlanState(AccountKey key, QuartzPlanState nextState) {
    final nextRev = nextState.revision + 1;
    final persisted = nextState.copyWith(revision: nextRev);
    _quartzPlanStates[key] = persisted;
    _quartzPlanStatesLoaded.add(key);

    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: QuartzPlanState.planId,
          revision: nextRev,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: QuartzPlanState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: persisted.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  void _recomputeQuartzLedger() {
    final snapshot = _activeAccountSnapshot;
    final acct = activeAccount;
    if (_pendingBondTargetRequest != null &&
        _pendingBondTargetRequest!.accountKey != acct?.accountKey) {
      _pendingBondTargetRequest = null;
      _pendingReverseBondCandidates = const [];
    }
    if (_summonSimAccountKey != null &&
        _summonSimAccountKey != acct?.accountKey) {
      _lastSummonReplay = null;
      _lastSummonMonteCarlo = null;
      _summonTargetCopiesByBanner.clear();
      _summonSimAccountKey = acct?.accountKey;
    }
    if (acct != null) {
      _ensureQuartzPlanStateLoaded(acct.accountKey);
    }
    if (snapshot == null || acct == null) {
      _activeQuartzBaseline = null;
      _activeQuartzTimeline = null;
      _activeQuartzBondAssessments = const [];
      return;
    }

    final baseline = mapSnapshotToQuartzBaseline(snapshot);
    _activeQuartzBaseline = baseline;
    final state = _quartzPlanStates[acct.accountKey] ?? QuartzPlanState();

    // Build current shared bond rank/points directly from snapshot + overview
    // so snapshot refreshes immediately invalidate crossed bond thresholds.
    final currentRankByGroup = <DecimalId, int>{};
    final currentPointsByGroup = <DecimalId, int>{};
    for (final b in snapshot.bonds) {
      final r = b.rank.valueOrNull;
      final p = b.points.valueOrNull;
      if (r != null) currentRankByGroup[b.bondGroupId] = r;
      if (p != null) currentPointsByGroup[b.bondGroupId] = p;
    }
    final overview = _activeBondOverview;
    if (overview != null) {
      for (final s in overview.servants) {
        final r = s.rank.valueOrNull;
        final p = s.points.valueOrNull;
        if (r != null) currentRankByGroup[s.bondGroupId] = r;
        if (p != null) currentPointsByGroup[s.bondGroupId] = p;
      }
    }

    final assessments = _bondQuartzLinker.projectBondEventsToLedger(
      accountKey: acct.accountKey,
      scenarioId: 'quartz_rev_${state.revision}',
      fallbackAnchorUtc: baseline.snapshotAtUtc,
      events: state.adoptedBondEvents,
      currentRankByGroup: currentRankByGroup,
      currentPointsByGroup: currentPointsByGroup,
    );
    _activeQuartzBondAssessments = assessments;

    final externalEntries = <LedgerEntry>[
      ...state.customEntries,
      for (final a in assessments)
        if (a.entry != null) a.entry!,
    ];

    DateTime? recurringThrough;
    if (state.includeRecurringSchedule && state.banners.isNotEmpty) {
      recurringThrough = state.banners
          .map((b) => b.spendAtUtc)
          .reduce((a, b) => a.isAfter(b) ? a : b);
    }

    final ledger = QuartzLedger.build(
      accountKey: acct.accountKey,
      region: acct.region,
      scenarioId: 'quartz_rev_${state.revision}',
      snapshotId: baseline.snapshotId,
      snapshotAtUtc: baseline.snapshotAtUtc,
      startingInventory: baseline.inventory,
      recurringThroughUtc: recurringThrough,
      recurringConfig: state.includeRecurringSchedule
          ? RecurringScheduleConfig(
              currentConsecutiveLoginDay: baseline.seqLoginCount.valueOrNull,
              currentTotalLoginDays: baseline.totalLoginCount.valueOrNull,
            )
          : null,
      externalEntries: externalEntries,
    );

    _activeQuartzTimeline = _bannerTimelineEngine.settle(
      ledger: ledger,
      banners: state.banners,
      toggles: state.toggles,
    );
  }

  void clearQuartzError() {
    if (_quartzError == null) return;
    _quartzError = null;
    notifyListeners();
  }

  /// Updates the 4 evidence-layer toggles for the active account (Layer 3).
  void updateQuartzLayerToggles(LedgerLayerToggles toggles) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    _persistQuartzPlanState(key, current.copyWith(toggles: toggles));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Toggles post-snapshot recurring login/weekly/monthly schedule expansion.
  void setQuartzIncludeRecurring(bool enabled) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    _persistQuartzPlanState(
      key,
      current.copyWith(includeRecurringSchedule: enabled),
    );
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Adds or replaces a banner budget plan in Layer 3.
  void upsertQuartzBanner(BannerBudgetPlan banner) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    final next = <BannerBudgetPlan>[
      for (final b in current.banners)
        if (b.bannerId != banner.bannerId) b,
      banner,
    ];
    _persistQuartzPlanState(key, current.copyWith(banners: next));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Removes a banner budget plan by [bannerId] in Layer 3.
  void removeQuartzBanner(String bannerId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    final next = current.banners
        .where((b) => b.bannerId != bannerId)
        .toList(growable: false);
    if (_pendingBondTargetRequest?.bannerId == bannerId) {
      _pendingBondTargetRequest = null;
      _pendingReverseBondCandidates = const [];
    }
    _persistQuartzPlanState(key, current.copyWith(banners: next));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Adds or replaces a custom schedule/conditional/assumption entry in Layer 3.
  void upsertQuartzCustomEntry(LedgerEntry entry) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    final next = <LedgerEntry>[
      for (final e in current.customEntries)
        if (e.sourceKey != entry.sourceKey) e,
      entry,
    ];
    _persistQuartzPlanState(key, current.copyWith(customEntries: next));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Removes a custom entry by `sourceKey` in Layer 3.
  void removeQuartzCustomEntry(String sourceKey) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    final next = current.customEntries
        .where((e) => e.sourceKey != sourceKey)
        .toList(growable: false);
    _persistQuartzPlanState(key, current.copyWith(customEntries: next));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  /// Builds a reverse [BondQuartzTargetRequest] for [bannerId]'s shortfall and
  /// gathers confirmed-unlocked bond reward candidates up to `banner.spendAtUtc`
  /// for explicit user review (does NOT modify the plan until adopted!).
  BondQuartzTargetRequest? requestReverseBondPlanForBanner(String bannerId) {
    final acct = activeAccount;
    final timeline = _activeQuartzTimeline;
    final baseline = _activeQuartzBaseline;
    if (acct == null || timeline == null || baseline == null) {
      return null;
    }
    BannerSettlement? target;
    for (final s in timeline.settlements) {
      if (s.banner.bannerId == bannerId) {
        target = s;
        break;
      }
    }
    if (target == null) return null;

    final state = _quartzPlanStates[acct.accountKey] ?? QuartzPlanState();
    final alreadyAdoptedIds = <String>{
      for (final ev in state.adoptedBondEvents) ev.rewardId,
    };
    final windowStart = baseline.snapshotAtUtc.isAfter(target.banner.spendAtUtc)
        ? target.banner.spendAtUtc
        : baseline.snapshotAtUtc;
    final request = _bondQuartzLinker.buildTargetRequest(
      accountKey: acct.accountKey,
      region: acct.region,
      settlement: target,
      windowStartUtc: windowStart,
      requestRevision: state.revision + 1,
      alreadyClaimedRewardIds: alreadyAdoptedIds,
    );

    // Collect closest confirmed-unlocked bond SQ rewards from BondAccountOverview.
    final candidates = <ProjectedBondRewardEvent>[];
    final overview = _activeBondOverview;
    if (overview != null && request.targetQuartzShortfall > 0) {
      final eligible =
          overview.confirmedUnlockedRewards
              .where(
                (ev) =>
                    ev.isConfirmedUnlocked &&
                    ev.freeStone > 0 &&
                    !request.excludedRewardIds.contains(ev.rewardId),
              )
              .toList()
            ..sort((a, b) {
              final remCmp = a.remainingPoints.compareTo(b.remainingPoints);
              if (remCmp != 0) return remCmp;
              return b.freeStone.compareTo(a.freeStone);
            });
      int accumulated = 0;
      for (final ev in eligible) {
        candidates.add(
          ProjectedBondRewardEvent(
            rewardId: ev.rewardId,
            bondGroupId: ev.bondGroupId,
            svtId: ev.svtId,
            targetRank: ev.targetRank,
            requiredPoints: ev.requiredPoints,
            remainingPoints: ev.remainingPoints,
            freeStone: ev.freeStone,
            goldApples: ev.goldApples,
            silverApples: ev.silverApples,
            bronzeApples: ev.bronzeApples,
            servantCoins: ev.servantCoins,
            isConfirmedUnlocked: true,
            sourceSegmentId: 'reverse_req_${request.requestRevision}',
            reliableUpperBoundUtc: request.deadlineUtc,
          ),
        );
        accumulated += ev.freeStone;
        if (accumulated >= request.targetQuartzShortfall) {
          break;
        }
      }
    }

    _pendingBondTargetRequest = request;
    _pendingReverseBondCandidates = List<ProjectedBondRewardEvent>.unmodifiable(
      candidates,
    );
    _quartzError = null;
    notifyListeners();
    return request;
  }

  /// Explicitly adopts [_pendingReverseBondCandidates] into a NEW Layer-3
  /// revision (`userConfirmed == true`), NEVER compounding starting balance.
  AdoptedBondPlanRevision? adoptPendingBondPlan({
    required bool userConfirmed,
    List<ProjectedBondRewardEvent>? overrideEvents,
  }) {
    final key = _activeAccountKey;
    final request = _pendingBondTargetRequest;
    if (key == null || request == null) {
      return null;
    }
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    try {
      final adopted = _bondQuartzLinker.adoptBondPlanRevision(
        request: request,
        returnedEvents: overrideEvents ?? _pendingReverseBondCandidates,
        currentRevision: current.revision,
        userConfirmed: userConfirmed,
        adoptedAtUtc: DateTime.now().toUtc(),
      );
      final merged = <ProjectedBondRewardEvent>[
        ...current.adoptedBondEvents,
        for (final ev in adopted.adoptedEvents)
          if (!current.adoptedBondEvents.any((x) => x.rewardId == ev.rewardId))
            ev,
      ];
      _persistQuartzPlanState(key, current.copyWith(adoptedBondEvents: merged));
      _pendingBondTargetRequest = null;
      _pendingReverseBondCandidates = const [];
      _quartzError = null;
      _recomputeQuartzLedger();
      notifyListeners();
      return adopted;
    } on ShebaError catch (err) {
      _quartzError = err;
      notifyListeners();
      return null;
    }
  }

  void dismissPendingBondPlan() {
    if (_pendingBondTargetRequest == null) return;
    _pendingBondTargetRequest = null;
    _pendingReverseBondCandidates = const [];
    notifyListeners();
  }

  /// Directly adopts verified bond reward events into Layer 3 under explicit
  /// user confirmation (without altering real snapshot starting balances).
  void adoptVerifiedBondEvents(List<ProjectedBondRewardEvent> events) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    final merged = <ProjectedBondRewardEvent>[
      ...current.adoptedBondEvents,
      for (final ev in events)
        if (ev.isConfirmedUnlocked &&
            !current.adoptedBondEvents.any((x) => x.rewardId == ev.rewardId))
          ev,
    ];
    _persistQuartzPlanState(key, current.copyWith(adoptedBondEvents: merged));
    _recomputeQuartzLedger();
    notifyListeners();
  }

  void setSummonSimSeed(int seed) {
    _summonSimSeed = seed;
    notifyListeners();
  }

  void setSummonSimTrials(int trials) {
    if (trials <= 0) return;
    _summonSimTrials = trials;
    notifyListeners();
  }

  void setSummonTargetCopies(String bannerId, int copies) {
    final key = _activeAccountKey;
    if (key == null || copies < 1) return;
    _summonSimAccountKey = key;
    _summonTargetCopiesByBanner[bannerId] = copies;
    notifyListeners();
  }

  SummonScenario? _buildActiveSummonScenario() {
    final key = _activeAccountKey;
    final timeline = _activeQuartzTimeline;
    if (key == null || timeline == null || timeline.settlements.isEmpty) {
      return null;
    }
    _summonSimAccountKey = key;
    final rules = <String, PoolRule>{
      for (final s in timeline.settlements)
        s.banner.bannerId: s.banner.paidOnly
            ? PoolRule.paidOnlyGssr(
                region: s.banner.region,
                poolId: s.banner.bannerId,
                name: s.banner.name,
              )
            : PoolRule.standardPickup(
                region: s.banner.region,
                poolId: s.banner.bannerId,
                name: s.banner.name,
              ),
    };
    return SummonScenario.fromTimeline(
      scenarioId: 'sim_${timeline.ledger.scenarioId}',
      timeline: timeline,
      poolRulesByBannerId: rules,
      targetCopiesByBannerId: Map<String, int>.from(
        _summonTargetCopiesByBanner,
      ),
    );
  }

  /// Runs a deterministic single-run summon replay cloned read-only from the
  /// active P3.03 timeline (never mutates main ledger or real snapshot!).
  SummonReplayResult? runSummonReplay({int? seed}) {
    if (seed != null) {
      _summonSimSeed = seed;
    }
    final scenario = _buildActiveSummonScenario();
    if (scenario == null) return null;
    try {
      final result = _summonSimulator.runSingleReplay(
        scenario: scenario,
        seed: _summonSimSeed,
      );
      _lastSummonReplay = result;
      _quartzError = null;
      notifyListeners();
      return result;
    } on ShebaError catch (err) {
      _quartzError = err;
      notifyListeners();
      return null;
    }
  }

  /// Runs an independent multi-trial Monte Carlo simulation cloned read-only
  /// from the active P3.03 timeline (never mutates main ledger!).
  SummonMonteCarloSummary? runSummonMonteCarlo({int? baseSeed, int? trials}) {
    if (baseSeed != null) _summonSimSeed = baseSeed;
    if (trials != null && trials > 0) _summonSimTrials = trials;
    final scenario = _buildActiveSummonScenario();
    if (scenario == null) return null;
    try {
      final summary = _summonSimulator.runMonteCarlo(
        scenario: scenario,
        baseSeed: _summonSimSeed,
        trials: _summonSimTrials,
      );
      _lastSummonMonteCarlo = summary;
      _quartzError = null;
      notifyListeners();
      return summary;
    } on ShebaError catch (err) {
      _quartzError = err;
      notifyListeners();
      return null;
    }
  }

  /// Clears transient simulator outputs without modifying the main ledger.
  void clearSummonSimulation() {
    _lastSummonReplay = null;
    _lastSummonMonteCarlo = null;
    notifyListeners();
  }

  /// Explicitly adopts [_lastSummonReplay]'s simulated spend into a NEW
  /// Layer-3 [QuartzPlanState] revision (`userConfirmed == true`), leaving real
  /// account snapshot balances completely untouched.
  bool adoptSummonReplayIntoNewBudgetRevision({required bool userConfirmed}) {
    final key = _activeAccountKey;
    final replay = lastSummonReplay;
    if (key == null || replay == null) return false;
    _ensureQuartzPlanStateLoaded(key);
    final current = _quartzPlanStates[key] ?? QuartzPlanState();
    try {
      final adoptedBanners = _summonSimulator.buildAdoptedBudgetBanners(
        originalBanners: current.banners,
        replay: replay,
        userConfirmed: userConfirmed,
      );
      _persistQuartzPlanState(key, current.copyWith(banners: adoptedBanners));
      _quartzError = null;
      _recomputeQuartzLedger();
      notifyListeners();
      return true;
    } on ShebaError catch (err) {
      _quartzError = err;
      notifyListeners();
      return false;
    }
  }

  /// Updates one ordered slot (`0..5`) in the active account's Layer-3
  /// [TeamTemplate], bumps monotonic `template.revision`, persists to
  /// `account_plan_revisions`, and recomputes candidate segments.
  void updateBondTemplateSlot(int slotIndex, TeamSlotSpec updatedSlot) {
    final key = _activeAccountKey;
    if (key == null || slotIndex < 0 || slotIndex > 5) {
      return;
    }
    _ensureBondTemplateStateLoaded(key);
    final current = _bondStateWithActiveTemplateFirst(key);
    final slots = List<TeamSlotSpec>.from(current.template.slots);
    if (slotIndex >= slots.length) {
      return;
    }
    slots[slotIndex] = updatedSlot;
    final nextTemplate = current.template.copyWith(
      revision: current.template.revision + 1,
      slots: slots,
    );
    _persistBondTemplateState(key, current.copyWith(template: nextTemplate));
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Updates the active template's max party COST cap (persisted in Layer 3).
  void updateBondTemplateMaxCost(int maxPartyCost) {
    final key = _activeAccountKey;
    if (key == null || maxPartyCost <= 0) {
      return;
    }
    _ensureBondTemplateStateLoaded(key);
    final current = _bondStateWithActiveTemplateFirst(key);
    final nextTemplate = current.template.copyWith(
      revision: current.template.revision + 1,
      maxPartyCost: maxPartyCost,
    );
    _persistBondTemplateState(key, current.copyWith(template: nextTemplate));
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Explicitly marks the active team template as user-approved or withdrawn.
  /// Approval is never inferred from editing; only approved templates may enter
  /// production planning candidates.
  void setBondTemplateApproved(bool approved) {
    final key = _activeAccountKey;
    if (key == null) {
      return;
    }
    _ensureBondTemplateStateLoaded(key);
    final current = _bondStateWithActiveTemplateFirst(key);
    final nextTemplate = current.template.copyWith(
      revision: current.template.revision + 1,
      approved: approved,
    );
    _persistBondTemplateState(key, current.copyWith(template: nextTemplate));
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Focuses an existing account template for editing and candidate preview.
  /// The planner still evaluates every approved template, not only this one.
  void setActiveBondTemplate(String templateId) {
    final key = _activeAccountKey;
    if (key == null) {
      return;
    }
    _ensureBondTemplateStateLoaded(key);
    final state = _bondTemplateStates[key] ?? BondTemplateState();
    if (!state.templates.any((t) => t.templateId == templateId)) {
      return;
    }
    _activeBondTemplateIdByAccount[key] = templateId;
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Duplicates the currently focused template into a new, explicitly
  /// unapproved revision-1 draft. The user must still approve it before it can
  /// enter planning candidates.
  String? duplicateActiveBondTemplate({String? name}) {
    final key = _activeAccountKey;
    if (key == null) {
      return null;
    }
    _ensureBondTemplateStateLoaded(key);
    final current = _bondStateWithActiveTemplateFirst(key);
    final used = <String>{for (final t in current.templates) t.templateId};
    var n = 1;
    while (used.contains('tpl_$n')) {
      n++;
    }
    final newId = 'tpl_$n';
    final base = current.template;
    final clone = TeamTemplate(
      templateId: newId,
      revision: 1,
      name: name ?? '模板 $n',
      questIds: Set<String>.from(base.questIds),
      slots: List<TeamSlotSpec>.from(base.slots),
      mysticCodeId: base.mysticCodeId,
      maxPartyCost: base.maxPartyCost,
      approved: false,
    );
    final next = current.copyWith(
      templates: <TeamTemplate>[...current.templates, clone],
    );
    _persistBondTemplateState(key, next);
    _activeBondTemplateIdByAccount[key] = newId;
    _recomputeBondOverview();
    notifyListeners();
    return newId;
  }

  /// Persists an explicit per-quest template whitelist. A missing map key is
  /// the legacy/unconfigured state ("all approved templates that apply to the
  /// quest"); an explicit empty list means no template is permitted.
  void setQuestApprovedTemplates(DecimalId questId, Set<String> templateIds) {
    final key = _activeAccountKey;
    if (key == null) {
      return;
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final nextMap = <DecimalId, List<String>>{
      for (final entry in current.approvedTemplatesByQuestId.entries)
        entry.key: List<String>.from(entry.value),
    };
    final sorted = templateIds.where((id) => id.trim().isNotEmpty).toList()
      ..sort();
    nextMap[questId] = sorted;
    _persistEventScopeState(
      key,
      current.copyWith(approvedTemplatesByQuestId: nextMap),
    );
    _recomputeEventDrops();
    notifyListeners();
  }

  /// Toggles membership in `policy.requiredServants` WITHOUT silently removing
  /// from `excludedServants` so conflicts surface explicitly.
  void toggleBondServantRequired(DecimalId svtId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    final nextReq = Set<DecimalId>.from(current.policy.requiredServants);
    if (!nextReq.add(svtId)) {
      nextReq.remove(svtId);
    }
    _persistBondTemplateState(
      key,
      current.copyWith(
        policy: current.policy.copyWith(requiredServants: nextReq),
      ),
    );
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Toggles membership in `policy.preferredServants`.
  void toggleBondServantPreferred(DecimalId svtId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    final nextPref = Set<DecimalId>.from(current.policy.preferredServants);
    if (!nextPref.add(svtId)) {
      nextPref.remove(svtId);
    }
    _persistBondTemplateState(
      key,
      current.copyWith(
        policy: current.policy.copyWith(preferredServants: nextPref),
      ),
    );
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Toggles membership in `policy.excludedServants` WITHOUT silently removing
  /// from `requiredServants` or locked slots so conflicts surface explicitly.
  void toggleBondServantExcluded(DecimalId svtId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    final nextExcl = Set<DecimalId>.from(current.policy.excludedServants);
    if (!nextExcl.add(svtId)) {
      nextExcl.remove(svtId);
    }
    _persistBondTemplateState(
      key,
      current.copyWith(
        policy: current.policy.copyWith(excludedServants: nextExcl),
      ),
    );
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Updates explicit switch-loss tolerance (`0.0` .. `1.0`) in Layer 3.
  void updateBondSwitchLossTolerance(double tolerance) {
    final key = _activeAccountKey;
    if (key == null || tolerance < 0.0 || tolerance > 1.0) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    _persistBondTemplateState(
      key,
      current.copyWith(
        policy: current.policy.copyWith(switchLossTolerance: tolerance),
      ),
    );
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Toggles whether a catalog CE is tagged as a 0-bond event-drop bonus CE.
  void toggleBondEventDropCe(DecimalId ceId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    final nextSet = Set<DecimalId>.from(current.eventDropCeIds);
    if (!nextSet.add(ceId)) {
      nextSet.remove(ceId);
    }
    _persistBondTemplateState(key, current.copyWith(eventDropCeIds: nextSet));
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Updates preview quest parameters (`baseBond`, `apCost`) in Layer 3.
  void updateBondPreviewQuest({int? baseBond, int? apCost}) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    _persistBondTemplateState(
      key,
      current.copyWith(
        previewBaseBond: baseBond ?? current.previewBaseBond,
        previewApCost: apCost ?? current.previewApCost,
      ),
    );
    _recomputeBondOverview();
    notifyListeners();
  }

  /// Resets the active account's Layer-3 template & policy back to defaults.
  void resetBondTemplateState() {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBondTemplateStateLoaded(key);
    final current = _bondTemplateStates[key] ?? BondTemplateState();
    _persistBondTemplateState(
      key,
      BondTemplateState(revision: current.revision),
    );
    _activeBondTemplateIdByAccount.remove(key);
    _recomputeBondOverview();
    notifyListeners();
  }

  void clearMaterialError() {
    if (_materialError == null) {
      return;
    }
    _materialError = null;
    notifyListeners();
  }

  void _ensureMaterialStateLoaded(AccountKey key) {
    if (_materialStatesLoaded.contains(key)) {
      return;
    }
    _materialStatesLoaded.add(key);
    final store = _accountStore;
    if (store == null || _startupError != null) {
      _materialStates.putIfAbsent(key, MaterialDevelopmentState.new);
      return;
    }
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: MaterialDevelopmentState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      _materialStates[key] = MaterialDevelopmentState.fromInputsJson(
        latest.inputsJson,
        revision: latest.revision,
      );
    } else {
      _materialStates.putIfAbsent(key, MaterialDevelopmentState.new);
    }
  }

  void _persistMaterialState(
    AccountKey key,
    MaterialDevelopmentState nextState,
  ) {
    final nextRev = nextState.revision + 1;
    final persisted = nextState.copyWith(revision: nextRev);
    _materialStates[key] = persisted;
    _materialStatesLoaded.add(key);

    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: MaterialDevelopmentState.planId,
          revision: nextRev,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: MaterialDevelopmentState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: persisted.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  Map<DecimalId, DataPresence<int>> _buildCurrentStockMap() {
    final stock = <DecimalId, DataPresence<int>>{
      for (final item in _activeRosterDataset.items) item.itemId: item.quantity,
    };
    final snap = _activeAccountSnapshot;
    if (snap != null && !snap.qp.isMissing) {
      stock[MaterialItemIds.qp] = snap.qp;
    }
    return stock;
  }

  void _recomputeMaterialViews() {
    final key = _activeAccountKey;
    if (key == null) {
      _activeUpgradeCostBreakdown = UpgradeCostBreakdown.empty();
      _activeDemandProjections = const [];
      return;
    }
    _ensureMaterialStateLoaded(key);
    final state = _materialStates[key] ?? MaterialDevelopmentState();
    final catalog = activeRosterCatalog;
    final region = activeRosterRegion;

    if (catalog == null) {
      final activeTargets = [
        for (final t in state.servantTargets)
          if (t.enabled) t,
      ];
      if (activeTargets.isEmpty) {
        _activeUpgradeCostBreakdown = UpgradeCostBreakdown.empty();
      } else {
        _activeUpgradeCostBreakdown = UpgradeCostBreakdown(
          generalMaterials: const {},
          servantCoins: const {},
          qp: const DataPresence<int>.missing(reason: 'catalog_not_loaded'),
          knownQp: 0,
          provenance: const [],
          missingCosts: [
            for (final t in activeTargets)
              MissingCostEntry(
                sourceKind: UpgradeSourceKind.ascension,
                entityId: t.svtId,
                targetId: t.targetId,
                stageKey: 'catalog_missing:${t.svtId.value}',
                reason: 'catalog_not_loaded',
              ),
          ],
        );
      }
    } else {
      try {
        _activeUpgradeCostBreakdown = UpgradeCostCalculator.aggregateAll(
          catalog: catalog,
          region: region,
          servantTargets: state.servantTargets,
          classBoardTargets: state.classBoardTargets,
        );
      } on ShebaError catch (error) {
        _materialError = error;
      }
    }

    _activeDemandProjections = InventoryReconciler.reconcileAll(
      lines: state.demandLines,
      currentStockByItemId: _buildCurrentStockMap(),
      currentSnapshotId: _activeAccountSnapshot?.snapshotId,
    );
    _recomputeEventDrops();
  }

  void clearEventScopeError() {
    if (_eventScopeError == null) {
      return;
    }
    _eventScopeError = null;
    notifyListeners();
  }

  void _ensureEventScopeStateLoaded(AccountKey key) {
    if (_eventScopeStatesLoaded.contains(key)) {
      return;
    }
    _eventScopeStatesLoaded.add(key);
    final store = _accountStore;
    if (store == null || _startupError != null) {
      _eventScopeStates.putIfAbsent(key, EventScopeState.new);
      return;
    }
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: EventScopeState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      _eventScopeStates[key] = EventScopeState.fromInputsJson(
        latest.inputsJson,
        revision: latest.revision,
      );
    } else {
      _eventScopeStates.putIfAbsent(key, EventScopeState.new);
    }
  }

  void _persistEventScopeState(AccountKey key, EventScopeState nextState) {
    final nextRev = nextState.revision + 1;
    final persisted = nextState.copyWith(revision: nextRev);
    _eventScopeStates[key] = persisted;
    _eventScopeStatesLoaded.add(key);

    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: EventScopeState.planId,
          revision: nextRev,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: EventScopeState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: persisted.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  void _recomputeEventDrops({bool scheduleEvaluation = true}) {
    final region = activeRosterRegion;
    final catalog = activeRosterCatalog;
    final key = _activeAccountKey;
    if (key != null) {
      _ensureEventScopeStateLoaded(key);
    }
    if (catalog == null) {
      _activeEventDropResolution = EventDropResolution.empty(region: region);
      _eventDropAccountKey = key;
      _eventDropNextBoundaryUtc = RegionCalendar.nextDailyLoginRolloverAfter(
        region,
        _effectiveEventEvaluationTimeUtc,
      );
      if (key != null) {
        _markAutoPlannerDirty(key, scheduleEvaluation: scheduleEvaluation);
      }
      _scheduleTimeBoundaryCheck();
      return;
    }
    final scopeState = key == null
        ? EventScopeState()
        : (_eventScopeStates[key] ?? EventScopeState());
    final selectedIds = key == null
        ? scopeState.selectedEventIds
        : _selectedEventIdsForActiveDraft(key, scopeState);
    final resolved = _resolveEventDropResolution(
      catalog: catalog,
      region: region,
      selectedEventIds: selectedIds,
      scope: scopeState,
    );
    _activeEventDropResolution = resolved;
    _eventDropAccountKey = key;
    _eventDropNextBoundaryUtc = _nextEventBoundaryAfter(
      _effectiveEventEvaluationTimeUtc,
      resolved,
    );
    if (key != null) {
      _markAutoPlannerDirty(key, scheduleEvaluation: scheduleEvaluation);
    }
    _scheduleTimeBoundaryCheck();
  }

  DateTime? _nextEventBoundaryAfter(
    DateTime fromUtc,
    EventDropResolution resolution,
  ) {
    DateTime? next;
    void consider(DateTime? candidate) {
      if (candidate == null) return;
      final utc = candidate.toUtc();
      if (!utc.isAfter(fromUtc)) return;
      if (next == null || utc.isBefore(next!)) {
        next = utc;
      }
    }

    consider(
      RegionCalendar.nextDailyLoginRolloverAfter(activeRosterRegion, fromUtc),
    );
    for (final view in resolution.eventViews) {
      final window = view.window;
      if (window != null) {
        consider(window.farmingStartUtc);
        consider(window.farmingEndUtc);
        consider(window.shopCloseUtc);
      }
      for (final quest in view.quests) {
        consider(quest.quest.openedAtUtc);
        consider(quest.quest.closedAtUtc);
      }
    }
    return next;
  }

  void _cancelTimeBoundaryTimer() {
    _timeBoundaryTimer?.cancel();
    _timeBoundaryTimer = null;
  }

  void _scheduleTimeBoundaryCheck() {
    _cancelTimeBoundaryTimer();
    if (_disposed ||
        !_timeBoundaryWatchAttached ||
        !_appForeground ||
        _eventEvaluationTimeUtc != null) {
      return;
    }
    final key = _activeAccountKey;
    if (key == null || _eventDropAccountKey != key) {
      return;
    }
    final now = _clockNowUtc;
    var next = _eventDropNextBoundaryUtc;
    if (next != null && !next.isAfter(now)) {
      next = RegionCalendar.nextDailyLoginRolloverAfter(
        activeRosterRegion,
        now,
      );
    }
    final tab = activeTab;
    if (tab != null && tab.key.accountKey == key && tab.planDraft != null) {
      final validUntil = _draftAssemblyValidUntilByPlanId[tab.key.instanceUuid];
      if (validUntil != null &&
          validUntil.isAfter(now) &&
          (next == null || validUntil.isBefore(next))) {
        next = validUntil;
      }
    }
    next ??= RegionCalendar.nextDailyLoginRolloverAfter(
      activeRosterRegion,
      now,
    );
    if (!next.isAfter(now)) {
      return;
    }
    _timeBoundaryTimer = Timer(next.difference(now), () {
      _timeBoundaryTimer = null;
      if (_disposed) return;
      final changed = _syncTimeBoundaryState();
      if (changed) {
        notifyListeners();
      } else {
        _scheduleTimeBoundaryCheck();
      }
    });
  }

  bool _syncTimeBoundaryState() {
    if (_disposed) return false;
    if (_eventEvaluationTimeUtc != null) {
      _cancelTimeBoundaryTimer();
      return false;
    }
    final now = _clockNowUtc;
    final key = _activeAccountKey;
    var expired = key != null && _eventDropAccountKey != key;
    final eventBoundary = _eventDropNextBoundaryUtc;
    if (eventBoundary != null && !now.isBefore(eventBoundary)) {
      expired = true;
    }
    final tab = activeTab;
    if (key != null &&
        tab != null &&
        tab.key.accountKey == key &&
        tab.planDraft != null) {
      final anchor = _draftAssemblyAnchorByPlanId[tab.key.instanceUuid];
      final validUntil = _draftAssemblyValidUntilByPlanId[tab.key.instanceUuid];
      if (anchor != null && !_isPlanningTimeValid(anchor, validUntil, now)) {
        expired = true;
      }
    }
    if (expired) {
      _recomputeEventDrops();
      return true;
    }
    _scheduleTimeBoundaryCheck();
    return false;
  }

  /// Binds the live time-boundary watch to the mounted desktop shell.
  void attachTimeBoundaryWatch() {
    if (_disposed) return;
    _timeBoundaryWatchAttached = true;
    _appForeground = true;
    _scheduleTimeBoundaryCheck();
  }

  /// Cancels live time-boundary work when the shell is destroyed.
  void detachTimeBoundaryWatch() {
    _timeBoundaryWatchAttached = false;
    _cancelTimeBoundaryTimer();
  }

  /// Revalidates activity/planning boundaries when the app returns foreground.
  void handleAppResumed() {
    if (_disposed) return;
    _appForeground = true;
    final changed = _syncTimeBoundaryState();
    if (changed) {
      notifyListeners();
    }
  }

  /// Stops foreground timers while the app is hidden/paused.
  void handleAppPaused() {
    _appForeground = false;
    _cancelTimeBoundaryTimer();
  }

  /// Sets an optional UTC evaluation instant used to distinguish active farming
  /// windows from post-event exchange-only shop windows.
  void setEventEvaluationTimeUtc(DateTime? instantUtc) {
    final next = instantUtc?.toUtc();
    if (_eventEvaluationTimeUtc == next) {
      return;
    }
    _eventEvaluationTimeUtc = next;
    _recomputeEventDrops();
    notifyListeners();
  }

  /// Test/embedding seam for the advancing production clock. This is a clock
  /// source, not an explicit planning instant; passing null restores local UTC.
  void setEvaluationClock(DateTime Function()? clock) {
    _evaluationClock = clock;
    _adoptedPlanTabs.clear();
    _adoptedStepsByTab.clear();
    _recomputeEventDrops();
    notifyListeners();
  }

  /// Explicitly toggles whether [eventId] is included in the active account's
  /// event scope. Events lacking valid Chaldea drop stats cannot be selected.
  bool setDraftEventSelected(String rawEventId, bool selected) {
    final parsed = _eventIdOrNull(rawEventId);
    if (parsed != null) {
      return setEventSelected(parsed, selected);
    }
    final tab = activeTab;
    final draft = tab?.planDraft;
    if (tab == null || draft == null) {
      return false;
    }
    var found = false;
    final events = <PlanEventToggle>[
      for (final event in draft.events)
        if (event.eventId == rawEventId)
          () {
            found = true;
            return event.copyWith(selected: selected);
          }()
        else
          event,
    ];
    if (!found) {
      return false;
    }
    unawaited(updateActivePlanDraft((c) => c.copyWith(events: events)));
    return true;
  }

  bool setEventSelected(DecimalId eventId, bool selected) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final active = activeTab;
    final activeDraft = active?.planDraft;
    final baseIds = activeDraft != null && activeDraft.events.isNotEmpty
        ? _draftSelectedEventIds(activeDraft.events)
        : current.selectedEventIds;
    final proposedIds = Set<DecimalId>.of(baseIds);
    if (selected) {
      proposedIds.add(eventId);
      final catalog = activeRosterCatalog;
      EventCatalogView? matchingView;
      if (catalog != null) {
        final probe = _resolveEventDropResolution(
          catalog: catalog,
          region: activeRosterRegion,
          selectedEventIds: proposedIds,
          scope: current,
        );
        for (final view in probe.eventViews) {
          if (view.event.eventId == eventId) {
            matchingView = view;
            break;
          }
        }
      }
      if (matchingView == null || !matchingView.canSelectForSolver) {
        _eventScopeError = const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '该活动缺少有效 Chaldea 掉落统计，无法纳入规划候选。',
          causeCode: 'event_drops.event_without_stats',
        );
        notifyListeners();
        return false;
      }
    } else {
      proposedIds.remove(eventId);
    }
    _eventScopeError = null;
    _persistEventScopeState(
      key,
      current.copyWith(selectedEventIds: proposedIds),
    );

    if (activeDraft != null && active != null) {
      final bucket = _buckets[key];
      final idx = bucket?.tabs.indexWhere((t) => t.key == active.key) ?? -1;
      if (bucket != null && idx >= 0) {
        final view = _activeEventDropResolution.eventViews
            .where((v) => v.event.eventId == eventId)
            .firstOrNull;
        final events = <PlanEventToggle>[];
        var found = false;
        for (final event in activeDraft.events) {
          if (event.eventId == eventId.value) {
            found = true;
            events.add(event.copyWith(selected: selected));
          } else {
            events.add(event);
          }
        }
        if (!found) {
          events.add(
            PlanEventToggle(
              eventId: eventId.value,
              name: view?.event.name ?? eventId.value,
              selected: selected,
              hasStats: view?.hasAnyValidStats ?? true,
            ),
          );
        }
        final nextDraft = _withResolvedLockEvidence(
          activeDraft.copyWith(events: events),
          _draftProblemsByPlanId[active.key.instanceUuid],
        );
        if (nextDraft != activeDraft) {
          final currentTab = bucket.tabs[idx];
          bucket.tabs[idx] = currentTab.copyWith(
            planDraft: nextDraft,
            isDirty: true,
            clearSaveError: true,
            pendingCloseAfterSave: false,
          );
          _adoptedPlanTabs.remove(currentTab.key);
          _adoptedStepsByTab.remove(currentTab.key);
        }
      }
    }
    _recomputeEventDrops();
    notifyListeners();
    return true;
  }

  /// Sets or replaces a CE drop bonus for `(eventId, bonus.itemId, bonus.mode)`
  /// and persists it in Layer 3.
  bool upsertEventDropBonus({
    required DecimalId eventId,
    required ItemDropBonus bonus,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final nextMap = <DecimalId, List<ItemDropBonus>>{
      for (final e in current.bonusesByEventId.entries)
        e.key: List<ItemDropBonus>.of(e.value),
    };
    final list = nextMap.putIfAbsent(eventId, () => []);
    list.removeWhere((b) => b.itemId == bonus.itemId && b.mode == bonus.mode);
    if (bonus.amount > 0) {
      list.add(bonus);
    }
    if (list.isEmpty) {
      nextMap.remove(eventId);
    }
    _eventScopeError = null;
    _persistEventScopeState(key, current.copyWith(bonusesByEventId: nextMap));
    _recomputeEventDrops();
    notifyListeners();
    return true;
  }

  void removeEventDropBonus({
    required DecimalId eventId,
    required DecimalId itemId,
    required DropBonusMode mode,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return;
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final nextMap = <DecimalId, List<ItemDropBonus>>{
      for (final e in current.bonusesByEventId.entries)
        e.key: List<ItemDropBonus>.of(e.value),
    };
    final list = nextMap[eventId];
    if (list == null) {
      return;
    }
    list.removeWhere((b) => b.itemId == itemId && b.mode == mode);
    if (list.isEmpty) {
      nextMap.remove(eventId);
    }
    _eventScopeError = null;
    _persistEventScopeState(key, current.copyWith(bonusesByEventId: nextMap));
    _recomputeEventDrops();
    notifyListeners();
  }

  /// Applies a reversible personal drop override strictly to an existing
  /// Chaldea-recorded quest in the active catalog.
  bool applyDropStatOverride({
    required DecimalId questId,
    required DecimalId itemId,
    required int editedTotalItems,
    required int editedRuns,
    int? phase,
    String? enemyVersion,
    DataPresence<int>? editedTotalGroups,
  }) {
    final key = _activeAccountKey;
    final catalog = activeRosterCatalog;
    if (key == null || catalog == null || _startupError != null) {
      return false;
    }
    _ensureEventScopeStateLoaded(key);
    try {
      final override = EventDropEngine.createOverride(
        catalog: catalog,
        questId: questId,
        itemId: itemId,
        editedTotalItems: editedTotalItems,
        editedRuns: editedRuns,
        phase: phase,
        enemyVersion: enemyVersion,
        editedTotalGroups: editedTotalGroups,
      );
      final current = _eventScopeStates[key] ?? EventScopeState();
      final nextOverrides = <DecimalId, List<DropStatOverride>>{
        for (final e in current.overridesByQuestId.entries)
          e.key: List<DropStatOverride>.of(e.value),
      };
      final list = nextOverrides.putIfAbsent(questId, () => []);
      list.removeWhere(
        (o) =>
            o.itemId == itemId &&
            (phase == null && enemyVersion == null
                ? true
                : o.phase == phase && o.enemyVersion == enemyVersion),
      );
      list.add(override);
      _eventScopeError = null;
      _persistEventScopeState(
        key,
        current.copyWith(overridesByQuestId: nextOverrides),
      );
      _recomputeEventDrops();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _eventScopeError = error;
      notifyListeners();
      return false;
    }
  }

  /// Reverts a personal drop override for `(questId, itemId)` back to the exact
  /// unmodified Chaldea statistic.
  void revertDropStatOverride({
    required DecimalId questId,
    required DecimalId itemId,
    int? phase,
    String? enemyVersion,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return;
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final nextOverrides = <DecimalId, List<DropStatOverride>>{
      for (final e in current.overridesByQuestId.entries)
        e.key: List<DropStatOverride>.of(e.value),
    };
    final list = nextOverrides[questId];
    if (list == null) {
      return;
    }
    list.removeWhere(
      (o) =>
          o.itemId == itemId &&
          (phase == null && enemyVersion == null
              ? true
              : o.phase == phase && o.enemyVersion == enemyVersion),
    );
    if (list.isEmpty) {
      nextOverrides.remove(questId);
    }
    _eventScopeError = null;
    _persistEventScopeState(
      key,
      current.copyWith(overridesByQuestId: nextOverrides),
    );
    _recomputeEventDrops();
    notifyListeners();
  }

  /// Computes an offline, replayable P2.04 event reward, mutually exclusive
  /// shop branch, lottery box, and AP/apple cashflow preview for [eventId]
  /// strictly under the active account and region.
  EventRewardPreview? buildEventRewardPreview(
    DecimalId eventId, {
    Map<DecimalId, int>? stockOverrideByItemId,
    Set<String>? extraClaimedRewardIds,
  }) {
    final catalog = activeRosterCatalog;
    if (catalog == null) {
      return null;
    }
    final event = catalog.findEvent(eventId);
    if (event == null) {
      return null;
    }
    final region = activeRosterRegion;
    final scopeState = activeEventScopeState;
    final config = scopeState.rewardConfigFor(eventId);

    final stockMap = <DecimalId, DataPresence<int>>{..._buildCurrentStockMap()};
    if (stockOverrideByItemId != null) {
      for (final entry in stockOverrideByItemId.entries) {
        stockMap[entry.key] = DataPresence<int>.present(entry.value);
      }
    }
    final mergedCurrencies = <DecimalId, int>{};
    var hasSnapshotCurrencyBaseline = false;

    final referencedCurrencies = <DecimalId>{
      for (final s in event.shopEntries) s.currencyItemId,
      for (final l in event.lotteries) l.currencyItemId,
    };
    for (final currencyId in referencedCurrencies) {
      final snapVal = stockMap[currencyId]?.valueOrNull;
      if (snapVal != null) {
        mergedCurrencies[currencyId] = snapVal;
        hasSnapshotCurrencyBaseline = true;
      }
    }
    for (final entry in config.startingCurrencyBalances.entries) {
      mergedCurrencies[entry.key] = entry.value;
    }
    if (stockOverrideByItemId != null) {
      for (final currencyId in referencedCurrencies) {
        final override = stockOverrideByItemId[currencyId];
        if (override != null) {
          mergedCurrencies[currencyId] = override;
        }
      }
    }

    final mergedPoints = <DecimalId, int>{};
    for (final milestone in event.pointMilestones) {
      final snapVal = stockMap[milestone.pointItemId]?.valueOrNull;
      if (snapVal != null) {
        mergedPoints[milestone.pointItemId] = snapVal;
        hasSnapshotCurrencyBaseline = true;
      }
    }
    for (final entry in config.startingPointTotals.entries) {
      mergedPoints[entry.key] = entry.value;
    }
    if (stockOverrideByItemId != null) {
      for (final milestone in event.pointMilestones) {
        final override = stockOverrideByItemId[milestone.pointItemId];
        if (override != null) {
          mergedPoints[milestone.pointItemId] = override;
        }
      }
    }

    final lotteryStates = <DecimalId, LotteryProgressState>{};
    for (final lottery in event.lotteries) {
      final boxIndex = math.max<int>(
        1,
        config.startingLotteryBoxIndexById[lottery.lotteryId] ?? 1,
      );
      final rawRem =
          config.startingLotteryRemainingDrawsById[lottery.lotteryId];
      final remDraws = rawRem == null
          ? lottery.drawsPerBox
          : rawRem.clamp(0, lottery.drawsPerBox);
      lotteryStates[lottery.lotteryId] = LotteryProgressState(
        lotteryId: lottery.lotteryId,
        currentBoxIndex: boxIndex,
        remainingDrawsInCurrentBox: remDraws,
      );
    }

    final baselineState = EventRewardEngine.initialState(
      region: region,
      event: event,
      currencyBalances: mergedCurrencies,
      shopPurchasedCounts: config.startingShopPurchasedCounts,
      pointTotals: mergedPoints,
      lotteryStates: lotteryStates,
      completedMissionIds: config.completedMissionIds,
      preClaimedRewardIds: extraClaimedRewardIds ?? const <String>{},
      baseSnapshotId: _activeAccountSnapshot?.snapshotId,
    );

    final matchingView = _activeEventDropResolution.eventViews
        .cast<EventCatalogView?>()
        .firstWhere(
          (v) => v != null && v.event.eventId == eventId,
          orElse: () => null,
        );
    final eligibleProfiles =
        matchingView?.eligibleProfiles ?? const <QuestProfile>[];
    QuestProfile? selectedQuest;
    if (eligibleProfiles.isNotEmpty) {
      selectedQuest = eligibleProfiles.cast<QuestProfile?>().firstWhere(
        (q) => q != null && q.questId == config.previewQuestId,
        orElse: () => eligibleProfiles.first,
      );
    }

    final steps = <CashflowStepPlan>[
      if (selectedQuest != null && config.previewRuns > 0)
        CashflowStepPlan(
          questProfile: selectedQuest,
          requestedRuns: config.previewRuns,
          claimPoints: true,
          openLotteries: true,
          allowAppleRefill: true,
        ),
    ];

    final cashflowResult = EventRewardEngine.simulateCashflow(
      EventCashflowInput(
        initialState: baselineState,
        event: event,
        startingNaturalAp: config.previewStartingNaturalAp,
        startingSpendableApples: config.previewSpendableApples,
        steps: steps,
      ),
    );

    final enabledShopIds = <DecimalId>{
      for (final entry in event.shopEntries)
        if (!config.disabledShopIds.contains(entry.shopId)) entry.shopId,
    };
    final shopBranches = EventRewardEngine.enumerateShopBranches(
      state: cashflowResult.finalState,
      event: event,
      enabledShopIds: enabledShopIds,
    );
    final activeBranchIndexes = <DecimalId, int>{};
    for (final entry in shopBranches.entries) {
      final rawIdx = config.selectedShopBranchIndexByCurrency[entry.key] ?? 0;
      activeBranchIndexes[entry.key] = entry.value.isEmpty
          ? 0
          : rawIdx.clamp(0, entry.value.length - 1);
    }

    return EventRewardPreview(
      event: event,
      region: region,
      config: config,
      baselineState: baselineState,
      cashflowResult: cashflowResult,
      shopBranchesByCurrency: shopBranches,
      activeShopBranchIndexByCurrency: activeBranchIndexes,
      hasSnapshotCurrencyBaseline: hasSnapshotCurrencyBaseline,
      selectedQuestProfile: selectedQuest,
    );
  }

  /// Persists updated P2.04 event reward / cashflow configuration for [eventId]
  /// in Layer-3 `account_plan_revisions`.
  bool updateEventRewardConfig({
    required DecimalId eventId,
    required EventRewardScopeConfig config,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    if (config.previewRuns < 0 || config.previewStartingNaturalAp < 0) {
      _eventScopeError = const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '模拟场次与初始可用 AP 必须为非负整数。',
        causeCode: 'event_rewards.invalid_preview_params',
      );
      notifyListeners();
      return false;
    }
    for (final boxIdx in config.startingLotteryBoxIndexById.values) {
      if (boxIdx < 1) {
        _eventScopeError = const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '抽箱起始箱数必须 >= 1。',
          causeCode: 'event_rewards.invalid_box_index',
        );
        notifyListeners();
        return false;
      }
    }
    _ensureEventScopeStateLoaded(key);
    final current = _eventScopeStates[key] ?? EventScopeState();
    final nextMap = Map<DecimalId, EventRewardScopeConfig>.of(
      current.rewardConfigsByEventId,
    );
    nextMap[eventId] = config;
    _eventScopeError = null;
    _persistEventScopeState(
      key,
      current.copyWith(rewardConfigsByEventId: nextMap),
    );
    notifyListeners();
    return true;
  }

  /// Selects one mutually exclusive shop redemption branch for
  /// `(eventId, currencyItemId)` and persists it in Layer 3.
  bool selectEventShopBranch({
    required DecimalId eventId,
    required DecimalId currencyItemId,
    required int branchIndex,
  }) {
    if (branchIndex < 0) {
      return false;
    }
    final currentConfig = activeEventScopeState.rewardConfigFor(eventId);
    final nextBranches = Map<DecimalId, int>.of(
      currentConfig.selectedShopBranchIndexByCurrency,
    )..[currencyItemId] = branchIndex;
    return updateEventRewardConfig(
      eventId: eventId,
      config: currentConfig.copyWith(
        selectedShopBranchIndexByCurrency: nextBranches,
      ),
    );
  }

  /// Updates confirmed starting lottery box index (1-based) and optional
  /// remaining draws for `(eventId, lotteryId)` in Layer 3.
  bool setEventLotteryStart({
    required DecimalId eventId,
    required DecimalId lotteryId,
    required int boxIndex,
    int? remainingDraws,
  }) {
    if (boxIndex < 1 || (remainingDraws != null && remainingDraws < 0)) {
      _eventScopeError = const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '起始箱数必须 >= 1 且剩余抽数不能为负。',
        causeCode: 'event_rewards.invalid_lottery_start',
      );
      notifyListeners();
      return false;
    }
    final currentConfig = activeEventScopeState.rewardConfigFor(eventId);
    final nextBoxes = Map<DecimalId, int>.of(
      currentConfig.startingLotteryBoxIndexById,
    )..[lotteryId] = boxIndex;
    final nextRem = Map<DecimalId, int>.of(
      currentConfig.startingLotteryRemainingDrawsById,
    );
    if (remainingDraws == null) {
      nextRem.remove(lotteryId);
    } else {
      nextRem[lotteryId] = remainingDraws;
    }
    return updateEventRewardConfig(
      eventId: eventId,
      config: currentConfig.copyWith(
        startingLotteryBoxIndexById: nextBoxes,
        startingLotteryRemainingDrawsById: nextRem,
      ),
    );
  }

  /// Updates simulated runs, starting natural AP, spendable apples, or
  /// confirmed baseline balances for [eventId] in Layer 3.
  bool setEventCashflowParams({
    required DecimalId eventId,
    int? previewRuns,
    int? startingNaturalAp,
    Map<AppleKind, int>? spendableApples,
    Map<DecimalId, int>? startingCurrencyBalances,
    Map<DecimalId, int>? startingPointTotals,
  }) {
    final currentConfig = activeEventScopeState.rewardConfigFor(eventId);
    return updateEventRewardConfig(
      eventId: eventId,
      config: currentConfig.copyWith(
        previewRuns: previewRuns,
        previewStartingNaturalAp: startingNaturalAp,
        previewSpendableApples: spendableApples,
        startingCurrencyBalances: startingCurrencyBalances,
        startingPointTotals: startingPointTotals,
      ),
    );
  }

  /// Creates or updates a Layer-3 [ServantDevelopmentTarget] for the active
  /// account after validating `target >= current`.
  bool upsertServantDevelopmentTarget(ServantDevelopmentTarget target) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureMaterialStateLoaded(key);
    try {
      final catalog = activeRosterCatalog;
      if (catalog != null) {
        UpgradeCostCalculator.calculateServant(
          catalog: catalog,
          region: activeRosterRegion,
          target: target,
        );
      } else {
        // Still enforce target >= cur validation even before catalog loads.
        final emptyCat = DataCatalog(
          metadata: DataCatalogMetadata(
            catalogId: 'validation_only',
            region: activeRosterRegion,
            dataVersion: 'unlinked',
            schemaVersion: 1,
            source: 'local',
            fetchedAtUtc: DateTime.utc(2026),
            digest: 'none',
            status: CatalogVersionStatus.active,
            byteSize: 0,
            fileDigests: const <String, String>{},
          ),
          servantsById: const {},
          itemsById: const {},
          eventsById: const {},
          questsById: const {},
          eventFreeDropsByQuestId: const {},
        );
        UpgradeCostCalculator.calculateServant(
          catalog: emptyCat,
          region: activeRosterRegion,
          target: target,
        );
      }
      final current = _materialStates[key] ?? MaterialDevelopmentState();
      final updated = List<ServantDevelopmentTarget>.of(current.servantTargets);
      final idx = updated.indexWhere((t) => t.targetId == target.targetId);
      if (idx >= 0) {
        updated[idx] = target;
      } else {
        updated.add(target);
      }
      _materialError = null;
      _persistMaterialState(key, current.copyWith(servantTargets: updated));
      _recomputeMaterialViews();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _materialError = error;
      notifyListeners();
      return false;
    }
  }

  /// Creates a Layer-3 servant development target from a selected Roster Dex
  /// entry/instance, persists it, and navigates to `养成` (`ShellRoute.development`).
  bool createDevelopmentTargetFromRoster(
    RosterServantEntry entry, {
    RosterOwnedCardInput? instance,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    final curAsc = (instance?.ascension ?? 0).clamp(0, 4);
    final rawSkills = instance?.skillLevels ?? const [1, 1, 1];
    final curSkills = [
      for (var i = 0; i < 3; i++)
        (i < rawSkills.length && rawSkills[i] > 0 ? rawSkills[i] : 1).clamp(
          1,
          10,
        ),
    ];
    final rawAppends = instance?.appendLevels ?? const <int>[];
    final curAppends = [
      for (var i = 0; i < 5; i++)
        (i < rawAppends.length ? rawAppends[i] : 0).clamp(0, 10),
    ];
    final curGrail = (instance?.grailExceedCount ?? 0).clamp(0, 20);
    final isSecondaryCopy =
        instance != null &&
        entry.allInstances.length > 1 &&
        entry.allInstances.first.instanceId != instance.instanceId;

    final curState = ServantUpgradeState(
      ascension: curAsc,
      activeSkills: curSkills,
      appendSkills: curAppends,
      grailCount: curGrail,
      isDuplicateInstance: isSecondaryCopy,
    );
    // Default upward target: raise ascension to 4 (or keep 4) and advance
    // skills by +1 (or keep 10) so the user lands on a valid, editable target.
    final goalAsc = math.max<int>(curAsc, 4);
    final goalSkills = [for (final lv in curSkills) lv < 10 ? lv + 1 : 10];
    final targetId = instance == null
        ? 'svt_${entry.svtId.value}'
        : 'svt_${entry.svtId.value}_inst_${instance.instanceId.value}';
    final label = instance == null
        ? entry.displayName
        : '${entry.displayName} (实例 #${instance.instanceId.value})';

    final ok = upsertServantDevelopmentTarget(
      ServantDevelopmentTarget(
        targetId: targetId,
        svtId: entry.svtId,
        instanceId: instance?.instanceId,
        current: curState,
        target: curState.copyWith(ascension: goalAsc, activeSkills: goalSkills),
        label: label,
      ),
    );
    if (ok) {
      _route = ShellRoute.development;
      notifyListeners();
    }
    return ok;
  }

  void setServantTargetEnabled(String targetId, bool enabled) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return;
    }
    _ensureMaterialStateLoaded(key);
    final current = _materialStates[key] ?? MaterialDevelopmentState();
    final updated = [
      for (final t in current.servantTargets)
        t.targetId == targetId ? t.copyWith(enabled: enabled) : t,
    ];
    _materialError = null;
    _persistMaterialState(key, current.copyWith(servantTargets: updated));
    _recomputeMaterialViews();
    notifyListeners();
  }

  void removeServantTarget(String targetId) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return;
    }
    _ensureMaterialStateLoaded(key);
    final current = _materialStates[key] ?? MaterialDevelopmentState();
    final updated = [
      for (final t in current.servantTargets)
        if (t.targetId != targetId) t,
    ];
    _materialError = null;
    _persistMaterialState(key, current.copyWith(servantTargets: updated));
    _recomputeMaterialViews();
    notifyListeners();
  }

  List<DemandPrefillDiff> previewDevelopmentPrefill({
    List<PreDeductedIncomeEntry> confirmedExternalIncomes = const [],
  }) {
    final state = activeMaterialState;
    return DemandBuilder.computePrefillDiff(
      breakdown: _activeUpgradeCostBreakdown,
      currentStockByItemId: _buildCurrentStockMap(),
      existingLines: state.demandLines,
      confirmedExternalIncomes: confirmedExternalIncomes,
    );
  }

  /// Applies development prefill (`sum across enabled targets -> subtract stock
  /// once`) into unified [DemandLine]s and persists a new Layer-3 revision.
  bool applyDevelopmentPrefill({
    List<PreDeductedIncomeEntry> confirmedExternalIncomes = const [],
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureMaterialStateLoaded(key);
    try {
      final current = _materialStates[key] ?? MaterialDevelopmentState();
      final prefilled = DemandBuilder.buildFromDevelopment(
        breakdown: _activeUpgradeCostBreakdown,
        currentStockByItemId: _buildCurrentStockMap(),
        snapshotId: _activeAccountSnapshot?.snapshotId,
        confirmedExternalIncomes: confirmedExternalIncomes,
        revision: current.revision + 1,
      );
      final prefilledIds = {for (final l in prefilled) l.itemId};
      // Keep manual lines that do not collide with explicitly re-prefilled items.
      final retainedManual = [
        for (final line in current.demandLines)
          if (line.source == DemandSource.manual &&
              !prefilledIds.contains(line.itemId))
            line,
      ];
      final merged = [...prefilled, ...retainedManual];
      _materialError = null;
      _persistMaterialState(key, current.copyWith(demandLines: merged));
      _recomputeMaterialViews();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _materialError = error;
      notifyListeners();
      return false;
    }
  }

  /// Adds or replaces a manual demand line (`requested = Q` literally, NEVER
  /// subtracting current stock!) anchored to the current snapshot baseline.
  bool upsertManualDemandLine({
    required DecimalId itemId,
    required int requested,
    int priority = 1,
    bool hard = false,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureMaterialStateLoaded(key);
    try {
      final current = _materialStates[key] ?? MaterialDevelopmentState();
      final stockMap = _buildCurrentStockMap();
      final stock = stockMap[itemId] ?? const DataPresence<int>.missing();
      final newLine = DemandBuilder.createManual(
        itemId: itemId,
        requested: requested,
        currentStock: stock,
        snapshotId: _activeAccountSnapshot?.snapshotId,
        priority: priority,
        hard: hard,
        revision: current.revision + 1,
      );
      final updated = [
        for (final line in current.demandLines)
          if (line.itemId != itemId) line,
        newLine,
      ];
      _materialError = null;
      _persistMaterialState(key, current.copyWith(demandLines: updated));
      _recomputeMaterialViews();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _materialError = error;
      notifyListeners();
      return false;
    }
  }

  /// Edits an existing demand line (e.g., prefill `40` -> `15`) creating a new
  /// revision anchored to current stock without resurrecting deleted lines.
  bool editDemandLine({
    required DecimalId itemId,
    required int requested,
    int? priority,
    bool? hard,
  }) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return false;
    }
    _ensureMaterialStateLoaded(key);
    try {
      final current = _materialStates[key] ?? MaterialDevelopmentState();
      final stockMap = _buildCurrentStockMap();
      final stock = stockMap[itemId] ?? const DataPresence<int>.missing();
      final updated = <DemandLine>[];
      var found = false;
      for (final line in current.demandLines) {
        if (line.itemId == itemId) {
          found = true;
          updated.add(
            requested == line.requested
                ? line.copyWith(
                    priority: priority ?? line.priority,
                    hard: hard ?? line.hard,
                    revision: line.revision + 1,
                  )
                : DemandBuilder.editRequested(
                    previous: line,
                    newRequested: requested,
                    currentStock: stock,
                    snapshotId: _activeAccountSnapshot?.snapshotId,
                    priority: priority,
                    hard: hard,
                  ),
          );
        } else {
          updated.add(line);
        }
      }
      if (!found) {
        return upsertManualDemandLine(
          itemId: itemId,
          requested: requested,
          priority: priority ?? 1,
          hard: hard ?? false,
        );
      }
      _materialError = null;
      _persistMaterialState(key, current.copyWith(demandLines: updated));
      _recomputeMaterialViews();
      notifyListeners();
      return true;
    } on ShebaError catch (error) {
      _materialError = error;
      notifyListeners();
      return false;
    }
  }

  void removeDemandLine(DecimalId itemId) {
    final key = _activeAccountKey;
    if (key == null || _startupError != null) {
      return;
    }
    _ensureMaterialStateLoaded(key);
    final current = _materialStates[key] ?? MaterialDevelopmentState();
    final updated = [
      for (final line in current.demandLines)
        if (line.itemId != itemId) line,
    ];
    _materialError = null;
    _persistMaterialState(key, current.copyWith(demandLines: updated));
    _recomputeMaterialViews();
    notifyListeners();
  }

  /// Creates an explicit plan draft tab for a selected servant instance from
  /// the Roster Dex, pre-populating catalog upgrade materials when present,
  /// and switches to the workspace only after the plan draft is created.
  WorkspaceTab? createPlanDraftFromServant(
    RosterServantEntry entry, {
    RosterOwnedCardInput? instance,
  }) {
    final account = activeAccount;
    if (account == null) {
      return null;
    }
    final catalog = activeRosterCatalog;
    final materialDemand = <DecimalId, int>{};
    final catSvt = entry.catalog;
    if (catSvt != null) {
      final currentAsc = instance?.ascension ?? 0;
      for (final stageEntry in catSvt.ascensionMaterials.entries) {
        if (stageEntry.key >= currentAsc) {
          for (final item in stageEntry.value.items.entries) {
            materialDemand[item.key] =
                (materialDemand[item.key] ?? 0) + item.value;
          }
        }
      }
      final currentSkills = instance?.skillLevels ?? const [1, 1, 1];
      for (var s = 0; s < 3; s++) {
        final curSkillLv = s < currentSkills.length && currentSkills[s] > 0
            ? currentSkills[s]
            : 1;
        for (final stageEntry in catSvt.skillMaterials.entries) {
          if (stageEntry.key >= curSkillLv) {
            for (final item in stageEntry.value.items.entries) {
              materialDemand[item.key] =
                  (materialDemand[item.key] ?? 0) + item.value;
            }
          }
        }
      }
    }

    final targets = <PlanTargetLine>[];
    var colorSlot = 0;
    for (final demandEntry in materialDemand.entries) {
      if (demandEntry.value <= 0) {
        continue;
      }
      final rosterItem = _activeRosterDataset.itemsById[demandEntry.key];
      final itemName =
          rosterItem?.displayName ??
          catalog?.findItem(demandEntry.key)?.name ??
          '道具 #${demandEntry.key.value}';
      targets.add(
        PlanTargetLine(
          itemId: demandEntry.key.value,
          name: itemName,
          stock: rosterItem?.quantity ?? const DataPresence<int>.missing(),
          requested: demandEntry.value,
          projectedGain: 0,
          colorSlot: colorSlot++,
        ),
      );
    }

    final serial = _allocateDraftSerial(account.accountKey);
    final instanceTag = instance == null ? '' : ' · Lv.${instance.level}';
    final tab = WorkspaceTab(
      key: WorkspaceTabKey(
        accountKey: account.accountKey,
        objectType: WorkspaceObjectType.planDraft,
        instanceUuid: 'plan-svt-${entry.svtId.value}-$serial',
        revisionOrDraftId: 'draft-$serial',
      ),
      title: '养成 · ${entry.displayName}$instanceTag',
      planDraft: PlanDraftConfig(
        events: _planEventsFromScope(),
        targets: targets,
        baseSnapshotId: account.activeSnapshotId,
        maxBudgetUnits: _totalAppleStock(),
      ),
      isDirty: true,
      jobStatus: WorkspaceJobStatus.waitingData,
    );
    openOrFocusTab(tab);
    return tab;
  }

  /// Opens [tab] under its [WorkspaceTabKey.accountKey] or focuses the
  /// existing tab if an identical identity is already open (deduplication).
  void openOrFocusTab(WorkspaceTab tab, {bool triggerEvaluate = true}) {
    _syncTimeBoundaryState();
    final bucket = _bucketFor(tab.key.accountKey);
    bucket.loadedFromDisk = true;
    final existingIdx = bucket.tabs.indexWhere((t) => t.key == tab.key);
    if (existingIdx >= 0) {
      bucket.activeTabIndex = existingIdx;
      if (_activeAccountKey == tab.key.accountKey) {
        _route = ShellRoute.workspace;
      }
      final existing = bucket.tabs[existingIdx];
      if (existing.planDraft != null && _evaluationNeedsRecompute(existing)) {
        unawaited(_evaluateTab(existing.key));
      }
      notifyListeners();
      return;
    }

    bucket.tabs.add(tab);
    bucket.activeTabIndex = bucket.tabs.length - 1;
    bucket.lastClosedNotice = null;
    if (_activeAccountKey == tab.key.accountKey) {
      _route = ShellRoute.workspace;
    }
    notifyListeners();

    if (triggerEvaluate &&
        tab.planDraft != null &&
        _activeAccountKey == tab.key.accountKey) {
      unawaited(_evaluateTab(tab.key));
    }
  }

  /// Creates an honest blank plan draft for the active account with zero fake
  /// numbers.
  WorkspaceTab? createBlankPlanDraft({String? title}) {
    final account = activeAccount;
    if (account == null) {
      return null;
    }
    final serial = _allocateDraftSerial(account.accountKey);
    final draftId = 'draft-$serial';
    final tab = WorkspaceTab(
      key: WorkspaceTabKey(
        accountKey: account.accountKey,
        objectType: WorkspaceObjectType.planDraft,
        instanceUuid: 'plan-$serial',
        revisionOrDraftId: draftId,
      ),
      title: title ?? '未命名计划 $serial',
      planDraft: PlanDraftConfig(
        baseSnapshotId: account.activeSnapshotId,
        events: _planEventsFromScope(),
        targets: _planTargetsFromDemand(),
        maxBudgetUnits: _totalAppleStock(),
        budgetUnitLabel: '枚',
      ),
      isDirty: true,
      jobStatus: WorkspaceJobStatus.waitingData,
    );
    openOrFocusTab(tab);
    return tab;
  }

  /// Duplicates the active tab into an independent draft copy with deep-copied
  /// configuration and reset scroll position.
  WorkspaceTab? duplicateActiveTab() {
    final current = activeTab;
    if (current == null) {
      return createBlankPlanDraft();
    }
    final serial = _allocateDraftSerial(current.key.accountKey);
    final copy = current.duplicateAsDraft(
      newInstanceUuid: 'copy-$serial',
      newDraftId: 'draft-$serial',
      newTitle: '${current.title} 副本 $serial',
    );
    openOrFocusTab(copy);
    return copy;
  }

  void activateTab(int index) {
    final timeChanged = _syncTimeBoundaryState();
    final bucket = _activeBucket;
    if (bucket == null || index < 0 || index >= bucket.tabs.length) {
      return;
    }
    if (bucket.activeTabIndex == index && _route == ShellRoute.workspace) {
      final current = bucket.tabs[index];
      if (current.planDraft != null && _evaluationNeedsRecompute(current)) {
        unawaited(_evaluateTab(current.key));
      }
      if (timeChanged) notifyListeners();
      return;
    }
    bucket.activeTabIndex = index;
    _route = ShellRoute.workspace;
    final selected = bucket.tabs[index];
    if (selected.planDraft != null && _evaluationNeedsRecompute(selected)) {
      unawaited(_evaluateTab(selected.key));
    }
    _scheduleTimeBoundaryCheck();
    notifyListeners();
  }

  void cycleTab({required bool reverse}) {
    final bucket = _activeBucket;
    if (bucket == null || bucket.tabs.length <= 1) {
      return;
    }
    final len = bucket.tabs.length;
    final next = reverse
        ? (bucket.activeTabIndex - 1 + len) % len
        : (bucket.activeTabIndex + 1) % len;
    activateTab(next);
  }

  /// Records per-tab scroll position without notifying listeners so scrolling
  /// remains 60 Hz smooth and is restored on tab/account switch.
  void recordTabScrollOffset(WorkspaceTabKey key, double offset) {
    final bucket = _buckets[key.accountKey];
    if (bucket == null) {
      return;
    }
    final idx = bucket.tabs.indexWhere((t) => t.key == key);
    if (idx < 0) {
      return;
    }
    bucket.tabs[idx] = bucket.tabs[idx].copyWith(scrollOffset: offset);
  }

  void setInspectorWidth(double width) {
    final bucket = _activeBucket;
    final accountKey = _activeAccountKey;
    if (bucket == null || accountKey == null) {
      return;
    }
    final clamped = width.clamp(
      ShebaSpacing.inspectorMediumMin,
      ShebaSpacing.inspectorWideMax,
    );
    if ((bucket.inspectorWidth - clamped).abs() < 0.5) {
      return;
    }
    bucket.inspectorWidth = clamped;
    if (_startupError == null) {
      _draftPersistence.saveInspectorWidth(
        accountKey: accountKey,
        width: clamped,
      );
    }
    notifyListeners();
  }

  /// Applies an edit to the active plan draft, pushes undo history, marks the
  /// tab dirty, and dispatches a version-stamped async evaluation.
  Future<void> updateActivePlanDraft(
    PlanDraftConfig Function(PlanDraftConfig current) transform, {
    bool recordUndo = true,
  }) async {
    final bucket = _activeBucket;
    final current = activeTab;
    if (bucket == null || current == null || current.planDraft == null) {
      return;
    }
    final oldConfig = current.planDraft!;
    final priorProblem = _manualPlannerAccounts.contains(current.key.accountKey)
        ? _plannerProblems[current.key.accountKey]
        : _draftProblemsByPlanId[current.key.instanceUuid];
    var nextConfig = transform(oldConfig.deepCopy());
    nextConfig = _withResolvedLockEvidence(nextConfig, priorProblem);
    if (nextConfig == oldConfig) {
      return;
    }
    final eventsChanged = !_sameEventSelections(
      oldConfig.events,
      nextConfig.events,
    );

    if (recordUndo) {
      final undo = bucket.editUndoStacks.putIfAbsent(current.key, () => []);
      undo.add(oldConfig);
      if (undo.length > _maxUndoDepth) {
        undo.removeAt(0);
      }
      bucket.editRedoStacks[current.key]?.clear();
    }

    final idx = bucket.tabs.indexWhere((t) => t.key == current.key);
    if (idx < 0) {
      return;
    }
    bucket.tabs[idx] = current.copyWith(
      planDraft: nextConfig,
      isDirty: true,
      clearSaveError: true,
      pendingCloseAfterSave: false,
    );
    _adoptedPlanTabs.remove(current.key);
    _adoptedStepsByTab.remove(current.key);
    if (eventsChanged &&
        current.key.accountKey == _activeAccountKey &&
        !_manualPlannerAccounts.contains(current.key.accountKey)) {
      final key = current.key.accountKey;
      _ensureEventScopeStateLoaded(key);
      final scopeState = _eventScopeStates[key] ?? EventScopeState();
      _persistEventScopeState(
        key,
        scopeState.copyWith(
          selectedEventIds: _draftSelectedEventIds(nextConfig.events),
        ),
      );
      _recomputeEventDrops(scheduleEvaluation: false);
    }
    notifyListeners();
    await _evaluateTab(current.key);
  }

  /// P4.306: creates or edits a user run-count lock on the active draft.
  /// Choice ids must be legal compiled choices of the current problem, and the
  /// lock is persisted inside the saved draft together with its bounds.
  Future<bool> saveActiveRunLock({
    required String lockId,
    required List<String> choiceIds,
    int? minTotalRuns,
    int? maxTotalRuns,
    String? label,
  }) async {
    final key = _activeAccountKey;
    final tab = activeTab;
    if (key == null || tab == null || tab.planDraft == null) {
      return false;
    }
    final problem = _problemForActiveDraft(key);
    if (problem == null) {
      return false;
    }
    final id = lockId.trim();
    if (id.isEmpty) {
      return false;
    }
    final legalIds = <String>{
      for (final choice in problem.request.choices) choice.id,
    };
    final selected = choiceIds.toSet().toList()..sort();
    if (selected.isEmpty ||
        selected.any((choice) => !legalIds.contains(choice))) {
      return false;
    }
    if ((minTotalRuns != null && minTotalRuns < 0) ||
        (maxTotalRuns != null && maxTotalRuns < 0) ||
        (minTotalRuns != null &&
            maxTotalRuns != null &&
            maxTotalRuns < minTotalRuns)) {
      return false;
    }
    if (minTotalRuns == null && maxTotalRuns == null) {
      return false;
    }
    final RunLockSpec spec;
    try {
      spec = RunLockSpec(
        lockId: id,
        choiceIds: selected,
        minTotalRuns: minTotalRuns,
        maxTotalRuns: maxTotalRuns,
        label: (label == null || label.trim().isEmpty) ? null : label.trim(),
      );
    } on ShebaError {
      return false;
    }
    final nextLocks = <RunLockSpec>[
      for (final existing in tab.planDraft!.userLocks)
        if (existing.lockId != id) existing,
      spec,
    ];
    await updateActivePlanDraft(
      (draft) => draft.copyWith(userLocks: nextLocks),
    );
    return true;
  }

  Future<bool> deleteActiveRunLock(String lockId) async {
    final tab = activeTab;
    if (tab == null || tab.planDraft == null) {
      return false;
    }
    final existing = tab.planDraft!.userLocks;
    if (!existing.any((lock) => lock.lockId == lockId)) {
      return false;
    }
    final nextLocks = <RunLockSpec>[
      for (final lock in existing)
        if (lock.lockId != lockId) lock,
    ];
    await updateActivePlanDraft(
      (draft) => draft.copyWith(userLocks: nextLocks),
    );
    return true;
  }

  Future<void> undoActiveEdit() async {
    final bucket = _activeBucket;
    final current = activeTab;
    if (bucket == null || current == null || current.planDraft == null) {
      return;
    }
    final undo = bucket.editUndoStacks[current.key];
    if (undo == null || undo.isEmpty) {
      return;
    }
    final previous = undo.removeLast();
    final redo = bucket.editRedoStacks.putIfAbsent(current.key, () => []);
    redo.add(current.planDraft!);

    final idx = bucket.tabs.indexWhere((t) => t.key == current.key);
    if (idx < 0) {
      return;
    }
    bucket.tabs[idx] = current.copyWith(
      planDraft: previous,
      isDirty: true,
      clearSaveError: true,
    );
    _adoptedPlanTabs.remove(current.key);
    _adoptedStepsByTab.remove(current.key);
    notifyListeners();
    await _evaluateTab(current.key);
  }

  Future<void> redoActiveEdit() async {
    final bucket = _activeBucket;
    final current = activeTab;
    if (bucket == null || current == null || current.planDraft == null) {
      return;
    }
    final redo = bucket.editRedoStacks[current.key];
    if (redo == null || redo.isEmpty) {
      return;
    }
    final restored = redo.removeLast();
    final undo = bucket.editUndoStacks.putIfAbsent(current.key, () => []);
    undo.add(current.planDraft!);

    final idx = bucket.tabs.indexWhere((t) => t.key == current.key);
    if (idx < 0) {
      return;
    }
    bucket.tabs[idx] = current.copyWith(
      planDraft: restored,
      isDirty: true,
      clearSaveError: true,
    );
    _adoptedPlanTabs.remove(current.key);
    _adoptedStepsByTab.remove(current.key);
    notifyListeners();
    await _evaluateTab(current.key);
  }

  Future<void> _evaluateTab(WorkspaceTabKey tabKey) async {
    final bucket = _buckets[tabKey.accountKey];
    if (bucket == null) {
      return;
    }
    final idx = bucket.tabs.indexWhere((t) => t.key == tabKey);
    if (idx < 0) {
      return;
    }
    var tab = bucket.tabs[idx];
    final initialDraft = tab.planDraft;
    if (initialDraft == null) {
      return;
    }
    final manual = _manualPlannerAccounts.contains(tabKey.accountKey);
    var fieldsDraft = _refreshDraftForEvaluation(
      tabKey.accountKey,
      initialDraft,
    );
    final problem = manual
        ? _plannerProblems[tabKey.accountKey]
        : _ensureDraftAssembly(
            tabKey.accountKey,
            tabKey.instanceUuid,
            fieldsDraft,
          ).problem;
    fieldsDraft = _withResolvedLockEvidence(fieldsDraft, problem);
    final currentSnapshotId = manual
        ? fieldsDraft.baseSnapshotId
        : _activeAccountSnapshot?.snapshotId;
    final effectiveHash = problem == null
        ? null
        : PlannerInputIdentity.fingerprint(
            accountKey: tabKey.accountKey,
            planId: tabKey.instanceUuid,
            snapshotId: currentSnapshotId,
            problem: problem,
            draft: fieldsDraft,
          );
    fieldsDraft = fieldsDraft.copyWith(
      effectiveInputHash: effectiveHash,
      clearEffectiveInputHash: effectiveHash == null,
    );
    final draft = fieldsDraft;
    if (draft != initialDraft) {
      tab = tab.copyWith(planDraft: draft);
      bucket.tabs[idx] = tab;
      _adoptedPlanTabs.remove(tabKey);
      _adoptedStepsByTab.remove(tabKey);
    }

    final reqId = ++_requestSeq;
    final stamp = RequestContext(
      accountKey: tabKey.accountKey,
      requestId: reqId,
      snapshotId: draft.baseSnapshotId,
      planId: tabKey.instanceUuid,
      inputHash: draft.computeInputSignature(),
    );
    final previousEvaluation = tab.evaluation;
    if (previousEvaluation == null ||
        previousEvaluation.stamp.accountKey != stamp.accountKey ||
        previousEvaluation.stamp.planId != stamp.planId ||
        previousEvaluation.stamp.snapshotId != stamp.snapshotId ||
        previousEvaluation.stamp.inputHash != stamp.inputHash) {
      _adoptedPlanTabs.remove(tabKey);
      _adoptedStepsByTab.remove(tabKey);
    }

    bucket.tabs[idx] = tab.copyWith(
      jobStatus: WorkspaceJobStatus.computing,
      activeRequestId: reqId,
    );
    notifyListeners();

    final PlanEvaluationResult result;
    if (_evaluator is OptimizerWorkspaceEvaluator) {
      // A new evaluation supersedes any curve still being computed for the
      // previous draft/budget; stale curve work must stop.
      unawaited(_evaluator.cancelCurveActive());
    }
    try {
      result = await _evaluator.evaluate(
        context: stamp,
        draft: draft.deepCopy(),
      );
    } catch (error) {
      if (_disposed) {
        return;
      }
      _applyStaleCheckedResult(
        tabKey: tabKey,
        expectedStamp: stamp,
        result: PlanEvaluationResult(
          stamp: stamp,
          status: WorkspaceJobStatus.conflict,
          targets: draft.targets,
          conflict: error is ShebaError
              ? error
              : ShebaError(
                  kind: ShebaFailureKind.invalidInput,
                  summary: '计算未能完成',
                  nextAction: '检查当前选项后重试',
                  diagnosticDetail: 'evaluate_failed: ${error.runtimeType}',
                ),
        ),
      );
      return;
    }

    if (_disposed) {
      return;
    }
    _applyStaleCheckedResult(
      tabKey: tabKey,
      expectedStamp: stamp,
      result: result,
    );
    if (!result.discarded &&
        result.curve.isEmpty &&
        result.solverPayload != null &&
        _evaluator is OptimizerWorkspaceEvaluator) {
      await _attachLazyCurve(
        tabKey: tabKey,
        stamp: stamp,
        draft: draft,
        result: result,
      );
    }
  }

  /// Lazily computes the budget curve after the first replay-valid current
  /// plan is already visible. Results only merge when the tab still belongs
  /// to the same request/stamp; superseded or discarded curve work is dropped.
  Future<void> _attachLazyCurve({
    required WorkspaceTabKey tabKey,
    required RequestContext stamp,
    required PlanDraftConfig draft,
    required PlanEvaluationResult result,
  }) async {
    final evaluator = _evaluator;
    if (evaluator is! OptimizerWorkspaceEvaluator) {
      return;
    }
    final curve = await evaluator.evaluateCurve(context: stamp, draft: draft);
    if (_disposed || curve == null) {
      return;
    }
    final bucket = _buckets[tabKey.accountKey];
    if (bucket == null) {
      return;
    }
    final idx = bucket.tabs.indexWhere((t) => t.key == tabKey);
    if (idx < 0) {
      return;
    }
    final tab = bucket.tabs[idx];
    final evaluation = tab.evaluation;
    if (tab.activeRequestId != stamp.requestId ||
        evaluation == null ||
        evaluation.discarded ||
        evaluation.stamp.requestId != stamp.requestId ||
        evaluation.stamp.inputHash != stamp.inputHash) {
      return;
    }
    bucket.tabs[idx] = tab.copyWith(
      evaluation: evaluation.withCurve(
        curve.points,
        curveFromCache: curve.fromCache,
      ),
    );
    notifyListeners();
  }

  /// Drops late/stale async results whenever the active account changed,
  /// the tab was closed, or a newer request superseded [expectedStamp].
  void _applyStaleCheckedResult({
    required WorkspaceTabKey tabKey,
    required RequestContext expectedStamp,
    required PlanEvaluationResult result,
  }) {
    if (_disposed || result.discarded) {
      return;
    }
    if (_activeAccountKey != tabKey.accountKey) {
      return;
    }
    if (!result.stamp.matchesExactly(expectedStamp)) {
      return;
    }
    final bucket = _buckets[tabKey.accountKey];
    if (bucket == null) {
      return;
    }
    final idx = bucket.tabs.indexWhere((t) => t.key == tabKey);
    if (idx < 0) {
      return;
    }
    final current = bucket.tabs[idx];
    if (current.activeRequestId != expectedStamp.requestId) {
      return;
    }
    final currentDraft = current.planDraft;
    if (currentDraft == null ||
        currentDraft.baseSnapshotId != expectedStamp.snapshotId ||
        currentDraft.computeInputSignature() != expectedStamp.inputHash) {
      return;
    }
    final currentHash = _currentEffectiveInputHash(current);
    if (currentHash == null) {
      if (currentDraft.effectiveInputHash != null) {
        return;
      }
    } else if (currentDraft.effectiveInputHash != currentHash) {
      return;
    }
    final payload = result.solverPayload;
    if (payload != null) {
      if (currentHash == null) {
        return;
      }
      if (payload.solverAccountKey != null &&
          payload.solverAccountKey != tabKey.accountKey.value) {
        return;
      }
      if (payload.solverSnapshotId != null &&
          payload.solverSnapshotId != expectedStamp.snapshotId) {
        return;
      }
      if (payload.solverInputHash != null &&
          payload.solverInputHash != currentHash) {
        return;
      }
    }
    bucket.tabs[idx] = current.copyWith(
      jobStatus: result.status,
      evaluation: result,
    );
    notifyListeners();
  }

  /// Persists the active tab draft. On failure, keeps the tab open and dirty
  /// with an actionable `重试` / `放弃更改` error state.
  Future<bool> saveTab(int index) async {
    final bucket = _activeBucket;
    if (bucket == null || index < 0 || index >= bucket.tabs.length) {
      return false;
    }
    var tab = bucket.tabs[index];
    if (tab.planDraft != null) {
      final key = tab.key.accountKey;
      final problem = _manualPlannerAccounts.contains(key)
          ? _plannerProblems[key]
          : _draftProblemsByPlanId[tab.key.instanceUuid];
      final merged = _withResolvedLockEvidence(tab.planDraft!, problem);
      if (!identical(merged, tab.planDraft)) {
        tab = tab.copyWith(planDraft: merged);
        bucket.tabs[index] = tab;
      }
    }
    try {
      await _draftPersistence.saveDraft(tab);
    } catch (error) {
      if (_disposed) {
        return false;
      }
      final shebaError = error is ShebaError
          ? error
          : ShebaError(
              kind: ShebaFailureKind.storageFailure,
              summary: '保存草稿「${tab.title}」失败',
              nextAction: '重试保存或放弃更改',
              diagnosticDetail: 'draft_save_failed: ${error.runtimeType}',
              causeCode: 'draft_save_failed',
            );
      final currentIdx = bucket.tabs.indexWhere((t) => t.key == tab.key);
      if (currentIdx >= 0) {
        bucket.tabs[currentIdx] = bucket.tabs[currentIdx].copyWith(
          saveError: shebaError,
        );
        notifyListeners();
      }
      return false;
    }

    if (_disposed) {
      return false;
    }
    final currentIdx = bucket.tabs.indexWhere((t) => t.key == tab.key);
    if (currentIdx >= 0) {
      bucket.tabs[currentIdx] = bucket.tabs[currentIdx].copyWith(
        isDirty: false,
        clearSaveError: true,
        pendingCloseAfterSave: false,
      );
      notifyListeners();
    }
    return true;
  }

  Future<bool> saveActiveTab() => saveTab(activeTabIndex);

  /// Closes tab at [index]. Dirty tabs attempt persistence first; if saving
  /// fails, stays on the tab with explicit `重试` and `放弃更改` actions.
  Future<bool> requestCloseTab(int index) async {
    final bucket = _activeBucket;
    if (bucket == null || index < 0 || index >= bucket.tabs.length) {
      return false;
    }
    final tab = bucket.tabs[index];
    if (tab.isDirty) {
      final saved = await saveTab(index);
      if (!saved) {
        final failedIdx = bucket.tabs.indexWhere((t) => t.key == tab.key);
        if (failedIdx >= 0) {
          bucket.activeTabIndex = failedIdx;
          bucket.tabs[failedIdx] = bucket.tabs[failedIdx].copyWith(
            pendingCloseAfterSave: true,
          );
          notifyListeners();
        }
        return false;
      }
    }

    final latestIdx = bucket.tabs.indexWhere((t) => t.key == tab.key);
    if (latestIdx < 0) {
      return false;
    }
    _performRemoveTab(bucket, latestIdx, closedTab: bucket.tabs[latestIdx]);
    return true;
  }

  /// Retries saving and closing the active tab after a save failure.
  Future<bool> retryCloseActiveTab() async {
    final idx = activeTabIndex;
    if (idx < 0) {
      return false;
    }
    return requestCloseTab(idx);
  }

  /// Discards unsaved persistence error and closes the active tab while still
  /// retaining a session undo record so accidental close remains reversible.
  void discardAndCloseActiveTab() {
    final bucket = _activeBucket;
    if (bucket == null ||
        bucket.activeTabIndex < 0 ||
        bucket.activeTabIndex >= bucket.tabs.length) {
      return;
    }
    final idx = bucket.activeTabIndex;
    final tab = bucket.tabs[idx].copyWith(
      clearSaveError: true,
      pendingCloseAfterSave: false,
    );
    _performRemoveTab(bucket, idx, closedTab: tab);
  }

  void _performRemoveTab(
    _AccountWorkspaceBucket bucket,
    int index, {
    required WorkspaceTab closedTab,
  }) {
    bucket.tabs.removeAt(index);
    final record = ClosedTabRecord(
      tab: closedTab,
      closedIndex: index,
      closedAtUtc: DateTime.now().toUtc(),
    );
    bucket.closedUndoStack.add(record);
    if (bucket.closedUndoStack.length > _maxUndoDepth) {
      bucket.closedUndoStack.removeAt(0);
    }
    bucket.lastClosedNotice = record;

    if (bucket.tabs.isEmpty) {
      bucket.activeTabIndex = -1;
    } else if (bucket.activeTabIndex >= bucket.tabs.length) {
      bucket.activeTabIndex = bucket.tabs.length - 1;
    } else if (index < bucket.activeTabIndex) {
      bucket.activeTabIndex -= 1;
    } else {
      bucket.activeTabIndex = math.min(index, bucket.tabs.length - 1);
    }
    notifyListeners();
  }

  /// Restores the most recently closed tab for the active account at its
  /// previous position with its exact draft state and scroll offset.
  bool undoCloseTab() {
    final bucket = _activeBucket;
    if (bucket == null || bucket.closedUndoStack.isEmpty) {
      return false;
    }
    final record = bucket.closedUndoStack.removeLast();
    final insertAt = record.closedIndex.clamp(0, bucket.tabs.length);
    bucket.tabs.insert(insertAt, record.tab);
    bucket.activeTabIndex = insertAt;
    bucket.lastClosedNotice = null;
    _route = ShellRoute.workspace;
    notifyListeners();
    return true;
  }

  void dismissClosedNotice() {
    final bucket = _activeBucket;
    if (bucket == null || bucket.lastClosedNotice == null) {
      return;
    }
    bucket.lastClosedNotice = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // P5.03 Shared Battle Timeline & Minimum-Roll Verification (per-account)
  // ---------------------------------------------------------------------------

  void _ensureBattleStateLoaded(AccountKey key) {
    if (_battleStatesLoaded.contains(key)) {
      return;
    }
    _battleStatesLoaded.add(key);
    final state = _battleStates.putIfAbsent(key, BattleAccountState.new);
    final store = _accountStore;
    if (store == null || _startupError != null) {
      return;
    }
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: BattleAccountState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      state.hydrateFromInputsJson(latest.inputsJson, revision: latest.revision);
    }
  }

  void _persistBattleState(AccountKey key, BattleAccountState state) {
    state.persistedRevision += 1;
    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: BattleAccountState.planId,
          revision: state.persistedRevision,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: BattleAccountState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: state.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  /// Registers verified replayable battle cases for [accountKey] (strictly
  /// per-account isolated; never leaks across CN/JP accounts).
  void registerBattleCasesForAccount(
    AccountKey accountKey,
    List<BattleWorkspaceCase> cases,
  ) {
    _ensureBattleStateLoaded(accountKey);
    final state = _battleStates.putIfAbsent(accountKey, BattleAccountState.new);
    state.cases
      ..clear()
      ..addAll(cases);
    for (final c in cases) {
      state.templateRevisionByCaseId.putIfAbsent(
        c.caseId,
        () => c.scenario.templateRevision,
      );
      state.templateFingerprintByCaseId.putIfAbsent(
        c.caseId,
        () => c.initialTimeline.formationFingerprint,
      );
    }
    if (state.drafts.isEmpty && cases.isNotEmpty) {
      final first = cases.first;
      state.drafts.add(
        BattleTimelineTabDraft(
          draftId: 'bd_${++_battleDraftSerial}',
          caseId: first.caseId,
          title: first.title,
          editor: BattleTimelineEditor(initial: first.initialTimeline),
        ),
      );
      state.activeDraftIndex = 0;
    }
    _refreshBattleStaleness(state);
    if (_activeAccountKey == accountKey) {
      notifyListeners();
    }
  }

  void selectBattleCase(String caseId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBattleStateLoaded(key);
    final state = _battleStates[key];
    if (state == null) return;
    final targetCase = state.caseById(caseId);
    if (targetCase == null) return;

    final existingIdx = state.drafts.indexWhere(
      (BattleTimelineTabDraft d) => d.caseId == caseId,
    );
    if (existingIdx >= 0) {
      state.activeDraftIndex = existingIdx;
    } else {
      state.drafts.add(
        BattleTimelineTabDraft(
          draftId: 'bd_${++_battleDraftSerial}',
          caseId: targetCase.caseId,
          title: targetCase.title,
          editor: BattleTimelineEditor(initial: targetCase.initialTimeline),
        ),
      );
      state.activeDraftIndex = state.drafts.length - 1;
    }
    _refreshBattleStaleness(state);
    _persistBattleState(key, state);
    notifyListeners();
  }

  void selectBattleDraftTab(int index) {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    if (state == null || index < 0 || index >= state.drafts.length) return;
    state.activeDraftIndex = index;
    _refreshBattleStaleness(state);
    notifyListeners();
  }

  void forkActiveBattleDraft() {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final current = state?.activeDraft;
    if (state == null || current == null) return;
    final newId = 'bd_${++_battleDraftSerial}';
    final forked = BattleTimelineTabDraft(
      draftId: newId,
      caseId: current.caseId,
      title: '${current.title} · 副本${state.drafts.length + 1}',
      editor: current.editor.fork(newTimelineId: 'tl_$newId'),
    );
    state.drafts.add(forked);
    state.activeDraftIndex = state.drafts.length - 1;
    _refreshBattleStaleness(state);
    _persistBattleState(key, state);
    notifyListeners();
  }

  void addDefaultBattleAction({
    required int waveIndex,
    required int turnIndex,
  }) {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    draft.editor.insertAction(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      action: TimelineAction(
        actionId: 'usr_${++_battleActionSerial}',
        source: BattleActionSource.masterSkill,
        skillIndex: 0,
        allyTargetSlot: 0,
      ),
    );
    draft.verificationError = null;
    _persistBattleState(key, state);
    notifyListeners();
  }

  void removeBattleAction({
    required int waveIndex,
    required int turnIndex,
    required String actionId,
  }) {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    draft.editor.removeAction(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      actionId: actionId,
    );
    draft.verificationError = null;
    _persistBattleState(key, state);
    notifyListeners();
  }

  void reorderBattleAction({
    required int waveIndex,
    required int turnIndex,
    required int oldIndex,
    required int newIndex,
  }) {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    draft.editor.reorderAction(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    draft.verificationError = null;
    _persistBattleState(key, state);
    notifyListeners();
  }

  void cycleBattleOrderChangeBackSlot({
    required int waveIndex,
    required int turnIndex,
    required String actionId,
  }) {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    final turn = draft.timeline.waves[waveIndex].turns[turnIndex];
    final action = turn.orderedActions.firstWhere(
      (TimelineAction a) => a.actionId == actionId,
    );
    final nextBack = ((action.orderChangeBackIndex ?? 0) + 1) % 3;
    draft.editor.updateAction(
      waveIndex: waveIndex,
      turnIndex: turnIndex,
      actionId: actionId,
      updated: action.copyWith(orderChangeBackIndex: nextBack),
    );
    draft.verificationError = null;
    _persistBattleState(key, state);
    notifyListeners();
  }

  void undoBattleTimelineEdit() {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    if (draft.editor.undo()) {
      draft.verificationError = null;
      _persistBattleState(key, state);
      notifyListeners();
    }
  }

  void redoBattleTimelineEdit() {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    if (draft.editor.redo()) {
      draft.verificationError = null;
      _persistBattleState(key, state);
      notifyListeners();
    }
  }

  /// Notifies the active account's battle timelines that a linked frontline
  /// template changed (triggers staleness banner without destroying old replay).
  void notifyBattleTemplateUpdated({
    required String caseId,
    required int newTemplateRevision,
    required String newFrontlineFingerprint,
  }) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureBattleStateLoaded(key);
    final state = _battleStates[key];
    if (state == null) return;
    state.templateRevisionByCaseId[caseId] = newTemplateRevision;
    state.templateFingerprintByCaseId[caseId] = newFrontlineFingerprint;
    _refreshBattleStaleness(state);
    _persistBattleState(key, state);
    notifyListeners();
  }

  void adoptLatestBattleTemplateRevision() {
    final key = _activeAccountKey;
    if (key == null) return;
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return;
    final latestRev = state.templateRevisionByCaseId[draft.caseId];
    final latestFp = state.templateFingerprintByCaseId[draft.caseId];
    if (latestRev == null || latestFp == null) return;
    draft.editor.adoptTemplateRevision(
      newTemplateRevision: latestRev,
      newFormationFingerprint: latestFp,
    );
    _refreshBattleStaleness(state);
    _persistBattleState(key, state);
    notifyListeners();
  }

  Future<BattleVerificationReport?> verifyActiveBattleTimeline() async {
    final key = _activeAccountKey;
    if (key == null) return null;
    _ensureBattleStateLoaded(key);
    final state = _battleStates[key];
    final draft = state?.activeDraft;
    if (state == null || draft == null) return null;
    final battleCase = state.caseById(draft.caseId);
    if (battleCase == null) return null;

    draft.isVerifying = true;
    draft.verificationError = null;
    notifyListeners();

    try {
      final sid = 'b${++_battleSessionSerial}';
      final report = await draft.editor.verifyCurrent(
        verifier: _battleVerifier,
        baseScenario: battleCase.scenario,
        sessionId: sid,
        context: RequestContext(
          accountKey: key,
          requestId: ++_requestSeq,
          dataVersion: battleCase.scenario.dataVersion,
        ),
      );
      if (_disposed) return null;
      draft.isVerifying = false;
      _persistBattleState(key, state);
      notifyListeners();
      return report;
    } on ShebaError catch (err) {
      if (_disposed) return null;
      draft.isVerifying = false;
      draft.verificationError = err;
      notifyListeners();
      return null;
    }
  }

  void _refreshBattleStaleness(BattleAccountState state) {
    for (final draft in state.drafts) {
      final latestRev = state.templateRevisionByCaseId[draft.caseId];
      final latestFp = state.templateFingerprintByCaseId[draft.caseId];
      if (latestRev != null && latestFp != null) {
        draft.stalenessNotice = draft.editor.checkTemplateStaleness(
          currentTemplateRevision: latestRev,
          currentFrontlineFingerprint: latestFp,
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // P6.01 Shared Teams Search, Import, Diff & Copy-as-Editable (per-account)
  // ---------------------------------------------------------------------------

  void _ensureSharedTeamsStateLoaded(AccountKey key) {
    if (_sharedTeamsStatesLoaded.contains(key)) return;
    _sharedTeamsStatesLoaded.add(key);
    final state = _sharedTeamsStates.putIfAbsent(
      key,
      SharedTeamsAccountState.new,
    );
    final store = _accountStore;
    if (store == null || _startupError != null) return;
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: SharedTeamsAccountState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      state.hydrateFromInputsJson(latest.inputsJson, revision: latest.revision);
    }
  }

  void _persistSharedTeamsState(AccountKey key, SharedTeamsAccountState state) {
    state.persistedRevision += 1;
    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: SharedTeamsAccountState.planId,
          revision: state.persistedRevision,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: SharedTeamsAccountState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: state.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  bool importSharedTeamText(String rawInput) {
    final key = _activeAccountKey;
    if (key == null) return false;
    _ensureSharedTeamsStateLoaded(key);
    final state = _sharedTeamsStates.putIfAbsent(
      key,
      SharedTeamsAccountState.new,
    );
    try {
      final trimmed = rawInput.trim();
      if (RegExp(r'^[A-Za-z0-9_-]{4,16}$').hasMatch(trimmed) &&
          !trimmed.startsWith('G') &&
          !trimmed.startsWith('H4s')) {
        throw const ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: '短码在线解析未接入',
          nextAction: '请改用本地 JSON、完整长链接、G 前缀或旧版 H4s 分享文本导入',
          causeCode: 'online_short_code_unconfigured',
        );
      }
      final parsed = state.provider.parser.parse(trimmed);
      final stored = state.provider.addOrUpdate(parsed);
      state.selectedRecordId = stored.recordId;
      state.lastImportError = null;
      _persistSharedTeamsState(key, state);
      notifyListeners();
      return true;
    } on ShebaError catch (err) {
      state.lastImportError = err;
      notifyListeners();
      return false;
    }
  }

  void selectSharedTeamRecord(String recordId) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureSharedTeamsStateLoaded(key);
    final state = _sharedTeamsStates[key];
    if (state == null) return;
    state.selectedRecordId = recordId;
    notifyListeners();
  }

  void setSharedTeamSearchQuery(String query) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureSharedTeamsStateLoaded(key);
    final state = _sharedTeamsStates.putIfAbsent(
      key,
      SharedTeamsAccountState.new,
    );
    state.searchQuery = query;
    notifyListeners();
  }

  void setSharedTeamFilterOrderChange(bool value) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureSharedTeamsStateLoaded(key);
    final state = _sharedTeamsStates.putIfAbsent(
      key,
      SharedTeamsAccountState.new,
    );
    state.filterOrderChangeOnly = value;
    notifyListeners();
  }

  void setSharedTeamFilterRequireActions(bool value) {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureSharedTeamsStateLoaded(key);
    final state = _sharedTeamsStates.putIfAbsent(
      key,
      SharedTeamsAccountState.new,
    );
    state.filterRequireActions = value;
    notifyListeners();
  }

  TeamAccountDiffReport diffSharedTeamWithActiveAccount(
    SharedTeamRecord record,
  ) {
    final snapshot = _activeAccountSnapshot;
    final Map<DecimalId, OwnedServantSummary> ownedServants =
        <DecimalId, OwnedServantSummary>{};
    final Map<DecimalId, OwnedCeSummary> ownedCes =
        <DecimalId, OwnedCeSummary>{};

    if (snapshot != null) {
      for (final SnapshotOwnedCardEntry card in snapshot.ownedCards) {
        if (card.cardKind == OwnedCardKind.craftEssence) {
          final prev = ownedCes[card.svtId];
          final isMlb = card.limitCount >= 4;
          ownedCes[card.svtId] = OwnedCeSummary(
            ceId: card.svtId,
            ownedCount: (prev?.ownedCount ?? 0) + 1,
            hasMlb: (prev?.hasMlb ?? false) || isMlb,
          );
        } else {
          final prev = ownedServants[card.svtId];
          final npLv = card.npLv;
          final s1 = card.skillLv1;
          final s2 = card.skillLv2;
          final s3 = card.skillLv3;
          if (prev == null) {
            ownedServants[card.svtId] = OwnedServantSummary(
              servantId: card.svtId,
              maxNpLevel: npLv,
              skillLevels: <int>[s1, s2, s3],
              ownedCount: 1,
            );
          } else {
            ownedServants[card.svtId] = OwnedServantSummary(
              servantId: card.svtId,
              maxNpLevel: math.max<int>(prev.maxNpLevel, npLv),
              skillLevels: <int>[
                math.max<int>(prev.skillLevels[0], s1),
                math.max<int>(prev.skillLevels[1], s2),
                math.max<int>(prev.skillLevels[2], s3),
              ],
              ownedCount: prev.ownedCount + 1,
            );
          }
        }
      }
    }

    return TeamAccountDiffEngine.compare(
      share: record,
      ownedServants: ownedServants,
      ownedCes: ownedCes,
    );
  }

  /// Copies the selected immutable [SharedTeamRecord] into an independent
  /// editable [BattleTimeline] draft tab in the active account's battle editor,
  /// leaving the original share and its SHA-256 fingerprint untouched.
  bool copySelectedSharedTeamToBattleEditor() {
    final key = _activeAccountKey;
    final acct = activeAccount;
    if (key == null || acct == null) return false;
    _ensureSharedTeamsStateLoaded(key);
    _ensureBattleStateLoaded(key);
    final sharedState = _sharedTeamsStates[key];
    final record = sharedState?.selectedRecord;
    if (record == null) return false;

    final battleState = _battleStates.putIfAbsent(key, BattleAccountState.new);
    final newDraftId = 'bd_${++_battleDraftSerial}';
    final copied = record.copyToEditableDraft(
      newTimelineId: 'tl_$newDraftId',
      fallbackRegion: acct.region,
      dataVersion: activeRosterCatalog?.dataVersion ?? 'shared-import',
    );
    final caseId = 'shared_${record.recordId}_$newDraftId';
    final wsCase = BattleWorkspaceCase(
      caseId: caseId,
      title: '${record.name}（副本）',
      subtitle: '源自共享配队 ${record.contentFingerprint.substring(0, 12)}',
      scenario: copied.scenario,
      initialTimeline: copied.timeline,
    );
    battleState.cases.add(wsCase);
    battleState.templateRevisionByCaseId[caseId] =
        copied.scenario.templateRevision;
    battleState.templateFingerprintByCaseId[caseId] =
        copied.timeline.formationFingerprint;
    battleState.drafts.add(
      BattleTimelineTabDraft(
        draftId: newDraftId,
        caseId: caseId,
        title: wsCase.title,
        editor: BattleTimelineEditor(initial: copied.timeline),
      ),
    );
    battleState.activeDraftIndex = battleState.drafts.length - 1;
    _persistBattleState(key, battleState);
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // P6.03 Lossless BB Script Editor, Strategies & Templates (per-account)
  // ---------------------------------------------------------------------------

  void _ensureScriptEditorStateLoaded(AccountKey key) {
    if (_scriptEditorStatesLoaded.contains(key)) return;
    _scriptEditorStatesLoaded.add(key);
    final state = _scriptEditorStates.putIfAbsent(
      key,
      ScriptEditorAccountState.new,
    );
    final store = _accountStore;
    if (store == null || _startupError != null) return;
    final revisions = store.listPlanRevisions(
      accountKey: key,
      planId: ScriptEditorAccountState.planId,
    );
    if (revisions.isNotEmpty) {
      final latest = revisions.last;
      state.hydrateFromInputsJson(latest.inputsJson, revision: latest.revision);
    }
  }

  void _persistScriptEditorState(
    AccountKey key,
    ScriptEditorAccountState state,
  ) {
    state.persistedRevision += 1;
    final store = _accountStore;
    if (store != null && _startupError == null) {
      _requestSeq++;
      store.savePlanRevision(
        revision: AccountPlanRevisionRecord(
          accountKey: key,
          planId: ScriptEditorAccountState.planId,
          revision: state.persistedRevision,
          baseSnapshotId: activeAccount?.activeSnapshotId,
          ruleVersion: ScriptEditorAccountState.ruleVersion,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
          inputsJson: state.toInputsJson(),
          locksJson: '{}',
          createdAtUtc: DateTime.now().toUtc(),
        ),
        requestContext: RequestContext(
          accountKey: key,
          requestId: _requestSeq,
          dataVersion: activeRosterCatalog?.dataVersion ?? 'unlinked',
        ),
      );
    }
  }

  bool loadBbScriptJson(String rawJson) {
    final key = _activeAccountKey;
    if (key == null) return false;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates.putIfAbsent(
      key,
      ScriptEditorAccountState.new,
    );
    try {
      final doc = BbScriptDocument.parseString(rawJson);
      state.document = doc;
      state.lastRoundTripReport = null;
      state.lastError = null;
      _persistScriptEditorState(key, state);
      notifyListeners();
      return true;
    } on ShebaError catch (err) {
      state.lastError = err;
      notifyListeners();
      return false;
    }
  }

  void toggleActiveScriptColorFirst() {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates[key];
    final doc = state?.document;
    if (state == null || doc == null) return;
    final current = BbStrategyPatcher.readTurnStrategy(doc, round: 1, turn: 0);
    final nextVal = !(current.colorFirst ?? false);
    state.document = BbStrategyPatcher.patchTurnStrategy(
      doc,
      round: 1,
      turn: 0,
      colorFirst: nextVal,
    );
    state.lastRoundTripReport = null;
    _persistScriptEditorState(key, state);
    notifyListeners();
  }

  void applyDefaultScriptTurnTemplate() {
    final key = _activeAccountKey;
    if (key == null) return;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates[key];
    final doc = state?.document;
    if (state == null || doc == null) return;
    state.document = BbTemplateEngine.applyTemplate(
      doc: doc,
      template: ScriptEditorAccountState.defaultTurnTemplate,
      targetRound: 1,
      targetTurn: 0,
    );
    state.lastRoundTripReport = null;
    _persistScriptEditorState(key, state);
    notifyListeners();
  }

  BbRoundTripReport? verifyActiveScriptRoundTrip() {
    final key = _activeAccountKey;
    final acct = activeAccount;
    if (key == null || acct == null) return null;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates[key];
    final doc = state?.document;
    if (state == null || doc == null) return null;
    final report = BbRoundTripVerifier.verify2x(doc);
    state.lastRoundTripReport = report;
    state.compatibilityLedger.recordAutomatedCheck(
      region: acct.region,
      bbVersion: ScriptEditorAccountState.defaultBbVersion,
      syntheticParsePassed: true,
      losslessRoundTripPassed: report.passed,
    );
    _persistScriptEditorState(key, state);
    notifyListeners();
    return report;
  }

  /// Atomically exports the active BB script document to a user-chosen path
  /// with `.tmp` -> re-read 100% audit -> rename. Strictly export-only.
  BbExportResult? exportActiveBbScript({required String targetPath}) {
    final key = _activeAccountKey;
    final acct = activeAccount;
    if (key == null || acct == null) return null;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates[key];
    final doc = state?.document;
    if (state == null || doc == null) return null;
    try {
      final result = BbScriptExporter.exportAtomic(
        document: doc,
        targetPath: targetPath,
      );
      state.lastExportResult = result;
      state.lastRoundTripReport = result.roundTripReport;
      state.lastError = null;
      state.compatibilityLedger.recordAutomatedCheck(
        region: acct.region,
        bbVersion: ScriptEditorAccountState.defaultBbVersion,
        syntheticParsePassed: true,
        losslessRoundTripPassed: result.roundTripReport.passed,
      );
      _persistScriptEditorState(key, state);
      notifyListeners();
      return result;
    } on ShebaError catch (err) {
      state.lastError = err;
      notifyListeners();
      return null;
    }
  }

  void recordUserBbCompatibilityConfirmation({
    required bool importConfirmed,
    required bool realRunConfirmed,
    String? note,
  }) {
    final key = _activeAccountKey;
    final acct = activeAccount;
    if (key == null || acct == null) return;
    _ensureScriptEditorStateLoaded(key);
    final state = _scriptEditorStates.putIfAbsent(
      key,
      ScriptEditorAccountState.new,
    );
    state.compatibilityLedger.recordUserExternalConfirmation(
      region: acct.region,
      bbVersion: ScriptEditorAccountState.defaultBbVersion,
      importConfirmed: importConfirmed,
      realRunConfirmed: realRunConfirmed,
      note: note,
    );
    _persistScriptEditorState(key, state);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // P7.02 Versioned Portability Export, Conflict Preview & Atomic Restore
  // ---------------------------------------------------------------------------

  PortableArchiveManifest? exportPortableArchive(String targetDirectory) {
    final storage = _storage;
    if (storage == null || !storage.isOpen) {
      _portabilityError = const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '本地数据库未打开，无法导出示巴备份。',
        causeCode: 'portability.storage_closed',
      );
      notifyListeners();
      return null;
    }
    try {
      final manifest = PortableDatabaseManager.exportConsistentSnapshot(
        storage: storage,
        targetDirectory: targetDirectory.trim(),
      );
      _lastPortabilityExport = manifest;
      _portabilityError = null;
      _portabilityNotice =
          '已导出示巴一致归档（${manifest.accountCount} 个账号 / ${manifest.snapshotCount} 份快照 / ${manifest.planRevisionCount} 条计划修订）';
      notifyListeners();
      return manifest;
    } on ShebaError catch (err) {
      _portabilityError = err;
      notifyListeners();
      return null;
    }
  }

  RestoreConflictPreview? inspectPortableRestore(String sourceDirectory) {
    try {
      final dir = sourceDirectory.trim();
      final preview = PortableDatabaseManager.inspectRestoreArchive(
        sourceDirectory: dir,
        migrations: _storageMigrations,
        currentLiveStorage: _storage,
      );
      _pendingRestorePreview = preview;
      _pendingRestoreDir = dir;
      _portabilityError = null;
      _portabilityNotice = null;
      notifyListeners();
      return preview;
    } on ShebaError catch (err) {
      _pendingRestorePreview = null;
      _pendingRestoreDir = null;
      _portabilityError = err;
      notifyListeners();
      return null;
    }
  }

  void cancelPendingPortableRestore() {
    _pendingRestorePreview = null;
    _pendingRestoreDir = null;
    _portabilityError = null;
    notifyListeners();
  }

  bool confirmAndApplyPortableRestore() {
    final dir = _pendingRestoreDir;
    final storage = _storage;
    final dbPath = _databasePath;
    if (dir == null || _pendingRestorePreview == null) {
      return false;
    }
    if (storage == null || dbPath == null || dbPath.trim().isEmpty) {
      _portabilityError = const ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '当前为内存测试库，无法执行文件级原子替换恢复。',
        nextAction: '请在文件型便携数据库上执行恢复。',
        causeCode: 'portability.no_file_target',
      );
      notifyListeners();
      return false;
    }
    try {
      storage.close();
      final restored = PortableDatabaseManager.applyRestore(
        sourceDirectory: dir,
        targetDatabasePath: dbPath,
        migrations: _storageMigrations,
        userConfirmed: true,
      );
      storage.open();
      _pendingRestorePreview = null;
      _pendingRestoreDir = null;
      _portabilityError = null;
      _portabilityNotice =
          '已校验并恢复示巴归档（${restored.accountCount} 个账号 / ${restored.snapshotCount} 份快照 / ${restored.planRevisionCount} 条计划修订）';
      refreshAccounts();
      return true;
    } on ShebaError catch (err) {
      if (!storage.isOpen) {
        try {
          storage.open();
        } catch (_) {}
      }
      _portabilityError = err;
      notifyListeners();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimeBoundaryTimer();
    if (isCaptureRunning && _captureCoordinator != null) {
      unawaited(_captureCoordinator!.cancel(_activeCaptureTaskId));
    }
    if (_evaluator is OptimizerWorkspaceEvaluator) {
      _evaluator.disposeNow();
    }
    super.dispose();
  }
}

/// Latest-fact overlays used only while rebuilding an auto planner problem
/// during [WorkspaceController.replanActiveTabFromLatestSnapshot]. Every
/// reward branch is compiled again from the latest baseline, claims, remaining
/// demand and locks instead of retaining a previous winner or the first branch.
final class _AutoReplanAssemblyOverlay {
  const _AutoReplanAssemblyOverlay({
    required this.planRevision,
    required this.baseSnapshotId,
    required this.stockOverrideByItemId,
    required this.claimedRewardIds,
    required this.remainingNeedOverrideByItemId,
    required this.locks,
  });

  final int planRevision;
  final String? baseSnapshotId;
  final Map<DecimalId, int> stockOverrideByItemId;
  final Set<String> claimedRewardIds;
  final Map<DecimalId, int> remainingNeedOverrideByItemId;
  final List<SolverLock> locks;
}
