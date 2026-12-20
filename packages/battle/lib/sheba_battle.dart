// SPDX-License-Identifier: AGPL-3.0-only

/// Pure-Dart battle runtime boundary, immutable scenario definitions,
/// single-queue session coordinator, and per-action trace contracts (`P5.01`).
///
/// Depends strictly on `sheba_contracts` and `sheba_game_data` (zero Flutter or
/// Chaldea upstream imports).
library;

export 'src/minimum_damage.dart';
export 'src/ports.dart';
export 'src/replay.dart';
export 'src/scenario.dart';
export 'src/session.dart';
export 'src/teams/share_parser.dart';
export 'src/teams/shared_team_provider.dart';
export 'src/teams/team_account_diff.dart';
export 'src/timeline/timeline_editor.dart';
export 'src/timeline/timeline_models.dart';
export 'src/trace.dart';
