// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable upstream pin metadata verified against `upstream/versions.json`.
final class BondUpstreamPin {
  const BondUpstreamPin._();

  static const String sourceId = 'bond';
  static const String repo = 'Gulzar2000/fgo-bond-planner';
  static const String commit = '7be84bf5977e43b0c9098f4ea8078c4a6f413e87';
  static const String license = 'AGPL-3.0';
  static const String anchor = 'engine.js';

  /// ES2022/ES2023 helpers required as shims under Windows QuickJS (2021-04-10).
  static const List<String> requiredQuickJsShims = <String>[
    'Array.prototype.at',
    'Array.prototype.findLastIndex',
    'Object.hasOwn',
  ];
}

/// Distinguishes formal planning (strictly verified unlocked caps) from what-if
/// dreamfire recommendation runs.
enum BondPlanMode {
  formal,
  dreamfireRecommendation,
}

/// Sanitized single-quest bond engine input boundary.
final class BondPlanRequest {
  BondPlanRequest({
    required this.context,
    required this.mode,
    required this.optimizeQuartz,
    required this.runLimit,
    required this.questAp,
    required this.questBond,
    required this.maxCost,
    this.autoLanterns = 0,
    List<DecimalId> manualLanternServantIds = const <DecimalId>[],
    this.allowFixed15 = false,
    this.recommendationId,
  }) : manualLanternServantIds =
            List<DecimalId>.unmodifiable(manualLanternServantIds) {
    if (runLimit < 0) {
      throw RangeError.value(runLimit, 'runLimit', 'runLimit must be >= 0');
    }
    if (questAp <= 0) {
      throw RangeError.value(questAp, 'questAp', 'questAp must be > 0');
    }
    if (questBond < 0) {
      throw RangeError.value(questBond, 'questBond', 'questBond must be >= 0');
    }
    if (mode == BondPlanMode.formal) {
      if (autoLanterns != 0 ||
          this.manualLanternServantIds.isNotEmpty ||
          allowFixed15) {
        throw const ShebaError(
          kind: ShebaFailureKind.inputConflict,
          summary:
              'Formal bond planning forbids unconfirmed dreamfire unlocks.',
          nextAction: 'Use recommendation mode for hypothetical dreamfires.',
          causeCode: 'bond.formal_dreamfire_forbidden',
        );
      }
    } else if (recommendationId == null || recommendationId!.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Dreamfire recommendation runs require a recommendationId.',
        causeCode: 'bond.missing_recommendation_id',
      );
    }
  }

  final RequestContext context;
  final BondPlanMode mode;
  final bool optimizeQuartz;
  final int runLimit;
  final int questAp;
  final int questBond;
  final int maxCost;
  final int autoLanterns;
  final List<DecimalId> manualLanternServantIds;
  final bool allowFixed15;
  final String? recommendationId;
}

/// Structured output returned by the bond engine adapter.
final class BondPlanResult {
  BondPlanResult({
    required this.runs,
    required this.totalBond,
    required this.quartz,
    required this.switches,
    required this.ap,
    required this.proven,
    required this.feedsCount,
    required List<String> unsupported,
    required List<String> missingThresholds,
  })  : unsupported = List<String>.unmodifiable(unsupported),
        missingThresholds = List<String>.unmodifiable(missingThresholds);

  final int runs;
  final int totalBond;
  final int quartz;
  final int switches;
  final int ap;
  final bool proven;
  final int feedsCount;
  final List<String> unsupported;
  final List<String> missingThresholds;

  /// Enforces the formal-mode invariant that zero dreamfire feeds occurred.
  void assertFormalNoUnconfirmedUnlocks() {
    if (feedsCount > 0) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: 'Bond engine emitted unconfirmed dreamfire feeds.',
        causeCode: 'bond.unconfirmed_unlock',
      );
    }
  }
}

/// Public port implemented in P0.05 / P3.01 via the embedded JS host.
abstract interface class BondEnginePort {
  Future<BondPlanResult> plan(BondPlanRequest request);
}
