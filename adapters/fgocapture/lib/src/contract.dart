// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Immutable upstream pin metadata verified against `upstream/versions.json`.
final class FgoCaptureUpstreamPin {
  const FgoCaptureUpstreamPin._();

  static const String sourceId = 'capture';
  static const String repo = 'Ankler-wood/fgocapture';
  static const String commit = 'a95bdce8bebcde3c59d64a0e091eee70edf0f123';
  static const String license = 'MIT';
  static const String anchor = 'README.md';

  /// Default export summary subfolder created by `capture.py`.
  static const String exportSummarySubdir = '导入文件';

  /// Lowercase filenames emitted by `fgo_addon.py` / `capture.py` that SHEBA
  /// must strictly ignore (compared case-insensitively).
  static const Set<String> excludedSensitiveFilenames = <String>{
    'auth.json',
    'auth_full.json',
    'errors.log',
    '_engines.log',
    'index.csv',
    'summary.md',
    'readme.txt',
  };
}

/// Lifecycle states for a user-initiated FGOCapture sync task (P1.04).
enum CaptureSyncState {
  idle,
  starting,
  waitingForExport,
  parsing,
  validating,
  committed,
  failed,
  canceled,
}

/// Payload wire format detected from file content (never guessed from filename).
enum CapturePayloadEncoding {
  plainJson,
  base64Json,
}

/// Fixed argv launch configuration for an isolated FGOCapture run (no shell).
final class FgoCaptureLaunchSpec {
  FgoCaptureLaunchSpec({
    required this.taskId,
    required this.executablePath,
    required this.isolatedOutputDir,
    this.durationSeconds = 180,
    this.autoStop = true,
    this.onlyServerKey,
  }) {
    if (taskId.trim().isEmpty) {
      throw const FormatException('taskId must not be empty');
    }
    if (executablePath.trim().isEmpty) {
      throw const FormatException('executablePath must not be empty');
    }
    if (isolatedOutputDir.trim().isEmpty) {
      throw const FormatException('isolatedOutputDir must not be empty');
    }
    if (durationSeconds <= 0) {
      throw RangeError.value(
        durationSeconds,
        'durationSeconds',
        'durationSeconds must be > 0',
      );
    }
    final filter = onlyServerKey?.trim();
    if (filter != null &&
        filter.isNotEmpty &&
        !_safeOnlyKeyPattern.hasMatch(filter)) {
      throw const FormatException(
        'onlyServerKey must contain only ASCII letters, digits, _, -, . or ,',
      );
    }
  }

  static final RegExp _safeOnlyKeyPattern = RegExp(r'^[a-zA-Z0-9_,.-]+$');

  final String taskId;
  final String executablePath;
  final String isolatedOutputDir;
  final int durationSeconds;
  final bool autoStop;
  final String? onlyServerKey;

  /// Produces the exact fixed argument vector without shell interpolation.
  List<String> toArgv() {
    final filter = onlyServerKey?.trim();
    return List<String>.unmodifiable(<String>[
      '--out',
      isolatedOutputDir,
      '--duration',
      '$durationSeconds',
      if (autoStop) '--auto-stop',
      if (filter != null && filter.isNotEmpty) ...<String>['--only', filter],
    ]);
  }
}

/// Candidate file located inside an isolated export directory after write-stability checks.
final class LocatedExportFile {
  LocatedExportFile({
    required this.taskId,
    required this.fileName,
    required this.filePath,
    required this.byteLength,
    required this.modifiedAtUtc,
    required this.isReparsePoint,
  }) {
    if (!modifiedAtUtc.isUtc) {
      throw const FormatException('modifiedAtUtc must be UTC');
    }
    if (isReparsePoint) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Reparse points are rejected for capture export files.',
        causeCode: 'fgocapture.reparse_point_rejected',
      );
    }
    if (FgoCaptureUpstreamPin.excludedSensitiveFilenames
        .contains(fileName.toLowerCase())) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Excluded capture artifact "$fileName" cannot be ingested.',
        causeCode: 'fgocapture.excluded_file_rejected',
      );
    }
  }

  final String taskId;
  final String fileName;
  final String filePath;
  final int byteLength;
  final DateTime modifiedAtUtc;
  final bool isReparsePoint;
}

/// Process runner port implemented by FakeRunner in tests and standalone bridge in P1.04.
abstract interface class FgoCaptureRunnerPort {
  Future<int> run(FgoCaptureLaunchSpec spec);
  Future<void> cancel(String taskId);
}

/// Export locator port filtering reparse points, non-atomic partial writes, and credentials.
abstract interface class FgoCaptureLocatorPort {
  Future<List<LocatedExportFile>> scanStableExports({
    required String taskId,
    required String isolatedOutputDir,
  });
}
