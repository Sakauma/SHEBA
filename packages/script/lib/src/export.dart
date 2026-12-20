// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';
import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'audit.dart';
import 'document.dart';
import 'roundtrip.dart';

/// Machine-readable result of an atomic export-only BB script write.
final class BbExportResult {
  BbExportResult({
    required this.targetPath,
    required this.bytesWritten,
    required this.rereadVerified,
    required this.roundTripReport,
    required List<ExportAuditEntry> auditEntries,
    required this.exportedAtUtc,
  }) : auditEntries = List<ExportAuditEntry>.unmodifiable(auditEntries);

  final String targetPath;
  final int bytesWritten;
  final bool rereadVerified;
  final BbRoundTripReport roundTripReport;
  final List<ExportAuditEntry> auditEntries;
  final DateTime exportedAtUtc;
}

/// Strict export-only BB script writer (`03-MODULES.md` § P6.04).
///
/// - NEVER bundles BBChannel, NEVER launches or monitors external processes.
/// - Rejects target paths pointing inside BBChannel program/config directories.
/// - Blocks lossy export when blocking audit entries exist.
/// - Writes `.tmp` -> re-reads `.tmp` & verifies 100% lossless round-trip ->
///   atomically moves to target path; any error or cancellation cleans `.tmp`
///   and leaves any pre-existing target file 100% byte-identical.
abstract final class BbScriptExporter {
  static final RegExp _forbiddenBbDirRe = RegExp(
    r'(^|[\\/])(bbchannel|bb_channel|bbchannel_config|bb_config|fgo_bb)([\\/]|$)',
    caseSensitive: false,
  );

  /// Validates that [targetPath] is non-empty and does not point inside a
  /// BBChannel program or configuration directory.
  static void validateExportPath(String targetPath) {
    final String trimmed = targetPath.trim();
    if (trimmed.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出路径为空',
        nextAction: '请选择用户可写目录中的导出文件路径（例如桌面或文档目录）',
        causeCode: 'script.empty_export_path',
      );
    }
    if (_forbiddenBbDirRe.hasMatch(trimmed)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '禁止直接写入 BBChannel 程序或配置目录',
        nextAction: '请导出至用户个人目录，再由用户在外部自行导入',
        causeCode: 'script.bb_directory_forbidden',
      );
    }
  }

  /// Atomically exports [document] to user-chosen [targetPath] with `.tmp`
  /// staging and full re-read audit verification.
  static BbExportResult exportAtomic({
    required BbScriptDocument document,
    required String targetPath,
    List<ExportAuditEntry> preExportAudit = const <ExportAuditEntry>[],
    bool pretty = false,
    bool Function()? isCanceled,
    void Function(String tmpPath)? beforeAtomicRenameForTest,
  }) {
    validateExportPath(targetPath);

    final List<ExportAuditEntry> blocking = preExportAudit
        .where((ExportAuditEntry e) => e.blocking)
        .toList(growable: false);
    if (blocking.isNotEmpty) {
      throw ShebaError(
        kind: ShebaFailureKind.lossyExport,
        summary: '存在 ${blocking.length} 项阻断性导出审计问题，已阻止有损导出',
        nextAction: '请先修复缺失映射或未知动作后再正式导出',
        diagnosticDetail: blocking.map((e) => e.issueCode).join(','),
        causeCode: 'script.lossy_export_blocked',
      );
    }

    if (isCanceled?.call() == true) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '用户已取消导出',
        nextAction: '目标文件未被修改',
        causeCode: 'script.export_canceled',
      );
    }

    final File targetFile = File(targetPath);
    final Directory parentDir = targetFile.parent;
    if (!parentDir.existsSync()) {
      parentDir.createSync(recursive: true);
    }
    final String tmpPath =
        '$targetPath.sheba_${DateTime.now().microsecondsSinceEpoch}.tmp';
    final File tmpFile = File(tmpPath);

    try {
      final Uint8List outBytes = document.toBytes(pretty: pretty);
      tmpFile.writeAsBytesSync(outBytes, flush: true);

      // Re-read staged `.tmp` file and run full lossless round-trip audit.
      final Uint8List rereadBytes = tmpFile.readAsBytesSync();
      final BbScriptDocument rereadDoc = BbScriptDocument.parseBytes(
        rereadBytes,
        compatProfileVersion: document.compatProfileVersion,
      );
      final BbRoundTripReport rtReport =
          BbRoundTripVerifier.verify2x(rereadDoc);
      if (!rtReport.passed) {
        throw ShebaError(
          kind: ShebaFailureKind.lossyExport,
          summary: '导出前重读复核失败（发现 ${rtReport.issues.length} 处差异）',
          nextAction: '已清理临时文件并保留原目标文件不变',
          causeCode: 'script.reread_audit_failed',
        );
      }

      if (isCanceled?.call() == true) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: '用户已取消导出',
          nextAction: '已清理临时文件，原目标文件未被修改',
          causeCode: 'script.export_canceled',
        );
      }

      beforeAtomicRenameForTest?.call(tmpPath);

      // Atomically replace target file.
      tmpFile.renameSync(targetPath);

      return BbExportResult(
        targetPath: targetPath,
        bytesWritten: outBytes.length,
        rereadVerified: true,
        roundTripReport: rtReport,
        auditEntries: preExportAudit,
        exportedAtUtc: DateTime.now().toUtc(),
      );
    } on ShebaError {
      rethrow;
    } catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '导出写入失败，原目标文件保持未改动',
        nextAction: '请检查目标目录权限或磁盘空间后重试',
        diagnosticDetail: '$e',
        causeCode: 'script.export_io_failure',
      );
    } finally {
      if (tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } catch (_) {}
      }
    }
  }
}
