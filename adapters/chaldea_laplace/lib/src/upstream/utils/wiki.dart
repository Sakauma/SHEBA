// SPDX-License-Identifier: AGPL-3.0-only
// Headless Wiki URL stub replacing `utils/wiki.dart`.
// ignore_for_file: type=lint

class Wiki {
  Wiki._();
  static String mooncellUrl(String title) => '';
  static String mooncellFileUrl(String filename) => '';
  static String mcFileUrl(String filename) => '';
  static String fandomUrl(String title) => '';
  static String fandomFileUrl(String filename) => '';
  static bool isSamePage(String? page1, String page2) => page1 == page2;
}

typedef WikiTool = Wiki;
