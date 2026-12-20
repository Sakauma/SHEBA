// SPDX-License-Identifier: AGPL-3.0-only
// Headless stub replacing `widgets/widget_builders.dart`.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

export 'widgets.dart' show CenterWidgetSpan;

Widget skillIconBuilder({
  required BuildContext context,
  String? icon,
  double? width,
  double? height,
  bool showEnemy = false,
  VoidCallback? onTap,
}) =>
    const SizedBox.shrink();
