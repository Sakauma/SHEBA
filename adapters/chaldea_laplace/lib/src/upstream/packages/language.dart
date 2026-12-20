// SPDX-License-Identifier: AGPL-3.0-only
// Headless Language shim for Chaldea Laplace.
// ignore_for_file: type=lint

import 'package:material_ui/material_ui.dart';

import '../models/db.dart' show db;

class Language {
  final String code;
  final String name;
  final String nameEn;
  final Locale locale;

  const Language(this.code, this.name, this.nameEn, this.locale);

  static const jp = Language('ja', '日本語', 'Japanese', Locale('ja', ''));
  static const chs = Language(
    'zh',
    '简体中文',
    'Simplified Chinese',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans', countryCode: 'cn'),
  );
  static const cht = Language(
    'zh_Hant',
    '繁體中文',
    'Traditional Chinese',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  );
  static const en = Language('en', 'English', 'English', Locale('en', ''));
  static const ko = Language('ko', '한국어', 'Korean', Locale('ko', ''));
  static const es = Language('es', 'Español', 'Spanish', Locale('es', ''));
  static const ru = Language('ru', 'Русский', 'Russian', Locale('ru', ''));
  static const ar = Language('ar', 'Arabic', 'Arabic', Locale('ar', ''));

  static const List<Language> supportLanguages = [jp, chs, cht, en, ko, es, ru, ar];
  static const List<Language> officialLanguages = [jp, chs, cht, en, ko];

  static Language get current {
    final code = db.settings.language ?? 'en';
    for (final lang in supportLanguages) {
      if (lang.code == code) return lang;
    }
    return en;
  }

  static String get currentLocaleCode => current.code;
  static bool get isJP => current == jp;
  static bool get isZH => current == chs || current == cht;
  static bool get isCHS => current == chs;
  static bool get isCHT => current == cht;
  static bool get isEN => current == en;
  static bool get isKO => current == ko;
  static bool get isCJK => isJP || isZH || isKO;
}
