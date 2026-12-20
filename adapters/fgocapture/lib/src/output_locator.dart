// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'contract.dart';

/// Mutable stability probe recorded across polls for a single candidate file.
final class FileStabilityProbe {
  const FileStabilityProbe({
    required this.byteLength,
    required this.modifiedAtUtc,
    required this.consecutiveStablePolls,
  });

  final int byteLength;
  final DateTime modifiedAtUtc;
  final int consecutiveStablePolls;
}

/// Snapshot of a single directory poll pass.
final class ExportScanSnapshot {
  ExportScanSnapshot({
    required List<LocatedExportFile> readyFiles,
    required List<String> pendingUnstablePaths,
    required List<String> ignoredPaths,
  })  : readyFiles = List<LocatedExportFile>.unmodifiable(readyFiles),
        pendingUnstablePaths = List<String>.unmodifiable(pendingUnstablePaths),
        ignoredPaths = List<String>.unmodifiable(ignoredPaths);

  final List<LocatedExportFile> readyFiles;
  final List<String> pendingUnstablePaths;
  final List<String> ignoredPaths;
}

/// Read-only export locator for standalone FGOCapture task output directories.
///
/// Enforces:
/// - Primary scan of `<taskDir>/导入文件/*_toplogin.json`, with fallback to
///   `<taskDir>/*/chaldea/toplogin_*.json` when primary has no candidates.
/// - Strict exclusion of `*.decoded.json`, `_raw/`, reparse points/symlinks,
///   credentials/auxiliary files (`auth.json`, `auth_full.json`, `errors.log`,
///   `_engines.log`, `index.csv`, `summary.md`, `readme.txt`, `status.json`,
///   `meta.json`), and stale files (`mtime < taskStartedAtUtc`).
/// - 2-poll write-stability confirmation (`byteLength > 0`, identical size and
///   `mtime`, readable handle) before returning any candidate.
/// - Strictly read-only: never modifies or deletes user files and never reads
///   excluded credential files.
final class FgoCaptureOutputLocator implements FgoCaptureLocatorPort {
  FgoCaptureOutputLocator({
    this.pollInterval = const Duration(milliseconds: 250),
    this.requiredStablePolls = 2,
    this.maxStabilityAttempts = 20,
    this.clockSkewTolerance = const Duration(milliseconds: 50),
    this.reparsePointDetector,
  }) {
    if (requiredStablePolls < 2) {
      throw RangeError.value(
        requiredStablePolls,
        'requiredStablePolls',
        'Write-stability requires at least 2 consecutive polls.',
      );
    }
    if (maxStabilityAttempts < requiredStablePolls) {
      throw RangeError.value(
        maxStabilityAttempts,
        'maxStabilityAttempts',
        'maxStabilityAttempts must be >= requiredStablePolls.',
      );
    }
  }

  /// Additional auxiliary metadata filenames excluded alongside
  /// [FgoCaptureUpstreamPin.excludedSensitiveFilenames].
  static const Set<String> extraExcludedFilenames = <String>{
    'status.json',
    'meta.json',
  };

  final Duration pollInterval;
  final int requiredStablePolls;
  final int maxStabilityAttempts;

  /// Small tolerance for Windows NTFS coarse timestamp ticks (15.6ms) vs
  /// high-resolution `DateTime.now()`. Set to `Duration.zero` for strict tests.
  final Duration clockSkewTolerance;

  /// Optional test seam for simulating Windows reparse points without requiring
  /// elevated symlink creation privileges.
  final bool Function(String path)? reparsePointDetector;

  /// Checks whether [fileName] is strictly excluded from ingestion.
  static bool isExcludedFilename(String fileName) {
    final lower = fileName.toLowerCase();
    if (FgoCaptureUpstreamPin.excludedSensitiveFilenames.contains(lower)) {
      return true;
    }
    if (extraExcludedFilenames.contains(lower)) {
      return true;
    }
    if (lower.endsWith('.decoded.json')) {
      return true;
    }
    return false;
  }

  bool _isReparseOrLink(String path) {
    if (reparsePointDetector != null && reparsePointDetector!(path)) {
      return true;
    }
    try {
      return FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.link;
    } catch (_) {
      return true;
    }
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  static String _joinPath(String a, String b) {
    final sep = Platform.pathSeparator;
    if (a.endsWith('/') || a.endsWith('\\')) {
      return '$a$b';
    }
    return '$a$sep$b';
  }

  static bool _isWithinRoot(String rootCanonical, String candidateCanonical) {
    final normRoot = rootCanonical.replaceAll('\\', '/').toLowerCase();
    final normCand = candidateCanonical.replaceAll('\\', '/').toLowerCase();
    final prefix = normRoot.endsWith('/') ? normRoot : '$normRoot/';
    return normCand.startsWith(prefix);
  }

  static bool _isReadableFile(File file) {
    RandomAccessFile? handle;
    try {
      handle = file.openSync(mode: FileMode.read);
      // Confirm at least 1 byte can be read without sharing violation.
      if (handle.lengthSync() <= 0) {
        return false;
      }
      handle.readByteSync();
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        handle?.closeSync();
      } catch (_) {}
    }
  }

  bool _isStale(DateTime modifiedUtc, DateTime? taskStartedAtUtc) {
    if (taskStartedAtUtc == null) {
      return false;
    }
    final threshold = taskStartedAtUtc.subtract(clockSkewTolerance);
    if (modifiedUtc.millisecond == 0 && modifiedUtc.microsecond == 0) {
      final flooredThreshold = DateTime.utc(
        threshold.year,
        threshold.month,
        threshold.day,
        threshold.hour,
        threshold.minute,
        threshold.second,
      );
      return modifiedUtc.isBefore(flooredThreshold);
    }
    return modifiedUtc.isBefore(threshold);
  }

  /// Executes one non-blocking poll pass and updates [stabilityState] in place.
  ExportScanSnapshot pollOnce({
    required String taskId,
    required String isolatedOutputDir,
    required Map<String, FileStabilityProbe> stabilityState,
    DateTime? taskStartedAtUtc,
  }) {
    if (taskStartedAtUtc != null && !taskStartedAtUtc.isUtc) {
      throw const FormatException('taskStartedAtUtc must be UTC');
    }

    final rootDir = Directory(isolatedOutputDir);
    if (!rootDir.existsSync() || _isReparseOrLink(isolatedOutputDir)) {
      stabilityState.clear();
      return ExportScanSnapshot(
        readyFiles: const <LocatedExportFile>[],
        pendingUnstablePaths: const <String>[],
        ignoredPaths: _isReparseOrLink(isolatedOutputDir)
            ? <String>[isolatedOutputDir]
            : const <String>[],
      );
    }

    final rootCanonical = rootDir.resolveSymbolicLinksSync();
    final ignored = <String>[];
    final candidateFiles = <(File, FileStat)>[];

    // 1. Primary scan: `<taskDir>/导入文件/*_toplogin.json`
    final primaryDirPath = _joinPath(
      isolatedOutputDir,
      FgoCaptureUpstreamPin.exportSummarySubdir,
    );
    if (Directory(primaryDirPath).existsSync()) {
      if (_isReparseOrLink(primaryDirPath)) {
        ignored.add(primaryDirPath);
      } else {
        _collectMatchingFiles(
          directory: Directory(primaryDirPath),
          rootCanonical: rootCanonical,
          taskStartedAtUtc: taskStartedAtUtc,
          matcher: (lowerName) => lowerName.endsWith('_toplogin.json'),
          candidates: candidateFiles,
          ignored: ignored,
        );
      }
    }

    // 2. Fallback scan: `<taskDir>/<serverDir>/chaldea/toplogin_*.json`
    // Only used when primary directory has zero fresh candidate files so we
    // never duplicate exports when `--keep-all` is enabled.
    if (candidateFiles.isEmpty) {
      final topEntries = _safeListSync(rootDir);
      for (final entry in topEntries) {
        final name = _baseName(entry.path);
        final lower = name.toLowerCase();
        if (lower == '_raw' ||
            lower == FgoCaptureUpstreamPin.exportSummarySubdir.toLowerCase()) {
          continue;
        }
        if (_isReparseOrLink(entry.path)) {
          ignored.add(entry.path);
          continue;
        }
        if (entry is! Directory) {
          if (isExcludedFilename(name)) {
            ignored.add(entry.path);
          }
          continue;
        }
        final chaldeaDirPath = _joinPath(entry.path, 'chaldea');
        if (!Directory(chaldeaDirPath).existsSync()) {
          continue;
        }
        if (_isReparseOrLink(chaldeaDirPath)) {
          ignored.add(chaldeaDirPath);
          continue;
        }
        _collectMatchingFiles(
          directory: Directory(chaldeaDirPath),
          rootCanonical: rootCanonical,
          taskStartedAtUtc: taskStartedAtUtc,
          matcher: (lowerName) =>
              lowerName.startsWith('toplogin_') && lowerName.endsWith('.json'),
          candidates: candidateFiles,
          ignored: ignored,
        );
      }
    }

    // Deterministic ordering across platforms.
    candidateFiles.sort((a, b) => a.$1.path.compareTo(b.$1.path));

    final activePaths = <String>{};
    final readyFiles = <LocatedExportFile>[];
    final pendingPaths = <String>[];

    for (final (file, stat) in candidateFiles) {
      final path = file.path;
      final fileName = _baseName(path);
      final modifiedUtc = stat.modified.toUtc();

      activePaths.add(path);

      if (stat.size <= 0 || !_isReadableFile(file)) {
        stabilityState[path] = FileStabilityProbe(
          byteLength: stat.size,
          modifiedAtUtc: modifiedUtc,
          consecutiveStablePolls: 0,
        );
        pendingPaths.add(path);
        continue;
      }

      final previous = stabilityState[path];
      final nextCount = (previous != null &&
              previous.byteLength == stat.size &&
              previous.modifiedAtUtc == modifiedUtc &&
              previous.consecutiveStablePolls > 0)
          ? previous.consecutiveStablePolls + 1
          : 1;

      stabilityState[path] = FileStabilityProbe(
        byteLength: stat.size,
        modifiedAtUtc: modifiedUtc,
        consecutiveStablePolls: nextCount,
      );

      if (nextCount >= requiredStablePolls) {
        readyFiles.add(
          LocatedExportFile(
            taskId: taskId,
            fileName: fileName,
            filePath: path,
            byteLength: stat.size,
            modifiedAtUtc: modifiedUtc,
            isReparsePoint: false,
          ),
        );
      } else {
        pendingPaths.add(path);
      }
    }

    // Drop probes for files that disappeared.
    stabilityState.removeWhere((path, _) => !activePaths.contains(path));

    return ExportScanSnapshot(
      readyFiles: readyFiles,
      pendingUnstablePaths: pendingPaths,
      ignoredPaths: ignored,
    );
  }

  void _collectMatchingFiles({
    required Directory directory,
    required String rootCanonical,
    required DateTime? taskStartedAtUtc,
    required bool Function(String lowerName) matcher,
    required List<(File, FileStat)> candidates,
    required List<String> ignored,
  }) {
    final entries = _safeListSync(directory);
    for (final entry in entries) {
      final path = entry.path;
      final name = _baseName(path);
      final lower = name.toLowerCase();

      if (_isReparseOrLink(path)) {
        ignored.add(path);
        continue;
      }
      if (entry is! File) {
        continue;
      }
      if (isExcludedFilename(name) || !matcher(lower)) {
        ignored.add(path);
        continue;
      }
      try {
        final canonical = entry.resolveSymbolicLinksSync();
        if (!_isWithinRoot(rootCanonical, canonical)) {
          ignored.add(path);
          continue;
        }
      } catch (_) {
        ignored.add(path);
        continue;
      }
      final FileStat stat;
      try {
        stat = FileStat.statSync(path);
      } catch (_) {
        ignored.add(path);
        continue;
      }
      if (stat.type != FileSystemEntityType.file) {
        ignored.add(path);
        continue;
      }
      if (_isStale(stat.modified.toUtc(), taskStartedAtUtc)) {
        ignored.add(path);
        continue;
      }
      candidates.add((entry, stat));
    }
  }

  static List<FileSystemEntity> _safeListSync(Directory dir) {
    try {
      return dir.listSync(recursive: false, followLinks: false);
    } catch (_) {
      return const <FileSystemEntity>[];
    }
  }

  @override
  Future<List<LocatedExportFile>> scanStableExports({
    required String taskId,
    required String isolatedOutputDir,
    DateTime? taskStartedAtUtc,
    bool Function()? isCanceled,
  }) async {
    final stabilityState = <String, FileStabilityProbe>{};
    ExportScanSnapshot lastSnapshot = ExportScanSnapshot(
      readyFiles: const <LocatedExportFile>[],
      pendingUnstablePaths: const <String>[],
      ignoredPaths: const <String>[],
    );

    for (var attempt = 0; attempt < maxStabilityAttempts; attempt++) {
      if (isCanceled != null && isCanceled()) {
        return const <LocatedExportFile>[];
      }

      lastSnapshot = pollOnce(
        taskId: taskId,
        isolatedOutputDir: isolatedOutputDir,
        stabilityState: stabilityState,
        taskStartedAtUtc: taskStartedAtUtc,
      );

      // All discovered candidates have reached 2-poll stability.
      if (lastSnapshot.readyFiles.isNotEmpty &&
          lastSnapshot.pendingUnstablePaths.isEmpty) {
        return lastSnapshot.readyFiles;
      }

      // If nothing appeared at all on two consecutive passes, stop waiting.
      if (lastSnapshot.readyFiles.isEmpty &&
          lastSnapshot.pendingUnstablePaths.isEmpty &&
          attempt >= 1) {
        return const <LocatedExportFile>[];
      }

      if (attempt + 1 < maxStabilityAttempts) {
        await Future<void>.delayed(pollInterval);
      }
    }

    if (isCanceled != null && isCanceled()) {
      return const <LocatedExportFile>[];
    }
    return lastSnapshot.readyFiles;
  }
}
