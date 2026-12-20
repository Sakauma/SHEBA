// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'app.dart';
import 'bootstrap.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final portableRoot = File(Platform.resolvedExecutable).parent.path;
  final dependencies = AppDependencies.createPortable(
    databasePath: p.join(portableRoot, 'userdata', 'sheba.db'),
    gameDataDirectory: p.join(portableRoot, 'gamedata'),
    cacheDirectory: p.join(portableRoot, 'cache'),
  );
  runApp(ShebaApp(dependencies: dependencies));
}
