// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

/// Deterministic business identity for one compiled choice. It intentionally
/// has no candidate-index input: reordering another template/candidate never
/// rebinds a persisted run lock, while changing its quest/phase/window,
/// template revision, slot/servant/CE formation or tea binding does.
abstract final class PlannerChoiceIdentity {
  static String stableId({
    required String windowId,
    required String eventId,
    required String questId,
    required int phase,
    required String enemyVersion,
    required String templateId,
    required int templateRevision,
    required String formationFingerprint,
    required String? teaBatchId,
    required int teaMultiplier,
  }) {
    final raw = '$formationFingerprint|tea:${teaBatchId ?? ''}x$teaMultiplier';
    final binding = base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
    return 'w:$windowId|e:$eventId|q:$questId|p:$phase|v:$enemyVersion'
        '|t:$templateId@r$templateRevision|b:$binding';
  }

  /// Decode phase/enemyVersion from the exact stable identity token format.
  /// Returns null when a legacy/custom choice id does not carry both fields.
  static ({int phase, String enemyVersion})? stageFromChoiceId(
    String choiceId,
  ) {
    int? phase;
    String? enemyVersion;
    for (final token in choiceId.split('|')) {
      if (token.startsWith('p:')) {
        phase = int.tryParse(token.substring(2));
      } else if (token.startsWith('v:')) {
        enemyVersion = token.substring(2);
      }
    }
    if (phase == null || enemyVersion == null) {
      return null;
    }
    return (phase: phase, enemyVersion: enemyVersion);
  }

  /// Extract the compiled window token from an exact stable choice identity.
  static String? windowIdFromChoiceId(String choiceId) {
    for (final token in choiceId.split('|')) {
      if (token.startsWith('w:')) {
        return token.substring(2);
      }
    }
    return null;
  }

  /// Replace only the window token, preserving every stable business field.
  static String withWindowId(String choiceId, String windowId) {
    final tokens = choiceId.split('|');
    var replaced = false;
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].startsWith('w:')) {
        tokens[i] = 'w:$windowId';
        replaced = true;
        break;
      }
    }
    return replaced
        ? tokens.join('|')
        : <String>['w:$windowId', ...tokens].join('|');
  }

  /// Business configuration without the window dimension, used only for
  /// conservative legacy-window attribution proofs.
  static String withoutWindowToken(String choiceId) =>
      choiceId.split('|').where((token) => !token.startsWith('w:')).join('|');
}

/// Persistent, versioned business identity of one [start,end) UTC time
/// window. Solver window ordering and temporary numbering are never part of
/// this identity. The interval is always the original business boundary
/// before any "still farmable from now" clipping.
abstract final class PlannerWindowIdentity {
  static const int version = 2;

  static String stableId({
    required Region region,
    required DateTime startUtc,
    required DateTime endUtc,
  }) {
    final start = startUtc.toUtc().millisecondsSinceEpoch;
    final end = endUtc.toUtc().millisecondsSinceEpoch;
    if (end <= start) {
      throw ArgumentError('window end must be after start');
    }
    return 'w${version}_${region.code.toLowerCase()}_${start}_$end';
  }

  static ({Region region, DateTime startUtc, DateTime endUtc})? parse(
    String id,
  ) {
    final parts = id.split('_');
    if (parts.length != 4 || parts[0] != 'w$version') {
      return null;
    }
    Region? region;
    for (final candidate in Region.values) {
      if (candidate.code.toLowerCase() == parts[1]) {
        region = candidate;
        break;
      }
    }
    if (region == null) {
      return null;
    }
    final start = int.tryParse(parts[2]);
    final end = int.tryParse(parts[3]);
    if (start == null || end == null || end <= start) {
      return null;
    }
    return (
      region: region,
      startUtc: DateTime.fromMillisecondsSinceEpoch(start, isUtc: true),
      endUtc: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
    );
  }

  /// Legacy pre-P4.505 temporary number `w_cn_N` / `w_jp_N`.
  static ({Region region, int number})? parseLegacy(String id) {
    final match = RegExp(r'^w_([a-z]{2})_(\d+)$').firstMatch(id);
    if (match == null) {
      return null;
    }
    for (final region in Region.values) {
      if (region.code.toLowerCase() == match.group(1)) {
        return (region: region, number: int.parse(match.group(2)!));
      }
    }
    return null;
  }

  static bool isLegacy(String id) => parseLegacy(id) != null;

  static String _formatServerClock(
    Region region,
    DateTime utcInstant, {
    required bool includeZone,
  }) {
    final shifted = utcInstant.toUtc().add(RegionCalendar.serverOffset(region));
    final y = shifted.year.toString().padLeft(4, '0');
    final mo = shifted.month.toString().padLeft(2, '0');
    final d = shifted.day.toString().padLeft(2, '0');
    final h = shifted.hour.toString().padLeft(2, '0');
    final mi = shifted.minute.toString().padLeft(2, '0');
    final seconds = (shifted.second != 0 || shifted.millisecond != 0)
        ? ':${shifted.second.toString().padLeft(2, '0')}'
        : '';
    final zone = includeZone
        ? ' (${RegionCalendar.timezoneLabel(region)})'
        : '';
    return '$y-$mo-$d $h:$mi$seconds$zone';
  }

  static String formatServerRange({
    required Region region,
    required DateTime startUtc,
    required DateTime endUtc,
  }) {
    final start = _formatServerClock(region, startUtc, includeZone: false);
    final end = _formatServerClock(region, endUtc, includeZone: false);
    return '$start–$end (${RegionCalendar.timezoneLabel(region)})';
  }

  /// Player-readable range decoded from a stable choice id's window token, or
  /// null for legacy/unparseable identities.
  static String? labelForChoiceWindow(String choiceId) {
    final windowId = PlannerChoiceIdentity.windowIdFromChoiceId(choiceId);
    if (windowId == null) {
      return null;
    }
    final parsed = parse(windowId);
    if (parsed == null) {
      return null;
    }
    return formatServerRange(
      region: parsed.region,
      startUtc: parsed.startUtc,
      endUtc: parsed.endUtc,
    );
  }
}

/// Collision-free execution identity helpers.
///
/// A persisted execution row is identified inside one account/plan by both its
/// step and its event id (matching the SQLite primary key and the ledger
/// composite key). Older drafts stored reconciliation evidence under the bare
/// event id; that single-key form is only unambiguous while exactly one
/// execution row in the plan carries that event id.
abstract final class PlannerExecutionKeys {
  static const String _prefix = 'exec2';

  static String encode(String stepId, String eventId) {
    String part(String value) =>
        base64Url.encode(utf8.encode(value)).replaceAll('=', '');
    return '$_prefix:${part(stepId)}:${part(eventId)}';
  }

  static ({String stepId, String eventId})? decode(String key) {
    if (!key.startsWith('$_prefix:')) {
      return null;
    }
    final parts = key.substring(_prefix.length + 1).split(':');
    if (parts.length != 2) {
      return null;
    }
    try {
      return (
        stepId: utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
        eventId: utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
    } catch (_) {
      return null;
    }
  }

  static bool isStructured(String key) => decode(key) != null;

  /// Canonical key used to persist one event's reconciliation evidence in the
  /// draft: the legacy bare event id while it uniquely identifies one row in
  /// the plan, otherwise the structured step+event key.
  static String storageKeyFor({
    required String stepId,
    required String eventId,
    required Iterable<ExecutionProgressEvent> events,
  }) {
    final distinct = <String>{
      for (final event in events)
        if (event.eventId == eventId) encode(event.stepId, event.eventId),
    };
    return distinct.length <= 1 ? eventId : encode(stepId, eventId);
  }
}

/// Player-readable business range of one compiled window.
final class PlannerWindowRange {
  const PlannerWindowRange({
    required this.id,
    required this.region,
    required this.startUtc,
    required this.endUtc,
    required this.effectiveStartUtc,
  });

  final String id;
  final Region region;
  final DateTime startUtc;
  final DateTime endUtc;
  final DateTime effectiveStartUtc;

  String get label => PlannerWindowIdentity.formatServerRange(
    region: region,
    startUtc: startUtc,
    endUtc: endUtc,
  );
}

/// Shared UI/controller/DB-write compatibility predicate for one actual
/// execution choice against the target plan step. Window/event/quest and the
/// compiled stage (phase + enemyVersion) must all agree. Missing stage
/// metadata is only compatible with another missing-stage legacy choice;
/// one-sided or differing stage metadata is rejected.
abstract final class PlannerExecutionCompatibility {
  static bool matches({
    required String actualWindowId,
    required String actualEventId,
    required String actualQuestId,
    required int? actualPhase,
    required String? actualEnemyVersion,
    required String expectedWindowId,
    required String expectedEventId,
    required String expectedQuestId,
    required int? expectedPhase,
    required String? expectedEnemyVersion,
  }) {
    if (actualWindowId.isEmpty ||
        actualEventId.isEmpty ||
        actualQuestId.isEmpty ||
        expectedWindowId.isEmpty ||
        expectedEventId.isEmpty ||
        expectedQuestId.isEmpty) {
      return false;
    }
    if (actualWindowId != expectedWindowId ||
        actualEventId != expectedEventId ||
        actualQuestId != expectedQuestId) {
      return false;
    }
    final actualHasStage = actualPhase != null && actualEnemyVersion != null;
    final expectedHasStage =
        expectedPhase != null && expectedEnemyVersion != null;
    if (actualHasStage != expectedHasStage) {
      return false;
    }
    if (!actualHasStage) {
      return true;
    }
    return actualPhase == expectedPhase &&
        actualEnemyVersion == expectedEnemyVersion;
  }
}

/// One mutually exclusive reward/shop branch compiled into a full solver
/// bundle. The production evaluator solves each legal branch and compares
/// them on one unified scale instead of silently taking the first branch.
final class PlannerRewardBranchOption {
  PlannerRewardBranchOption({
    required this.branch,
    required this.bundle,
    Map<String, QuestProfile> questProfilesByChoiceId =
        const <String, QuestProfile>{},
  }) : questProfilesByChoiceId = Map<String, QuestProfile>.unmodifiable(
         questProfilesByChoiceId,
       );

  final CompiledRewardBranch branch;
  final CompiledSolverBundle bundle;
  final Map<String, QuestProfile> questProfilesByChoiceId;
}

/// Evidence used to attribute one historical execution event. [sourceChoiceId]
/// is the immutable value stored on the execution row; [possibleChoiceIds]
/// contains every stable business choice still supported by the original
/// evidence. A player confirmation only narrows attribution to one of these
/// evidenced choices and never rewrites the execution row.
final class PlannerExecutionChoicesEvidence {
  PlannerExecutionChoicesEvidence({
    required this.sourceChoiceId,
    required Iterable<String> possibleChoiceIds,
    this.confirmedChoiceId,
  }) : possibleChoiceIds = List<String>.unmodifiable(
         (possibleChoiceIds.toSet().toList()..sort()),
       );

  final String sourceChoiceId;
  final List<String> possibleChoiceIds;
  final String? confirmedChoiceId;

  PlannerExecutionChoicesEvidence copyWith({
    String? sourceChoiceId,
    Iterable<String>? possibleChoiceIds,
    String? confirmedChoiceId,
    bool clearConfirmedChoiceId = false,
  }) {
    return PlannerExecutionChoicesEvidence(
      sourceChoiceId: sourceChoiceId ?? this.sourceChoiceId,
      possibleChoiceIds: possibleChoiceIds ?? this.possibleChoiceIds,
      confirmedChoiceId: clearConfirmedChoiceId
          ? null
          : (confirmedChoiceId ?? this.confirmedChoiceId),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceChoiceId': sourceChoiceId,
    'possibleChoiceIds': possibleChoiceIds,
    if (confirmedChoiceId != null) 'confirmedChoiceId': confirmedChoiceId,
  };

  static PlannerExecutionChoicesEvidence? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final map = Map<Object?, Object?>.from(raw);
    final source = map['sourceChoiceId'];
    if (source is! String) {
      return null;
    }
    final possible = <String>[
      for (final entry
          in (map['possibleChoiceIds'] as List<Object?>?) ?? const <Object?>[])
        if (entry is String) entry,
    ];
    final confirmed = map['confirmedChoiceId'];
    return PlannerExecutionChoicesEvidence(
      sourceChoiceId: source,
      possibleChoiceIds: possible,
      confirmedChoiceId: confirmed is String ? confirmed : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! PlannerExecutionChoicesEvidence ||
        sourceChoiceId != other.sourceChoiceId ||
        confirmedChoiceId != other.confirmedChoiceId ||
        possibleChoiceIds.length != other.possibleChoiceIds.length) {
      return false;
    }
    for (var i = 0; i < possibleChoiceIds.length; i++) {
      if (possibleChoiceIds[i] != other.possibleChoiceIds[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    sourceChoiceId,
    Object.hashAll(possibleChoiceIds),
    confirmedChoiceId,
  );
}

/// Per-event, per-lock business decision. Never inferred from a lock display
/// name or a mutable legacy window number.
enum PlannerExecutionLockCoverage { covered, notCovered, reviewRequired }

final class PlannerExecutionCoverageDecision {
  PlannerExecutionCoverageDecision({
    required this.eventId,
    required this.stepId,
    required this.sourceChoiceId,
    required Iterable<String> possibleChoiceIds,
    required Map<String, PlannerExecutionLockCoverage> byLockId,
    this.evidenceAmbiguous = false,
  }) : possibleChoiceIds = List<String>.unmodifiable(
         (possibleChoiceIds.toSet().toList()..sort()),
       ),
       byLockId = Map<String, PlannerExecutionLockCoverage>.unmodifiable(
         Map<String, PlannerExecutionLockCoverage>.of(byLockId),
       );

  final String eventId;
  final String stepId;
  final String sourceChoiceId;
  final List<String> possibleChoiceIds;
  final Map<String, PlannerExecutionLockCoverage> byLockId;

  /// True when an old single-event-id evidence entry could belong to more
  /// than one execution row in this plan. Affected locks are held for review
  /// instead of guessing an attribution.
  final bool evidenceAmbiguous;

  String get executionKey => PlannerExecutionKeys.encode(stepId, eventId);

  bool get needsReview =>
      byLockId.values.contains(PlannerExecutionLockCoverage.reviewRequired);

  Set<String> get reviewLockIds => <String>{
    for (final entry in byLockId.entries)
      if (entry.value == PlannerExecutionLockCoverage.reviewRequired) entry.key,
  };
}

/// One authoritative settlement result shared by request compilation,
/// visible lock progress, progress writes, replanning, adoption and cold
/// startup.
final class PlannerExecutionSettlement {
  PlannerExecutionSettlement({
    Map<String, int> completedByLockId = const <String, int>{},
    Map<String, PlannerExecutionCoverageDecision> decisionsByExecutionKey =
        const <String, PlannerExecutionCoverageDecision>{},
    Iterable<String> pendingReviewExecutionKeys = const <String>[],
    Map<String, PlannerExecutionChoicesEvidence> evidenceByExecutionKey =
        const <String, PlannerExecutionChoicesEvidence>{},
    Map<String, PlannerExecutionChoicesEvidence> evidenceByStorageKey =
        const <String, PlannerExecutionChoicesEvidence>{},
    Iterable<String> unresolvedLockIds = const <String>[],
    Iterable<String> ambiguousReversalEventIds = const <String>[],
    this.reversalConflict = false,
    this.rawNetRuns = 0,
    this.version = '',
  }) : completedByLockId = Map<String, int>.unmodifiable(
         Map<String, int>.of(completedByLockId),
       ),
       decisionsByExecutionKey =
           Map<String, PlannerExecutionCoverageDecision>.unmodifiable(
             Map<String, PlannerExecutionCoverageDecision>.of(
               decisionsByExecutionKey,
             ),
           ),
       pendingReviewExecutionKeys = List<String>.unmodifiable(
         pendingReviewExecutionKeys.toSet(),
       ),
       evidenceByExecutionKey =
           Map<String, PlannerExecutionChoicesEvidence>.unmodifiable(
             Map<String, PlannerExecutionChoicesEvidence>.of(
               evidenceByExecutionKey,
             ),
           ),
       evidenceByStorageKey =
            Map<String, PlannerExecutionChoicesEvidence>.unmodifiable(
             Map<String, PlannerExecutionChoicesEvidence>.of(
               evidenceByStorageKey.isEmpty
                   ? evidenceByExecutionKey
                   : evidenceByStorageKey,
             ),
           ),
       unresolvedLockIds = Set<String>.unmodifiable(unresolvedLockIds),
       ambiguousReversalEventIds = Set<String>.unmodifiable(
         ambiguousReversalEventIds,
       );

  const PlannerExecutionSettlement.empty()
    : completedByLockId = const <String, int>{},
      decisionsByExecutionKey =
          const <String, PlannerExecutionCoverageDecision>{},
      pendingReviewExecutionKeys = const <String>[],
      evidenceByExecutionKey =
          const <String, PlannerExecutionChoicesEvidence>{},
      evidenceByStorageKey =
          const <String, PlannerExecutionChoicesEvidence>{},
      unresolvedLockIds = const <String>{},
      ambiguousReversalEventIds = const <String>{},
      reversalConflict = false,
      rawNetRuns = 0,
      version = '';

  final Map<String, int> completedByLockId;
  final Map<String, PlannerExecutionCoverageDecision> decisionsByExecutionKey;
  final List<String> pendingReviewExecutionKeys;
  final Map<String, PlannerExecutionChoicesEvidence> evidenceByExecutionKey;

  /// Same evidence map keyed for draft persistence (bare event id only while
  /// it is unique in the plan, structured step+event key otherwise).
  final Map<String, PlannerExecutionChoicesEvidence> evidenceByStorageKey;

  /// Current locks whose effective completed count cannot be proven because
  /// an ambiguous historical reversal has different impact on them. Affected
  /// locks are never used to justify adoption or additional accounting writes.
  final Set<String> unresolvedLockIds;

  /// Target event ids whose historical reversal source identity is ambiguous.
  /// They remain frozen for new undo operations even when the net impact on
  /// every lock happened to be identical.
  final Set<String> ambiguousReversalEventIds;

  /// An invalid reversal chain, over-reversal or inconsistent source was
  /// observed. No dependent write/adoption may proceed until reconciled.
  final bool reversalConflict;

  /// Raw signed ledger net (clamped for display), kept separate from business
  /// effective per-lock counts.
  final int rawNetRuns;

  /// Deterministic fingerprint of this immutable settlement result. Every
  /// consumer can bind caches/revisions/adoption to the exact same version.
  final String version;

  bool get hasBlockingUncertainty =>
      pendingReviewExecutionKeys.isNotEmpty ||
      unresolvedLockIds.isNotEmpty ||
      reversalConflict;

  bool isLockSettled(String lockId) => !unresolvedLockIds.contains(lockId);

  PlannerExecutionCoverageDecision? decisionFor(
    String stepId,
    String eventId,
  ) => decisionsByExecutionKey[PlannerExecutionKeys.encode(stepId, eventId)];

  PlannerExecutionChoicesEvidence? evidenceFor(
    String stepId,
    String eventId,
  ) => evidenceByExecutionKey[PlannerExecutionKeys.encode(stepId, eventId)];

  /// Legacy read view: only event ids that identify one execution row are
  /// exposed under the bare event id. Colliding rows must be addressed by
  /// (stepId, eventId) through [decisionFor]/[evidenceFor].
  Map<String, PlannerExecutionCoverageDecision> get decisionsByEventId {
    final counts = <String, int>{};
    for (final key in decisionsByExecutionKey.keys) {
      final id = PlannerExecutionKeys.decode(key)?.eventId ?? key;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return <String, PlannerExecutionCoverageDecision>{
      for (final entry in decisionsByExecutionKey.entries)
        if ((counts[PlannerExecutionKeys.decode(entry.key)?.eventId ??
                entry.key]) ==
            1)
          (PlannerExecutionKeys.decode(entry.key)?.eventId ?? entry.key):
              entry.value,
    };
  }

  List<String> get pendingReviewEventIds {
    final seen = <String>{};
    final result = <String>[];
    for (final key in pendingReviewExecutionKeys) {
      final id = PlannerExecutionKeys.decode(key)?.eventId ?? key;
      if (seen.add(id)) {
        result.add(id);
      }
    }
    return List<String>.unmodifiable(result);
  }

  Map<String, PlannerExecutionChoicesEvidence> get evidenceByEventId {
    final counts = <String, int>{};
    for (final key in evidenceByExecutionKey.keys) {
      final id = PlannerExecutionKeys.decode(key)?.eventId ?? key;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return <String, PlannerExecutionChoicesEvidence>{
      for (final entry in evidenceByExecutionKey.entries)
        if ((counts[PlannerExecutionKeys.decode(entry.key)?.eventId ??
                entry.key]) ==
            1)
          (PlannerExecutionKeys.decode(entry.key)?.eventId ?? entry.key):
              entry.value,
    };
  }
}

final class PlannerExecutionReviewChoice {
  const PlannerExecutionReviewChoice({
    required this.choiceId,
    required this.label,
  });

  final String choiceId;
  final String label;
}

final class PlannerExecutionReviewItem {
  PlannerExecutionReviewItem({
    required this.eventId,
    required this.stepId,
    required this.runsDelta,
    required this.recordedAtUtc,
    required this.sourceChoiceId,
    required this.questName,
    required this.teamName,
    required Iterable<PlannerExecutionReviewChoice> choices,
    required Iterable<String> affectedLockIds,
    this.reviewKey,
  }) : choices = List<PlannerExecutionReviewChoice>.unmodifiable(choices),
       affectedLockIds = List<String>.unmodifiable(
         affectedLockIds.toSet().toList()..sort(),
       );

  final String eventId;
  final String stepId;
  final int runsDelta;
  final DateTime recordedAtUtc;
  final String sourceChoiceId;
  final String questName;
  final String teamName;
  final List<PlannerExecutionReviewChoice> choices;
  final List<String> affectedLockIds;

  /// Unique widget/state key for this row: the bare event id when it is
  /// unique in the plan, otherwise the structured step+event key.
  final String? reviewKey;

  String get uiKey => reviewKey ?? eventId;
}

/// Optional metadata accompanying a [SolverRequest] so the desktop planner UI
/// can display exact unscaled quantities, off-solver byproducts, and verified
/// bond-threshold dates without altering solver math.
final class PlannerProblemContext {
  PlannerProblemContext({
    required this.request,
    this.evaluationTimeUtc,
    this.planningValidUntilUtc,
    this.appleUnitAp = 1,
    this.beam = 0,
    this.maxNodes = 100000,
    this.dataVersion = 'local',
    this.ruleVersion = 'v1',
    this.planRevision = 1,
    Map<String, int> itemScaleById = const <String, int>{},
    Map<String, String> itemNames = const <String, String>{},
    Map<String, String> eventNames = const <String, String>{},
    Map<String, String> questNames = const <String, String>{},
    Map<String, String> teamNames = const <String, String>{},
    Map<String, String> personNames = const <String, String>{},
    Map<String, DateTime> windowDateUtcById = const <String, DateTime>{},
    Map<String, PlannerWindowRange> windowRangeById =
        const <String, PlannerWindowRange>{},
    Map<String, String> legacyChoiceIdAliases = const <String, String>{},
    Set<String> pendingLegacyChoiceIds = const <String>{},
    Set<String> expiredUserLockIds = const <String>{},
    List<ByproductProjection> byproducts = const <ByproductProjection>[],
    Map<String, String> choiceIdBySignature = const <String, String>{},
    Map<String, PlannerChoiceFormation> choiceFormationById =
        const <String, PlannerChoiceFormation>{},
    Map<String, int> choicePhaseById = const <String, int>{},
    Map<String, String> choiceEnemyVersionById = const <String, String>{},
    Map<String, String> choiceQuestNameById = const <String, String>{},
    List<ReplanMaterialBaseline> materialBaselines =
        const <ReplanMaterialBaseline>[],
    List<RunLockSpec> userLocks = const <RunLockSpec>[],
    List<PlanScriptAttachment> scriptAttachments =
        const <PlanScriptAttachment>[],
    List<PlannerRewardBranchOption> rewardBranches =
        const <PlannerRewardBranchOption>[],
    this.rewardBranchesTruncated = false,
    this.restrictedByMissingActMax = false,
    this.candidateGenerationTruncated = false,
    this.candidateGenerationTruncationReason,
    this.hardConstraintError,
    this.executionSettlement,
  }) : itemScaleById = Map<String, int>.unmodifiable(itemScaleById),
       itemNames = Map<String, String>.unmodifiable(itemNames),
       eventNames = Map<String, String>.unmodifiable(eventNames),
       questNames = Map<String, String>.unmodifiable(questNames),
       teamNames = Map<String, String>.unmodifiable(teamNames),
       personNames = Map<String, String>.unmodifiable(personNames),
       windowDateUtcById = Map<String, DateTime>.unmodifiable(
         windowDateUtcById,
       ),
       windowRangeById = Map<String, PlannerWindowRange>.unmodifiable(
         windowRangeById,
       ),
       legacyChoiceIdAliases = Map<String, String>.unmodifiable(
         legacyChoiceIdAliases,
       ),
       pendingLegacyChoiceIds = Set<String>.unmodifiable(
         pendingLegacyChoiceIds,
       ),
       expiredUserLockIds = Set<String>.unmodifiable(expiredUserLockIds),
       byproducts = List<ByproductProjection>.unmodifiable(byproducts),
       choiceIdBySignature = Map<String, String>.unmodifiable(
         choiceIdBySignature,
       ),
       choiceFormationById = Map<String, PlannerChoiceFormation>.unmodifiable(
         choiceFormationById,
       ),
       choicePhaseById = Map<String, int>.unmodifiable(choicePhaseById),
       choiceEnemyVersionById = Map<String, String>.unmodifiable(
         choiceEnemyVersionById,
       ),
       choiceQuestNameById = Map<String, String>.unmodifiable(
         choiceQuestNameById,
       ),
       materialBaselines = List<ReplanMaterialBaseline>.unmodifiable(
         materialBaselines,
       ),
       userLocks = List<RunLockSpec>.unmodifiable(userLocks),
       scriptAttachments = List<PlanScriptAttachment>.unmodifiable(
         scriptAttachments,
       ),
       rewardBranches = List<PlannerRewardBranchOption>.unmodifiable(
         rewardBranches,
       );

  final SolverRequest request;

  /// Explicit planning instant (UTC) used to clip windows/eligibility. Part of
  /// the effective input identity; never an implicit "open all history".
  final DateTime? evaluationTimeUtc;

  /// First instant (UTC) after [evaluationTimeUtc] at which an event/quest
  /// boundary or the next region daily reset can change the planning result.
  /// The cached problem is reused only while the effective clock is before it.
  final DateTime? planningValidUntilUtc;

  /// AP represented by 1 slider/stepper budget unit (e.g. `1` when budget is in
  /// AP, or `140` / `120` when budget is in golden apple equivalents).
  final int appleUnitAp;
  final int beam;
  final int maxNodes;
  final String dataVersion;
  final String ruleVersion;
  final int planRevision;
  final Map<String, int> itemScaleById;
  final Map<String, String> itemNames;
  final Map<String, String> eventNames;
  final Map<String, String> questNames;
  final Map<String, String> teamNames;
  final Map<String, String> personNames;
  final Map<String, DateTime> windowDateUtcById;

  /// Original business [start,end) UTC range and its player-readable server
  /// local label for every current solver window.
  final Map<String, PlannerWindowRange> windowRangeById;

  /// Proven legacy stable-choice aliases (old choice id -> new stable id).
  final Map<String, String> legacyChoiceIdAliases;

  /// Legacy choice ids that could not be uniquely attributed and still need
  /// an explicit player reselection. Persisted with the draft so a later
  /// scope merge/split cannot turn an earlier ambiguity into a guessed binding.
  final Set<String> pendingLegacyChoiceIds;

  /// Locks whose complete binding belongs to already-ended windows. They stay
  /// in draft/history but are excluded from the current solver request.
  final Set<String> expiredUserLockIds;
  final List<ByproductProjection> byproducts;
  final Map<String, String> choiceIdBySignature;

  /// Actual formation per compiled solver choice identity (stable across
  /// replans because it is keyed by the same choiceId in the request).
  final Map<String, PlannerChoiceFormation> choiceFormationById;
  final Map<String, int> choicePhaseById;
  final Map<String, String> choiceEnemyVersionById;
  final Map<String, String> choiceQuestNameById;
  final List<ReplanMaterialBaseline> materialBaselines;
  final List<RunLockSpec> userLocks;
  final List<PlanScriptAttachment> scriptAttachments;
  final List<PlannerRewardBranchOption> rewardBranches;
  final bool rewardBranchesTruncated;
  final bool restrictedByMissingActMax;
  final bool candidateGenerationTruncated;
  final String? candidateGenerationTruncationReason;

  /// Unified attribution/settlement for historical execution rows. Null only
  /// for manually constructed contexts that did not pass through assembly.
  final PlannerExecutionSettlement? executionSettlement;

  /// A current hard input/lock condition that prevents solving or adoption
  /// before a worker request can even be constructed. `inputConflict` means
  /// the persisted lock is definitively unsatisfiable (for example actual
  /// completed runs already exceeded its upper bound, or its bound choice no
  /// longer exists); `noFeasibleFoundYet` means the legal domain is incomplete
  /// because of truncation and must not be reported as proven infeasible.
  final ShebaError? hardConstraintError;

  PlannerProblemContext copyWith({
    SolverRequest? request,
    int? planRevision,
    List<RunLockSpec>? userLocks,
    List<PlanScriptAttachment>? scriptAttachments,
    List<PlannerRewardBranchOption>? rewardBranches,
    bool clearRewardBranches = false,
  }) {
    return PlannerProblemContext(
      request: request ?? this.request,
      evaluationTimeUtc: evaluationTimeUtc,
      planningValidUntilUtc: planningValidUntilUtc,
      appleUnitAp: appleUnitAp,
      beam: beam,
      maxNodes: maxNodes,
      dataVersion: dataVersion,
      ruleVersion: ruleVersion,
      planRevision: planRevision ?? this.planRevision,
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
      byproducts: byproducts,
      choiceIdBySignature: choiceIdBySignature,
      choiceFormationById: choiceFormationById,
      choicePhaseById: choicePhaseById,
      choiceEnemyVersionById: choiceEnemyVersionById,
      choiceQuestNameById: choiceQuestNameById,
      materialBaselines: materialBaselines,
      userLocks: userLocks ?? this.userLocks,
      scriptAttachments: scriptAttachments ?? this.scriptAttachments,
      rewardBranches: clearRewardBranches
          ? const <PlannerRewardBranchOption>[]
          : (rewardBranches ?? this.rewardBranches),
      rewardBranchesTruncated: clearRewardBranches
          ? false
          : rewardBranchesTruncated,
      restrictedByMissingActMax: restrictedByMissingActMax,
      candidateGenerationTruncated: candidateGenerationTruncated,
      candidateGenerationTruncationReason: candidateGenerationTruncationReason,
      hardConstraintError: hardConstraintError,
      executionSettlement: executionSettlement,
    );
  }

  int scaleForItem(String itemId) {
    final s = itemScaleById[itemId];
    return (s != null && s > 0) ? s : 1;
  }

  String labelForItem(String id) => itemNames[id] ?? id;
  String labelForEvent(String id) => eventNames[id] ?? id;
  String labelForQuest(String id) => questNames[id] ?? id;
  String? windowLabelFor(String windowId) => windowRangeById[windowId]?.label;
  String questNameForChoice(String choiceId, String fallbackId) =>
      choiceQuestNameById[choiceId] ?? labelForQuest(fallbackId);
  String labelForTeam(String id) => teamNames[id] ?? id;
  String labelForPerson(String id) => personNames[id] ?? id;

  /// Resolve compiled stage metadata by stable choice id. Structured maps are
  /// authoritative; legacy stable ids can be decoded from their exact token
  /// format, otherwise the stage is unknown.
  ({int phase, String enemyVersion})? stageForChoice(String choiceId) {
    final phase = choicePhaseById[choiceId];
    final enemyVersion = choiceEnemyVersionById[choiceId];
    if (phase != null && enemyVersion != null) {
      return (phase: phase, enemyVersion: enemyVersion);
    }
    return PlannerChoiceIdentity.stageFromChoiceId(choiceId);
  }
}

/// Verified unlocked bond-stone threshold crossed during a specific step.
/// NEVER includes unconfirmed dreamfire levels.
final class PlannerBondStoneCrossing {
  const PlannerBondStoneCrossing({
    required this.personId,
    required this.personName,
    required this.thresholdAt,
    required this.stones,
    required this.windowId,
    this.estimatedDateUtc,
  });

  final String personId;
  final String personName;
  final int thresholdAt;
  final int stones;
  final String windowId;
  final DateTime? estimatedDateUtc;
}

/// One real slot of a compiled candidate segment: template role, actual
/// servant instance and equipped craft essence. Carried by stable choice
/// identity, never reconstructed from display names or bond deltas.
final class PlannerFormationSlotState {
  const PlannerFormationSlotState({
    required this.slotIndex,
    required this.roleCode,
    required this.roleLabel,
    this.servantId,
    this.servantName,
    this.ceId,
    this.ceName,
    this.ceIsMlb = false,
    this.ceIsSupport = false,
  });

  final int slotIndex;
  final String roleCode;
  final String roleLabel;
  final String? servantId;
  final String? servantName;
  final String? ceId;
  final String? ceName;
  final bool ceIsMlb;
  final bool ceIsSupport;
}

/// Complete actual formation for one compiled choice identity.
final class PlannerChoiceFormation {
  PlannerChoiceFormation({
    required this.templateId,
    required this.templateRevision,
    required this.templateName,
    required List<PlannerFormationSlotState> slots,
    this.formationFingerprint = '',
  }) : slots = List<PlannerFormationSlotState>.unmodifiable(slots);

  final String templateId;
  final int templateRevision;
  final String templateName;
  final List<PlannerFormationSlotState> slots;
  final String formationFingerprint;
}

/// Player-facing legal configuration derived from the current compiled
/// problem's approved candidates. One option maps to one stable choiceId, but
/// labels/grouping expose recognizable quest/template/open-slot/CE identity
/// instead of dumping that internal identity into the UI.
final class PlannerLegalChoiceOption {
  const PlannerLegalChoiceOption({
    required this.choiceId,
    required this.eventId,
    required this.windowId,
    required this.questId,
    required this.teamId,
    required this.groupKey,
    required this.groupLabel,
    required this.label,
    required this.progressLabel,
    this.phase,
    this.enemyVersion,
  });

  final String choiceId;
  final String eventId;
  final String windowId;
  final String questId;
  final String teamId;
  final String groupKey;
  final String groupLabel;
  final String label;
  final String progressLabel;
  final int? phase;
  final String? enemyVersion;

  String get searchText =>
      '$groupLabel $label $progressLabel ${phase ?? ''} ${enemyVersion ?? ''}'
          .toLowerCase();
}

final Expando<List<PlannerLegalChoiceOption>> _legalChoiceOptionsCache =
    Expando<List<PlannerLegalChoiceOption>>('sheba.legalChoiceOptions');

String _plannerServantDisplay(PlannerFormationSlotState slot) {
  if (slot.servantId == null) {
    return '空位';
  }
  return '${slot.servantName ?? slot.servantId}（#${slot.servantId}）';
}

String _plannerCeDisplay(PlannerFormationSlotState slot) {
  return '${slot.ceName ?? slot.ceId}（#${slot.ceId}'
      '${slot.ceIsMlb ? ' · 满破' : ''}'
      '${slot.ceIsSupport ? ' · 助战' : ''}）';
}

String _plannerStageSuffix(int? phase, String? enemyVersion) {
  final parts = <String>[];
  if (phase != null && phase != 1) {
    parts.add('阶段$phase');
  }
  if (enemyVersion != null &&
      enemyVersion.isNotEmpty &&
      enemyVersion != 'default') {
    parts.add(enemyVersion);
  }
  return parts.isEmpty ? '' : '（${parts.join(' / ')}）';
}

/// Cached per immutable planner problem so a large legal domain is formatted
/// once and the page can render filtered/grouped rows on demand.
List<PlannerLegalChoiceOption> plannerLegalChoiceOptions(
  PlannerProblemContext problem,
) {
  final cached = _legalChoiceOptionsCache[problem];
  if (cached != null) {
    return cached;
  }
  final raw =
      <
        ({
          SolverChoice choice,
          PlannerChoiceFormation? formation,
          int? phase,
          String? enemyVersion,
          String questName,
          String templateName,
          String groupKey,
          String groupLabel,
        })
      >[];
  for (final choice in problem.request.choices) {
    if (!choice.approved) {
      continue;
    }
    final formation = problem.choiceFormationById[choice.id];
    final stage = problem.stageForChoice(choice.id);
    final questName = problem.questNameForChoice(choice.id, choice.quest);
    final templateName =
        formation?.templateName ?? problem.labelForTeam(choice.team);
    final stageSuffix = _plannerStageSuffix(stage?.phase, stage?.enemyVersion);
    final windowLabel = problem.windowLabelFor(choice.window);
    final groupLabel = windowLabel == null || windowLabel.isEmpty
        ? '$questName$stageSuffix · $templateName'
        : '$questName$stageSuffix · $templateName · $windowLabel';
    final groupKey =
        '${choice.event}|${choice.window}|${choice.quest}|'
        '${stage?.phase ?? ''}|${stage?.enemyVersion ?? ''}|'
        '${formation?.templateId ?? choice.team}@r${formation?.templateRevision ?? 0}';
    raw.add((
      choice: choice,
      formation: formation,
      phase: stage?.phase,
      enemyVersion: stage?.enemyVersion,
      questName: questName,
      templateName: templateName,
      groupKey: groupKey,
      groupLabel: groupLabel,
    ));
  }

  // Fixed-slot CEs normally stay in the template header and are not repeated.
  // If an unlocked fixed role actually varies inside one group, expose only
  // those CE differences in the option rows.
  final fixedCeVariants = <String, Map<int, Set<String>>>{};
  for (final entry in raw) {
    final formation = entry.formation;
    if (formation == null) continue;
    for (final slot in formation.slots) {
      if (slot.roleCode != 'fixed_owned' || slot.ceId == null) continue;
      final signature = '${slot.ceId}|${slot.ceIsMlb}|${slot.ceIsSupport}';
      fixedCeVariants
          .putIfAbsent(entry.groupKey, () => <int, Set<String>>{})
          .putIfAbsent(slot.slotIndex, () => <String>{})
          .add(signature);
    }
  }

  final result = <PlannerLegalChoiceOption>[];
  for (final entry in raw) {
    final formation = entry.formation;
    final parts = <String>[];
    final progressParts = <String>[];
    if (formation != null) {
      for (final slot in formation.slots) {
        if (slot.roleCode == 'fixed_owned') {
          final variants =
              fixedCeVariants[entry.groupKey]?[slot.slotIndex]?.length ?? 0;
          if (slot.ceId != null && variants > 1) {
            parts.add(
              '礼装 · 位置 ${slot.slotIndex + 1}：${_plannerCeDisplay(slot)}',
            );
          }
          continue;
        }
        final servant = _plannerServantDisplay(slot);
        final ce = slot.ceId == null ? '' : ' · 礼装 ${_plannerCeDisplay(slot)}';
        parts.add('位置 ${slot.slotIndex + 1}（${slot.roleLabel}）：$servant$ce');
        progressParts.add('${slot.roleLabel} $servant$ce');
      }
    }
    if (parts.isEmpty) {
      parts.add('固定前排沿用模板配置');
    }
    if (progressParts.isEmpty) {
      progressParts.add('固定前排沿用模板配置');
    }
    result.add(
      PlannerLegalChoiceOption(
        choiceId: entry.choice.id,
        eventId: entry.choice.event,
        windowId: entry.choice.window,
        questId: entry.choice.quest,
        teamId: entry.choice.team,
        groupKey: entry.groupKey,
        groupLabel: entry.groupLabel,
        label: parts.join('；'),
        progressLabel: '${entry.groupLabel} · ${progressParts.join(' / ')}',
        phase: entry.phase,
        enemyVersion: entry.enemyVersion,
      ),
    );
  }
  _legalChoiceOptionsCache[problem] =
      List<PlannerLegalChoiceOption>.unmodifiable(result);
  return _legalChoiceOptionsCache[problem]!;
}

/// Slot/CE difference between a step and the preceding step. First segments
/// carry the full open-position configuration in [PlannerStepBreakdown.formation].
final class PlannerFormationChange {
  const PlannerFormationChange({
    required this.slotIndex,
    required this.roleLabel,
    this.previousServantId,
    this.previousServantName,
    this.servantId,
    this.servantName,
    this.previousCeId,
    this.previousCeName,
    this.previousCeIsMlb = false,
    this.previousCeIsSupport = false,
    this.ceId,
    this.ceName,
    this.ceIsMlb = false,
    this.ceIsSupport = false,
  });

  final int slotIndex;
  final String roleLabel;
  final String? previousServantId;
  final String? previousServantName;
  final String? servantId;
  final String? servantName;
  final String? previousCeId;
  final String? previousCeName;
  final bool previousCeIsMlb;
  final bool previousCeIsSupport;
  final String? ceId;
  final String? ceName;
  final bool ceIsMlb;
  final bool ceIsSupport;

  bool get servantChanged =>
      previousServantId != servantId || previousServantName != servantName;

  bool get ceChanged =>
      previousCeId != ceId ||
      previousCeName != ceName ||
      previousCeIsMlb != ceIsMlb ||
      previousCeIsSupport != ceIsSupport;
}

/// Per-segment execution delta derived strictly by differencing consecutive
/// `plan.steps[i].after` cumulative states (`docs/handoff/02-OPTIMIZER.md`).
final class PlannerStepBreakdown {
  PlannerStepBreakdown({
    required this.stepIndex,
    this.choiceId = '',
    required this.windowId,
    required this.eventId,
    required this.eventName,
    required this.questId,
    required this.questName,
    required this.teamId,
    required this.teamName,
    required this.setup,
    this.windowLabel,
    required this.tea,
    required this.runs,
    required this.apDelta,
    required this.grossAppleApDelta,
    required this.returnedAppleApDelta,
    required this.netAppleApDelta,
    required Map<String, int> applesUsedDelta,
    required Map<String, int> applesReturnedDelta,
    required Map<String, double> materialDeltas,
    required Map<String, double> byproductDeltas,
    required Map<String, int> bondDeltas,
    required List<PlannerBondStoneCrossing> crossedStones,
    this.phase,
    this.enemyVersion,
    this.formation,
    List<PlannerFormationChange> formationChanges =
        const <PlannerFormationChange>[],
  }) : applesUsedDelta = Map<String, int>.unmodifiable(applesUsedDelta),
       applesReturnedDelta = Map<String, int>.unmodifiable(applesReturnedDelta),
       materialDeltas = Map<String, double>.unmodifiable(materialDeltas),
       byproductDeltas = Map<String, double>.unmodifiable(byproductDeltas),
       bondDeltas = Map<String, int>.unmodifiable(bondDeltas),
       crossedStones = List<PlannerBondStoneCrossing>.unmodifiable(
         crossedStones,
       ),
       formationChanges = List<PlannerFormationChange>.unmodifiable(
         formationChanges,
       );

  final int stepIndex;
  final String choiceId;
  final String windowId;
  final String eventId;
  final String eventName;
  final String questId;
  final String questName;
  final String teamId;
  final String teamName;
  final String setup;

  /// Player-readable server-local [start,end) label for [windowId].
  final String? windowLabel;
  final bool tea;
  final int runs;
  final int apDelta;
  final int grossAppleApDelta;
  final int returnedAppleApDelta;
  final int netAppleApDelta;
  final Map<String, int> applesUsedDelta;
  final Map<String, int> applesReturnedDelta;
  final Map<String, double> materialDeltas;
  final Map<String, double> byproductDeltas;
  final Map<String, int> bondDeltas;
  final List<PlannerBondStoneCrossing> crossedStones;
  final int? phase;
  final String? enemyVersion;

  /// Actual slot/role/servant/CE configuration for this segment's choice.
  final PlannerChoiceFormation? formation;

  /// Changes relative to the previous segment; empty on the first segment or
  /// when the configuration is fully carried over.
  final List<PlannerFormationChange> formationChanges;

  int get totalBondDelta => bondDeltas.values.fold<int>(0, (sum, v) => sum + v);
}

/// Before/after diff shown when `switchLoss > 0` reduces team switches.
final class PlannerSwitchDelta {
  const PlannerSwitchDelta({
    required this.previousSwaps,
    required this.reducedSwaps,
    required this.previousRuns,
    required this.reducedRuns,
    required this.previousGrossAppleAp,
    required this.reducedGrossAppleAp,
    required this.previousTotalBond,
    required this.reducedTotalBond,
    required this.previousStones,
    required this.reducedStones,
  });

  final int previousSwaps;
  final int reducedSwaps;
  final int previousRuns;
  final int reducedRuns;
  final int previousGrossAppleAp;
  final int reducedGrossAppleAp;
  final int previousTotalBond;
  final int reducedTotalBond;
  final int previousStones;
  final int reducedStones;

  int get swapsSaved => previousSwaps - reducedSwaps;
  int get bondDelta => reducedTotalBond - previousTotalBond;
  int get stonesDelta => reducedStones - previousStones;
}

/// Compact summary snapshot used for side-by-side plan comparison (2 modes or
/// 2 open tabs).
final class PlannerComparisonSnapshot {
  const PlannerComparisonSnapshot({
    required this.label,
    required this.solverStatus,
    required this.hasPlan,
    required this.runs,
    required this.usedAp,
    required this.grossAppleAp,
    required this.returnedAppleAp,
    required this.netAppleAp,
    required this.swaps,
    required this.materialRate,
    required this.totalBond,
    required this.weightedBond,
    required this.stones,
  });

  final String label;
  final String solverStatus;
  final bool hasPlan;
  final int runs;
  final int usedAp;
  final int grossAppleAp;
  final int returnedAppleAp;
  final int netAppleAp;
  final int swaps;
  final double materialRate;
  final int totalBond;
  final int weightedBond;
  final int stones;
}

/// Rich optimizer output attached to [PlanEvaluationResult] when evaluated by
/// [OptimizerWorkspaceEvaluator].
final class PlannerSolverPayload {
  PlannerSolverPayload({
    required this.solverStatus,
    required this.isExhaustive,
    required this.hasPlan,
    required this.grossAppleAp,
    required this.returnedAppleAp,
    required this.netAppleAp,
    required this.leftAp,
    required this.swaps,
    required this.totalBond,
    required this.weightedBond,
    required this.stones,
    required this.materialRate,
    required this.curveFromCache,
    this.closestRuns,
    this.closestUsedAp,
    Map<String, double> closestMissingByItem = const <String, double>{},
    this.conflictAnalysis,
    this.switchDelta,
    List<PlannerStepBreakdown> stepBreakdowns = const <PlannerStepBreakdown>[],
    Map<String, int> applesUsed = const <String, int>{},
    Map<String, int> applesReturned = const <String, int>{},
    List<String> skipped = const <String>[],
    this.solverRequestId,
    this.solverAccountKey,
    this.solverSnapshotId,
    this.solverPlanRevision,
    this.solverDataVersion,
    this.solverRuleVersion,
    this.solverInputHash,
    Map<String, String> itemNames = const <String, String>{},
    this.rewardBranchId,
    this.rewardBranchDescription,
    Map<String, int> immediateShopItems = const <String, int>{},
    Map<String, int> immediateShopApples = const <String, int>{},
    List<String> replayViolations = const <String>[],
    this.rewardBranchesEvaluated = 0,
    this.rewardBranchWasTruncated = false,
  }) : stepBreakdowns = List<PlannerStepBreakdown>.unmodifiable(stepBreakdowns),
       applesUsed = Map<String, int>.unmodifiable(applesUsed),
       applesReturned = Map<String, int>.unmodifiable(applesReturned),
       skipped = List<String>.unmodifiable(skipped),
       itemNames = Map<String, String>.unmodifiable(itemNames),
       immediateShopItems = Map<String, int>.unmodifiable(immediateShopItems),
       immediateShopApples = Map<String, int>.unmodifiable(immediateShopApples),
       replayViolations = List<String>.unmodifiable(replayViolations),
       closestMissingByItem = Map<String, double>.unmodifiable(
         closestMissingByItem,
       );

  final String solverStatus;
  final bool isExhaustive;
  final bool hasPlan;
  final int grossAppleAp;
  final int returnedAppleAp;
  final int netAppleAp;
  final int leftAp;
  final int swaps;
  final int totalBond;
  final int weightedBond;
  final int stones;
  final double materialRate;
  final bool curveFromCache;
  final int? closestRuns;
  final int? closestUsedAp;
  final Map<String, double> closestMissingByItem;
  final ConflictAnalysis? conflictAnalysis;
  final PlannerSwitchDelta? switchDelta;
  final List<PlannerStepBreakdown> stepBreakdowns;
  final Map<String, int> applesUsed;
  final Map<String, int> applesReturned;
  final List<String> skipped;
  final int? solverRequestId;
  final String? solverAccountKey;
  final String? solverSnapshotId;
  final int? solverPlanRevision;
  final String? solverDataVersion;
  final String? solverRuleVersion;
  final String? solverInputHash;
  final Map<String, String> itemNames;
  final String? rewardBranchId;
  final String? rewardBranchDescription;
  final Map<String, int> immediateShopItems;
  final Map<String, int> immediateShopApples;
  final List<String> replayViolations;
  final int rewardBranchesEvaluated;
  final bool rewardBranchWasTruncated;

  /// A plan may be adopted only when it exists AND independent cashflow/drop
  /// replay produced zero violations. Invalid replays are never downgraded to
  /// an adoptable ordinary candidate.
  bool get canAdopt => hasPlan && replayViolations.isEmpty;

  PlannerSolverPayload withCurveFromCache(bool curveFromCache) =>
      PlannerSolverPayload(
        solverStatus: solverStatus,
        isExhaustive: isExhaustive,
        hasPlan: hasPlan,
        grossAppleAp: grossAppleAp,
        returnedAppleAp: returnedAppleAp,
        netAppleAp: netAppleAp,
        leftAp: leftAp,
        swaps: swaps,
        totalBond: totalBond,
        weightedBond: weightedBond,
        stones: stones,
        materialRate: materialRate,
        curveFromCache: curveFromCache,
        closestRuns: closestRuns,
        closestUsedAp: closestUsedAp,
        closestMissingByItem: closestMissingByItem,
        conflictAnalysis: conflictAnalysis,
        switchDelta: switchDelta,
        stepBreakdowns: stepBreakdowns,
        applesUsed: applesUsed,
        applesReturned: applesReturned,
        skipped: skipped,
        solverRequestId: solverRequestId,
        solverAccountKey: solverAccountKey,
        solverSnapshotId: solverSnapshotId,
        solverPlanRevision: solverPlanRevision,
        solverDataVersion: solverDataVersion,
        solverRuleVersion: solverRuleVersion,
        solverInputHash: solverInputHash,
        itemNames: itemNames,
        rewardBranchId: rewardBranchId,
        rewardBranchDescription: rewardBranchDescription,
        immediateShopItems: immediateShopItems,
        immediateShopApples: immediateShopApples,
        replayViolations: replayViolations,
        rewardBranchesEvaluated: rewardBranchesEvaluated,
        rewardBranchWasTruncated: rewardBranchWasTruncated,
      );

  PlannerComparisonSnapshot toComparisonSnapshot(String label) {
    final runs = stepBreakdowns.fold<int>(0, (s, b) => s + b.runs);
    final usedAp = stepBreakdowns.fold<int>(0, (s, b) => s + b.apDelta);
    return PlannerComparisonSnapshot(
      label: label,
      solverStatus: solverStatus,
      hasPlan: hasPlan,
      runs: runs,
      usedAp: usedAp,
      grossAppleAp: grossAppleAp,
      returnedAppleAp: returnedAppleAp,
      netAppleAp: netAppleAp,
      swaps: swaps,
      materialRate: materialRate,
      totalBond: totalBond,
      weightedBond: weightedBond,
      stones: stones,
    );
  }
}

/// Deterministic cache key for `SHEBA.curve` results (`02-OPTIMIZER.md` § P4.05).
final class PlannerCurveCacheKey {
  const PlannerCurveCacheKey({
    required this.inputHash,
    required this.mode,
    required this.stonesFirst,
    required this.switchLoss,
    required this.beam,
    required this.maxNodes,
    required this.appleCountAxis,
    required this.budgetsSignature,
  });

  final String inputHash;
  final SolverMode mode;
  final bool stonesFirst;
  final double switchLoss;
  final int beam;
  final int maxNodes;
  final bool appleCountAxis;
  final String budgetsSignature;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlannerCurveCacheKey &&
          other.inputHash == inputHash &&
          other.mode == mode &&
          other.stonesFirst == stonesFirst &&
          other.switchLoss == switchLoss &&
          other.beam == beam &&
          other.maxNodes == maxNodes &&
          other.appleCountAxis == appleCountAxis &&
          other.budgetsSignature == budgetsSignature;

  @override
  int get hashCode => Object.hash(
    inputHash,
    mode,
    stonesFirst,
    switchLoss,
    beam,
    maxNodes,
    appleCountAxis,
    budgetsSignature,
  );
}
