// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Card rarity/category inside a [PoolRule] outcome table.
enum PoolOutcomeKind {
  targetSsr('target_ssr', 'UP 5★从者', true, 5),
  otherSsr('other_ssr', '常驻 5★从者', true, 5),
  srServant('sr_servant', '4★从者', true, 4),
  rServant('r_servant', '3★从者', true, 3),
  ssrCe('ssr_ce', '5★礼装', false, 5),
  srCe('sr_ce', '4★礼装', false, 4),
  rCe('r_ce', '3★礼装', false, 3);

  const PoolOutcomeKind(this.code, this.label, this.isServant, this.rarity);

  final String code;
  final String label;
  final bool isServant;
  final int rarity;
}

/// Weighted outcome entry inside a [PoolRule].
final class PoolGroupEntry {
  PoolGroupEntry({
    required this.cardId,
    required this.name,
    required this.kind,
    required this.weight,
  }) {
    if (cardId.trim().isEmpty) {
      throw const FormatException('cardId must not be empty');
    }
    if (weight < 0) {
      throw RangeError.value(weight, 'weight', 'must be >= 0');
    }
  }

  final String cardId;
  final String name;
  final PoolOutcomeKind kind;

  /// Integer weight in basis units (e.g. `80` out of `10000` = `0.80%`).
  final int weight;

  int get rarity => kind.rarity;
}

/// Multi-roll batch guarantee rule (e.g. FGO 10-roll: >=1 4★+ card & >=1 servant).
final class PoolGuaranteeRule {
  const PoolGuaranteeRule({
    this.minBatchPulls = 10,
    this.requireAtLeastOneSrOrHigher = true,
    this.requireAtLeastOneServant = true,
    this.requireAtLeastOneSsrServant = false,
  });

  final int minBatchPulls;
  final bool requireAtLeastOneSrOrHigher;
  final bool requireAtLeastOneServant;
  final bool requireAtLeastOneSsrServant;
}

/// Pool-scoped pity rule (e.g. FGO 330-pull rate-up SSR pity, never shared across pools).
final class PoolPityRule {
  const PoolPityRule({
    required this.pityPullCount,
    this.maxTriggersPerPool = 1,
    this.targetCardId,
  });

  final int pityPullCount;
  final int maxTriggersPerPool;
  final String? targetCardId;
}

/// Versioned, region-scoped gacha pool rule (`03-MODULES.md` § P3.04 item 1).
///
/// Unmodeled mechanics MUST be marked `isUnsupportedMechanic: true` (never
/// silently inheriting rules from another banner or server!).
final class PoolRule {
  PoolRule({
    required this.region,
    required this.poolId,
    required this.name,
    required this.ruleVersion,
    required this.validFromUtc,
    required this.validUntilUtc,
    required List<PoolGroupEntry> entries,
    this.singleCost = 3,
    this.multiCost = 30,
    this.multiBatchPulls = 10,
    this.bonusEveryNPulls = 10,
    this.guaranteeRule = const PoolGuaranteeRule(),
    this.pityRule,
    this.paidOnly = false,
    required this.source,
    this.isUnsupportedMechanic = false,
    this.unsupportedReason,
  }) : entries = List<PoolGroupEntry>.unmodifiable(entries);

  final Region region;
  final String poolId;
  final String name;
  final String ruleVersion;
  final DateTime validFromUtc;
  final DateTime validUntilUtc;
  final List<PoolGroupEntry> entries;
  final int singleCost;
  final int multiCost;

  /// Paid/ticket pulls in one multi batch (excluding the +1 bonus pull).
  final int multiBatchPulls;

  /// Grants +1 free bonus pull after every [bonusEveryNPulls] regular pulls
  /// (`10` = FGO 10+1; `0` = disabled).
  final int bonusEveryNPulls;
  final PoolGuaranteeRule? guaranteeRule;
  final PoolPityRule? pityRule;
  final bool paidOnly;
  final String source;
  final bool isUnsupportedMechanic;
  final String? unsupportedReason;

  int get totalWeight => entries.fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);

  int get targetSsrWeight => entries
      .where((PoolGroupEntry e) => e.kind == PoolOutcomeKind.targetSsr)
      .fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);

  /// Official published single-pull rate for the rate-up target SSR, strictly
  /// separated from Monte Carlo empirical simulation frequencies.
  double get officialSinglePullTargetRate =>
      totalWeight <= 0 ? 0.0 : targetSsrWeight / totalWeight;

  /// Validates all structural invariants before simulation; returns structured
  /// diagnostic issues (empty list == valid).
  List<String> validate() {
    final List<String> errors = <String>[];
    if (isUnsupportedMechanic) {
      errors.add(
        unsupportedReason ?? '卡池 $poolId 包含未建模机制（待补），禁止默用其他卡池规则。',
      );
      return errors;
    }
    if (poolId.trim().isEmpty) {
      errors.add('poolId 不能为空。');
    }
    if (ruleVersion.trim().isEmpty) {
      errors.add('ruleVersion 不能为空。');
    }
    if (!validFromUtc.isUtc || !validUntilUtc.isUtc) {
      errors.add('validFromUtc / validUntilUtc 必须为 UTC。');
    } else if (validFromUtc.isAfter(validUntilUtc)) {
      errors.add('validFromUtc 不得晚于 validUntilUtc。');
    }
    if (singleCost <= 0 || multiCost <= 0 || multiBatchPulls <= 0) {
      errors.add('单抽/十连消耗与批次抽数必须为正整数。');
    }
    if (bonusEveryNPulls < 0) {
      errors.add('bonusEveryNPulls 不可为负。');
    }
    if (entries.isEmpty || totalWeight <= 0) {
      errors.add('卡池权重表总权重必须大于 0。');
    }
    if (guaranteeRule != null) {
      if (guaranteeRule!.requireAtLeastOneSrOrHigher) {
        final int srPlusWeight = entries
            .where((PoolGroupEntry e) => e.rarity >= 4)
            .fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);
        if (srPlusWeight <= 0) {
          errors.add('保底 4★+ 条件子池权重不能为空。');
        }
      }
      if (guaranteeRule!.requireAtLeastOneServant) {
        final int svtWeight = entries
            .where((PoolGroupEntry e) => e.kind.isServant)
            .fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);
        if (svtWeight <= 0) {
          errors.add('保底从者条件子池权重不能为空。');
        }
      }
      if (guaranteeRule!.requireAtLeastOneSsrServant) {
        final int ssrSvtWeight = entries
            .where((PoolGroupEntry e) => e.kind.isServant && e.rarity == 5)
            .fold<int>(0, (int s, PoolGroupEntry e) => s + e.weight);
        if (ssrSvtWeight <= 0) {
          errors.add('福袋必得 5★ 从者子池权重不能为空。');
        }
      }
    }
    if (pityRule != null) {
      if (pityRule!.pityPullCount <= 0 || pityRule!.maxTriggersPerPool <= 0) {
        errors.add('保底计数阈值与触发上限必须为正整数。');
      }
      final bool hasTarget = entries.any(
        (PoolGroupEntry e) =>
            e.kind == PoolOutcomeKind.targetSsr &&
            (pityRule!.targetCardId == null ||
                e.cardId == pityRule!.targetCardId),
      );
      if (!hasTarget) {
        errors.add('保底规则指定的 UP 5★ 目标不在卡池表中。');
      }
    }
    return errors;
  }

  /// Standard modern FGO single-SSR rate-up pickup pool (0.8% target SSR,
  /// 10+1 bonus, 330-pull pool-scoped pity).
  factory PoolRule.standardPickup({
    required Region region,
    required String poolId,
    required String name,
    String targetCardId = 'target_ssr',
    String targetCardName = '当期 UP 5★',
    DateTime? validFromUtc,
    DateTime? validUntilUtc,
  }) =>
      PoolRule(
        region: region,
        poolId: poolId,
        name: name,
        ruleVersion: 'fgo-pickup-0.8-pity330-v1',
        validFromUtc: validFromUtc ?? DateTime.utc(2025, 1, 1),
        validUntilUtc: validUntilUtc ?? DateTime.utc(2030, 1, 1),
        entries: <PoolGroupEntry>[
          PoolGroupEntry(
            cardId: targetCardId,
            name: targetCardName,
            kind: PoolOutcomeKind.targetSsr,
            weight: 80, // 0.80%
          ),
          PoolGroupEntry(
            cardId: 'other_ssr',
            name: '常驻 5★从者',
            kind: PoolOutcomeKind.otherSsr,
            weight: 20, // 0.20%
          ),
          PoolGroupEntry(
            cardId: 'sr_svt',
            name: '4★从者',
            kind: PoolOutcomeKind.srServant,
            weight: 300, // 3.00%
          ),
          PoolGroupEntry(
            cardId: 'r_svt',
            name: '3★从者',
            kind: PoolOutcomeKind.rServant,
            weight: 4000, // 40.00%
          ),
          PoolGroupEntry(
            cardId: 'ssr_ce',
            name: '5★礼装',
            kind: PoolOutcomeKind.ssrCe,
            weight: 400, // 4.00%
          ),
          PoolGroupEntry(
            cardId: 'sr_ce',
            name: '4★礼装',
            kind: PoolOutcomeKind.srCe,
            weight: 1200, // 12.00%
          ),
          PoolGroupEntry(
            cardId: 'r_ce',
            name: '3★礼装',
            kind: PoolOutcomeKind.rCe,
            weight: 4000, // 40.00%
          ),
        ],
        singleCost: 3,
        multiCost: 30,
        multiBatchPulls: 10,
        bonusEveryNPulls: 10,
        guaranteeRule: const PoolGuaranteeRule(
          minBatchPulls: 10,
          requireAtLeastOneSrOrHigher: true,
          requireAtLeastOneServant: true,
        ),
        pityRule: PoolPityRule(
          pityPullCount: 330,
          maxTriggersPerPool: 1,
          targetCardId: targetCardId,
        ),
        paidOnly: false,
        source: 'fgo_standard_pickup_rule',
      );

  /// Standard paid-only GSSR (福袋: 15 paid SQ, 11 pulls, >=1 guaranteed 5★ servant).
  factory PoolRule.paidOnlyGssr({
    required Region region,
    required String poolId,
    required String name,
    String targetCardId = 'gssr_target_ssr',
    String targetCardName = '福袋目标 5★',
    DateTime? validFromUtc,
    DateTime? validUntilUtc,
  }) =>
      PoolRule(
        region: region,
        poolId: poolId,
        name: name,
        ruleVersion: 'fgo-gssr-15paid-v1',
        validFromUtc: validFromUtc ?? DateTime.utc(2025, 1, 1),
        validUntilUtc: validUntilUtc ?? DateTime.utc(2030, 1, 1),
        entries: <PoolGroupEntry>[
          PoolGroupEntry(
            cardId: targetCardId,
            name: targetCardName,
            kind: PoolOutcomeKind.targetSsr,
            weight: 100,
          ),
          PoolGroupEntry(
            cardId: 'gssr_other_ssr',
            name: '福袋其他 5★从者',
            kind: PoolOutcomeKind.otherSsr,
            weight: 400,
          ),
          PoolGroupEntry(
            cardId: 'sr_svt',
            name: '4★从者',
            kind: PoolOutcomeKind.srServant,
            weight: 1500,
          ),
          PoolGroupEntry(
            cardId: 'r_svt',
            name: '3★从者',
            kind: PoolOutcomeKind.rServant,
            weight: 4000,
          ),
          PoolGroupEntry(
            cardId: 'sr_ce',
            name: '4★礼装',
            kind: PoolOutcomeKind.srCe,
            weight: 4000,
          ),
        ],
        singleCost: 15,
        multiCost: 15,
        multiBatchPulls: 10,
        bonusEveryNPulls: 10,
        guaranteeRule: const PoolGuaranteeRule(
          minBatchPulls: 10,
          requireAtLeastOneSrOrHigher: true,
          requireAtLeastOneServant: true,
          requireAtLeastOneSsrServant: true,
        ),
        pityRule: null,
        paidOnly: true,
        source: 'fgo_gssr_paid15_rule',
      );
}
