// SPDX-License-Identifier: AGPL-3.0-only
// Headless dialog stub (never opens Flutter UI modals).
// ignore_for_file: type=lint

import 'dart:async';

import 'package:material_ui/material_ui.dart';

Future<T> showUserConfirm<T>({
  required BuildContext context,
  required Widget Function(BuildContext, Completer<T>) builder,
  bool barrierDismissible = true,
  bool allowNull = false,
}) {
  throw UnsupportedError('Headless Laplace adapter forbids modal dialogs.');
}
