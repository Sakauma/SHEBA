// SPDX-License-Identifier: AGPL-3.0-only
// Headless platform shim.
// ignore_for_file: type=lint

import 'dart:io' as io;

class PlatformU {
  PlatformU._();

  static String get operatingSystem => io.Platform.operatingSystem;
  static bool get isWeb => false;
  static bool get isAndroid => false;
  static bool get isIOS => false;
  static bool get isMacOS => io.Platform.isMacOS;
  static bool get isWindows => io.Platform.isWindows;
  static bool get isLinux => io.Platform.isLinux;
  static bool get isDesktop => isWindows || isMacOS || isLinux;
  static bool get isMobile => isAndroid || isIOS;
}
