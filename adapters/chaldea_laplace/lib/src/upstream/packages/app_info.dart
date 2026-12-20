// SPDX-License-Identifier: AGPL-3.0-only
// Headless AppInfo shim for Chaldea Laplace.
// ignore_for_file: type=lint

import '../models/share_data/version.dart';

class AppInfo {
  AppInfo._();

  static const String appName = 'SHEBA-Laplace';
  static final AppVersion version = AppVersion(2, 9, 0, 992);
  static const String versionString = '2.9.0';
  static const int buildNumber = 992;
  static const String fullVersion = '2.9.0+992';
  static const int commitTimestamp = 0;
  static bool get isDebug => false;
  static bool get isDebugOn => false;
  static bool get isBeta => false;
  static bool get isCN => false;
}
