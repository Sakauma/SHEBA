// SPDX-License-Identifier: AGPL-3.0-only
// Headless stub replacing `app/descriptors/func/vals.dart` (display string only).
// ignore_for_file: type=lint

import '../../../models/gamedata/gamedata.dart';

class ValDsc {
  ValDsc._();

  static void describeBuff(
    List<String> parts,
    Buff buff,
    DataVals vals, {
    bool inList = false,
    bool ignoreCount = false,
  }) {
    if (vals.Value != null) {
      parts.add('${vals.Value}');
    }
  }
}
