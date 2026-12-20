// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (app/battle/utils/battle_exception.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
class BattleException implements Exception {
  final String message;

  BattleException(this.message);

  @override
  String toString() {
    return "BattleException: $message";
  }
}
