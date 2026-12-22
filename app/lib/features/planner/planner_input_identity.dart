// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import '../../shell/workspace_models.dart';
import 'planner_models.dart';

/// Canonical identity of the exact solver input produced by a draft against a
/// compiled production problem. Every shared dependency change that alters the
/// effective request/options yields a different [fingerprint], invalidating
/// stale results and adoption immediately.
abstract final class PlannerInputIdentity {
  static SolverRequest filterRequestForDraft(
    SolverRequest request,
    PlanDraftConfig draft,
  ) {
    if (draft.events.isEmpty) {
      return request;
    }
    final selectedSet = <String>{
      for (final e in draft.events)
        if (e.selected) e.eventId,
    };
    final filteredSelected = <String>[
      for (final id in request.selectedEvents)
        if (selectedSet.contains(id)) id,
    ];
    return SolverRequest(
      version: request.version,
      selectedEvents: filteredSelected,
      targets: request.targets,
      people: request.people,
      apples: request.apples,
      windows: request.windows,
      choices: request.choices,
      locks: request.locks,
      tracks: request.tracks,
      rewards: request.rewards,
    );
  }

  static SolverOptions optionsForDraft({
    required PlannerProblemContext problem,
    required PlanDraftConfig draft,
  }) {
    final pieceBudget = draft.budgetUnitLabel.contains('枚');
    return SolverOptions(
      mode: _toSolverMode(draft.mode),
      stonesFirst: draft.stonesFirst,
      switchLoss: draft.switchLoss,
      grossLimit: pieceBudget ? null : math.max(0, draft.budgetUnits),
      appleCountLimit: pieceBudget ? math.max(0, draft.budgetUnits) : null,
      beam: problem.beam,
      maxNodes: problem.maxNodes,
    );
  }

  static String fingerprint({
    required AccountKey accountKey,
    required String planId,
    required String? snapshotId,
    required PlannerProblemContext problem,
    required PlanDraftConfig draft,
    SolverRequest? filteredRequest,
  }) {
    final request =
        filteredRequest ?? filterRequestForDraft(problem.request, draft);
    final options = optionsForDraft(problem: problem, draft: draft);
    final branches = <Map<String, Object?>>[
      for (final option in problem.rewardBranches)
        <String, Object?>{
          'branchId': option.branch.branchId,
          'request': jsonDecode(
            filterRequestForDraft(
              option.bundle.request,
              draft,
            ).toCanonicalJson(),
          ),
        },
    ];
    final payload = <String, Object?>{
      'version': 3,
      'accountKey': accountKey.value,
      'planId': planId,
      'snapshotId': snapshotId,
      'evaluationTimeUtc': problem.evaluationTimeUtc
          ?.toUtc()
          .toIso8601String(),
      'request': jsonDecode(request.toCanonicalJson()),
      'options': options.toJson(),
      'appleUnitAp': problem.appleUnitAp,
      'dataVersion': problem.dataVersion,
      'ruleVersion': problem.ruleVersion,
      'planRevision': problem.planRevision,
      'rewardBranches': branches,
      'rewardBranchesTruncated': problem.rewardBranchesTruncated,
      'restrictedByMissingActMax': problem.restrictedByMissingActMax,
      'candidateGenerationTruncated': problem.candidateGenerationTruncated,
      'candidateGenerationTruncationReason':
          problem.candidateGenerationTruncationReason,
    };
    final canonical = jsonEncode(canonicalizeJsonValue(payload));
    return stableHexHash(canonical);
  }

  static String stableHexHash(String canonicalJson) {
    final bytes = utf8.encode(canonicalJson);
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = BigInt.parse('ffffffffffffffff', radix: 16);
    for (final b in bytes) {
      hash = ((hash ^ BigInt.from(b)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  static SolverMode _toSolverMode(PlannerPreferenceMode mode) {
    return switch (mode) {
      PlannerPreferenceMode.saveApples => SolverMode.save,
      PlannerPreferenceMode.materialFirst => SolverMode.material,
      PlannerPreferenceMode.bondFirst => SolverMode.bond,
      PlannerPreferenceMode.balanced => SolverMode.balanced,
    };
  }
}
