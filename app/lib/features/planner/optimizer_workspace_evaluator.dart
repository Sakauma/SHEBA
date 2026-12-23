// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:sheba_adapter_solver_js/sheba_adapter_solver_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import '../../shell/workspace_models.dart';
import 'planner_input_identity.dart';
import 'planner_models.dart';

/// Callback resolving the active [PlannerProblemContext] for a tab evaluation.
/// Returning `null` indicates that the account/tab has no compiled solver input
/// yet, causing [OptimizerWorkspaceEvaluator] to return an honest `waitingData`
/// result with zero fabricated figures.
typedef PlannerProblemProvider = PlannerProblemContext? Function(
  RequestContext context,
  PlanDraftConfig draft,
);

/// Production [WorkspaceEvaluatorPort] backed by [SolverJobCoordinator] and
/// [QuickJsSolverWorker] (`docs/handoff/02-OPTIMIZER.md` § P4.05).
///
/// Guarantees:
/// - Solves the user's current budget point FIRST before populating the
///   marginal curve.
/// - Caches `SHEBA.curve` results per `(inputHash, options, budgetsGrid)`.
/// - Derives per-step deltas strictly by differencing `plan.steps[i].after`.
/// - Runs [ConflictExplainer] on cloned inputs when `plan == null` without
///   mutating user locks.
/// - Returns honest `waitingData` with zero fake figures when no compiled
///   problem context is available.
final class OptimizerWorkspaceEvaluator implements WorkspaceEvaluatorPort {
  OptimizerWorkspaceEvaluator({
    SolverWorkerPort? worker,
    PlannerProblemProvider? problemProvider,
  }) : _injectedWorker = worker {
    _problemProvider = problemProvider;
  }

  final SolverWorkerPort? _injectedWorker;
  PlannerProblemProvider? _problemProvider;

  SolverWorkerPort? _lazyWorker;
  SolverJobCoordinator? _coordinator;
  SolverWorkerPort? _auxWorker;
  SolverJobCoordinator? _auxCoordinator;
  SolverWorkerPort? _curveWorker;
  SolverJobCoordinator? _curveCoordinator;
  final Map<String, ({String inputHash, _ResolvedSolve resolved})>
  _mainResolvedByPlan = <String, ({String inputHash, _ResolvedSolve resolved})>{};
  final Map<PlannerCurveCacheKey, List<PlanCurvePoint>> _curveCache =
      <PlannerCurveCacheKey, List<PlanCurvePoint>>{};

  int _curveCacheHits = 0;
  int _curveCacheMisses = 0;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  int get curveCacheHits => _curveCacheHits;
  int get curveCacheMisses => _curveCacheMisses;

  void setProblemProvider(PlannerProblemProvider? provider) {
    _problemProvider = provider;
  }

  SolverWorkerPort _ensureWorker() {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '规划评估器已释放。',
        causeCode: 'optimizer.evaluator_disposed',
      );
    }
    if (_injectedWorker != null) {
      return _injectedWorker;
    }
    return _lazyWorker ??= QuickJsSolverWorker();
  }

  SolverJobCoordinator _ensureCoordinator() {
    return _coordinator ??= SolverJobCoordinator(worker: _ensureWorker());
  }

  /// Secondary coordinator for comparison modes and budget curves. It never
  /// supersedes the main current-budget solve; in production it owns a
  /// separate QuickJS worker because one worker host processes one call at a
  /// time. Injected test workers are shared deliberately.
  SolverJobCoordinator _ensureAuxCoordinator() {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '规划评估器已释放。',
        causeCode: 'optimizer.evaluator_disposed',
      );
    }
    if (_auxCoordinator != null) {
      return _auxCoordinator!;
    }
    final worker = _injectedWorker ?? (_auxWorker ??= QuickJsSolverWorker());
    return _auxCoordinator = SolverJobCoordinator(worker: worker);
  }

  /// Curve points run on their own coordinator/worker so they never block or
  /// cancel the current-budget solve or a user-requested mode comparison.
  SolverJobCoordinator _ensureCurveCoordinator() {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '规划评估器已释放。',
        causeCode: 'optimizer.evaluator_disposed',
      );
    }
    if (_curveCoordinator != null) {
      return _curveCoordinator!;
    }
    final worker = _injectedWorker ?? (_curveWorker ??= QuickJsSolverWorker());
    return _curveCoordinator = SolverJobCoordinator(worker: worker);
  }

  static SolverMode toSolverMode(PlannerPreferenceMode mode) {
    return switch (mode) {
      PlannerPreferenceMode.saveApples => SolverMode.save,
      PlannerPreferenceMode.materialFirst => SolverMode.material,
      PlannerPreferenceMode.bondFirst => SolverMode.bond,
      PlannerPreferenceMode.balanced => SolverMode.balanced,
    };
  }

  @override
  Future<PlanEvaluationResult> evaluate({
    required RequestContext context,
    required PlanDraftConfig draft,
  }) async {
    if (_disposed) {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
        discarded: true,
      );
    }
    final problem = _problemProvider?.call(context, draft);
    if (problem == null) {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
      );
    }
    final hardConstraintError = problem.hardConstraintError;
    if (hardConstraintError != null) {
      final incompleteDomain =
          hardConstraintError.kind == ShebaFailureKind.noFeasibleFoundYet;
      return PlanEvaluationResult(
        stamp: context,
        status: incompleteDomain
            ? WorkspaceJobStatus.waitingData
            : WorkspaceJobStatus.conflict,
        targets: draft.targets,
        conflict: incompleteDomain ? null : hardConstraintError,
      );
    }

    final filteredRequest = PlannerInputIdentity.filterRequestForDraft(
      problem.request,
      draft,
    );
    if (filteredRequest.selectedEvents.isEmpty ||
        filteredRequest.targets.isEmpty ||
        filteredRequest.choices.isEmpty ||
        filteredRequest.windows.isEmpty) {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
      );
    }

    final options = PlannerInputIdentity.optionsForDraft(
      problem: problem,
      draft: draft,
    );
    final effectiveInputHash = PlannerInputIdentity.fingerprint(
      accountKey: context.accountKey,
      planId: context.planId ?? '',
      snapshotId: context.snapshotId,
      problem: problem,
      draft: draft,
      filteredRequest: filteredRequest,
    );
    final coordinator = _ensureCoordinator();
    final resolved = await _resolveSolve(
      context: context,
      draft: draft,
      problem: problem,
      baseRequest: filteredRequest,
      options: options,
      coordinator: coordinator,
      effectiveInputHash: effectiveInputHash,
    );
    if (resolved.kind == 'discarded') {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
        discarded: true,
      );
    }
    if (resolved.kind == 'error') {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.conflict,
        targets: draft.targets,
        conflict: resolved.error,
      );
    }
    if (resolved.kind == 'waiting') {
      return PlanEvaluationResult(
        stamp: context,
        status: WorkspaceJobStatus.waitingData,
        targets: draft.targets,
        naturalAp: DataPresence<int>.present(
          filteredRequest.windows.fold<int>(0, (sum, w) => sum + w.ap),
        ),
        remainingBudget: DataPresence<int>.present(draft.budgetUnits),
      );
    }
    if (resolved.kind == 'replayInvalid') {
      return _replayFailureResult(
        context: context,
        draft: draft,
        problem: problem,
        request: filteredRequest,
        violations: resolved.rejectedViolations.isNotEmpty
            ? resolved.rejectedViolations
            : resolved.replayViolations,
        attemptedBranches: resolved.attemptedBranches,
        branchSpaceTruncated: resolved.branchSpaceTruncated,
      );
    }
    final response = resolved.response!;

    // 3. Run ConflictExplainer on cloned inputs whenever plan == null.
    ConflictAnalysis? conflictAnalysis;
    if (problem.rewardBranches.length <= 1 &&
        response.plan == null &&
        (response.status == 'infeasible' || response.status == 'unknown')) {
      final worker = _ensureWorker();
      var probeSeq = 900000;
      conflictAnalysis = await ConflictExplainer.analyze(
        originalRequest: filteredRequest,
        response: response,
        options: options,
        probeSolve: (counterfactualReq, probeOpts) async {
          final probeJson = counterfactualReq.toCanonicalJson();
          final probeHash = _stableHexHash(probeJson);
          final probeStamp = SolverJobStamp(
            requestId: ++probeSeq,
            accountKey: context.accountKey,
            snapshotId: context.snapshotId,
            planRevision: problem.planRevision,
            dataVersion: problem.dataVersion,
            ruleVersion: problem.ruleVersion,
            inputHash: probeHash,
          );
          return worker.solve(
            SolverJobRequest(
              stamp: probeStamp,
              inputJson: Map<String, Object?>.from(
                jsonDecode(probeJson) as Map,
              ),
              options: probeOpts,
            ),
          );
        },
      );
    }

    // 4. Budget curve through the exact same solve + replay + branch choice.
    _mainResolvedByPlan['${context.accountKey.value}|${context.planId ?? ''}'] = (
      inputHash: effectiveInputHash,
      resolved: resolved,
    );
    // Small problems finish their curve inline on the already-warm main
    // worker. Large candidate spaces return the first replay-valid plan
    // immediately and compute the curve lazily on its own coordinator/worker.
    var inlineCurve = const <PlanCurvePoint>[];
    var inlineCurveFromCache = false;
    if (_shouldComputeCurveInline(problem, filteredRequest, draft)) {
      final inline = await _computeUnifiedCurve(
        context: context,
        draft: draft,
        problem: problem,
        baseRequest: filteredRequest,
        baseOptions: options,
        effectiveInputHash: effectiveInputHash,
        mainResolved: resolved,
        coordinatorOverride: coordinator,
      );
      if (inline == null) {
        return PlanEvaluationResult(
          stamp: context,
          status: WorkspaceJobStatus.waitingData,
          targets: draft.targets,
          discarded: true,
        );
      }
      inlineCurve = inline.points;
      inlineCurveFromCache = inline.fromCache;
    }

    final built = _buildEvaluationResult(
      context: context,
      draft: draft,
      problem: problem,
      request: filteredRequest,
      response: response,
      curvePoints: inlineCurve,
      curveFromCache: inlineCurveFromCache,
      conflictAnalysis: conflictAnalysis,
      solverStamp: response.stamp,
      rewardBranchId: resolved.branchId,
      rewardBranchDescription: resolved.branchDescription,
      immediateShopItems: resolved.immediateShopItems,
      immediateShopApples: resolved.immediateShopApples,
      replayViolations: resolved.replayViolations,
      rewardBranchesEvaluated: resolved.branchesEvaluated,
      rewardBranchWasTruncated: resolved.branchSpaceTruncated,
    );
    return built;
  }

  static bool _shouldComputeCurveInline(
    PlannerProblemContext problem,
    SolverRequest request,
    PlanDraftConfig draft,
  ) {
    // Small deterministic problems keep the eager curve. Larger candidate
    // spaces or many budget grid points defer marginal-chart work so the
    // first usable plan at the *current* budget is never blocked by solving
    // every other budget point on the main path.
    final step = math.max(1, draft.budgetStep);
    final gridPoints = (math.max(0, draft.maxBudgetUnits) ~/ step) + 1;
    return request.choices.length <= 200 &&
        problem.rewardBranches.length <= 1 &&
        request.choices.length * gridPoints <= 4000;
  }

  /// Computes the budget curve for the same draft on a dedicated coordinator.
  /// The first current-budget point reuses the already replayed main result;
  /// all other points go through the same solve + replay + branch selection.
  /// Returns null when the problem is incomplete or the work was superseded.
  Future<({List<PlanCurvePoint> points, bool fromCache})?> evaluateCurve({
    required RequestContext context,
    required PlanDraftConfig draft,
  }) async {
    if (_disposed) {
      return null;
    }
    final problem = _problemProvider?.call(context, draft);
    if (problem == null) {
      return null;
    }
    final filteredRequest = PlannerInputIdentity.filterRequestForDraft(
      problem.request,
      draft,
    );
    if (filteredRequest.selectedEvents.isEmpty ||
        filteredRequest.targets.isEmpty ||
        filteredRequest.choices.isEmpty ||
        filteredRequest.windows.isEmpty) {
      return null;
    }
    final options = PlannerInputIdentity.optionsForDraft(
      problem: problem,
      draft: draft,
    );
    final effectiveInputHash = PlannerInputIdentity.fingerprint(
      accountKey: context.accountKey,
      planId: context.planId ?? '',
      snapshotId: context.snapshotId,
      problem: problem,
      draft: draft,
      filteredRequest: filteredRequest,
    );
    final key = '${context.accountKey.value}|${context.planId ?? ''}';
    final cachedMain = _mainResolvedByPlan[key];
    final mainResolved = cachedMain != null &&
            cachedMain.inputHash == effectiveInputHash
        ? cachedMain.resolved
        : null;
    return _computeUnifiedCurve(
      context: context,
      draft: draft,
      problem: problem,
      baseRequest: filteredRequest,
      baseOptions: options,
      effectiveInputHash: effectiveInputHash,
      mainResolved: mainResolved,
    );
  }

  /// Stops only in-flight curve work; the main solve and comparison stay
  /// untouched.
  Future<void> cancelCurveActive() async {
    if (_disposed) {
      return;
    }
    if (_curveCoordinator?.activeStamp != null) {
      try {
        await _curveCoordinator!.cancelActive();
      } on ShebaError catch (error) {
        if (error.kind != ShebaFailureKind.userCanceled) {
          rethrow;
        }
      }
    }
  }

  /// Single semantic solver entry shared by the main result, mode comparison,
  /// replanning and every budget-curve point. It always:
  /// 1. evaluates ALL legal reward branches for the draft,
  /// 2. replays every produced plan before it can be compared/adopted/plotted,
  /// 3. ranks only replay-valid branches on one normalized scale.
  Future<_ResolvedSolve> _resolveSolve({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerProblemContext problem,
    required SolverRequest baseRequest,
    required SolverOptions options,
    required SolverJobCoordinator coordinator,
    required String effectiveInputHash,
  }) async {
    final branches = problem.rewardBranches;
    if (branches.length > 1) {
      return _resolveRewardBranches(
        context: context,
        draft: draft,
        problem: problem,
        baseRequest: baseRequest,
        options: options,
        coordinator: coordinator,
        effectiveInputHash: effectiveInputHash,
      );
    }
    final SolverRequest request = baseRequest;
    if (request.choices.isEmpty || request.windows.isEmpty) {
      return _ResolvedSolve(kind: 'waiting');
    }
    final inputJson = request.toCanonicalJson();
    final inputMap = Map<String, Object?>.from(jsonDecode(inputJson) as Map);
    final solveStamp = SolverJobStamp(
      requestId: coordinator.latestRequestId + 1,
      accountKey: context.accountKey,
      snapshotId: context.snapshotId,
      planRevision: problem.planRevision,
      dataVersion: problem.dataVersion,
      ruleVersion: problem.ruleVersion,
      inputHash: effectiveInputHash,
    );
    final solveOutcome = await coordinator.submitSolve(
      SolverJobRequest(
        stamp: solveStamp,
        inputJson: inputMap,
        options: options,
      ),
    );
    if (solveOutcome.status == SolverOutcomeStatus.staleDiscarded ||
        solveOutcome.status == SolverOutcomeStatus.canceled) {
      return _ResolvedSolve(kind: 'discarded');
    }
    if (solveOutcome.error != null) {
      return _ResolvedSolve(kind: 'error', error: solveOutcome.error);
    }
    final response = solveOutcome.response;
    if (solveOutcome.status != SolverOutcomeStatus.accepted ||
        response == null) {
      return _ResolvedSolve(kind: 'discarded');
    }
    if ((problem.restrictedByMissingActMax ||
            problem.candidateGenerationTruncated ||
            problem.rewardBranchesTruncated) &&
        response.plan == null) {
      return _ResolvedSolve(kind: 'waiting', response: response);
    }
    final singleOption = branches.isEmpty ? null : branches.first;
    if (response.plan != null) {
      final replay = CashflowReplayVerifier.verify(
        bundle:
            singleOption?.bundle ??
            _verificationOnlyBundle(problem, request),
        response: response,
        requestOverride: request,
        questProfileByChoiceId:
            singleOption?.questProfilesByChoiceId ??
            const <String, QuestProfile>{},
        grossLimit: options.grossLimit,
        appleCountLimit: options.appleCountLimit,
      );
      if (!replay.isValid) {
        return _ResolvedSolve(
          kind: 'replayInvalid',
          replayViolations: replay.violations,
          attemptedBranches: 1,
          branchSpaceTruncated: problem.rewardBranchesTruncated,
        );
      }
    }
    var effectiveResponse = response;
    var immediateItems = const <String, int>{};
    var immediateApples = const <String, int>{};
    if (response.plan != null && singleOption != null) {
      effectiveResponse = SolverSolveResponse(
        stamp: response.stamp,
        status: response.status,
        exhaustive: response.exhaustive,
        truncated: response.truncated,
        pruned: response.pruned,
        visited: response.visited,
        skipped: response.skipped,
        plan: _includeImmediateRewardsInPlan(
          plan: response.plan!,
          branch: singleOption.branch,
          branchBundle: singleOption.bundle,
          problem: problem,
        ),
        closest: response.closest,
        beforeSwitchReduction: response.beforeSwitchReduction,
        frontier: response.frontier,
        rawResult: response.rawResult,
      );
      immediateItems = <String, int>{
        for (final e in singleOption.branch.immediateShopItems.entries)
          e.key.value: e.value,
      };
      immediateApples = <String, int>{
        for (final e in singleOption.branch.immediateShopApples.entries)
          e.key.code: e.value,
      };
    }
    return _ResolvedSolve(
      kind: 'resolved',
      response: effectiveResponse,
      branchId: singleOption?.branch.branchId,
      branchDescription: singleOption?.branch.description,
      immediateShopItems: immediateItems,
      immediateShopApples: immediateApples,
      branchesEvaluated: singleOption == null ? 0 : 1,
      branchSpaceTruncated: problem.rewardBranchesTruncated,
    );
  }

  Future<_ResolvedSolve> _resolveRewardBranches({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerProblemContext problem,
    required SolverRequest baseRequest,
    required SolverOptions options,
    required SolverJobCoordinator coordinator,
    required String effectiveInputHash,
  }) async {
    final results = <BranchSolveResult>[];
    final verifiedReplay = <String, CashflowReplayReport>{};
    final rejectedBranchViolations = <String>[];
    final optionByBranchId = <String, PlannerRewardBranchOption>{};
    for (final option in problem.rewardBranches) {
      final branchRequest = PlannerInputIdentity.filterRequestForDraft(
        option.bundle.request,
        draft,
      );
      if (branchRequest.choices.isEmpty || branchRequest.windows.isEmpty) {
        continue;
      }
      final branchInputJson = branchRequest.toCanonicalJson();
      final branchInputMap = Map<String, Object?>.from(
        jsonDecode(branchInputJson) as Map,
      );
      final stamp = SolverJobStamp(
        requestId: coordinator.latestRequestId + 1,
        accountKey: context.accountKey,
        snapshotId: context.snapshotId,
        planRevision: problem.planRevision,
        dataVersion: problem.dataVersion,
        ruleVersion: problem.ruleVersion,
        inputHash: effectiveInputHash,
      );
      final outcome = await coordinator.submitSolve(
        SolverJobRequest(
          stamp: stamp,
          inputJson: branchInputMap,
          options: options,
        ),
      );
      if (outcome.status == SolverOutcomeStatus.staleDiscarded ||
          outcome.status == SolverOutcomeStatus.canceled) {
        return _ResolvedSolve(kind: 'discarded');
      }
      if (outcome.error != null) {
        return _ResolvedSolve(kind: 'error', error: outcome.error);
      }
      final response = outcome.response;
      if (outcome.status != SolverOutcomeStatus.accepted || response == null) {
        return _ResolvedSolve(kind: 'discarded');
      }
      if (response.plan != null) {
        final replay = CashflowReplayVerifier.verify(
          bundle: option.bundle,
          response: response,
          requestOverride: branchRequest,
          questProfileByChoiceId: option.questProfilesByChoiceId,
          grossLimit: options.grossLimit,
          appleCountLimit: options.appleCountLimit,
        );
        if (!replay.isValid) {
          rejectedBranchViolations.addAll(
            replay.violations.map((v) => '${option.branch.branchId}: $v'),
          );
          // Invalid replay evidence is excluded BEFORE branch comparison and
          // can never be selected as a candidate or adopted.
          continue;
        }
        verifiedReplay[option.branch.branchId] = replay;
      }
      results.add(BranchSolveResult(branch: option.branch, response: response));
      optionByBranchId[option.branch.branchId] = option;
    }
    if (results.isEmpty) {
      if (rejectedBranchViolations.isNotEmpty) {
        return _ResolvedSolve(
          kind: 'replayInvalid',
          rejectedViolations: rejectedBranchViolations,
          attemptedBranches: problem.rewardBranches.length,
          branchSpaceTruncated: problem.rewardBranchesTruncated,
        );
      }
      return _ResolvedSolve(kind: 'waiting');
    }
    final originalNeeds = <DecimalId, int>{
      for (final target in baseRequest.targets)
        DecimalId(target.id): (target.need / problem.scaleForItem(target.id))
            .ceil(),
    };
    final fallbackScale = problem.rewardBranches.first.bundle.scaleTable;
    final branchSpaceIncomplete =
        problem.rewardBranchesTruncated ||
        rejectedBranchViolations.isNotEmpty;
    final selectedOutcome = RewardCompiler.selectBestBranch(
      results: results,
      originalTargetNeeds: originalNeeds,
      scaleTable: fallbackScale,
      wasTruncated: branchSpaceIncomplete,
      mode: options.mode,
      scaleTableResolver: (result) =>
          optionByBranchId[result.branch.branchId]?.bundle.scaleTable ??
          fallbackScale,
    );
    final selected = selectedOutcome.selected;
    if (selected == null) {
      if (rejectedBranchViolations.isNotEmpty) {
        return _ResolvedSolve(
          kind: 'replayInvalid',
          rejectedViolations: rejectedBranchViolations,
          attemptedBranches: problem.rewardBranches.length,
          branchSpaceTruncated: problem.rewardBranchesTruncated,
        );
      }
      if (problem.restrictedByMissingActMax ||
          problem.candidateGenerationTruncated ||
          problem.rewardBranchesTruncated ||
          selectedOutcome.effectiveStatus == 'unknown') {
        return _ResolvedSolve(kind: 'waiting');
      }
      final baseResponse = results.first.response;
      final failedResponse = SolverSolveResponse(
        stamp: baseResponse.stamp,
        status: selectedOutcome.effectiveStatus,
        exhaustive: false,
        truncated: baseResponse.truncated || problem.rewardBranchesTruncated,
        pruned: baseResponse.pruned,
        visited: results.fold<int>(0, (sum, r) => sum + r.response.visited),
        skipped: baseResponse.skipped,
        frontier: const <Map<String, Object?>>[],
        rawResult: baseResponse.rawResult,
      );
      return _ResolvedSolve(
        kind: 'resolved',
        response: failedResponse,
        branchesEvaluated: results.length,
        branchSpaceTruncated: branchSpaceIncomplete,
      );
    }
    final option = optionByBranchId[selected.branch.branchId]!;
    final selectedResponse = selected.response;
    final replay = verifiedReplay[selected.branch.branchId]!;
    final effectiveStatus = selectedOutcome.effectiveStatus;
    final enrichedPlan = _includeImmediateRewardsInPlan(
      plan: selectedResponse.plan!,
      branch: option.branch,
      branchBundle: option.bundle,
      problem: problem,
    );
    final effectiveResponse = SolverSolveResponse(
      stamp: selectedResponse.stamp,
      status: effectiveStatus,
      exhaustive: effectiveStatus == 'optimal' && selectedResponse.exhaustive,
      truncated: selectedResponse.truncated,
      pruned: selectedResponse.pruned,
      visited: selectedResponse.visited,
      skipped: selectedResponse.skipped,
      plan: enrichedPlan,
      closest: selectedResponse.closest,
      beforeSwitchReduction: selectedResponse.beforeSwitchReduction,
      frontier: selectedResponse.frontier,
      rawResult: selectedResponse.rawResult,
    );
    return _ResolvedSolve(
      kind: 'resolved',
      response: effectiveResponse,
      branchId: option.branch.branchId,
      branchDescription: option.branch.description,
      immediateShopItems: <String, int>{
        for (final e in option.branch.immediateShopItems.entries)
          e.key.value: e.value,
      },
      immediateShopApples: <String, int>{
        for (final e in option.branch.immediateShopApples.entries)
          e.key.code: e.value,
      },
      replayViolations: replay.violations,
      branchesEvaluated: results.length,
      branchSpaceTruncated: branchSpaceIncomplete,
    );
  }

  String _curveInputIdentity(
    PlannerProblemContext problem,
    PlanDraftConfig draft,
    SolverRequest filteredRequest,
  ) {
    final parts = <String>[
      problem.dataVersion,
      problem.ruleVersion,
      '${problem.planRevision}',
      problem.evaluationTimeUtc?.toUtc().toIso8601String() ?? '',
      filteredRequest.toCanonicalJson(),
      '${problem.rewardBranchesTruncated}',
      '${problem.candidateGenerationTruncated}',
      '${problem.restrictedByMissingActMax}',
      for (final option in problem.rewardBranches)
        '${option.branch.branchId}|${option.branch.description}|'
            '${option.branch.immediateShopItems.entries.map((e) => '${e.key.value}:${e.value}').join(',')}|'
            '${option.branch.immediateShopApples.entries.map((e) => '${e.key.code}:${e.value}').join(',')}|'
            '${PlannerInputIdentity.filterRequestForDraft(option.bundle.request, draft).toCanonicalJson()}',
    ];
    return _stableHexHash(parts.join('\u0001'));
  }

  Future<({List<PlanCurvePoint> points, bool fromCache})?>
  _computeUnifiedCurve({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerProblemContext problem,
    required SolverRequest baseRequest,
    required SolverOptions baseOptions,
    required String effectiveInputHash,
    _ResolvedSolve? mainResolved,
    SolverJobCoordinator? coordinatorOverride,
  }) async {
    final budgetsUnits = _buildBudgetGridUnits(
      maxBudgetUnits: draft.maxBudgetUnits,
      stepUnits: draft.budgetStep,
      currentUnits: draft.budgetUnits,
    );
    final pieceBudget = draft.budgetUnitLabel.contains('枚');
    final cacheKey = PlannerCurveCacheKey(
      inputHash: _curveInputIdentity(problem, draft, baseRequest),
      mode: baseOptions.mode,
      stonesFirst: baseOptions.stonesFirst,
      switchLoss: baseOptions.switchLoss,
      beam: problem.beam,
      maxNodes: problem.maxNodes,
      appleCountAxis: pieceBudget,
      budgetsSignature: budgetsUnits.join(','),
    );
    final cached = _curveCache[cacheKey];
    if (cached != null) {
      _curveCacheHits++;
      return (points: cached, fromCache: true);
    }
    _curveCacheMisses++;
    final aux = coordinatorOverride ?? _ensureCurveCoordinator();
    final points = <PlanCurvePoint>[];
    for (final budget in budgetsUnits) {
      final pointOptions = SolverOptions(
        mode: baseOptions.mode,
        stonesFirst: baseOptions.stonesFirst,
        switchLoss: baseOptions.switchLoss,
        grossLimit: pieceBudget ? null : budget,
        appleCountLimit: pieceBudget ? budget : null,
        beam: baseOptions.beam,
        maxNodes: baseOptions.maxNodes,
        weights: baseOptions.weights,
      );
      // The current budget point was already solved and replayed for the main
      // result; reuse that evidence instead of paying for an identical solve.
      final resolved =
          mainResolved != null &&
              mainResolved.kind == 'resolved' &&
              _sameSolverOptions(pointOptions, baseOptions)
          ? mainResolved
          : await _resolveSolve(
              context: context,
              draft: draft,
              problem: problem,
              baseRequest: baseRequest,
              options: pointOptions,
              coordinator: aux,
              effectiveInputHash: effectiveInputHash,
            );
      if (resolved.kind == 'discarded') {
        // Superseded/cancelled curve work must never be recorded as a zero
        // (infeasible) point or cached.
        return null;
      }
      final plan = resolved.kind == 'resolved'
          ? resolved.response?.plan
          : null;
      if (plan == null) {
        points.add(
          PlanCurvePoint(
            budgetUnits: budget,
            totalRuns: 0,
            totalAp: 0,
            materialRate: 0,
            effectiveBond: 0,
            bondQuartz: 0,
          ),
        );
      } else {
        points.add(
          PlanCurvePoint(
            budgetUnits: budget,
            totalRuns: _asInt(plan['runs']),
            totalAp: _asInt(plan['usedAp']),
            materialRate: _computeMaterialRate(plan, baseRequest),
            effectiveBond: _asInt(plan['totalBond']),
            bondQuartz: _asInt(plan['stones']),
          ),
        );
      }
    }
    _curveCache[cacheKey] = points;
    return (points: points, fromCache: false);
  }

  static bool _sameSolverOptions(SolverOptions a, SolverOptions b) {
    if (a.mode != b.mode ||
        a.beam != b.beam ||
        a.maxNodes != b.maxNodes ||
        a.grossLimit != b.grossLimit ||
        a.appleCountLimit != b.appleCountLimit ||
        a.stonesFirst != b.stonesFirst ||
        a.switchLoss != b.switchLoss ||
        a.weights.length != b.weights.length) {
      return false;
    }
    for (var i = 0; i < a.weights.length; i++) {
      if (a.weights[i] != b.weights[i]) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object?> _includeImmediateRewardsInPlan({
    required Map<String, Object?> plan,
    required CompiledRewardBranch branch,
    required CompiledSolverBundle branchBundle,
    required PlannerProblemContext problem,
  }) {
    final convertedMaterials = <String, Object?>{};
    final rawMaterials = _asMap(plan['materials']);
    for (final entry in rawMaterials.entries) {
      final baseScale = problem.scaleForItem(entry.key);
      final branchScale = branchBundle.scaleTable[entry.key]?.scale ?? 1;
      final scaledValue = _asInt(entry.value);
      convertedMaterials[entry.key] = branchScale == baseScale
          ? scaledValue
          : (scaledValue * baseScale / branchScale).round();
    }
    for (final entry in branch.immediateShopItems.entries) {
      final id = entry.key.value;
      convertedMaterials[id] =
          _asInt(convertedMaterials[id]) +
          entry.value * problem.scaleForItem(id);
    }
    final convertedSteps = <Object?>[];
    for (final rawStep
        in (plan['steps'] as List<Object?>?) ?? const <Object?>[]) {
      final step = Map<String, Object?>.from(_asMap(rawStep));
      final after = Map<String, Object?>.from(_asMap(step['after']));
      if (after['materials'] is Map<Object?, Object?>) {
        final afterMaterials = _asMap(after['materials']);
        after['materials'] = <String, Object?>{
          for (final entry in afterMaterials.entries)
            entry.key: () {
              final baseScale = problem.scaleForItem(entry.key);
              final branchScale =
                  branchBundle.scaleTable[entry.key]?.scale ?? 1;
              final value = _asInt(entry.value);
              return branchScale == baseScale
                  ? value
                  : (value * baseScale / branchScale).round();
            }(),
        };
      }
      step['after'] = after;
      convertedSteps.add(step);
    }
    return <String, Object?>{
      ...plan,
      'materials': convertedMaterials,
      'steps': convertedSteps,
    };
  }

  /// Solves an alternate [PlannerPreferenceMode] on the same frozen problem
  /// context for side-by-side comparison without mutating the active tab.
  /// Uses the exact same multi-branch solve, replay gate, selection and payload
  /// mapping as the main result; only the ranking mode differs.
  Future<PlannerComparisonSnapshot?> evaluateModeForComparison({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerPreferenceMode comparisonMode,
  }) async {
    if (_disposed) {
      return null;
    }
    final problem = _problemProvider?.call(context, draft);
    if (problem == null) {
      return null;
    }
    final filteredRequest = PlannerInputIdentity.filterRequestForDraft(
      problem.request,
      draft,
    );
    if (filteredRequest.selectedEvents.isEmpty ||
        filteredRequest.targets.isEmpty ||
        filteredRequest.choices.isEmpty ||
        filteredRequest.windows.isEmpty) {
      return null;
    }
    final baseOptions = PlannerInputIdentity.optionsForDraft(
      problem: problem,
      draft: draft,
    );
    final options = SolverOptions(
      mode: toSolverMode(comparisonMode),
      stonesFirst: baseOptions.stonesFirst,
      switchLoss: baseOptions.switchLoss,
      grossLimit: baseOptions.grossLimit,
      appleCountLimit: baseOptions.appleCountLimit,
      beam: baseOptions.beam,
      maxNodes: baseOptions.maxNodes,
      weights: baseOptions.weights,
    );
    final effectiveInputHash = PlannerInputIdentity.fingerprint(
      accountKey: context.accountKey,
      planId: context.planId ?? '',
      snapshotId: context.snapshotId,
      problem: problem,
      draft: draft,
      filteredRequest: filteredRequest,
    );
    final resolved = await _resolveSolve(
      context: context,
      draft: draft,
      problem: problem,
      baseRequest: filteredRequest,
      options: options,
      coordinator: _ensureAuxCoordinator(),
      effectiveInputHash: effectiveInputHash,
    );
    if (resolved.kind == 'discarded') {
      return null;
    }
    PlannerComparisonSnapshot emptySnapshot(String status) =>
        PlannerComparisonSnapshot(
          label: comparisonMode.label,
          solverStatus: status,
          hasPlan: false,
          runs: 0,
          usedAp: 0,
          grossAppleAp: 0,
          returnedAppleAp: 0,
          netAppleAp: 0,
          swaps: 0,
          materialRate: 0,
          totalBond: 0,
          weightedBond: 0,
          stones: 0,
        );
    if (resolved.kind == 'error') {
      return emptySnapshot('error');
    }
    if (resolved.kind == 'waiting') {
      return emptySnapshot('unknown');
    }
    if (resolved.kind == 'replayInvalid') {
      return emptySnapshot('replay_invalid');
    }
    final response = resolved.response!;
    if (response.plan == null) {
      return emptySnapshot(response.status);
    }
    final result = _buildEvaluationResult(
      context: context,
      draft: draft,
      problem: problem,
      request: filteredRequest,
      response: response,
      curvePoints: const <PlanCurvePoint>[],
      curveFromCache: false,
      conflictAnalysis: null,
      solverStamp: response.stamp,
      rewardBranchId: resolved.branchId,
      rewardBranchDescription: resolved.branchDescription,
      immediateShopItems: resolved.immediateShopItems,
      immediateShopApples: resolved.immediateShopApples,
      replayViolations: resolved.replayViolations,
      rewardBranchesEvaluated: resolved.branchesEvaluated,
      rewardBranchWasTruncated: resolved.branchSpaceTruncated,
    );
    final payload = result.solverPayload;
    if (payload == null || !payload.hasPlan) {
      return emptySnapshot(payload?.solverStatus ?? 'unknown');
    }
    return payload.toComparisonSnapshot(comparisonMode.label);
  }

  Future<void> cancelActive() async {
    if (_coordinator?.activeStamp != null) {
      await _coordinator!.cancelActive();
    }
    if (_auxCoordinator?.activeStamp != null) {
      await _auxCoordinator!.cancelActive();
    }
    if (_curveCoordinator?.activeStamp != null) {
      await _curveCoordinator!.cancelActive();
    }
  }

  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) {
      return existing;
    }
    _disposed = true;
    final future = _performDispose();
    _disposeFuture = future;
    return future;
  }

  Future<void> _performDispose() async {
    _curveCache.clear();
    _mainResolvedByPlan.clear();
    final curveCoordinator = _curveCoordinator;
    final curveWorker = _curveWorker;
    final auxCoordinator = _auxCoordinator;
    final auxWorker = _auxWorker;
    final coordinator = _coordinator;
    final lazyWorker = _lazyWorker;
    _curveCoordinator = null;
    _curveWorker = null;
    _auxCoordinator = null;
    _auxWorker = null;
    _coordinator = null;
    _lazyWorker = null;
    Future<void> release(
      SolverJobCoordinator? coordinator,
      SolverWorkerPort? worker,
    ) async {
      if (coordinator != null) {
        await coordinator.dispose();
      } else if (worker != null) {
        await worker.dispose();
      }
    }
    Object? firstError;
    StackTrace? firstStack;
    for (final entry in <({SolverJobCoordinator? c, SolverWorkerPort? w})>[
      (c: curveCoordinator, w: curveWorker),
      (c: auxCoordinator, w: auxWorker),
      (c: coordinator, w: lazyWorker),
    ]) {
      try {
        await release(entry.c, entry.w);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  /// Synchronous owner teardown used by [WorkspaceController.dispose]: abort
  /// all workers now and close their ports/isolates without leaving timers.
  void disposeNow() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _curveCache.clear();
    _mainResolvedByPlan.clear();
    final curveCoordinator = _curveCoordinator;
    final curveWorker = _curveWorker;
    final auxCoordinator = _auxCoordinator;
    final auxWorker = _auxWorker;
    final coordinator = _coordinator;
    final lazyWorker = _lazyWorker;
    _curveCoordinator = null;
    _curveWorker = null;
    _auxCoordinator = null;
    _auxWorker = null;
    _coordinator = null;
    _lazyWorker = null;
    final aborted = <SolverWorkerPort>{};
    for (final owned in <SolverJobCoordinator?>[
      curveCoordinator,
      auxCoordinator,
      coordinator,
    ]) {
      if (owned != null) {
        aborted.add(owned.worker);
        owned.disposeNow();
      }
    }
    for (final worker in <SolverWorkerPort?>[
      curveWorker,
      auxWorker,
      lazyWorker,
    ]) {
      if (worker == null || aborted.contains(worker)) {
        continue;
      }
      aborted.add(worker);
      if (worker is SyncAbortableSolverWorker) {
        (worker as SyncAbortableSolverWorker).abortSync();
      } else {
        unawaited(worker.dispose().catchError((Object _) {}));
      }
    }
    _disposeFuture ??= Future<void>.value();
  }

  List<int> _buildBudgetGridUnits({
    required int maxBudgetUnits,
    required int stepUnits,
    required int currentUnits,
  }) {
    final safeMax = math.max(0, maxBudgetUnits);
    final safeStep = math.max(1, stepUnits);
    final points = <int>{0, safeMax};
    // Keep grid compact (<= 17 discrete points) for fast interactive curves.
    final effectiveStep = safeMax > safeStep * 16
        ? (safeMax / 12).ceil()
        : safeStep;
    for (var b = 0; b <= safeMax; b += effectiveStep) {
      points.add(b);
    }
    if (currentUnits >= 0 && currentUnits <= safeMax) {
      points.add(currentUnits);
    }
    final sorted = points.toList()..sort();
    return sorted;
  }

  PlanEvaluationResult _buildEvaluationResult({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerProblemContext problem,
    required SolverRequest request,
    required SolverSolveResponse response,
    required List<PlanCurvePoint> curvePoints,
    required bool curveFromCache,
    required ConflictAnalysis? conflictAnalysis,
    required SolverJobStamp solverStamp,
    String? rewardBranchId,
    String? rewardBranchDescription,
    Map<String, int> immediateShopItems = const <String, int>{},
    Map<String, int> immediateShopApples = const <String, int>{},
    List<String> replayViolations = const <String>[],
    int rewardBranchesEvaluated = 0,
    bool rewardBranchWasTruncated = false,
  }) {
    final plan = response.plan;
    final naturalApTotal = request.windows.fold<int>(0, (sum, w) => sum + w.ap);
    final isRestricted = problem.restrictedByMissingActMax;
    final isCandidateTruncated = problem.candidateGenerationTruncated;
    final effectiveSolverStatus =
        (isRestricted || isCandidateTruncated) && response.status == 'optimal'
        ? 'candidate'
        : response.status;
    final effectiveExhaustive =
        response.exhaustive &&
        !((isRestricted || isCandidateTruncated) &&
            response.status == 'optimal');

    final jobStatus = switch (effectiveSolverStatus) {
      'optimal' => WorkspaceJobStatus.provenOptimal,
      'candidate' => WorkspaceJobStatus.currentBest,
      'infeasible' || 'unknown' => WorkspaceJobStatus.conflict,
      _ => WorkspaceJobStatus.waitingData,
    };

    if (plan == null) {
      final closest = response.closest;
      final closestMissing = <String, double>{};
      if (closest != null) {
        final rawMissing = _asMap(closest['missing']);
        for (final entry in rawMissing.entries) {
          final scale = problem.scaleForItem(entry.key);
          closestMissing[entry.key] = _asNum(entry.value) / scale;
        }
      }
      final payload = PlannerSolverPayload(
        solverStatus: effectiveSolverStatus,
        isExhaustive: effectiveExhaustive,
        hasPlan: false,
        grossAppleAp: 0,
        returnedAppleAp: 0,
        netAppleAp: 0,
        leftAp: 0,
        swaps: 0,
        totalBond: 0,
        weightedBond: 0,
        stones: 0,
        materialRate: 0,
        curveFromCache: curveFromCache,
        closestRuns: closest == null ? null : _asInt(closest['runs']),
        closestUsedAp: closest == null ? null : _asInt(closest['usedAp']),
        closestMissingByItem: closestMissing,
        conflictAnalysis: conflictAnalysis,
        skipped: response.skipped,
        solverRequestId: solverStamp.requestId,
        solverAccountKey: solverStamp.accountKey.value,
        solverSnapshotId: solverStamp.snapshotId,
        solverPlanRevision: solverStamp.planRevision,
        solverDataVersion: solverStamp.dataVersion,
        solverRuleVersion: solverStamp.ruleVersion,
        solverInputHash: solverStamp.inputHash,
        itemNames: problem.itemNames,
        rewardBranchId: rewardBranchId,
        rewardBranchDescription: rewardBranchDescription,
        immediateShopItems: immediateShopItems,
        immediateShopApples: immediateShopApples,
        replayViolations: replayViolations,
        rewardBranchesEvaluated: rewardBranchesEvaluated,
        rewardBranchWasTruncated: rewardBranchWasTruncated,
      );
      return PlanEvaluationResult(
        stamp: context,
        status: jobStatus,
        curve: curvePoints,
        rows: const <PlanSegmentRow>[],
        targets: _buildTargetLines(
          request: request,
          draftTargets: draft.targets,
          problem: problem,
          materialsMap: closest == null
              ? const <String, Object?>{}
              : _asMap(closest['materials']),
        ),
        naturalAp: DataPresence<int>.present(naturalApTotal),
        actualSpent: const DataPresence<int>.missing(),
        remainingBudget: DataPresence<int>.present(draft.budgetUnits),
        conflict: ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: response.status == 'unknown'
              ? '搜索达到上限，尚未找到可行方案'
              : '当前硬目标与约束冲突，无法生成可执行方案',
          nextAction: '查看下方理论 AP 缺口与单约束放宽建议',
          causeCode: response.status,
        ),
        solverPayload: payload,
      );
    }

    final stepBreakdowns = _deriveStepBreakdowns(
      plan: plan,
      request: request,
      problem: problem,
    );
    final rows = <PlanSegmentRow>[
      for (final step in stepBreakdowns)
        PlanSegmentRow(
          eventName: step.eventName,
          stageName:
              '${step.windowLabel ?? step.windowId} · ${step.questName}',
          teamName: step.tea ? '${step.teamName}（茶壶）' : step.teamName,
          runs: step.runs,
          apCost: step.apDelta,
          effectiveBond: step.totalBondDelta,
        ),
    ];

    final grossAppleAp = _asInt(plan['grossAppleAp']);
    final netAppleAp = _asInt(plan['netAppleAp']);
    final returnedAppleAp = grossAppleAp - netAppleAp;
    final applesUsedMap = _asIntMap(plan['apples']);
    final pieceBudget = draft.budgetUnitLabel.contains('枚');
    final spentUnits = pieceBudget
        ? applesUsedMap.values.fold<int>(0, (sum, v) => sum + v)
        : grossAppleAp;
    final remainingUnits = math.max(0, draft.budgetUnits - spentUnits);
    final materialRate = _computeMaterialRate(plan, request);

    PlannerSwitchDelta? switchDelta;
    final rawBefore = response.beforeSwitchReduction;
    if (rawBefore != null) {
      switchDelta = PlannerSwitchDelta(
        previousSwaps: _asInt(rawBefore['switches']),
        reducedSwaps: _asInt(plan['switches']),
        previousRuns: _asInt(rawBefore['runs']),
        reducedRuns: _asInt(plan['runs']),
        previousGrossAppleAp: _asInt(rawBefore['grossAppleAp']),
        reducedGrossAppleAp: grossAppleAp,
        previousTotalBond: _asInt(rawBefore['totalBond']),
        reducedTotalBond: _asInt(plan['totalBond']),
        previousStones: _asInt(rawBefore['stones']),
        reducedStones: _asInt(plan['stones']),
      );
    }

    final payload = PlannerSolverPayload(
      solverStatus: effectiveSolverStatus,
      isExhaustive: effectiveExhaustive,
      hasPlan: true,
      grossAppleAp: grossAppleAp,
      returnedAppleAp: returnedAppleAp,
      netAppleAp: netAppleAp,
      leftAp: _asInt(plan['leftAp']),
      swaps: _asInt(plan['switches']),
      totalBond: _asInt(plan['totalBond']),
      weightedBond: _asInt(plan['weightedBond']),
      stones: _asInt(plan['stones']),
      materialRate: materialRate,
      curveFromCache: curveFromCache,
      switchDelta: switchDelta,
      stepBreakdowns: stepBreakdowns,
      applesUsed: applesUsedMap,
      applesReturned: _asIntMap(plan['returned']),
      skipped: response.skipped,
      solverRequestId: solverStamp.requestId,
      solverAccountKey: solverStamp.accountKey.value,
      solverSnapshotId: solverStamp.snapshotId,
      solverPlanRevision: solverStamp.planRevision,
      solverDataVersion: solverStamp.dataVersion,
      solverRuleVersion: solverStamp.ruleVersion,
      solverInputHash: solverStamp.inputHash,
      itemNames: problem.itemNames,
      rewardBranchId: rewardBranchId,
      rewardBranchDescription: rewardBranchDescription,
      immediateShopItems: immediateShopItems,
      immediateShopApples: immediateShopApples,
      replayViolations: replayViolations,
      rewardBranchesEvaluated: rewardBranchesEvaluated,
      rewardBranchWasTruncated: rewardBranchWasTruncated,
    );

    return PlanEvaluationResult(
      stamp: context,
      status: jobStatus,
      curve: curvePoints,
      rows: rows,
      targets: _buildTargetLines(
        request: request,
        draftTargets: draft.targets,
        problem: problem,
        materialsMap: _asMap(plan['materials']),
      ),
      naturalAp: DataPresence<int>.present(naturalApTotal),
      actualSpent: DataPresence<int>.present(spentUnits),
      remainingBudget: DataPresence<int>.present(remainingUnits),
      solverPayload: payload,
    );
  }

  /// Derives per-segment deltas strictly by differencing consecutive `after`
  /// cumulative states (`02-OPTIMIZER.md`: `after` is cumulative, NOT delta!).
  List<PlannerStepBreakdown> _deriveStepBreakdowns({
    required Map<String, Object?> plan,
    required SolverRequest request,
    required PlannerProblemContext problem,
  }) {
    final rawSteps = (plan['steps'] as List<Object?>?) ?? const <Object?>[];
    final appleApById = <String, int>{
      for (final a in request.apples) a.id: a.ap,
    };
    final choiceById = <String, SolverChoice>{
      for (final c in request.choices) c.id: c,
    };
    final personById = <String, SolverPerson>{
      for (final p in request.people) p.id: p,
    };

    var prevUsedAp = 0;
    var prevGrossAppleAp = 0;
    var prevReturnedAppleAp = 0;
    var prevApplesUsed = <String, int>{};
    var prevApplesReturned = <String, int>{};
    var prevMaterials = <String, int>{};
    var prevBond = <String, int>{};
    PlannerChoiceFormation? previousFormation;

    final breakdowns = <PlannerStepBreakdown>[];
    for (var i = 0; i < rawSteps.length; i++) {
      final stepMap = _asMap(rawSteps[i]);
      final windowId = (stepMap['window'] as String?) ?? '';
      final choiceId = (stepMap['choice'] as String?) ?? '';
      final choice = choiceById[choiceId];
      final eventId = choice?.event ?? (stepMap['event'] as String?) ?? '';
      final questId = (stepMap['quest'] as String?) ?? '';
      final teamId = (stepMap['team'] as String?) ?? '';
      final setup = (stepMap['setup'] as String?) ?? '';
      final tea = (stepMap['tea'] as bool?) ?? false;
      final runs = _asInt(stepMap['runs']);

      final after = _asMap(stepMap['after']);
      final curUsedAp = _asInt(after['usedAp']);
      final curApplesUsed = _asIntMap(after['apples']);
      final curApplesReturned = _asIntMap(after['returned']);
      final curMaterials = _asIntMap(after['materials']);
      final curBond = _asIntMap(after['bond']);

      final applesUsedDelta = _diffIntMap(curApplesUsed, prevApplesUsed);
      final applesReturnedDelta = _diffIntMap(
        curApplesReturned,
        prevApplesReturned,
      );

      final curGrossAppleAp = _sumAppleAp(curApplesUsed, appleApById);
      final curReturnedAppleAp = _sumAppleAp(curApplesReturned, appleApById);
      final grossAppleApDelta = curGrossAppleAp - prevGrossAppleAp;
      final returnedAppleApDelta = curReturnedAppleAp - prevReturnedAppleAp;
      final netAppleApDelta = grossAppleApDelta - returnedAppleApDelta;

      final apDelta = curUsedAp > prevUsedAp
          ? curUsedAp - prevUsedAp
          : (choice?.ap ?? 0) * runs;

      final rawMatDelta = _diffIntMap(curMaterials, prevMaterials);
      final materialDeltas = <String, double>{
        for (final e in rawMatDelta.entries)
          e.key: e.value / problem.scaleForItem(e.key),
      };

      final byproductDeltas = <String, double>{};
      if (choiceId.isNotEmpty && problem.byproducts.isNotEmpty) {
        for (final bp in problem.byproducts) {
          final rate = bp.ratePerRunByChoiceId[choiceId];
          if (rate != null && rate.numerator > 0) {
            final gain = (rate.numerator * runs) / rate.denominator;
            if (gain > 0) {
              byproductDeltas[bp.itemId.value] =
                  (byproductDeltas[bp.itemId.value] ?? 0) + gain;
            }
          }
        }
      }

      final bondDeltas = _diffIntMap(curBond, prevBond);

      // Compute verified unlocked bond-stone crossings in this segment.
      final crossedStones = <PlannerBondStoneCrossing>[];
      for (final entry in personById.entries) {
        final pid = entry.key;
        final beforeVal = prevBond[pid] ?? 0;
        final afterVal = curBond[pid] ?? beforeVal;
        if (afterVal <= beforeVal) {
          continue;
        }
        for (final stone in entry.value.stones) {
          if (beforeVal < stone.at && afterVal >= stone.at) {
            crossedStones.add(
              PlannerBondStoneCrossing(
                personId: pid,
                personName: problem.labelForPerson(pid),
                thresholdAt: stone.at,
                stones: stone.amount,
                windowId: windowId,
                estimatedDateUtc: problem.windowDateUtcById[windowId],
              ),
            );
          }
        }
      }

      final formation = problem.choiceFormationById[choiceId];
      final stage = problem.stageForChoice(choiceId);
      final formationChanges = i == 0 || formation == null
          ? const <PlannerFormationChange>[]
          : _formationChangesBetween(previousFormation, formation);

      breakdowns.add(
        PlannerStepBreakdown(
          stepIndex: i,
          choiceId: choiceId,
          windowId: windowId,
          eventId: eventId,
          eventName: problem.labelForEvent(eventId),
          questId: questId,
          questName: problem.questNameForChoice(choiceId, questId),
          teamId: teamId,
          teamName: problem.labelForTeam(teamId),
          setup: setup,
          windowLabel: problem.windowLabelFor(windowId),
          tea: tea,
          runs: runs,
          apDelta: apDelta,
          grossAppleApDelta: grossAppleApDelta,
          returnedAppleApDelta: returnedAppleApDelta,
          netAppleApDelta: netAppleApDelta,
          applesUsedDelta: applesUsedDelta,
          applesReturnedDelta: applesReturnedDelta,
          materialDeltas: materialDeltas,
          byproductDeltas: byproductDeltas,
          bondDeltas: bondDeltas,
          crossedStones: crossedStones,
          phase: stage?.phase,
          enemyVersion: stage?.enemyVersion,
          formation: formation,
          formationChanges: formationChanges,
        ),
      );

      prevUsedAp = curUsedAp;
      prevGrossAppleAp = curGrossAppleAp;
      prevReturnedAppleAp = curReturnedAppleAp;
      prevApplesUsed = curApplesUsed;
      prevApplesReturned = curApplesReturned;
      prevMaterials = curMaterials;
      prevBond = curBond;
      previousFormation = formation;
    }
    return breakdowns;
  }

  /// Real slot/role/CE differences between two consecutive step choices.
  /// Derived from the same stable choiceId -> compiled segment mapping that
  /// carries actual members, roles and CE instances (not bond deltas).
  static List<PlannerFormationChange> _formationChangesBetween(
    PlannerChoiceFormation? previous,
    PlannerChoiceFormation next,
  ) {
    final prevById = <int, PlannerFormationSlotState>{
      if (previous != null)
        for (final slot in previous.slots) slot.slotIndex: slot,
    };
    final nextById = <int, PlannerFormationSlotState>{
      for (final slot in next.slots) slot.slotIndex: slot,
    };
    final indices = <int>{...prevById.keys, ...nextById.keys}.toList()..sort();
    final changes = <PlannerFormationChange>[];
    for (final slotIndex in indices) {
      final before = prevById[slotIndex];
      final after = nextById[slotIndex];
      final roleLabel =
          after?.roleLabel ?? before?.roleLabel ?? '位置 ${slotIndex + 1}';
      final servantChanged =
          before?.servantId != after?.servantId ||
          before?.servantName != after?.servantName;
      final ceChanged =
          before?.ceId != after?.ceId ||
          before?.ceName != after?.ceName ||
          (before?.ceIsMlb ?? false) != (after?.ceIsMlb ?? false) ||
          (before?.ceIsSupport ?? false) != (after?.ceIsSupport ?? false);
      if (!servantChanged && !ceChanged) {
        continue;
      }
      changes.add(
        PlannerFormationChange(
          slotIndex: slotIndex,
          roleLabel: roleLabel,
          previousServantId: before?.servantId,
          previousServantName: before?.servantName,
          servantId: after?.servantId,
          servantName: after?.servantName,
          previousCeId: before?.ceId,
          previousCeName: before?.ceName,
          previousCeIsMlb: before?.ceIsMlb ?? false,
          previousCeIsSupport: before?.ceIsSupport ?? false,
          ceId: after?.ceId,
          ceName: after?.ceName,
          ceIsMlb: after?.ceIsMlb ?? false,
          ceIsSupport: after?.ceIsSupport ?? false,
        ),
      );
    }
    return changes;
  }

  List<PlanTargetLine> _buildTargetLines({
    required SolverRequest request,
    required List<PlanTargetLine> draftTargets,
    required PlannerProblemContext problem,
    required Map<String, Object?> materialsMap,
  }) {
    final stockById = <String, DataPresence<int>>{
      for (final t in draftTargets) t.itemId: t.stock,
    };
    final result = <PlanTargetLine>[];
    for (var i = 0; i < request.targets.length; i++) {
      final t = request.targets[i];
      final scale = problem.scaleForItem(t.id);
      final gainedScaled = _asNum(materialsMap[t.id]);
      result.add(
        PlanTargetLine(
          itemId: t.id,
          name: problem.labelForItem(t.id),
          stock: stockById[t.id] ?? const DataPresence<int>.missing(),
          requested: (t.need / scale).round(),
          projectedGain: gainedScaled / scale,
          colorSlot: i % 5,
        ),
      );
    }
    return result;
  }

  static double _computeMaterialRate(
    Map<String, Object?> plan,
    SolverRequest request,
  ) {
    if (request.targets.isEmpty) {
      return 1.0;
    }
    final materials = _asMap(plan['materials']);
    var sum = 0.0;
    for (final t in request.targets) {
      if (t.need <= 0) {
        sum += 1.0;
      } else {
        final gained = _asNum(materials[t.id]);
        sum += (gained / t.need).clamp(0.0, 1.0);
      }
    }
    return sum / request.targets.length;
  }

  static Map<String, int> _diffIntMap(
    Map<String, int> cur,
    Map<String, int> prev,
  ) {
    final out = <String, int>{};
    for (final e in cur.entries) {
      final delta = e.value - (prev[e.key] ?? 0);
      if (delta != 0) {
        out[e.key] = delta;
      }
    }
    return out;
  }

  static int _sumAppleAp(
    Map<String, int> counts,
    Map<String, int> appleApById,
  ) {
    var total = 0;
    for (final e in counts.entries) {
      total += e.value * (appleApById[e.key] ?? 0);
    }
    return total;
  }

  static Map<String, Object?> _asMap(Object? value) {
    if (value is Map<Object?, Object?>) {
      return <String, Object?>{
        for (final e in value.entries) e.key.toString(): e.value,
      };
    }
    return const <String, Object?>{};
  }

  static Map<String, int> _asIntMap(Object? value) {
    final map = _asMap(value);
    return <String, int>{for (final e in map.entries) e.key: _asInt(e.value)};
  }

  static int _asInt(Object? value) => value is num ? value.toInt() : 0;
  static double _asNum(Object? value) => value is num ? value.toDouble() : 0.0;

  /// Deterministic FNV-1a 64-bit hex digest over UTF-8 canonical JSON so
  /// `app/` needs zero runtime `crypto` dependency.
  static String _stableHexHash(String canonicalJson) {
    return PlannerInputIdentity.stableHexHash(canonicalJson);
  }

  /// Verification-only bundle for single-branch/manual problems whose original
  /// compiled scale/lookup tables are not stored in [PlannerProblemContext].
  /// AP, apples, tea, rewards, bond and returns are still replayed exactly;
  /// material rational checks are skipped rather than inventing scales.
  CompiledSolverBundle _verificationOnlyBundle(
    PlannerProblemContext problem,
    SolverRequest request,
  ) {
    return CompiledSolverBundle(
      accountKey: AccountKey('replay-verification-only'),
      region: Region.cn,
      planRevision: problem.planRevision,
      dataVersion: problem.dataVersion,
      ruleVersion: problem.ruleVersion,
      request: request,
      canonicalJson: request.toCanonicalJson(),
      inputHash: '',
      scaleTable: FixedScaleTable(const <String, FixedScaleEntry>{}),
      lookupTable: SolverIdLookupTable(
        itemBySolverId: const <String, DecimalId>{},
        bondGroupBySolverId: const <String, DecimalId>{},
        eventBySolverId: const <String, DecimalId>{},
        questBySolverId: const <String, DecimalId>{},
        appleBySolverId: const <String, AppleKind>{},
        templateByChoiceId: const <String, String>{},
      ),
      byproductsByItemId: const <DecimalId, ByproductProjection>{},
      skippedChoices: const <SkippedChoiceDiagnostic>[],
      excludedBonds: const <ExcludedBondDiagnostic>[],
    );
  }

  /// No replay-valid plan/branch exists. This is an explicit integrity failure
  /// (waitingData + actionable cause), NEVER a proven infeasible conflict and
  /// never an adoptable ordinary candidate.
  PlanEvaluationResult _replayFailureResult({
    required RequestContext context,
    required PlanDraftConfig draft,
    required PlannerProblemContext problem,
    required SolverRequest request,
    required List<String> violations,
    required int attemptedBranches,
    required bool branchSpaceTruncated,
  }) {
    final naturalAp = request.windows.fold<int>(0, (sum, w) => sum + w.ap);
    final preview = violations.take(5).join('；');
    return PlanEvaluationResult(
      stamp: context,
      status: WorkspaceJobStatus.waitingData,
      targets: _buildTargetLines(
        request: request,
        draftTargets: draft.targets,
        problem: problem,
        materialsMap: const <String, Object?>{},
      ),
      naturalAp: DataPresence<int>.present(naturalAp),
      remainingBudget: DataPresence<int>.present(draft.budgetUnits),
      conflict: ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '求解结果未通过逐场回放校验，不能采纳为可行方案：$preview',
        nextAction: '请重新求解或检查输入事实；这只是缺少合法回放证据，不代表问题已证明无解。',
        causeCode: 'optimizer.replay_invalid',
      ),
      solverPayload: PlannerSolverPayload(
        solverStatus: 'replay_invalid',
        isExhaustive: false,
        hasPlan: false,
        grossAppleAp: 0,
        returnedAppleAp: 0,
        netAppleAp: 0,
        leftAp: 0,
        swaps: 0,
        totalBond: 0,
        weightedBond: 0,
        stones: 0,
        materialRate: 0,
        curveFromCache: false,
        itemNames: problem.itemNames,
        replayViolations: violations,
        rewardBranchesEvaluated: attemptedBranches,
        rewardBranchWasTruncated: branchSpaceTruncated,
      ),
    );
  }
}

final class _ResolvedSolve {
  _ResolvedSolve({
    required this.kind,
    this.response,
    this.error,
    this.replayViolations = const <String>[],
    this.rejectedViolations = const <String>[],
    this.branchId,
    this.branchDescription,
    this.immediateShopItems = const <String, int>{},
    this.immediateShopApples = const <String, int>{},
    this.branchesEvaluated = 0,
    this.branchSpaceTruncated = false,
    this.attemptedBranches = 0,
  });
  final String kind;
  final SolverSolveResponse? response;
  final ShebaError? error;
  final List<String> replayViolations;
  final List<String> rejectedViolations;
  final String? branchId;
  final String? branchDescription;
  final Map<String, int> immediateShopItems;
  final Map<String, int> immediateShopApples;
  final int branchesEvaluated;
  final bool branchSpaceTruncated;
  final int attemptedBranches;
}
