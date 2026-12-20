// SPDX-License-Identifier: AGPL-3.0-only
// Headless replacement for `app/battle/interactions/option_select.dart`.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

class OptionSelectDialog<T extends Object> extends StatelessWidget {
  final String title;
  final List<T> items;
  final String Function(T item)? format;
  final T? skipValue;

  const OptionSelectDialog({
    super.key,
    required this.title,
    required this.items,
    this.format,
    this.skipValue,
  });

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
