// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';

import '../minimum_damage.dart';
import '../scenario.dart';

/// Capability status of a battle timeline (`03-MODULES.md` § P5.03 item 4).
enum BattleTimelineCapability {
  formationOnly('formation_only', '仅阵容'),
  hasActions('has_actions', '包含动作'),
  verifiedPath('verified_path', '已验证路径');

  const BattleTimelineCapability(this.code, this.label);

  final String code;
  final String label;

  static BattleTimelineCapability fromCode(String code) {
    for (final BattleTimelineCapability v in values) {
      if (v.code == code) return v;
    }
    return BattleTimelineCapability.formationOnly;
  }
}

/// Semantic source of a non-attack timeline action.
enum BattleActionSource {
  servantSkill('servant_skill', '从者技能'),
  masterSkill('master_skill', '御主礼装技能'),
  orderChange('order_change', '战斗服换人'),
  custom('custom', '扩展动作');

  const BattleActionSource(this.code, this.label);

  final String code;
  final String label;

  static BattleActionSource fromCode(String code) {
    for (final BattleActionSource v in values) {
      if (v.code == code) return v;
    }
    return BattleActionSource.servantSkill;
  }
}

/// Command card color inside an attack chain.
enum BattleCardType {
  arts('arts', 'Arts'),
  buster('buster', 'Buster'),
  quick('quick', 'Quick');

  const BattleCardType(this.code, this.label);

  final String code;
  final String label;

  static BattleCardType fromCode(String code) {
    for (final BattleCardType v in values) {
      if (v.code == code) return v;
    }
    return BattleCardType.arts;
  }
}

/// Stable servant identity decoupled from live front/backline slot indices.
final class TimelineServantInstance {
  const TimelineServantInstance({
    required this.instanceId,
    required this.initialSlotIndex,
    required this.displayName,
    this.servantId,
    this.ceId,
    this.isSupport = false,
  });

  final String instanceId;
  final int initialSlotIndex;
  final String displayName;
  final DecimalId? servantId;
  final DecimalId? ceId;
  final bool isSupport;

  Map<String, Object?> toJson() => <String, Object?>{
        'instanceId': instanceId,
        'initialSlotIndex': initialSlotIndex,
        'displayName': displayName,
        if (servantId != null) 'servantId': servantId!.value,
        if (ceId != null) 'ceId': ceId!.value,
        'isSupport': isSupport,
      };

  factory TimelineServantInstance.fromJson(Map<String, Object?> json) =>
      TimelineServantInstance(
        instanceId: json['instanceId']! as String,
        initialSlotIndex: (json['initialSlotIndex']! as num).toInt(),
        displayName: json['displayName']! as String,
        servantId: json['servantId'] is String
            ? DecimalId(json['servantId']! as String)
            : null,
        ceId: json['ceId'] is String ? DecimalId(json['ceId']! as String) : null,
        isSupport: json['isSupport'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimelineServantInstance &&
          other.instanceId == instanceId &&
          other.initialSlotIndex == initialSlotIndex &&
          other.displayName == displayName &&
          other.servantId == servantId &&
          other.ceId == ceId &&
          other.isSupport == isSupport;

  @override
  int get hashCode => Object.hash(
        instanceId,
        initialSlotIndex,
        displayName,
        servantId,
        ceId,
        isSupport,
      );
}

/// Live 0-based front/backline occupancy state (`0..2` front, `0..2` back).
///
/// Crucially, `backline` is indexed `0..2` (matching Chaldea Laplace's
/// `delegate.replaceMemberIndexes: [frontIndex, backIndex]`), NOT `3..5`.
final class TimelineLineupState {
  TimelineLineupState({
    required List<TimelineServantInstance?> frontline,
    required List<TimelineServantInstance?> backline,
  })  : frontline = List<TimelineServantInstance?>.unmodifiable(
          _normalizeSlots(frontline),
        ),
        backline = List<TimelineServantInstance?>.unmodifiable(
          _normalizeSlots(backline),
        );

  final List<TimelineServantInstance?> frontline;
  final List<TimelineServantInstance?> backline;

  static List<TimelineServantInstance?> _normalizeSlots(
    List<TimelineServantInstance?> src,
  ) {
    final List<TimelineServantInstance?> out =
        List<TimelineServantInstance?>.filled(3, null);
    for (int i = 0; i < 3 && i < src.length; i++) {
      out[i] = src[i];
    }
    return out;
  }

  TimelineServantInstance? resolveFrontSlot(int frontIndex) {
    if (frontIndex < 0 || frontIndex >= frontline.length) return null;
    return frontline[frontIndex];
  }

  TimelineServantInstance? resolveBackSlot(int backIndex) {
    if (backIndex < 0 || backIndex >= backline.length) return null;
    return backline[backIndex];
  }

  int? findFrontSlotByInstanceId(String instanceId) {
    for (int i = 0; i < frontline.length; i++) {
      if (frontline[i]?.instanceId == instanceId) return i;
    }
    return null;
  }

  /// Applies an Order Change swapping `frontline[frontIndex]` with
  /// `backline[backIndex]` (both 0-based `0..2`).
  TimelineLineupState applyOrderChange({
    required int frontIndex,
    required int backIndex,
  }) {
    if (frontIndex < 0 || frontIndex > 2) {
      throw RangeError.range(frontIndex, 0, 2, 'frontIndex');
    }
    if (backIndex < 0 || backIndex > 2) {
      throw RangeError.range(backIndex, 0, 2, 'backIndex');
    }
    final List<TimelineServantInstance?> nextFront =
        List<TimelineServantInstance?>.of(frontline);
    final List<TimelineServantInstance?> nextBack =
        List<TimelineServantInstance?>.of(backline);
    final TimelineServantInstance? outgoing = nextFront[frontIndex];
    final TimelineServantInstance? incoming = nextBack[backIndex];
    nextFront[frontIndex] = incoming;
    nextBack[backIndex] = outgoing;
    return TimelineLineupState(frontline: nextFront, backline: nextBack);
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'frontline': <Object?>[
          for (final TimelineServantInstance? s in frontline) s?.toJson(),
        ],
        'backline': <Object?>[
          for (final TimelineServantInstance? s in backline) s?.toJson(),
        ],
      };

  factory TimelineLineupState.fromJson(Map<String, Object?> json) {
    final List<Object?> rawFront =
        (json['frontline'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> rawBack =
        (json['backline'] as List<Object?>?) ?? const <Object?>[];
    return TimelineLineupState(
      frontline: <TimelineServantInstance?>[
        for (final Object? item in rawFront)
          item is Map<Object?, Object?>
              ? TimelineServantInstance.fromJson(
                  Map<String, Object?>.from(item),
                )
              : null,
      ],
      backline: <TimelineServantInstance?>[
        for (final Object? item in rawBack)
          item is Map<Object?, Object?>
              ? TimelineServantInstance.fromJson(
                  Map<String, Object?>.from(item),
                )
              : null,
      ],
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TimelineLineupState) return false;
    for (int i = 0; i < 3; i++) {
      if (frontline[i] != other.frontline[i] ||
          backline[i] != other.backline[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(frontline),
        Object.hashAll(backline),
      );
}

/// Ordered non-attack action inside a [TimelineTurn] (strictly 0-based).
final class TimelineAction {
  TimelineAction({
    required this.actionId,
    required this.source,
    this.actorSlot,
    this.actorInstanceId,
    required this.skillIndex,
    this.allyTargetSlot = 0,
    this.allyTargetInstanceId,
    this.enemyTargetSlot = 0,
    this.orderChangeFrontIndex,
    this.orderChangeBackIndex,
    Map<String, Object?>? condition,
    Map<String, Object?> branchParams = const <String, Object?>{},
    Map<String, Object?> unknownExtensions = const <String, Object?>{},
  })  : condition = condition == null ? null : _freezeMap(condition),
        branchParams = _freezeMap(branchParams),
        unknownExtensions = _freezeMap(unknownExtensions) {
    if (actionId.trim().isEmpty) {
      throw const FormatException('actionId must not be empty');
    }
    if (actorSlot != null && (actorSlot! < 0 || actorSlot! > 2)) {
      throw RangeError.range(actorSlot!, 0, 2, 'actorSlot');
    }
    if (skillIndex < 0 || skillIndex > 2) {
      throw RangeError.range(skillIndex, 0, 2, 'skillIndex');
    }
    if (allyTargetSlot < 0 || allyTargetSlot > 2) {
      throw RangeError.range(allyTargetSlot, 0, 2, 'allyTargetSlot');
    }
    if (enemyTargetSlot < 0 || enemyTargetSlot > 2) {
      throw RangeError.range(enemyTargetSlot, 0, 2, 'enemyTargetSlot');
    }
    if (orderChangeFrontIndex != null &&
        (orderChangeFrontIndex! < 0 || orderChangeFrontIndex! > 2)) {
      throw RangeError.range(
        orderChangeFrontIndex!,
        0,
        2,
        'orderChangeFrontIndex',
      );
    }
    if (orderChangeBackIndex != null &&
        (orderChangeBackIndex! < 0 || orderChangeBackIndex! > 2)) {
      throw RangeError.range(
        orderChangeBackIndex!,
        0,
        2,
        'orderChangeBackIndex',
      );
    }
  }

  final String actionId;
  final BattleActionSource source;
  final int? actorSlot;
  final String? actorInstanceId;
  final int skillIndex;
  final int allyTargetSlot;
  final String? allyTargetInstanceId;
  final int enemyTargetSlot;
  final int? orderChangeFrontIndex;
  final int? orderChangeBackIndex;
  final Map<String, Object?>? condition;
  final Map<String, Object?> branchParams;
  final Map<String, Object?> unknownExtensions;

  bool get isOrderChange =>
      source == BattleActionSource.orderChange ||
      (orderChangeFrontIndex != null && orderChangeBackIndex != null);

  TimelineAction copyWith({
    String? actionId,
    BattleActionSource? source,
    int? actorSlot,
    bool clearActorSlot = false,
    String? actorInstanceId,
    bool clearActorInstanceId = false,
    int? skillIndex,
    int? allyTargetSlot,
    String? allyTargetInstanceId,
    bool clearAllyTargetInstanceId = false,
    int? enemyTargetSlot,
    int? orderChangeFrontIndex,
    int? orderChangeBackIndex,
    Map<String, Object?>? condition,
    Map<String, Object?>? branchParams,
    Map<String, Object?>? unknownExtensions,
  }) =>
      TimelineAction(
        actionId: actionId ?? this.actionId,
        source: source ?? this.source,
        actorSlot: clearActorSlot ? null : (actorSlot ?? this.actorSlot),
        actorInstanceId: clearActorInstanceId
            ? null
            : (actorInstanceId ?? this.actorInstanceId),
        skillIndex: skillIndex ?? this.skillIndex,
        allyTargetSlot: allyTargetSlot ?? this.allyTargetSlot,
        allyTargetInstanceId: clearAllyTargetInstanceId
            ? null
            : (allyTargetInstanceId ?? this.allyTargetInstanceId),
        enemyTargetSlot: enemyTargetSlot ?? this.enemyTargetSlot,
        orderChangeFrontIndex:
            orderChangeFrontIndex ?? this.orderChangeFrontIndex,
        orderChangeBackIndex: orderChangeBackIndex ?? this.orderChangeBackIndex,
        condition: condition ?? this.condition,
        branchParams: branchParams ?? this.branchParams,
        unknownExtensions: unknownExtensions ?? this.unknownExtensions,
      );

  /// Emits the canonical Chaldea Laplace skill action JSON with minimum-roll
  /// `random = 900`.
  Map<String, Object?> toEngineActionJson() => <String, Object?>{
        'type': 'skill',
        'svt': (source == BattleActionSource.masterSkill ||
                source == BattleActionSource.orderChange)
            ? null
            : actorSlot,
        'skill': skillIndex,
        'options': <String, Object?>{
          'playerTarget': allyTargetSlot,
          'enemyTarget': enemyTargetSlot,
          'random': MinimumRollEnforcer.kMinimumRandomRoll,
          'threshold': 1000,
          'tailoredExecution': false,
        },
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'actionId': actionId,
        'source': source.code,
        if (actorSlot != null) 'actorSlot': actorSlot,
        if (actorInstanceId != null) 'actorInstanceId': actorInstanceId,
        'skillIndex': skillIndex,
        'allyTargetSlot': allyTargetSlot,
        if (allyTargetInstanceId != null)
          'allyTargetInstanceId': allyTargetInstanceId,
        'enemyTargetSlot': enemyTargetSlot,
        if (orderChangeFrontIndex != null)
          'orderChangeFrontIndex': orderChangeFrontIndex,
        if (orderChangeBackIndex != null)
          'orderChangeBackIndex': orderChangeBackIndex,
        if (condition != null) 'condition': condition,
        if (branchParams.isNotEmpty) 'branchParams': branchParams,
        if (unknownExtensions.isNotEmpty)
          'unknownExtensions': unknownExtensions,
      };

  factory TimelineAction.fromJson(Map<String, Object?> json) => TimelineAction(
        actionId: json['actionId']! as String,
        source: BattleActionSource.fromCode(json['source']! as String),
        actorSlot: (json['actorSlot'] as num?)?.toInt(),
        actorInstanceId: json['actorInstanceId'] as String?,
        skillIndex: (json['skillIndex']! as num).toInt(),
        allyTargetSlot: (json['allyTargetSlot'] as num?)?.toInt() ?? 0,
        allyTargetInstanceId: json['allyTargetInstanceId'] as String?,
        enemyTargetSlot: (json['enemyTargetSlot'] as num?)?.toInt() ?? 0,
        orderChangeFrontIndex:
            (json['orderChangeFrontIndex'] as num?)?.toInt(),
        orderChangeBackIndex: (json['orderChangeBackIndex'] as num?)?.toInt(),
        condition: json['condition'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['condition']! as Map<Object?, Object?>,
              )
            : null,
        branchParams: json['branchParams'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['branchParams']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
        unknownExtensions: json['unknownExtensions'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['unknownExtensions']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
      );
}

/// Ordered attack card inside a [TimelineTurn] (0-based slot & card indices).
final class TimelineAttackCard {
  TimelineAttackCard({
    required this.actorSlot,
    this.actorInstanceId,
    required this.isNp,
    required this.cardType,
    this.physicalCardIndex,
    this.commandCodeId,
    this.requireCritical = false,
  }) {
    if (actorSlot < 0 || actorSlot > 2) {
      throw RangeError.range(actorSlot, 0, 2, 'actorSlot');
    }
    if (physicalCardIndex != null &&
        (physicalCardIndex! < 0 || physicalCardIndex! > 4)) {
      throw RangeError.range(physicalCardIndex!, 0, 4, 'physicalCardIndex');
    }
  }

  final int actorSlot;
  final String? actorInstanceId;
  final bool isNp;
  final BattleCardType cardType;
  final int? physicalCardIndex;
  final DecimalId? commandCodeId;
  final bool requireCritical;

  TimelineAttackCard copyWith({
    int? actorSlot,
    String? actorInstanceId,
    bool? isNp,
    BattleCardType? cardType,
    int? physicalCardIndex,
    bool clearPhysicalCardIndex = false,
    DecimalId? commandCodeId,
    bool? requireCritical,
  }) =>
      TimelineAttackCard(
        actorSlot: actorSlot ?? this.actorSlot,
        actorInstanceId: actorInstanceId ?? this.actorInstanceId,
        isNp: isNp ?? this.isNp,
        cardType: cardType ?? this.cardType,
        physicalCardIndex: clearPhysicalCardIndex
            ? null
            : (physicalCardIndex ?? this.physicalCardIndex),
        commandCodeId: commandCodeId ?? this.commandCodeId,
        requireCritical: requireCritical ?? this.requireCritical,
      );

  Map<String, Object?> toEngineAttackJson() => <String, Object?>{
        'svt': actorSlot,
        'card': isNp ? null : (physicalCardIndex ?? 0),
        'isTD': isNp,
        'critical': requireCritical,
        'cardType': cardType.code,
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'actorSlot': actorSlot,
        if (actorInstanceId != null) 'actorInstanceId': actorInstanceId,
        'isNp': isNp,
        'cardType': cardType.code,
        if (physicalCardIndex != null) 'physicalCardIndex': physicalCardIndex,
        if (commandCodeId != null) 'commandCodeId': commandCodeId!.value,
        'requireCritical': requireCritical,
      };

  factory TimelineAttackCard.fromJson(Map<String, Object?> json) =>
      TimelineAttackCard(
        actorSlot: (json['actorSlot']! as num).toInt(),
        actorInstanceId: json['actorInstanceId'] as String?,
        isNp: json['isNp'] as bool? ?? false,
        cardType: BattleCardType.fromCode(
          (json['cardType'] as String?) ?? BattleCardType.arts.code,
        ),
        physicalCardIndex: (json['physicalCardIndex'] as num?)?.toInt(),
        commandCodeId: json['commandCodeId'] is String
            ? DecimalId(json['commandCodeId']! as String)
            : null,
        requireCritical: json['requireCritical'] as bool? ?? false,
      );
}

/// Single turn inside a [TimelineWave]: ordered skills + ordered 3-card attack
/// chain + strategies + branch choices + preserved unknown extensions.
final class TimelineTurn {
  TimelineTurn({
    required this.turnId,
    List<TimelineAction> orderedActions = const <TimelineAction>[],
    List<TimelineAttackCard> orderedAttacks = const <TimelineAttackCard>[],
    this.attackActionId,
    this.attackEnemyTargetSlot = 0,
    Map<String, Object?> strategies = const <String, Object?>{},
    Map<String, Object?> branches = const <String, Object?>{},
    Map<String, Object?> unknownExtensions = const <String, Object?>{},
  })  : orderedActions = List<TimelineAction>.unmodifiable(orderedActions),
        orderedAttacks = List<TimelineAttackCard>.unmodifiable(orderedAttacks),
        strategies = _freezeMap(strategies),
        branches = _freezeMap(branches),
        unknownExtensions = _freezeMap(unknownExtensions) {
    if (turnId.trim().isEmpty) {
      throw const FormatException('turnId must not be empty');
    }
    if (attackEnemyTargetSlot < 0 || attackEnemyTargetSlot > 2) {
      throw RangeError.range(
        attackEnemyTargetSlot,
        0,
        2,
        'attackEnemyTargetSlot',
      );
    }
  }

  final String turnId;
  final List<TimelineAction> orderedActions;
  final List<TimelineAttackCard> orderedAttacks;
  final String? attackActionId;
  final int attackEnemyTargetSlot;
  final Map<String, Object?> strategies;
  final Map<String, Object?> branches;
  final Map<String, Object?> unknownExtensions;

  TimelineTurn copyWith({
    String? turnId,
    List<TimelineAction>? orderedActions,
    List<TimelineAttackCard>? orderedAttacks,
    String? attackActionId,
    int? attackEnemyTargetSlot,
    Map<String, Object?>? strategies,
    Map<String, Object?>? branches,
    Map<String, Object?>? unknownExtensions,
  }) =>
      TimelineTurn(
        turnId: turnId ?? this.turnId,
        orderedActions: orderedActions ?? this.orderedActions,
        orderedAttacks: orderedAttacks ?? this.orderedAttacks,
        attackActionId: attackActionId ?? this.attackActionId,
        attackEnemyTargetSlot:
            attackEnemyTargetSlot ?? this.attackEnemyTargetSlot,
        strategies: strategies ?? this.strategies,
        branches: branches ?? this.branches,
        unknownExtensions: unknownExtensions ?? this.unknownExtensions,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'turnId': turnId,
        'orderedActions': <Object?>[
          for (final TimelineAction a in orderedActions) a.toJson(),
        ],
        'orderedAttacks': <Object?>[
          for (final TimelineAttackCard c in orderedAttacks) c.toJson(),
        ],
        if (attackActionId != null) 'attackActionId': attackActionId,
        'attackEnemyTargetSlot': attackEnemyTargetSlot,
        if (strategies.isNotEmpty) 'strategies': strategies,
        if (branches.isNotEmpty) 'branches': branches,
        if (unknownExtensions.isNotEmpty)
          'unknownExtensions': unknownExtensions,
      };

  factory TimelineTurn.fromJson(Map<String, Object?> json) => TimelineTurn(
        turnId: json['turnId']! as String,
        orderedActions: <TimelineAction>[
          for (final Object? item
              in (json['orderedActions'] as List<Object?>?) ?? const <Object?>[])
            TimelineAction.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
        ],
        orderedAttacks: <TimelineAttackCard>[
          for (final Object? item
              in (json['orderedAttacks'] as List<Object?>?) ?? const <Object?>[])
            TimelineAttackCard.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
        ],
        attackActionId: json['attackActionId'] as String?,
        attackEnemyTargetSlot:
            (json['attackEnemyTargetSlot'] as num?)?.toInt() ?? 0,
        strategies: json['strategies'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['strategies']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
        branches: json['branches'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['branches']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
        unknownExtensions: json['unknownExtensions'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['unknownExtensions']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
      );
}

/// Single wave inside a [BattleTimeline] (0-based [phase] & [enemySlots]).
final class TimelineWave {
  TimelineWave({
    required this.phase,
    List<int> enemySlots = const <int>[0, 1, 2],
    List<TimelineTurn> turns = const <TimelineTurn>[],
  })  : enemySlots = List<int>.unmodifiable(enemySlots),
        turns = List<TimelineTurn>.unmodifiable(turns) {
    if (phase < 0) {
      throw RangeError.value(phase, 'phase', 'must be >= 0');
    }
  }

  final int phase;
  final List<int> enemySlots;
  final List<TimelineTurn> turns;

  TimelineWave copyWith({
    int? phase,
    List<int>? enemySlots,
    List<TimelineTurn>? turns,
  }) =>
      TimelineWave(
        phase: phase ?? this.phase,
        enemySlots: enemySlots ?? this.enemySlots,
        turns: turns ?? this.turns,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'phase': phase,
        'enemySlots': enemySlots,
        'turns': <Object?>[for (final TimelineTurn t in turns) t.toJson()],
      };

  factory TimelineWave.fromJson(Map<String, Object?> json) => TimelineWave(
        phase: (json['phase']! as num).toInt(),
        enemySlots: <int>[
          for (final Object? s
              in (json['enemySlots'] as List<Object?>?) ?? const <int>[0, 1, 2])
            (s! as num).toInt(),
        ],
        turns: <TimelineTurn>[
          for (final Object? t
              in (json['turns'] as List<Object?>?) ?? const <Object?>[])
            TimelineTurn.fromJson(
              Map<String, Object?>.from(t! as Map<Object?, Object?>),
            ),
        ],
      );
}

/// Reverse-lookup record binding each timeline action or attack turn to its
/// live lineup snapshot and BB export boundary path (`roundR_turnT_*`).
final class TimelineActionBinding {
  const TimelineActionBinding({
    required this.waveIndex,
    required this.turnIndex,
    required this.turnId,
    required this.actionId,
    required this.isAttackTurn,
    required this.lineupBefore,
    required this.lineupAfter,
    required this.bbExportField,
    this.resolvedActorInstanceId,
    this.resolvedAllyTargetInstanceId,
  });

  final int waveIndex;
  final int turnIndex;
  final String turnId;
  final String actionId;
  final bool isAttackTurn;
  final TimelineLineupState lineupBefore;
  final TimelineLineupState lineupAfter;

  /// Boundary-converted BB field path (1-based round, 0-based turn).
  final String bbExportField;
  final String? resolvedActorInstanceId;
  final String? resolvedAllyTargetInstanceId;
}

/// Shared battle timeline (`03-MODULES.md` § P5.03): single source of truth
/// for both Laplace minimum-roll simulation and P6 BB script export.
final class BattleTimeline {
  BattleTimeline({
    required this.timelineId,
    required this.revision,
    required this.scenarioRef,
    required this.templateRevision,
    required this.formationFingerprint,
    required this.initialLineup,
    required List<TimelineWave> waves,
    this.capability = BattleTimelineCapability.formationOnly,
    this.lastVerifiedRevision,
    Map<String, Object?> unknownExtensions = const <String, Object?>{},
  })  : waves = List<TimelineWave>.unmodifiable(waves),
        unknownExtensions = _freezeMap(unknownExtensions) {
    if (timelineId.trim().isEmpty) {
      throw const FormatException('timelineId must not be empty');
    }
    if (revision <= 0) {
      throw RangeError.value(revision, 'revision', 'must be >= 1');
    }
    if (templateRevision <= 0) {
      throw RangeError.value(
        templateRevision,
        'templateRevision',
        'must be >= 1',
      );
    }
  }

  final String timelineId;
  final int revision;
  final String scenarioRef;
  final int templateRevision;
  final String formationFingerprint;
  final TimelineLineupState initialLineup;
  final List<TimelineWave> waves;
  final BattleTimelineCapability capability;
  final int? lastVerifiedRevision;
  final Map<String, Object?> unknownExtensions;

  bool get hasAnyOperations {
    for (final TimelineWave w in waves) {
      for (final TimelineTurn t in w.turns) {
        if (t.orderedActions.isNotEmpty || t.orderedAttacks.isNotEmpty) {
          return true;
        }
      }
    }
    return false;
  }

  /// Resolves live front/backline servant identities across every wave/turn
  /// after all Order Changes, returning the updated immutable timeline and
  /// reverse-lookup bindings for every action and attack turn.
  ({BattleTimeline resolved, List<TimelineActionBinding> bindings})
      resolveBindings() {
    TimelineLineupState currentLineup = initialLineup;
    final List<TimelineActionBinding> bindings = <TimelineActionBinding>[];
    final List<TimelineWave> resolvedWaves = <TimelineWave>[];

    for (int wIdx = 0; wIdx < waves.length; wIdx++) {
      final TimelineWave wave = waves[wIdx];
      final List<TimelineTurn> resolvedTurns = <TimelineTurn>[];
      for (int tIdx = 0; tIdx < wave.turns.length; tIdx++) {
        final TimelineTurn turn = wave.turns[tIdx];
        final List<TimelineAction> resolvedActions = <TimelineAction>[];

        for (int aIdx = 0; aIdx < turn.orderedActions.length; aIdx++) {
          final TimelineAction action = turn.orderedActions[aIdx];
          final TimelineLineupState before = currentLineup;
          String? actorInst;
          String? allyInst;

          if (action.source == BattleActionSource.servantSkill &&
              action.actorSlot != null) {
            actorInst = before.resolveFrontSlot(action.actorSlot!)?.instanceId;
          }
          if (action.source == BattleActionSource.servantSkill ||
              action.source == BattleActionSource.masterSkill) {
            allyInst = before.resolveFrontSlot(action.allyTargetSlot)?.instanceId;
          }

          TimelineLineupState after = before;
          if (action.isOrderChange &&
              action.orderChangeFrontIndex != null &&
              action.orderChangeBackIndex != null) {
            actorInst =
                before.resolveFrontSlot(action.orderChangeFrontIndex!)?.instanceId;
            allyInst =
                before.resolveBackSlot(action.orderChangeBackIndex!)?.instanceId;
            after = before.applyOrderChange(
              frontIndex: action.orderChangeFrontIndex!,
              backIndex: action.orderChangeBackIndex!,
            );
          }

          final TimelineAction updatedAction = action.copyWith(
            actorInstanceId: actorInst,
            clearActorInstanceId: actorInst == null,
            allyTargetInstanceId: allyInst,
            clearAllyTargetInstanceId: allyInst == null,
          );
          resolvedActions.add(updatedAction);
          bindings.add(
            TimelineActionBinding(
              waveIndex: wIdx,
              turnIndex: tIdx,
              turnId: turn.turnId,
              actionId: action.actionId,
              isAttackTurn: false,
              lineupBefore: before,
              lineupAfter: after,
              bbExportField: 'round${wIdx + 1}_turn${tIdx}_skill[$aIdx]',
              resolvedActorInstanceId: actorInst,
              resolvedAllyTargetInstanceId: allyInst,
            ),
          );
          currentLineup = after;
        }

        final List<TimelineAttackCard> resolvedAttacks = <TimelineAttackCard>[
          for (final TimelineAttackCard card in turn.orderedAttacks)
            card.copyWith(
              actorInstanceId:
                  currentLineup.resolveFrontSlot(card.actorSlot)?.instanceId,
            ),
        ];

        if (resolvedAttacks.isNotEmpty) {
          bindings.add(
            TimelineActionBinding(
              waveIndex: wIdx,
              turnIndex: tIdx,
              turnId: turn.turnId,
              actionId: turn.attackActionId ?? '${turn.turnId}_atk',
              isAttackTurn: true,
              lineupBefore: currentLineup,
              lineupAfter: currentLineup,
              bbExportField: 'round${wIdx + 1}_turn${tIdx}_np',
              resolvedActorInstanceId: resolvedAttacks.first.actorInstanceId,
            ),
          );
        }

        resolvedTurns.add(
          turn.copyWith(
            orderedActions: resolvedActions,
            orderedAttacks: resolvedAttacks,
          ),
        );
      }
      resolvedWaves.add(wave.copyWith(turns: resolvedTurns));
    }

    final BattleTimeline resolved = BattleTimeline(
      timelineId: timelineId,
      revision: revision,
      scenarioRef: scenarioRef,
      templateRevision: templateRevision,
      formationFingerprint: formationFingerprint,
      initialLineup: initialLineup,
      waves: resolvedWaves,
      capability: capability,
      lastVerifiedRevision: lastVerifiedRevision,
      unknownExtensions: unknownExtensions,
    );
    return (resolved: resolved, bindings: List.unmodifiable(bindings));
  }

  /// Deterministic verification cache key keyed by region, catalog version,
  /// formation fingerprint, and serialized actions digest.
  String computeCacheKey({
    required Region region,
    required String dataVersion,
  }) {
    final String payload = jsonEncode(<String, Object?>{
      'region': region.code,
      'dataVersion': dataVersion,
      'formationFingerprint': formationFingerprint,
      'waves': <Object?>[for (final TimelineWave w in waves) w.toJson()],
    });
    return '${region.code}|$dataVersion|$formationFingerprint|${payload.hashCode}';
  }

  /// Projects this shared timeline into an immutable [BattleScenario] working
  /// copy ready for `BattleTurnVerifier.verifyMinimumRoll(...)`.
  BattleScenario projectToScenario(BattleScenario baseScenario) {
    final List<Map<String, Object?>> engineActions = <Map<String, Object?>>[];
    final List<String> engineActionIds = <String>[];
    final List<List<int>> replacePairs = <List<int>>[];

    for (final TimelineWave wave in waves) {
      for (final TimelineTurn turn in wave.turns) {
        for (final TimelineAction action in turn.orderedActions) {
          engineActions.add(action.toEngineActionJson());
          engineActionIds.add(action.actionId);
          if (action.isOrderChange &&
              action.orderChangeFrontIndex != null &&
              action.orderChangeBackIndex != null) {
            replacePairs.add(<int>[
              action.orderChangeFrontIndex!,
              action.orderChangeBackIndex!,
            ]);
          }
        }
        if (turn.orderedAttacks.isNotEmpty) {
          engineActions.add(<String, Object?>{
            'type': 'attack',
            'attacks': <Object?>[
              for (final TimelineAttackCard c in turn.orderedAttacks)
                c.toEngineAttackJson(),
            ],
            'options': <String, Object?>{
              'playerTarget': 0,
              'enemyTarget': turn.attackEnemyTargetSlot,
              'random': MinimumRollEnforcer.kMinimumRandomRoll,
              'threshold': 1000,
              'tailoredExecution': false,
            },
          });
          engineActionIds.add(turn.attackActionId ?? '${turn.turnId}_atk');
        }
      }
    }

    final Map<String, Object?> nextDelegate = <String, Object?>{
      if (baseScenario.delegateData != null) ...baseScenario.delegateData!,
      if (replacePairs.isNotEmpty) 'replaceMemberIndexes': replacePairs,
    };
    nextDelegate.remove('damageSelections');
    nextDelegate.remove('damageRandomSelections');
    nextDelegate.remove('customDamageSelections');

    Map<String, Object?>? nextRaw;
    if (baseScenario.rawEnginePayload != null) {
      nextRaw = Map<String, Object?>.of(baseScenario.rawEnginePayload!);
      nextRaw['actions'] = engineActions;
      nextRaw['actionIds'] = engineActionIds;
      nextRaw['delegate'] = nextDelegate;
    }

    return BattleScenario(
      scenarioId: baseScenario.scenarioId,
      region: baseScenario.region,
      questId: baseScenario.questId,
      phase: baseScenario.phase,
      enemyHash: baseScenario.enemyHash,
      dataVersion: baseScenario.dataVersion,
      templateRevision: templateRevision,
      formation: baseScenario.formation,
      fieldEffects: baseScenario.fieldEffects,
      mysticCodeId: baseScenario.mysticCodeId,
      mysticCodeLevel: baseScenario.mysticCodeLevel,
      support: baseScenario.support,
      skillOverrides: baseScenario.skillOverrides,
      actions: engineActions,
      actionIds: engineActionIds,
      delegateData: nextDelegate,
      rawEnginePayload: nextRaw,
    );
  }

  /// Imports a [BattleScenario] into a structured [BattleTimeline] with
  /// resolved live servant identities and 0-based indices.
  static BattleTimeline fromScenario(
    BattleScenario scenario, {
    String? timelineId,
    Map<int, String> servantNamesBySlot = const <int, String>{},
  }) {
    final List<TimelineServantInstance?> front =
        List<TimelineServantInstance?>.filled(3, null);
    final List<TimelineServantInstance?> back =
        List<TimelineServantInstance?>.filled(3, null);

    for (final BattleFormationSlot slot in scenario.formation) {
      final String name = servantNamesBySlot[slot.slotIndex] ??
          (slot.servantId != null
              ? '从者 #${slot.servantId!.value}'
              : '空位 ${slot.slotIndex + 1}');
      final TimelineServantInstance inst = TimelineServantInstance(
        instanceId: 'slot_${slot.slotIndex}_${slot.servantId?.value ?? "none"}',
        initialSlotIndex: slot.slotIndex,
        displayName: name,
        servantId: slot.servantId,
        ceId: slot.ceId,
        isSupport: slot.isSupport,
      );
      if (slot.slotIndex < 3) {
        front[slot.slotIndex] = inst;
      } else {
        back[slot.slotIndex - 3] = inst;
      }
    }

    final List<List<int>> replacePairs = <List<int>>[];
    final Object? rawReplace = scenario.delegateData?['replaceMemberIndexes'];
    if (rawReplace is List<Object?>) {
      for (final Object? entry in rawReplace) {
        if (entry is List<Object?> && entry.length >= 2) {
          replacePairs.add(<int>[
            (entry[0]! as num).toInt(),
            (entry[1]! as num).toInt(),
          ]);
        }
      }
    }
    int replaceCursor = 0;

    final List<TimelineWave> waves = <TimelineWave>[];
    List<TimelineAction> pendingActions = <TimelineAction>[];
    int waveIdx = 0;

    for (int i = 0; i < scenario.actions.length; i++) {
      final Map<String, Object?> raw = scenario.actions[i];
      final String id = i < scenario.actionIds.length
          ? scenario.actionIds[i]
          : 'act_$i';
      final String type = (raw['type'] as String?) ?? 'skill';
      final Map<String, Object?> opts = raw['options'] is Map<Object?, Object?>
          ? Map<String, Object?>.from(raw['options']! as Map<Object?, Object?>)
          : const <String, Object?>{};

      if (type == 'skill') {
        final int? svt = (raw['svt'] as num?)?.toInt();
        final int skill = (raw['skill'] as num?)?.toInt() ?? 0;
        final bool isOc =
            svt == null && skill == 2 && replaceCursor < replacePairs.length;
        int? ocFront;
        int? ocBack;
        if (isOc) {
          ocFront = replacePairs[replaceCursor][0];
          ocBack = replacePairs[replaceCursor][1];
          replaceCursor++;
        }
        pendingActions.add(
          TimelineAction(
            actionId: id,
            source: isOc
                ? BattleActionSource.orderChange
                : (svt == null
                    ? BattleActionSource.masterSkill
                    : BattleActionSource.servantSkill),
            actorSlot: svt,
            skillIndex: skill,
            allyTargetSlot: (opts['playerTarget'] as num?)?.toInt() ?? 0,
            enemyTargetSlot: (opts['enemyTarget'] as num?)?.toInt() ?? 0,
            orderChangeFrontIndex: ocFront,
            orderChangeBackIndex: ocBack,
          ),
        );
      } else if (type == 'attack') {
        final List<TimelineAttackCard> cards = <TimelineAttackCard>[];
        final Object? rawAttacks = raw['attacks'];
        if (rawAttacks is List<Object?>) {
          for (final Object? c in rawAttacks) {
            if (c is Map<Object?, Object?>) {
              cards.add(
                TimelineAttackCard(
                  actorSlot: (c['svt'] as num?)?.toInt() ?? 0,
                  isNp: c['isTD'] as bool? ?? false,
                  cardType: BattleCardType.fromCode(
                    (c['cardType'] as String?) ?? BattleCardType.arts.code,
                  ),
                  physicalCardIndex: (c['card'] as num?)?.toInt(),
                  requireCritical: c['critical'] as bool? ?? false,
                ),
              );
            }
          }
        }
        waves.add(
          TimelineWave(
            phase: waveIdx,
            turns: <TimelineTurn>[
              TimelineTurn(
                turnId: 'w${waveIdx}_t0',
                orderedActions: pendingActions,
                orderedAttacks: cards,
                attackActionId: id,
                attackEnemyTargetSlot:
                    (opts['enemyTarget'] as num?)?.toInt() ?? 0,
              ),
            ],
          ),
        );
        pendingActions = <TimelineAction>[];
        waveIdx++;
      }
    }

    if (pendingActions.isNotEmpty || waves.isEmpty) {
      waves.add(
        TimelineWave(
          phase: waveIdx,
          turns: <TimelineTurn>[
            TimelineTurn(
              turnId: 'w${waveIdx}_t0',
              orderedActions: pendingActions,
            ),
          ],
        ),
      );
    }

    final String fingerprint = _computeFormationFingerprint(scenario.formation);
    final BattleTimeline rawTimeline = BattleTimeline(
      timelineId: timelineId ?? 'tl_${scenario.scenarioId}',
      revision: 1,
      scenarioRef: scenario.scenarioId,
      templateRevision: scenario.templateRevision,
      formationFingerprint: fingerprint,
      initialLineup: TimelineLineupState(frontline: front, backline: back),
      waves: waves,
      capability: scenario.actions.isEmpty
          ? BattleTimelineCapability.formationOnly
          : BattleTimelineCapability.hasActions,
    );
    return rawTimeline.resolveBindings().resolved;
  }

  static String _computeFormationFingerprint(
    List<BattleFormationSlot> formation,
  ) {
    final List<String> parts = <String>[
      for (final BattleFormationSlot s in formation)
        '${s.slotIndex}:${s.servantId?.value ?? "-"}:${s.level}:${s.npLevel}:${s.ceId?.value ?? "-"}:${s.ceLevel}',
    ];
    return parts.join('|');
  }

  BattleTimeline copyWith({
    String? timelineId,
    int? revision,
    String? scenarioRef,
    int? templateRevision,
    String? formationFingerprint,
    TimelineLineupState? initialLineup,
    List<TimelineWave>? waves,
    BattleTimelineCapability? capability,
    int? lastVerifiedRevision,
    bool clearLastVerifiedRevision = false,
    Map<String, Object?>? unknownExtensions,
  }) =>
      BattleTimeline(
        timelineId: timelineId ?? this.timelineId,
        revision: revision ?? this.revision,
        scenarioRef: scenarioRef ?? this.scenarioRef,
        templateRevision: templateRevision ?? this.templateRevision,
        formationFingerprint: formationFingerprint ?? this.formationFingerprint,
        initialLineup: initialLineup ?? this.initialLineup,
        waves: waves ?? this.waves,
        capability: capability ?? this.capability,
        lastVerifiedRevision: clearLastVerifiedRevision
            ? null
            : (lastVerifiedRevision ?? this.lastVerifiedRevision),
        unknownExtensions: unknownExtensions ?? this.unknownExtensions,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'timelineId': timelineId,
        'revision': revision,
        'scenarioRef': scenarioRef,
        'templateRevision': templateRevision,
        'formationFingerprint': formationFingerprint,
        'initialLineup': initialLineup.toJson(),
        'waves': <Object?>[for (final TimelineWave w in waves) w.toJson()],
        'capability': capability.code,
        if (lastVerifiedRevision != null)
          'lastVerifiedRevision': lastVerifiedRevision,
        if (unknownExtensions.isNotEmpty)
          'unknownExtensions': unknownExtensions,
      };

  factory BattleTimeline.fromJson(Map<String, Object?> json) => BattleTimeline(
        timelineId: json['timelineId']! as String,
        revision: (json['revision']! as num).toInt(),
        scenarioRef: json['scenarioRef']! as String,
        templateRevision: (json['templateRevision']! as num).toInt(),
        formationFingerprint: json['formationFingerprint']! as String,
        initialLineup: TimelineLineupState.fromJson(
          Map<String, Object?>.from(
            json['initialLineup']! as Map<Object?, Object?>,
          ),
        ),
        waves: <TimelineWave>[
          for (final Object? w
              in (json['waves'] as List<Object?>?) ?? const <Object?>[])
            TimelineWave.fromJson(
              Map<String, Object?>.from(w! as Map<Object?, Object?>),
            ),
        ],
        capability: BattleTimelineCapability.fromCode(
          (json['capability'] as String?) ??
              BattleTimelineCapability.formationOnly.code,
        ),
        lastVerifiedRevision: (json['lastVerifiedRevision'] as num?)?.toInt(),
        unknownExtensions: json['unknownExtensions'] is Map<Object?, Object?>
            ? Map<String, Object?>.from(
                json['unknownExtensions']! as Map<Object?, Object?>,
              )
            : const <String, Object?>{},
      );
}

Map<String, Object?> _freezeMap(Map<String, Object?> src) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<String, Object?> e in src.entries)
        e.key: _freezeValue(e.value),
    });

Object? _freezeValue(Object? v) {
  if (v is Map<Object?, Object?>) {
    return Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<Object?, Object?> e in v.entries)
        '${e.key}': _freezeValue(e.value),
    });
  }
  if (v is List<Object?>) {
    return List<Object?>.unmodifiable(
      <Object?>[for (final Object? item in v) _freezeValue(item)],
    );
  }
  return v;
}
