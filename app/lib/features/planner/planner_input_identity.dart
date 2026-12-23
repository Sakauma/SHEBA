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
    if (filteredSelected.length == request.selectedEvents.length) {
      var identicalSelection = true;
      for (var i = 0; i < filteredSelected.length; i++) {
        if (filteredSelected[i] != request.selectedEvents[i]) {
          identicalSelection = false;
          break;
        }
      }
      if (identicalSelection) {
        // Reuse the identical request object so its canonical JSON cache and
        // value identity survive filtering for a draft that selects the same
        // events.
        return request;
      }
    }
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
    // Build a canonical, length-safe text envelope directly from the already
    // canonical JSON strings. The previous implementation decoded a huge
    // request into a map, re-canonicalized the whole payload and re-encoded
    // it just to hash it; that dominated draft creation for thousands of
    // candidate choices.
    final buffer = StringBuffer('sheba.planner.input.v4\n');
    void line(String key, String value) {
      buffer
        ..write(key)
        ..write('=')
        ..write(value)
        ..write('\n');
    }

    line('accountKey', jsonEncode(accountKey.value));
    line('planId', jsonEncode(planId));
    line('snapshotId', jsonEncode(snapshotId));
    line(
      'evaluationTimeUtc',
      jsonEncode(problem.evaluationTimeUtc?.toUtc().toIso8601String()),
    );
    line(
      'planningValidUntilUtc',
      jsonEncode(problem.planningValidUntilUtc?.toUtc().toIso8601String()),
    );
    line('request', request.toCanonicalJson());
    line('options', jsonEncode(canonicalizeJsonValue(options.toJson())));
    line('appleUnitAp', '${problem.appleUnitAp}');
    line('dataVersion', jsonEncode(problem.dataVersion));
    line('ruleVersion', jsonEncode(problem.ruleVersion));
    line('planRevision', '${problem.planRevision}');
    line(
      'executionSettlementVersion',
      jsonEncode(problem.executionSettlement?.version ?? ''),
    );
    final draftLocks = draft.userLocks.toList()
      ..sort((a, b) => a.lockId.compareTo(b.lockId));
    line(
      'draftUserLocks',
      jsonEncode(<Object?>[
        for (final lock in draftLocks)
          <Object?>[
            lock.lockId,
            lock.minTotalRuns,
            lock.maxTotalRuns,
            lock.completedRuns,
            (lock.choiceIds.toList()..sort()).join('|'),
          ],
      ]),
    );
    final evidenceEntries = draft.executionChoiceEvidenceByEventId.entries
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    line(
      'draftExecutionEvidence',
      jsonEncode(<Object?>[
        for (final entry in evidenceEntries)
          <Object?>[
            entry.key,
            entry.value.sourceChoiceId,
            (entry.value.possibleChoiceIds.toList()..sort()).join('|'),
            entry.value.confirmedChoiceId,
          ],
      ]),
    );
    final aliasEntries = draft.legacyChoiceIdAliases.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    line(
      'draftLegacyAliases',
      jsonEncode(<Object?>[
        for (final entry in aliasEntries) <Object?>[entry.key, entry.value],
      ]),
    );
    line(
      'draftPendingLegacyIds',
      jsonEncode(draft.pendingLegacyChoiceIds.toList()..sort()),
    );
    line('rewardBranchCount', '${problem.rewardBranches.length}');
    for (final option in problem.rewardBranches) {
      line('branchId', jsonEncode(option.branch.branchId));
      line(
        'branchRequest',
        filterRequestForDraft(option.bundle.request, draft).toCanonicalJson(),
      );
    }
    line('rewardBranchesTruncated', '${problem.rewardBranchesTruncated}');
    line('restrictedByMissingActMax', '${problem.restrictedByMissingActMax}');
    line(
      'candidateGenerationTruncated',
      '${problem.candidateGenerationTruncated}',
    );
    line(
      'candidateGenerationTruncationReason',
      jsonEncode(problem.candidateGenerationTruncationReason),
    );
    line(
      'hardConstraintError',
      jsonEncode(
        problem.hardConstraintError == null
            ? null
            : <String, Object?>{
                'kind': problem.hardConstraintError!.kind.name,
                'causeCode': problem.hardConstraintError!.causeCode,
                'summary': problem.hardConstraintError!.summary,
              },
      ),
    );
    return stableHexHash(buffer.toString());
  }

  static String stableHexHash(String canonicalJson) {
    final bytes = utf8.encode(canonicalJson);
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final b in bytes) {
      h1 = ((h1 ^ b) * 0x01000193) & 0xffffffff;
      h2 = ((h2 + b) * 0x85ebca6b) & 0xffffffff;
      h2 = (h2 ^ (h2 >>> 13)) & 0xffffffff;
    }
    return h1.toRadixString(16).padLeft(8, '0') +
        h2.toRadixString(16).padLeft(8, '0');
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
