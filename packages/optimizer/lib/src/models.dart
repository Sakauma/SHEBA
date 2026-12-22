// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_material/sheba_material.dart';

/// Current schema version expected by `packages/optimizer/src/sheba.js`.
const int kSolverSchemaVersion = 1;

/// IEEE-754 double max safe integer (`2^53 - 1`) enforced by JS `Number.isSafeInteger`.
const int kJsMaxSafeInteger = 9007199254740991;

/// Default fixed-point scale when an exact LCM denominator would be too large.
const int kDefaultFallbackItemScale = 1000;

/// Supported solver optimization modes in `sheba.js`.
enum SolverMode {
  save('save'),
  material('material'),
  bond('bond'),
  balanced('balanced');

  const SolverMode(this.code);

  final String code;
}

/// Solver options matching `SHEBA.solve(input, options)` in `sheba.js`.
final class SolverOptions {
  SolverOptions({
    this.mode = SolverMode.balanced,
    this.beam = 64,
    this.maxNodes = 100000,
    this.grossLimit,
    this.appleCountLimit,
    this.stonesFirst = false,
    List<double> weights = const <double>[0.55, 0.35, 0.10],
    this.switchLoss = 0.0,
  }) : weights = List<double>.unmodifiable(weights) {
    if (appleCountLimit != null && appleCountLimit! < 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '苹果枚数上限不能为负。',
        causeCode: 'optimizer.negative_apple_count_limit',
      );
    }
  }

  final SolverMode mode;
  final int beam;
  final int maxNodes;
  final int? grossLimit;
  final int? appleCountLimit;
  final bool stonesFirst;
  final List<double> weights;
  final double switchLoss;

  Map<String, Object?> toJson() => <String, Object?>{
        'beam': beam,
        if (grossLimit != null) 'grossLimit': grossLimit,
        if (appleCountLimit != null) 'appleCountLimit': appleCountLimit,
        'maxNodes': maxNodes,
        'mode': mode.code,
        'stonesFirst': stonesFirst,
        'switchLoss': switchLoss,
        'weights': weights,
      };
}

/// Material demand target entry in schema v1 (`need > 0`).
final class SolverTarget {
  const SolverTarget({
    required this.id,
    required this.need,
    this.priority = 0,
    this.hard = false,
  });

  final String id;
  final int need;
  final int priority;
  final bool hard;

  Map<String, Object?> toJson() => <String, Object?>{
        if (hard) 'hard': true,
        'id': id,
        'need': need,
        if (priority != 0) 'priority': priority,
      };
}

/// Verified uncrossed Saint Quartz bond milestone (`0 < at <= person.remaining`).
final class SolverStoneMilestone {
  const SolverStoneMilestone({
    required this.at,
    required this.amount,
    this.rewardId,
  });

  final int at;
  final int amount;
  final String? rewardId;

  Map<String, Object?> toJson() => <String, Object?>{
        'amount': amount,
        'at': at,
        if (rewardId != null) 'rewardId': rewardId,
      };
}

/// Shared bond group entry in schema v1.
final class SolverPerson {
  SolverPerson({
    required this.id,
    required this.remaining,
    this.weight = 1,
    List<SolverStoneMilestone> stones = const <SolverStoneMilestone>[],
  }) : stones = List<SolverStoneMilestone>.unmodifiable(stones);

  final String id;
  final int remaining;
  final int weight;
  final List<SolverStoneMilestone> stones;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'remaining': remaining,
        if (stones.isNotEmpty)
          'stones': <Object?>[for (final s in stones) s.toJson()],
        if (weight != 1) 'weight': weight,
      };
}

/// Apple resource entry in schema v1 (zero SQ refill).
final class SolverApple {
  const SolverApple({
    required this.id,
    required this.ap,
    required this.stock,
    this.reserve = 0,
    this.limit,
  });

  final String id;
  final int ap;
  final int stock;
  final int reserve;
  final int? limit;

  Map<String, Object?> toJson() => <String, Object?>{
        'ap': ap,
        'id': id,
        if (limit != null) 'limit': limit,
        if (reserve != 0) 'reserve': reserve,
        'stock': stock,
      };
}

/// Chronological time window entry in schema v1.
final class SolverWindow {
  SolverWindow({
    required this.id,
    required this.ap,
    required this.maxRuns,
    this.carryCap,
    this.tea = 0,
    this.teaUntil,
    Map<String, int> appleMin = const <String, int>{},
    Map<String, int> appleMax = const <String, int>{},
  })  : appleMin = Map<String, int>.unmodifiable(appleMin),
        appleMax = Map<String, int>.unmodifiable(appleMax);

  final String id;
  final int ap;
  final int maxRuns;
  final int? carryCap;
  final int tea;
  final String? teaUntil;
  final Map<String, int> appleMin;
  final Map<String, int> appleMax;

  Map<String, Object?> toJson() => <String, Object?>{
        'ap': ap,
        if (appleMax.isNotEmpty) 'appleMax': _sortedIntMap(appleMax),
        if (appleMin.isNotEmpty) 'appleMin': _sortedIntMap(appleMin),
        if (carryCap != null) 'carryCap': carryCap,
        'id': id,
        'maxRuns': maxRuns,
        if (tea != 0) 'tea': tea,
        if (teaUntil != null) 'teaUntil': teaUntil,
      };
}

/// Cumulative event track entry in schema v1.
final class SolverTrack {
  const SolverTrack({required this.id});

  final String id;

  Map<String, Object?> toJson() => <String, Object?>{'id': id};
}

/// Track-triggered indirect reward entry in schema v1.
final class SolverReward {
  SolverReward({
    required this.id,
    required this.track,
    required this.first,
    this.every = 1,
    this.limit = 1,
    Map<String, int> items = const <String, int>{},
    Map<String, int> apples = const <String, int>{},
  })  : items = Map<String, int>.unmodifiable(items),
        apples = Map<String, int>.unmodifiable(apples);

  final String id;
  final String track;
  final int first;
  final int every;
  final int limit;
  final Map<String, int> items;
  final Map<String, int> apples;

  Map<String, Object?> toJson() => <String, Object?>{
        if (apples.isNotEmpty) 'apples': _sortedIntMap(apples),
        if (every != 1) 'every': every,
        'first': first,
        'id': id,
        if (items.isNotEmpty) 'items': _sortedIntMap(items),
        if (limit != 1) 'limit': limit,
        'track': track,
      };
}

/// Single executable farming choice variant in schema v1.
final class SolverChoice {
  SolverChoice({
    required this.id,
    required this.event,
    required this.window,
    required this.quest,
    required this.team,
    required this.setup,
    required this.source,
    required this.samples,
    required this.approved,
    required this.ap,
    Map<String, int> items = const <String, int>{},
    Map<String, int> tracks = const <String, int>{},
    Map<String, int> bond = const <String, int>{},
    this.tea = false,
    List<String> requireRoom = const <String>[],
    Map<String, int> minBond = const <String, int>{},
    Map<String, int> beforeBond = const <String, int>{},
  })  : items = Map<String, int>.unmodifiable(items),
        tracks = Map<String, int>.unmodifiable(tracks),
        bond = Map<String, int>.unmodifiable(bond),
        requireRoom = List<String>.unmodifiable(requireRoom),
        minBond = Map<String, int>.unmodifiable(minBond),
        beforeBond = Map<String, int>.unmodifiable(beforeBond);

  final String id;
  final String event;
  final String window;
  final String quest;
  final String team;
  final String setup;
  final String source;
  final int samples;
  final bool approved;
  final int ap;
  final Map<String, int> items;
  final Map<String, int> tracks;
  final Map<String, int> bond;
  final bool tea;
  final List<String> requireRoom;
  final Map<String, int> minBond;
  final Map<String, int> beforeBond;

  Map<String, Object?> toJson() => <String, Object?>{
        'ap': ap,
        'approved': approved,
        if (beforeBond.isNotEmpty) 'beforeBond': _sortedIntMap(beforeBond),
        if (bond.isNotEmpty) 'bond': _sortedIntMap(bond),
        'event': event,
        'id': id,
        if (items.isNotEmpty) 'items': _sortedIntMap(items),
        if (minBond.isNotEmpty) 'minBond': _sortedIntMap(minBond),
        'quest': quest,
        if (requireRoom.isNotEmpty) 'requireRoom': requireRoom,
        'samples': samples,
        'setup': setup,
        'source': source,
        if (tea) 'tea': true,
        'team': team,
        if (tracks.isNotEmpty) 'tracks': _sortedIntMap(tracks),
        'window': window,
      };
}

/// Run-count lock across a set of choice variants in schema v1.
final class SolverLock {
  SolverLock({
    required this.id,
    required List<String> choices,
    this.min = 0,
    this.max,
  }) : choices = List<String>.unmodifiable(choices);

  final String id;
  final List<String> choices;
  final int min;
  final int? max;

  Map<String, Object?> toJson() => <String, Object?>{
        'choices': choices,
        'id': id,
        if (max != null) 'max': max,
        if (min != 0) 'min': min,
      };
}

/// Immutable schema-v1 solver request payload accepted by `sheba.js`.
final class SolverRequest {
  SolverRequest({
    this.version = kSolverSchemaVersion,
    required List<String> selectedEvents,
    required List<SolverTarget> targets,
    required List<SolverPerson> people,
    required List<SolverApple> apples,
    required List<SolverWindow> windows,
    required List<SolverChoice> choices,
    List<SolverLock> locks = const <SolverLock>[],
    List<SolverTrack> tracks = const <SolverTrack>[],
    List<SolverReward> rewards = const <SolverReward>[],
  })  : selectedEvents = List<String>.unmodifiable(selectedEvents),
        targets = List<SolverTarget>.unmodifiable(targets),
        people = List<SolverPerson>.unmodifiable(people),
        apples = List<SolverApple>.unmodifiable(apples),
        windows = List<SolverWindow>.unmodifiable(windows),
        choices = List<SolverChoice>.unmodifiable(choices),
        locks = List<SolverLock>.unmodifiable(locks),
        tracks = List<SolverTrack>.unmodifiable(tracks),
        rewards = List<SolverReward>.unmodifiable(rewards);

  final int version;
  final List<String> selectedEvents;
  final List<SolverTarget> targets;
  final List<SolverPerson> people;
  final List<SolverApple> apples;
  final List<SolverWindow> windows;
  final List<SolverChoice> choices;
  final List<SolverLock> locks;
  final List<SolverTrack> tracks;
  final List<SolverReward> rewards;

  Map<String, Object?> toJson() => <String, Object?>{
        'apples': <Object?>[for (final a in apples) a.toJson()],
        'choices': <Object?>[for (final c in choices) c.toJson()],
        if (locks.isNotEmpty)
          'locks': <Object?>[for (final l in locks) l.toJson()],
        'people': <Object?>[for (final p in people) p.toJson()],
        if (rewards.isNotEmpty)
          'rewards': <Object?>[for (final r in rewards) r.toJson()],
        'selectedEvents': selectedEvents,
        'targets': <Object?>[for (final t in targets) t.toJson()],
        if (tracks.isNotEmpty)
          'tracks': <Object?>[for (final tr in tracks) tr.toJson()],
        'version': version,
        'windows': <Object?>[for (final w in windows) w.toJson()],
      };

  /// Canonical JSON string with recursively sorted object keys and preserved
  /// business array order for deterministic SHA-256 `inputHash`.
  String toCanonicalJson() {
    final String? cached = _solverRequestCanonicalJsonCache[this];
    if (cached != null) {
      return cached;
    }
    final String encoded = jsonEncode(canonicalizeJsonValue(toJson()));
    _solverRequestCanonicalJsonCache[this] = encoded;
    return encoded;
  }
}

/// A SolverRequest is immutable, so its canonical JSON string can be reused
/// across identity hashing, curve keys and worker serialization. This keeps
/// large (thousands of choices) requests from being re-sorted/re-encoded for
/// every fingerprint computation.
final Expando<String> _solverRequestCanonicalJsonCache =
    Expando<String>('solverRequestCanonicalJson');

/// Per-item fixed-point scaling record tracking exactness vs rounding error bound.
final class FixedScaleEntry {
  const FixedScaleEntry({
    required this.solverItemId,
    required this.itemId,
    required this.scale,
    required this.isExact,
    required this.maxPerRunRoundingError,
  });

  final String solverItemId;
  final DecimalId itemId;
  final int scale;
  final bool isExact;

  /// `0/1` when [isExact] is true; otherwise `1 / (2 * scale)`, meaning an
  /// `N`-run path has at most `N / (2 * scale)` rounding error before exact
  /// rational replay.
  final RationalQuantity maxPerRunRoundingError;

  int scaleNeed(int integerNeed) => integerNeed * scale;

  int scaleRate(RationalQuantity rate) {
    final BigInt scaledNum = BigInt.from(rate.numerator) * BigInt.from(scale);
    final BigInt den = BigInt.from(rate.denominator);
    if (isExact && scaledNum % den == BigInt.zero) {
      return (scaledNum ~/ den).toInt();
    }
    // Round half away from zero on non-negative rates: (2*num + den) ~/ (2*den).
    return ((scaledNum * BigInt.two + den) ~/ (den * BigInt.two)).toInt();
  }
}

/// Collection of per-item fixed-point scales used during one compilation.
final class FixedScaleTable {
  FixedScaleTable(Map<String, FixedScaleEntry> entriesBySolverId)
      : entriesBySolverId = Map<String, FixedScaleEntry>.unmodifiable(
          entriesBySolverId,
        );

  final Map<String, FixedScaleEntry> entriesBySolverId;

  bool get allExact => entriesBySolverId.values.every((e) => e.isExact);

  FixedScaleEntry? operator [](String solverItemId) =>
      entriesBySolverId[solverItemId];
}

/// Off-solver projection of 0-need items and untargeted byproducts kept for
/// lossless replay display without polluting solver utility scoring.
final class ByproductProjection {
  ByproductProjection({
    required this.itemId,
    required this.zeroDemandLine,
    required Map<String, RationalQuantity> ratePerRunByChoiceId,
  }) : ratePerRunByChoiceId = Map<String, RationalQuantity>.unmodifiable(
          ratePerRunByChoiceId,
        );

  final DecimalId itemId;
  final bool zeroDemandLine;
  final Map<String, RationalQuantity> ratePerRunByChoiceId;
}

/// Diagnostic explaining why a candidate choice was skipped prior to solving.
final class SkippedChoiceDiagnostic {
  const SkippedChoiceDiagnostic({
    required this.choiceId,
    required this.eventId,
    required this.questId,
    required this.reason,
    required this.detail,
  });

  final String choiceId;
  final DecimalId eventId;
  final DecimalId questId;
  final String reason;
  final String detail;
}

/// Diagnostic explaining why a bond group was excluded from `people`.
final class ExcludedBondDiagnostic {
  const ExcludedBondDiagnostic({
    required this.bondGroupId,
    required this.svtId,
    required this.reason,
  });

  final DecimalId bondGroupId;
  final DecimalId svtId;
  final String reason;
}

/// Bidirectional lookup table mapping opaque solver IDs back to domain IDs.
final class SolverIdLookupTable {
  SolverIdLookupTable({
    required Map<String, DecimalId> itemBySolverId,
    required Map<String, DecimalId> bondGroupBySolverId,
    required Map<String, DecimalId> eventBySolverId,
    required Map<String, DecimalId> questBySolverId,
    required Map<String, AppleKind> appleBySolverId,
    required Map<String, String> templateByChoiceId,
  })  : itemBySolverId = Map<String, DecimalId>.unmodifiable(itemBySolverId),
        bondGroupBySolverId = Map<String, DecimalId>.unmodifiable(
          bondGroupBySolverId,
        ),
        eventBySolverId = Map<String, DecimalId>.unmodifiable(eventBySolverId),
        questBySolverId = Map<String, DecimalId>.unmodifiable(questBySolverId),
        appleBySolverId = Map<String, AppleKind>.unmodifiable(appleBySolverId),
        templateByChoiceId = Map<String, String>.unmodifiable(
          templateByChoiceId,
        );

  final Map<String, DecimalId> itemBySolverId;
  final Map<String, DecimalId> bondGroupBySolverId;
  final Map<String, DecimalId> eventBySolverId;
  final Map<String, DecimalId> questBySolverId;
  final Map<String, AppleKind> appleBySolverId;
  final Map<String, String> templateByChoiceId;
}

/// Complete compiled, validated, immutable solver bundle emitted by P4.01.
final class CompiledSolverBundle {
  CompiledSolverBundle({
    required this.accountKey,
    required this.region,
    required this.planRevision,
    required this.dataVersion,
    required this.ruleVersion,
    required this.request,
    required this.canonicalJson,
    required this.inputHash,
    required this.scaleTable,
    required this.lookupTable,
    required Map<DecimalId, ByproductProjection> byproductsByItemId,
    required List<SkippedChoiceDiagnostic> skippedChoices,
    required List<ExcludedBondDiagnostic> excludedBonds,
    this.baseSnapshotId,
  })  : byproductsByItemId = Map<DecimalId, ByproductProjection>.unmodifiable(
          byproductsByItemId,
        ),
        skippedChoices = List<SkippedChoiceDiagnostic>.unmodifiable(
          skippedChoices,
        ),
        excludedBonds = List<ExcludedBondDiagnostic>.unmodifiable(
          excludedBonds,
        );

  final AccountKey accountKey;
  final Region region;
  final String? baseSnapshotId;
  final int planRevision;
  final String dataVersion;
  final String ruleVersion;
  final SolverRequest request;
  final String canonicalJson;
  final String inputHash;
  final FixedScaleTable scaleTable;
  final SolverIdLookupTable lookupTable;
  final Map<DecimalId, ByproductProjection> byproductsByItemId;
  final List<SkippedChoiceDiagnostic> skippedChoices;
  final List<ExcludedBondDiagnostic> excludedBonds;
}

Map<String, int> _sortedIntMap(Map<String, int> source) {
  final List<String> keys = source.keys.toList()..sort();
  return <String, int>{for (final String k in keys) k: source[k]!};
}

/// Recursively sorts map keys while preserving list ordering for deterministic
/// JSON serialization and SHA-256 hashing.
Object? canonicalizeJsonValue(Object? value) {
  if (value is Map<Object?, Object?>) {
    final List<String> keys = <String>[
      for (final Object? k in value.keys) k.toString(),
    ]..sort();
    return <String, Object?>{
      for (final String k in keys) k: canonicalizeJsonValue(value[k]),
    };
  }
  if (value is List<Object?>) {
    return <Object?>[for (final Object? item in value) canonicalizeJsonValue(item)];
  }
  return value;
}
