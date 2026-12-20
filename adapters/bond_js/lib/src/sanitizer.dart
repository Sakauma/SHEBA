// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Whitelisted formal-mode sanitizer and output guard for pinned
/// `Gulzar2000/fgo-bond-planner` (`engine.js`).
///
/// Guarantees that formal bond runs NEVER enter upstream's speculative
/// dreamfire (`lanternMode`) branch via `mode: 'lanterns'`, `autoLanterns`,
/// `manualLanterns`, `lanternCatchUpIds`, or `allowFixed15` (whether inside
/// `formations` or legacy `slots`), while still allowing servants who ALREADY
/// have a verified unlocked cap `maxRank > 10` (`exceedCount >= 1`) in the
/// real snapshot (`result.lanterns >= 0` with `result.feeds.isEmpty`).
final class BondFormalConfigSanitizer {
  const BondFormalConfigSanitizer._();

  /// Validates that [config] contains zero speculative dreamfire triggers.
  static void assertFormalConfig(Map<String, Object?> config) {
    final String? mode = config['mode'] as String?;
    if (mode == 'lanterns') {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary:
            'Formal bond planning forbids mode "lanterns" (unconfirmed dreamfires).',
        nextAction: 'Use recommendation mode for hypothetical dreamfires.',
        causeCode: 'bond.formal_dreamfire_forbidden',
      );
    }

    final int autoLanterns = (config['autoLanterns'] as num?)?.toInt() ?? 0;
    final List<Object?> manualLanterns =
        (config['manualLanterns'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> catchUpIds =
        (config['lanternCatchUpIds'] as List<Object?>?) ?? const <Object?>[];

    if (autoLanterns != 0 ||
        manualLanterns.isNotEmpty ||
        catchUpIds.isNotEmpty ||
        hasAllowFixed15(config)) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: 'Formal bond planning forbids speculative dreamfire unlocks.',
        nextAction:
            'Disable autoLanterns, manualLanterns, lanternCatchUpIds, and allowFixed15 in formal mode.',
        causeCode: 'bond.formal_dreamfire_forbidden',
      );
    }
  }

  /// Checks BOTH `formations` and legacy `slots` for `allowFixed15 == true`.
  static bool hasAllowFixed15(Map<String, Object?> config) {
    final Object? formations = config['formations'];
    if (formations is List<Object?>) {
      for (final Object? team in formations) {
        if (team is! List<Object?>) continue;
        for (final Object? slot in team) {
          if (slot is Map<Object?, Object?> && slot['allowFixed15'] == true) {
            return true;
          }
        }
      }
    }
    final Object? slots = config['slots'];
    if (slots is List<Object?>) {
      for (final Object? slot in slots) {
        if (slot is Map<Object?, Object?> && slot['allowFixed15'] == true) {
          return true;
        }
      }
    }
    return false;
  }

  /// Builds a fresh whitelisted formal-mode `engine.js` config without mutating
  /// the caller's object, stripping `slots` in favor of explicit `formations`
  /// where every slot forces `allowFixed15: false`.
  static Map<String, Object?> buildWhitelistedFormalConfig({
    required Map<String, Object?> quest,
    required int level,
    required int maxCost,
    required List<List<Map<String, Object?>>> formations,
    required bool optimizeQuartz,
    int? runLimit,
    int? apBudget,
    int teaCount = 0,
    int multiplier = 2,
    bool exact = true,
    bool frontBonus = false,
    bool eventBonus = false,
    bool onlyCnSupport = true,
    int grandMax = 0,
    List<String> supplementedCes = const <String>[],
    List<int> excludedServants = const <int>[],
    List<String> declaredCes = const <String>[],
    List<String> cePriorityKeys = const <String>[],
    String memoryMode = 'normal',
  }) {
    if (formations.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Formal bond config requires at least one candidate formation.',
        causeCode: 'bond.empty_formations',
      );
    }

    final List<List<Map<String, Object?>>> sanitizedFormations =
        <List<Map<String, Object?>>>[
      for (final List<Map<String, Object?>> team in formations)
        <Map<String, Object?>>[
          for (final Map<String, Object?> slot in team)
            <String, Object?>{
              if (slot.containsKey('servant') && slot['servant'] != null)
                'servant': slot['servant'],
              if (slot['support'] == true) 'support': true,
              if (slot['grand'] == true) 'grand': true,
              if (slot.containsKey('ce') && slot['ce'] != null)
                'ce': slot['ce'],
              if (slot.containsKey('rewardCe') && slot['rewardCe'] != null)
                'rewardCe': slot['rewardCe'],
              if (slot.containsKey('form') && slot['form'] != null)
                'form': slot['form'],
              'allowFixed15': false,
            },
        ],
    ];

    final Map<String, Object?> config = <String, Object?>{
      'mode': 'runs',
      'level': level,
      'quest': Map<String, Object?>.from(quest),
      'maxCost': maxCost,
      'apBudget': apBudget,
      'runLimit': runLimit,
      'teaCount': teaCount,
      'multiplier': multiplier,
      'optimizeQuartz': optimizeQuartz,
      'autoLanterns': 0,
      'manualLanterns': const <Object?>[],
      'lanternCatchUpIds': const <Object?>[],
      'finishLanterns': true,
      'frontBonus': frontBonus,
      'eventBonus': eventBonus,
      'exact': exact,
      'onlyCnSupport': onlyCnSupport,
      'grandMax': grandMax,
      'supplementedCEs': List<String>.from(supplementedCes),
      'excludedServants': List<int>.from(excludedServants),
      if (declaredCes.isNotEmpty) 'declaredCEs': List<String>.from(declaredCes),
      if (cePriorityKeys.isNotEmpty)
        'cePriorityKeys': List<String>.from(cePriorityKeys),
      'memoryMode': memoryMode,
      'formations': sanitizedFormations,
    };
    assertFormalConfig(config);
    return config;
  }

  /// Verifies that an `engine.js` output contains ZERO newly fed dreamfires
  /// (`result['feeds']` must be absent or empty).
  ///
  /// Does NOT reject `result['lanterns'] > 0` because upstream `engine.js` uses
  /// `lanterns` to report servants whose real snapshot ALREADY has `maxRank > 10`.
  static void assertFormalResultNoFeeds(Map<String, Object?> result) {
    final List<Object?> feeds =
        (result['feeds'] as List<Object?>?) ?? const <Object?>[];
    if (feeds.isNotEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: 'Bond engine emitted unconfirmed dreamfire feeds.',
        causeCode: 'bond.unconfirmed_unlock',
      );
    }
  }
}
