// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import '../scenario.dart';
import 'share_parser.dart';

/// Read-only projection of a player's owned servant summary (decoupled from
/// `sheba_account` so `sheba_battle` stays pure-Dart with minimal deps).
final class OwnedServantSummary {
  OwnedServantSummary({
    required this.servantId,
    required this.maxNpLevel,
    required List<int> skillLevels,
    List<int> appendSkillLevels = const <int>[0, 0, 0],
    this.ownedCount = 1,
  })  : skillLevels = List<int>.unmodifiable(skillLevels),
        appendSkillLevels = List<int>.unmodifiable(appendSkillLevels);

  final DecimalId servantId;
  final int maxNpLevel;
  final List<int> skillLevels;
  final List<int> appendSkillLevels;
  final int ownedCount;
}

/// Read-only projection of a player's owned Craft Essence summary.
final class OwnedCeSummary {
  const OwnedCeSummary({
    required this.ceId,
    required this.ownedCount,
    this.hasMlb = false,
  });

  final DecimalId ceId;
  final int ownedCount;
  final bool hasMlb;
}

/// Comparison status between an imported share slot (`原配`) and the player's
/// account (`我的账号`).
enum TeamSlotDiffStatus {
  matched('matched', '已满足'),
  missingServant('missing_servant', '未持有从者'),
  lowerNpOrSkill('lower_np_or_skill', '宝具或技能低于原配'),
  missingCe('missing_ce', '缺少指定礼装'),
  supportSlot('support_slot', '助战位'),
  emptySlot('empty_slot', '空位');

  const TeamSlotDiffStatus(this.code, this.label);

  final String code;
  final String label;
}

/// Per-slot side-by-side `原配 / 我的账号` comparison row.
final class TeamSlotDiff {
  TeamSlotDiff({
    required this.slotIndex,
    required this.status,
    required List<String> notes,
    this.requiredServantId,
    this.requiredNpLevel = 1,
    List<int> requiredSkillLevels = const <int>[10, 10, 10],
    this.requiredCeId,
    this.ownedServant,
    this.ownedCe,
  })  : requiredSkillLevels = List<int>.unmodifiable(requiredSkillLevels),
        notes = List<String>.unmodifiable(notes);

  final int slotIndex;
  final TeamSlotDiffStatus status;
  final DecimalId? requiredServantId;
  final int requiredNpLevel;
  final List<int> requiredSkillLevels;
  final DecimalId? requiredCeId;
  final OwnedServantSummary? ownedServant;
  final OwnedCeSummary? ownedCe;
  final List<String> notes;
}

/// Immutable side-by-side `原配 / 我的账号` diff report (`03-MODULES.md` P6.01 #3).
///
/// Strictly advisory: never auto-replaces servants, never adjusts skills,
/// never invents substitute teams, and NEVER blocks bookmarking/importing.
final class TeamAccountDiffReport {
  TeamAccountDiffReport({
    required this.recordFingerprint,
    required List<TeamSlotDiff> slots,
    required this.missingServantCount,
    required this.upgradeGapCount,
    required this.missingCeCount,
  }) : slots = List<TeamSlotDiff>.unmodifiable(slots);

  final String recordFingerprint;
  final List<TeamSlotDiff> slots;
  final int missingServantCount;
  final int upgradeGapCount;
  final int missingCeCount;

  /// Bookmarking and copying are ALWAYS allowed even with missing servants/CEs.
  bool get canBookmark => true;
}

/// Pure read-only comparator for `原配 / 我的账号`.
abstract final class TeamAccountDiffEngine {
  static TeamAccountDiffReport compare({
    required SharedTeamRecord share,
    required Map<DecimalId, OwnedServantSummary> ownedServants,
    required Map<DecimalId, OwnedCeSummary> ownedCes,
  }) {
    final List<TeamSlotDiff> diffs = <TeamSlotDiff>[];
    int missingSvt = 0;
    int upgradeGaps = 0;
    int missingCe = 0;

    for (final BattleFormationSlot slot in share.formation) {
      if (slot.isSupport) {
        diffs.add(
          TeamSlotDiff(
            slotIndex: slot.slotIndex,
            status: TeamSlotDiffStatus.supportSlot,
            requiredServantId: slot.servantId,
            requiredNpLevel: slot.npLevel,
            requiredSkillLevels: slot.skillLevels,
            requiredCeId: slot.ceId,
            notes: const <String>['助战位由好友提供，不要求自有持有'],
          ),
        );
        continue;
      }

      if (slot.servantId == null) {
        diffs.add(
          TeamSlotDiff(
            slotIndex: slot.slotIndex,
            status: TeamSlotDiffStatus.emptySlot,
            notes: const <String>['原配留空位'],
          ),
        );
        continue;
      }

      final OwnedServantSummary? ownedSvt = ownedServants[slot.servantId!];
      final OwnedCeSummary? ownedCe =
          slot.ceId == null ? null : ownedCes[slot.ceId!];
      final List<String> notes = <String>[];

      TeamSlotDiffStatus status = TeamSlotDiffStatus.matched;
      if (ownedSvt == null || ownedSvt.ownedCount <= 0) {
        status = TeamSlotDiffStatus.missingServant;
        missingSvt++;
        notes.add('原配从者 #${slot.servantId!.value} 当前账号未持有');
      } else {
        bool gap = false;
        if (ownedSvt.maxNpLevel < slot.npLevel) {
          gap = true;
          notes.add('宝具等级：原配 NP${slot.npLevel} / 我的账号 NP${ownedSvt.maxNpLevel}');
        }
        for (int i = 0;
            i < slot.skillLevels.length && i < ownedSvt.skillLevels.length;
            i++) {
          if (ownedSvt.skillLevels[i] < slot.skillLevels[i]) {
            gap = true;
            notes.add(
              '技能${i + 1}：原配 Lv.${slot.skillLevels[i]} / 我的账号 Lv.${ownedSvt.skillLevels[i]}',
            );
          }
        }
        if (gap) {
          status = TeamSlotDiffStatus.lowerNpOrSkill;
          upgradeGaps++;
        }
      }

      if (slot.ceId != null && (ownedCe == null || ownedCe.ownedCount <= 0)) {
        missingCe++;
        notes.add('原配礼装 #${slot.ceId!.value} 当前账号未持有');
        if (status == TeamSlotDiffStatus.matched) {
          status = TeamSlotDiffStatus.missingCe;
        }
      }

      if (notes.isEmpty) {
        notes.add('持有与练度均满足原配要求');
      }

      diffs.add(
        TeamSlotDiff(
          slotIndex: slot.slotIndex,
          status: status,
          requiredServantId: slot.servantId,
          requiredNpLevel: slot.npLevel,
          requiredSkillLevels: slot.skillLevels,
          requiredCeId: slot.ceId,
          ownedServant: ownedSvt,
          ownedCe: ownedCe,
          notes: notes,
        ),
      );
    }

    return TeamAccountDiffReport(
      recordFingerprint: share.contentFingerprint,
      slots: diffs,
      missingServantCount: missingSvt,
      upgradeGapCount: upgradeGaps,
      missingCeCount: missingCe,
    );
  }
}
