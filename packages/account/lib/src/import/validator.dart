// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sheba_contracts/sheba_contracts.dart';

import '../identity.dart';
import 'decoder.dart';
import 'models.dart';
import 'normalizer.dart';

/// Pure draft validator (`validate(draft) -> ImportValidationReport`) and
/// stateless end-to-end import pipeline.
final class CaptureValidator {
  const CaptureValidator._();

  static ImportValidationReport validate(SnapshotDraft draft) {
    final issues = <ImportIssue>[...draft.normalizationIssues];

    if (draft.unsupportedRegionCode != null && draft.resolvedRegion == null) {
      issues.add(
        ImportIssue(
          code: 'import.unsupported_region',
          severity: ImportIssueSeverity.error,
          summary:
              '检测到未受支持的区服标记（${draft.unsupportedRegionCode}），当前仅支持国服与日服。',
        ),
      );
    }

    if (draft.resolvedRegion != null &&
        draft.resolvedChannel != null &&
        draft.resolvedChannel != AccountChannel.unknown) {
      try {
        AccountIdentityResolver.validateIdentity(
          AccountIdentityKey(
            region: draft.resolvedRegion!,
            channel: draft.resolvedChannel!,
            gameUserId: draft.gameUserId,
          ),
        );
      } on ShebaError catch (error) {
        issues.add(
          ImportIssue(
            code: error.causeCode ?? 'import.identity_conflict',
            severity: ImportIssueSeverity.error,
            summary: error.summary,
          ),
        );
      }
    } else if (draft.unsupportedRegionCode == null) {
      issues.add(
        const ImportIssue(
          code: 'import.channel_confirmation_required',
          severity: ImportIssueSeverity.warning,
          summary: '无法仅凭导出内容唯一确定区服或渠道，提交前请手动确认归属。',
        ),
      );
    }

    if (draft.ownedCards.isEmpty &&
        draft.inventory.isEmpty &&
        draft.bonds.isEmpty &&
        !draft.totalStone.isPresent &&
        !draft.qp.isPresent) {
      issues.add(
        const ImportIssue(
          code: 'import.empty_business_content',
          severity: ImportIssueSeverity.error,
          summary: '未解析到任何库存、从者或羁绊记录，已阻止落库。',
        ),
      );
    }

    return ImportValidationReport(draft: draft, issues: issues);
  }
}

/// Stateless orchestrator chaining `decode -> normalize -> validate` with zero
/// database mutations on failure.
final class CaptureImportPipeline {
  const CaptureImportPipeline._();

  static ImportValidationReport parseBytes(
    Uint8List bytes, {
    ImportParseContext context = const ImportParseContext(),
  }) {
    final doc = CaptureDecoder.decode(
      bytes,
      limits: context.limits,
      sourceFileName: context.sourceFileName,
    );
    var effectiveContext = context;
    final classifiers = context.catalogClassifiersByRegion;
    if (classifiers != null && classifiers.isNotEmpty) {
      final region = context.confirmedRegion ?? doc.inferredRegion;
      final classifier = region == null ? null : classifiers[region];
      if (classifier != null) {
        effectiveContext = context.withCatalogClassifier(classifier);
      }
    }
    final draft = CaptureNormalizer.normalize(doc, context: effectiveContext);
    return CaptureValidator.validate(draft);
  }

  /// Safely reads a local file (rejecting symlinks/reparse points and files
  /// exceeding [ImportLimits.maxRawBytes] before loading into memory) and runs
  /// `decode -> normalize -> validate`.
  static ImportValidationReport parseFile(
    String filePath, {
    ImportParseContext context = const ImportParseContext(),
  }) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '文件路径不能为空。',
        causeCode: 'import.empty_path',
      );
    }
    if (FileSystemEntity.isLinkSync(trimmed)) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '不支持从符号链接或重解析点导入账号文件。',
        causeCode: 'import.reparse_point_rejected',
      );
    }
    final file = File(trimmed);
    if (!file.existsSync()) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '指定的导出文件不存在。',
        nextAction: '请重新选择本地导出文件。',
        causeCode: 'import.file_not_found',
      );
    }
    final stat = file.statSync();
    if (stat.size > context.limits.maxRawBytes) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '导出文件超出允许的大小上限，已中止读取。',
        diagnosticDetail:
            'fileBytes=${stat.size}, limit=${context.limits.maxRawBytes}',
        causeCode: 'import.oversized_raw',
      );
    }

    final fileName = context.sourceFileName ?? p.basename(trimmed);
    final effectiveContext = ImportParseContext(
      confirmedRegion: context.confirmedRegion,
      confirmedChannel: context.confirmedChannel,
      dataVersion: context.dataVersion,
      sourceKind: context.sourceKind,
      sourceVersion: context.sourceVersion,
      catalogClassifier: context.catalogClassifier,
      catalogClassifiersByRegion: context.catalogClassifiersByRegion,
      limits: context.limits,
      importedAtUtc: context.importedAtUtc,
      sourceFileName: fileName,
    );

    // Pre-check forbidden filename before even touching file contents.
    final baseLower = p.basename(fileName).toLowerCase();
    if (baseLower == 'auth.json' || baseLower == 'auth_full.json') {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '检测到凭据文件，已拒绝导入且未读取内容。',
        nextAction: '请选择完整的游戏登录数据导出文件，切勿导入凭据文件。',
        causeCode: 'import.credentials_rejected',
      );
    }

    final bytes = file.readAsBytesSync();
    return parseBytes(bytes, context: effectiveContext);
  }

  /// Parses multiple user-selected files independently, isolating errors and
  /// account identities per file (`03-MODULES.md` § P1.02).
  static List<BatchImportItemResult> parseBatchFiles(
    List<String> filePaths, {
    ImportParseContext context = const ImportParseContext(),
  }) {
    final results = <BatchImportItemResult>[];
    for (final filePath in filePaths) {
      final label = p.basename(filePath.trim());
      try {
        final report = parseFile(filePath, context: context);
        results.add(BatchImportItemResult(label: label, report: report));
      } on ShebaError catch (error) {
        results.add(BatchImportItemResult(label: label, error: error));
      }
    }
    return List<BatchImportItemResult>.unmodifiable(results);
  }
}
