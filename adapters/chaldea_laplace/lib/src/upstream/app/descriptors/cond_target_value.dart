// SPDX-License-Identifier: AGPL-3.0-only
// Headless stub replacing `app/descriptors/cond_target_value.dart`.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../../models/gamedata/gamedata.dart';

class CondTargetValueDescriptor extends StatelessWidget {
  const CondTargetValueDescriptor({
    super.key,
    this.condType,
    this.target,
    this.value,
    this.forceFalseDescription,
    this.style,
    this.textScaleFactor,
    this.leading,
    this.missions = const [],
    this.useAnd,
    this.unknownMsg,
    this.padding,
  });

  const CondTargetValueDescriptor.commonRelease({
    super.key,
    required CommonRelease commonRelease,
    this.forceFalseDescription,
    this.style,
    this.textScaleFactor,
    this.leading,
    this.missions = const [],
    this.useAnd,
    this.unknownMsg,
    this.padding,
  })  : condType = null,
        target = null,
        value = null;

  final Object? condType;
  final int? target;
  final int? value;
  final String? forceFalseDescription;
  final TextStyle? style;
  final double? textScaleFactor;
  final InlineSpan? leading;
  final List<dynamic> missions;
  final bool? useAnd;
  final String? unknownMsg;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
