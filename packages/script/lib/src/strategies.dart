// SPDX-License-Identifier: AGPL-3.0-only

import 'document.dart';

/// Structured view of a single BB attack card rule (`card1`/`card2`/`card3`),
/// preserving any unknown extension fields inside the card object.
final class BbCardRule {
  BbCardRule({
    required this.type,
    required List<Object?> cards,
    this.criticalStar = 0,
    this.moreOrLess = true,
    Map<String, Object?> extraFields = const <String, Object?>{},
  })  : cards = List<Object?>.unmodifiable(cards),
        extraFields = Map<String, Object?>.unmodifiable(extraFields);

  final int type;
  final List<Object?> cards;
  final int criticalStar;
  final bool moreOrLess;
  final Map<String, Object?> extraFields;

  Map<String, Object?> toJson() => <String, Object?>{
        ...extraFields,
        'type': type,
        'cards': cards,
        'criticalStar': criticalStar,
        'more_or_less': moreOrLess,
      };

  factory BbCardRule.fromJson(Map<Object?, Object?> raw) {
    final Map<String, Object?> extra = <String, Object?>{};
    const Set<String> known = <String>{
      'type',
      'cards',
      'criticalStar',
      'more_or_less',
    };
    for (final MapEntry<Object?, Object?> e in raw.entries) {
      final String k = '${e.key}';
      if (!known.contains(k)) extra[k] = e.value;
    }
    return BbCardRule(
      type: (raw['type'] as num?)?.toInt() ?? 0,
      cards: (raw['cards'] as List<Object?>?) ?? const <Object?>[],
      criticalStar: (raw['criticalStar'] as num?)?.toInt() ?? 0,
      moreOrLess: (raw['more_or_less'] as bool?) ?? true,
      extraFields: extra,
    );
  }
}

/// Read-only view of `round<R>_turn<T>_strategy` inside a [BbScriptDocument].
final class BbTurnStrategyView {
  BbTurnStrategyView({
    required this.round,
    required this.turn,
    this.card1,
    this.card2,
    this.card3,
    List<bool>? breakpoint,
    this.colorFirst,
    List<Object?>? specialKeys,
    Map<String, Object?> unknownFields = const <String, Object?>{},
  })  : breakpoint =
            breakpoint == null ? null : List<bool>.unmodifiable(breakpoint),
        specialKeys =
            specialKeys == null ? null : List<Object?>.unmodifiable(specialKeys),
        unknownFields = Map<String, Object?>.unmodifiable(unknownFields);

  final int round;
  final int turn;
  final BbCardRule? card1;
  final BbCardRule? card2;
  final BbCardRule? card3;
  final List<bool>? breakpoint;
  final bool? colorFirst;
  final List<Object?>? specialKeys;
  final Map<String, Object?> unknownFields;
}

/// Patch-only editor for BB advanced turn strategies (`03-MODULES.md` § P6.03 #3).
///
/// Updates ONLY explicitly specified paths inside `round<R>_turn<T>_strategy`,
/// never overwriting sibling advanced keys (`breakpoint`, `colorFirst`,
/// `specialKeys`, unknown extensions) via a simplified default generator.
abstract final class BbStrategyPatcher {
  static String strategyKey(int round, int turn) =>
      'round${round}_turn${turn}_strategy';

  static String conditionKey(int round, int turn) =>
      'round${round}_turn${turn}_condition';

  static BbTurnStrategyView readTurnStrategy(
    BbScriptDocument doc, {
    required int round,
    required int turn,
  }) {
    final String key = strategyKey(round, turn);
    final Object? raw = doc.readPath(<String>[key]);
    if (raw is! Map<Object?, Object?>) {
      return BbTurnStrategyView(round: round, turn: turn);
    }
    const Set<String> known = <String>{
      'card1',
      'card2',
      'card3',
      'breakpoint',
      'colorFirst',
      'specialKeys',
    };
    final Map<String, Object?> unknown = <String, Object?>{};
    for (final MapEntry<Object?, Object?> e in raw.entries) {
      final String k = '${e.key}';
      if (!known.contains(k)) unknown[k] = e.value;
    }

    return BbTurnStrategyView(
      round: round,
      turn: turn,
      card1: raw['card1'] is Map<Object?, Object?>
          ? BbCardRule.fromJson(raw['card1']! as Map<Object?, Object?>)
          : null,
      card2: raw['card2'] is Map<Object?, Object?>
          ? BbCardRule.fromJson(raw['card2']! as Map<Object?, Object?>)
          : null,
      card3: raw['card3'] is Map<Object?, Object?>
          ? BbCardRule.fromJson(raw['card3']! as Map<Object?, Object?>)
          : null,
      breakpoint: raw['breakpoint'] is List<Object?>
          ? <bool>[
              for (final Object? b in raw['breakpoint']! as List<Object?>)
                b == true,
            ]
          : null,
      colorFirst: raw['colorFirst'] as bool?,
      specialKeys: raw['specialKeys'] is List<Object?>
          ? List<Object?>.of(raw['specialKeys']! as List<Object?>)
          : null,
      unknownFields: unknown,
    );
  }

  /// Applies patch-only updates to `round<R>_turn<T>_strategy` and optionally
  /// `round<R>_turn<T>_condition` without erasing any sibling or unknown keys.
  static BbScriptDocument patchTurnStrategy(
    BbScriptDocument doc, {
    required int round,
    required int turn,
    BbCardRule? card1,
    BbCardRule? card2,
    BbCardRule? card3,
    List<bool>? breakpoint,
    bool? colorFirst,
    List<Object?>? specialKeys,
    Map<String, Object?>? condition,
  }) {
    final String key = strategyKey(round, turn);
    BbScriptDocument next = doc;
    if (card1 != null) {
      next = next.patchPath(<String>[key, 'card1'], card1.toJson());
    }
    if (card2 != null) {
      next = next.patchPath(<String>[key, 'card2'], card2.toJson());
    }
    if (card3 != null) {
      next = next.patchPath(<String>[key, 'card3'], card3.toJson());
    }
    if (breakpoint != null) {
      next = next.patchPath(<String>[key, 'breakpoint'], breakpoint);
    }
    if (colorFirst != null) {
      next = next.patchPath(<String>[key, 'colorFirst'], colorFirst);
    }
    if (specialKeys != null) {
      next = next.patchPath(<String>[key, 'specialKeys'], specialKeys);
    }
    if (condition != null) {
      next = next.patchPath(<String>[conditionKey(round, turn)], condition);
    }
    return next;
  }
}
