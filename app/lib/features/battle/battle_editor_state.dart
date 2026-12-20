// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Selectable verified battle case bound to an immutable [BattleScenario] and
/// its initial shared [BattleTimeline].
final class BattleWorkspaceCase {
  BattleWorkspaceCase({
    required this.caseId,
    required this.title,
    required this.subtitle,
    required this.scenario,
    required this.initialTimeline,
    Map<int, String> servantNamesBySlot = const <int, String>{},
  }) : servantNamesBySlot = Map<int, String>.unmodifiable(servantNamesBySlot);

  final String caseId;
  final String title;
  final String subtitle;
  final BattleScenario scenario;
  final BattleTimeline initialTimeline;
  final Map<int, String> servantNamesBySlot;
}

/// Independent battle timeline tab/draft inside a single account's battle
/// workspace (supports dual-tab editing of the same template with independent
/// revisions & undo/redo stacks).
final class BattleTimelineTabDraft {
  BattleTimelineTabDraft({
    required this.draftId,
    required this.caseId,
    required this.title,
    required this.editor,
    this.stalenessNotice,
    this.isVerifying = false,
    this.verificationError,
  });

  final String draftId;
  final String caseId;
  final String title;
  final BattleTimelineEditor editor;
  TimelineStalenessNotice? stalenessNotice;
  bool isVerifying;
  ShebaError? verificationError;

  BattleTimeline get timeline => editor.current;
  BattleVerificationReport? get lastVerification => editor.lastVerification;

  Map<String, Object?> toJson() => <String, Object?>{
        'draftId': draftId,
        'caseId': caseId,
        'title': title,
        'timeline': editor.current.toJson(),
      };
}

/// Per-account isolated battle workspace state persisted to Layer-3
/// `plan_revisions` (`planId = '__battle_timelines__'`).
final class BattleAccountState {
  BattleAccountState({
    this.persistedRevision = 0,
    List<BattleWorkspaceCase> cases = const <BattleWorkspaceCase>[],
    List<BattleTimelineTabDraft> drafts = const <BattleTimelineTabDraft>[],
    this.activeDraftIndex = 0,
    Map<String, int> templateRevisionByCaseId = const <String, int>{},
    Map<String, String> templateFingerprintByCaseId = const <String, String>{},
  })  : cases = List<BattleWorkspaceCase>.of(cases),
        drafts = List<BattleTimelineTabDraft>.of(drafts),
        templateRevisionByCaseId =
            Map<String, int>.of(templateRevisionByCaseId),
        templateFingerprintByCaseId =
            Map<String, String>.of(templateFingerprintByCaseId);

  static const String planId = '__battle_timelines__';
  static const String ruleVersion = 'p5.03.v1';

  int persistedRevision;
  final List<BattleWorkspaceCase> cases;
  final List<BattleTimelineTabDraft> drafts;
  int activeDraftIndex;
  final Map<String, int> templateRevisionByCaseId;
  final Map<String, String> templateFingerprintByCaseId;

  BattleTimelineTabDraft? get activeDraft {
    if (drafts.isEmpty) return null;
    final int idx = activeDraftIndex.clamp(0, drafts.length - 1);
    return drafts[idx];
  }

  BattleWorkspaceCase? caseById(String caseId) {
    for (final BattleWorkspaceCase c in cases) {
      if (c.caseId == caseId) return c;
    }
    return null;
  }

  String toInputsJson() => jsonEncode(<String, Object?>{
        'activeDraftIndex': activeDraftIndex,
        'drafts': <Object?>[for (final BattleTimelineTabDraft d in drafts) d.toJson()],
        'templateRevisionByCaseId': templateRevisionByCaseId,
        'templateFingerprintByCaseId': templateFingerprintByCaseId,
      });

  /// Restores saved Layer-3 timeline drafts for [cases] already registered in
  /// memory, preserving case bindings and skipping unknown/corrupt entries.
  void hydrateFromInputsJson(String rawJson, {required int revision}) {
    persistedRevision = revision;
    try {
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! Map<Object?, Object?>) return;
      final Object? rawRevs = decoded['templateRevisionByCaseId'];
      if (rawRevs is Map<Object?, Object?>) {
        for (final MapEntry<Object?, Object?> e in rawRevs.entries) {
          if (e.key is String && e.value is num) {
            templateRevisionByCaseId[e.key! as String] =
                (e.value! as num).toInt();
          }
        }
      }
      final Object? rawFps = decoded['templateFingerprintByCaseId'];
      if (rawFps is Map<Object?, Object?>) {
        for (final MapEntry<Object?, Object?> e in rawFps.entries) {
          if (e.key is String && e.value is String) {
            templateFingerprintByCaseId[e.key! as String] = e.value! as String;
          }
        }
      }
      final Object? rawDrafts = decoded['drafts'];
      if (rawDrafts is List<Object?> && rawDrafts.isNotEmpty) {
        final List<BattleTimelineTabDraft> restored =
            <BattleTimelineTabDraft>[];
        for (final Object? item in rawDrafts) {
          if (item is! Map<Object?, Object?>) continue;
          final Map<String, Object?> m = Map<String, Object?>.from(item);
          final String? draftId = m['draftId'] as String?;
          final String? caseId = m['caseId'] as String?;
          final String? title = m['title'] as String?;
          final Object? tlRaw = m['timeline'];
          if (draftId == null ||
              caseId == null ||
              title == null ||
              tlRaw is! Map<Object?, Object?>) {
            continue;
          }
          final BattleTimeline tl =
              BattleTimeline.fromJson(Map<String, Object?>.from(tlRaw));
          restored.add(
            BattleTimelineTabDraft(
              draftId: draftId,
              caseId: caseId,
              title: title,
              editor: BattleTimelineEditor(initial: tl),
            ),
          );
        }
        if (restored.isNotEmpty) {
          drafts
            ..clear()
            ..addAll(restored);
          final int savedIdx =
              (decoded['activeDraftIndex'] as num?)?.toInt() ?? 0;
          activeDraftIndex = savedIdx.clamp(0, drafts.length - 1);
        }
      }
    } catch (_) {
      // Ignore corrupt/legacy payload gracefully without crashing the shell.
    }
  }
}

/// Offline-safe default [BattleEnginePort] used before a battle scenario with
/// offline Laplace gameData is bound; never fabricates damage numbers.
final class UnboundOfflineBattleEngine implements BattleEnginePort {
  const UnboundOfflineBattleEngine();

  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    throw const ShebaError(
      kind: ShebaFailureKind.missingData,
      summary: '当前未加载离线战斗资料包，无法执行最低乱数模拟',
      nextAction: '请先在工作区加载离线游戏资料或选择已绑定的离线战斗案例后重验',
      causeCode: 'battle_missing_offline_dataset',
    );
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {
    throw const ShebaError(
      kind: ShebaFailureKind.missingData,
      summary: '当前未加载离线技能资料',
      nextAction: '请先加载离线游戏资料',
      causeCode: 'battle_missing_offline_skill',
    );
  }
}
