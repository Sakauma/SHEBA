// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Locale-independent deterministic numeric and presence formatters.
///
/// Always compute at full domain precision first; call these only in display.
abstract final class ShebaFormatters {
  static const String missingLabel = '待补充';

  /// Formats an integer with ASCII thousands separators (e.g. `-1,520`).
  static String formatInt(int value) {
    final negative = value < 0;
    final digits = value.abs().toString();
    final buffer = StringBuffer();
    if (negative) {
      buffer.write('-');
    }
    final firstGroup = digits.length % 3;
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (i - firstGroup) % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  /// Formats a decimal with thousands grouping and trimmed trailing zeros.
  static String formatDecimal(double value, {int maxFractionDigits = 1}) {
    if (value.isNaN || value.isInfinite) {
      return missingLabel;
    }
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(maxFractionDigits);
    final parts = fixed.split('.');
    final intPart = formatInt(int.parse(parts[0]));
    if (parts.length == 1 || maxFractionDigits <= 0) {
      return negative && intPart != '0' ? '-$intPart' : intPart;
    }
    final frac = parts[1].replaceFirst(RegExp(r'0+$'), '');
    final sign = negative && (intPart != '0' || frac.isNotEmpty) ? '-' : '';
    return frac.isEmpty ? '$sign$intPart' : '$sign$intPart.$frac';
  }

  /// Formats a [0..1] ratio as a percentage with 1 decimal digit (e.g. `87.5%`).
  static String formatPercent(double ratio) {
    if (ratio.isNaN || ratio.isInfinite) {
      return missingLabel;
    }
    return '${(ratio * 100).toStringAsFixed(1)}%';
  }

  /// Renders explicit values (including `0`) separately from missing values.
  static String formatPresence<T>(
    DataPresence<T> presence,
    String Function(T value) formatValue,
  ) {
    return switch (presence) {
      DataPresent<T>(:final value) => formatValue(value),
      DataInherited<T>(:final value) => formatValue(value),
      DataMissing<T>() => missingLabel,
    };
  }

  static String formatAp(int ap) => '${formatInt(ap)} AP';
  static String formatAppleCount(int count) => '${formatInt(count)} 枚';
}
