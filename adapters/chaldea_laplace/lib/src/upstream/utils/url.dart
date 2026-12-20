// SPDX-License-Identifier: AGPL-3.0-only
// Headless URL stub replacing `utils/url.dart`.
// ignore_for_file: type=lint

class ChaldeaUrl {
  ChaldeaUrl._();
  static const String webHost = '';
  static String laplaceShare(String id) => '';
  static String deepLink(String route, [Map<String, dynamic>? query]) => '';
}

class Url {
  Url._();
  static Future<bool> launch(String url, {bool forceWeb = false}) async => false;
}
