// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'app.dart';
import 'bootstrap.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final portableRoot = File(Platform.resolvedExecutable).parent.path;
  final databasePath = p.join(portableRoot, 'userdata', 'sheba.db');
  final dependencies = AppDependencies.createPortable(
    databasePath: databasePath,
  );
  runApp(ShebaApp(dependencies: dependencies));
}
