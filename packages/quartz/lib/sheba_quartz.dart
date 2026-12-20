// SPDX-License-Identifier: AGPL-3.0-only

/// Pure-Dart per-banner quartz savings ledger, region server calendar,
/// chronological multi-banner deduction, and bidirectional bond linkage
/// (`P3.03`).
///
/// Depends strictly on `sheba_contracts` (never `packages/bond`,
/// `packages/account`, `packages/game_data`, or Flutter).
library;

export 'src/banner_plan.dart';
export 'src/bond_link.dart';
export 'src/calendar.dart';
export 'src/ledger.dart';
export 'src/summon/pool_rule.dart';
export 'src/summon/rng.dart';
export 'src/summon/simulator.dart';
