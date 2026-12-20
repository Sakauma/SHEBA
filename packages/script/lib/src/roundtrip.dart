// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:typed_data';

import 'document.dart';

/// Mismatch found during a 2x lossless round-trip verification.
final class BbRoundTripIssue {
  const BbRoundTripIssue({
    required this.path,
    required this.expected,
    required this.actual,
    required this.summary,
  });

  final String path;
  final Object? expected;
  final Object? actual;
  final String summary;
}

/// Outcome of a 2x lossless BB script round-trip verification.
final class BbRoundTripReport {
  BbRoundTripReport({
    required this.passed,
    required this.byteIdenticalWhenUnmodified,
    required this.preservedUnknownKeyCount,
    required List<BbRoundTripIssue> issues,
  }) : issues = List<BbRoundTripIssue>.unmodifiable(issues);

  final bool passed;
  final bool byteIdenticalWhenUnmodified;
  final int preservedUnknownKeyCount;
  final List<BbRoundTripIssue> issues;
}

/// Verifies 2x lossless serialization/re-parsing stability of a
/// [BbScriptDocument], checking exact key presence (`null` vs `false` vs `0` vs
/// omitted), array order, advanced strategies, and unknown extension fields.
abstract final class BbRoundTripVerifier {
  static BbRoundTripReport verify2x(BbScriptDocument doc) {
    final List<BbRoundTripIssue> issues = <BbRoundTripIssue>[];
    final Uint8List pass1Bytes = doc.toBytes();

    bool byteIdentical = true;
    if (!doc.isModified) {
      if (pass1Bytes.length != doc.rawBytes.length) {
        byteIdentical = false;
      } else {
        for (int i = 0; i < pass1Bytes.length; i++) {
          if (pass1Bytes[i] != doc.rawBytes[i]) {
            byteIdentical = false;
            break;
          }
        }
      }
      if (!byteIdentical) {
        issues.add(
          const BbRoundTripIssue(
            path: '<bytes>',
            expected: 'exact original bytes',
            actual: 'bytes differed',
            summary: '未编辑文档写出字节与原文件不一致。',
          ),
        );
      }
    }

    final BbScriptDocument pass1Doc = BbScriptDocument.parseBytes(
      pass1Bytes,
      compatProfileVersion: doc.compatProfileVersion,
    );
    final Uint8List pass2Bytes = pass1Doc.toBytes();
    final BbScriptDocument pass2Doc = BbScriptDocument.parseBytes(
      pass2Bytes,
      compatProfileVersion: doc.compatProfileVersion,
    );

    _diffNodes(
      path: '',
      expected: doc.rootView,
      actual: pass2Doc.rootView,
      issues: issues,
    );

    return BbRoundTripReport(
      passed: issues.isEmpty,
      byteIdenticalWhenUnmodified: byteIdentical,
      preservedUnknownKeyCount: pass2Doc.unknownRootKeys.length,
      issues: issues,
    );
  }

  static void _diffNodes({
    required String path,
    required Object? expected,
    required Object? actual,
    required List<BbRoundTripIssue> issues,
  }) {
    if (expected is Map<Object?, Object?> && actual is Map<Object?, Object?>) {
      final List<String> expKeys =
          expected.keys.map((Object? k) => '$k').toList(growable: false);
      final List<String> actKeys =
          actual.keys.map((Object? k) => '$k').toList(growable: false);
      if (expKeys.length != actKeys.length) {
        issues.add(
          BbRoundTripIssue(
            path: path.isEmpty ? '<root>' : path,
            expected: expKeys,
            actual: actKeys,
            summary: '对象键数量在往返后发生变化。',
          ),
        );
        return;
      }
      for (int i = 0; i < expKeys.length; i++) {
        if (expKeys[i] != actKeys[i]) {
          issues.add(
            BbRoundTripIssue(
              path: path.isEmpty ? expKeys[i] : '$path.${expKeys[i]}',
              expected: expKeys[i],
              actual: actKeys[i],
              summary: '对象键顺序在往返后发生变化。',
            ),
          );
          return;
        }
        final String childPath =
            path.isEmpty ? expKeys[i] : '$path.${expKeys[i]}';
        _diffNodes(
          path: childPath,
          expected: expected[expKeys[i]],
          actual: actual[actKeys[i]],
          issues: issues,
        );
      }
      return;
    }

    if (expected is List<Object?> && actual is List<Object?>) {
      if (expected.length != actual.length) {
        issues.add(
          BbRoundTripIssue(
            path: path,
            expected: expected.length,
            actual: actual.length,
            summary: '数组长度在往返后发生变化。',
          ),
        );
        return;
      }
      for (int i = 0; i < expected.length; i++) {
        _diffNodes(
          path: '$path[$i]',
          expected: expected[i],
          actual: actual[i],
          issues: issues,
        );
      }
      return;
    }

    // Strict type + value comparison so `null`, `false`, and `0` never conflate!
    if (expected.runtimeType != actual.runtimeType || expected != actual) {
      issues.add(
        BbRoundTripIssue(
          path: path,
          expected: expected,
          actual: actual,
          summary:
              '字段 "$path" 在往返后值或类型发生变化 (${expected.runtimeType}:$expected -> ${actual.runtimeType}:$actual)。',
        ),
      );
    }
  }
}
