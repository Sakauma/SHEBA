// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'contract.dart';
import 'output_locator.dart';

/// Parsed and validated candidate output from a single FGOCapture export file.
final class CaptureValidatedCandidate<TValidated> {
  const CaptureValidatedCandidate({
    required this.candidateId,
    required this.taskId,
    required this.locatedFile,
    this.validated,
    this.error,
    this.committed = false,
  });

  final String candidateId;
  final String taskId;
  final LocatedExportFile locatedFile;
  final TValidated? validated;
  final ShebaError? error;
  final bool committed;

  bool get isValid => validated != null && error == null;

  CaptureValidatedCandidate<TValidated> copyWith({
    bool? committed,
  }) =>
      CaptureValidatedCandidate<TValidated>(
        candidateId: candidateId,
        taskId: taskId,
        locatedFile: locatedFile,
        validated: validated,
        error: error,
        committed: committed ?? this.committed,
      );
}

/// Final or intermediate outcome returned by [FgoCaptureSyncCoordinator].
final class CaptureSyncRunResult<TValidated> {
  CaptureSyncRunResult({
    required this.taskId,
    required this.state,
    required List<CaptureSyncState> stateHistory,
    required List<CaptureValidatedCandidate<TValidated>> candidates,
    this.processExitCode,
    this.error,
  })  : stateHistory = List<CaptureSyncState>.unmodifiable(stateHistory),
        candidates =
            List<CaptureValidatedCandidate<TValidated>>.unmodifiable(candidates);

  final String taskId;
  final CaptureSyncState state;
  final List<CaptureSyncState> stateHistory;
  final List<CaptureValidatedCandidate<TValidated>> candidates;
  final int? processExitCode;
  final ShebaError? error;
}

/// Callback pair bridging located export files into domain parsing and
/// validation without coupling this adapter to UI or SQLite.
typedef CaptureFileParser<TParsed> = FutureOr<TParsed> Function(
  LocatedExportFile file,
);

typedef CaptureCandidateValidator<TParsed, TValidated> = FutureOr<TValidated>
    Function(LocatedExportFile file, TParsed parsed);

/// State-machine coordinator for isolated FGOCapture sync tasks (P1.04).
///
/// Enforces:
/// - Explicit lifecycle:
///   `idle -> starting -> waitingForExport -> parsing -> validating -> committed`
///   plus `failed` / `canceled`.
/// - Process exit `0` with zero valid export files ALWAYS transitions to
///   `failed` (`fgocapture.exit_zero_no_exports`).
/// - Multiple export files (e.g. dual CN + JP) are returned separately for
///   explicit per-account confirmation — NEVER "latest wins".
/// - Any late file arriving after [cancel] is cleanly discarded with zero
///   state mutation.
final class FgoCaptureSyncCoordinator<TParsed, TValidated> {
  FgoCaptureSyncCoordinator({
    required this.runner,
    required this.locator,
    required this.parseFile,
    required this.validateParsed,
    DateTime Function()? clockUtc,
    this.onStateChanged,
  }) : _clockUtc = clockUtc ?? (() => DateTime.now().toUtc());

  final FgoCaptureRunnerPort runner;
  final FgoCaptureOutputLocator locator;
  final CaptureFileParser<TParsed> parseFile;
  final CaptureCandidateValidator<TParsed, TValidated> validateParsed;
  final DateTime Function() _clockUtc;
  final void Function(CaptureSyncState state)? onStateChanged;

  CaptureSyncState _state = CaptureSyncState.idle;
  final List<CaptureSyncState> _stateHistory = <CaptureSyncState>[
    CaptureSyncState.idle,
  ];
  final List<CaptureValidatedCandidate<TValidated>> _candidates =
      <CaptureValidatedCandidate<TValidated>>[];
  final Set<String> _canceledTaskIds = <String>{};

  String? _activeTaskId;
  int? _lastProcessExitCode;
  ShebaError? _lastError;

  CaptureSyncState get state => _state;
  List<CaptureSyncState> get stateHistory =>
      List<CaptureSyncState>.unmodifiable(_stateHistory);
  List<CaptureValidatedCandidate<TValidated>> get candidates =>
      List<CaptureValidatedCandidate<TValidated>>.unmodifiable(_candidates);
  String? get activeTaskId => _activeTaskId;
  int? get lastProcessExitCode => _lastProcessExitCode;
  ShebaError? get lastError => _lastError;

  bool get isRunning =>
      _state == CaptureSyncState.starting ||
      _state == CaptureSyncState.waitingForExport ||
      _state == CaptureSyncState.parsing;

  bool isTaskCanceled(String taskId) => _canceledTaskIds.contains(taskId);

  void _transition(CaptureSyncState next) {
    if (_state == next) {
      return;
    }
    _state = next;
    _stateHistory.add(next);
    _onStateChangedCall(next);
  }

  void _onStateChangedCall(CaptureSyncState next) => onStateChanged?.call(next);

  /// Resets an inactive coordinator back to `idle` without touching user files.
  void reset() {
    if (isRunning) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '采集任务仍在运行，请先取消后再重置。',
        causeCode: 'fgocapture.reset_while_running',
      );
    }
    _activeTaskId = null;
    _lastProcessExitCode = null;
    _lastError = null;
    _candidates.clear();
    _state = CaptureSyncState.idle;
    _stateHistory
      ..clear()
      ..add(CaptureSyncState.idle);
    onStateChanged?.call(CaptureSyncState.idle);
  }

  /// Runs a user-initiated isolated capture task through `validating`,
  /// surfacing each located export separately for explicit account confirmation.
  Future<CaptureSyncRunResult<TValidated>> runTask(
    FgoCaptureLaunchSpec spec, {
    DateTime? taskStartedAtUtc,
  }) async {
    if (isRunning) {
      throw const ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '已有正在进行的采集任务。',
        nextAction: '请等待当前任务结束或先取消。',
        causeCode: 'fgocapture.task_already_running',
      );
    }

    final startedAt = (taskStartedAtUtc ?? _clockUtc()).toUtc();
    _activeTaskId = spec.taskId;
    _lastProcessExitCode = null;
    _lastError = null;
    _candidates.clear();
    _canceledTaskIds.remove(spec.taskId);
    _state = CaptureSyncState.idle;
    _stateHistory
      ..clear()
      ..add(CaptureSyncState.idle);

    _transition(CaptureSyncState.starting);

    // Ensure isolated per-task directory exists before launching tool.
    try {
      final outDir = Directory(spec.isolatedOutputDir);
      if (!outDir.existsSync()) {
        outDir.createSync(recursive: true);
      }
    } catch (error) {
      final err = ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '无法创建本次采集的隔离输出目录。',
        diagnosticDetail: 'mkdir_failed: ${error.runtimeType}',
        causeCode: 'fgocapture.isolated_dir_failed',
      );
      _lastError = err;
      _transition(CaptureSyncState.failed);
      return _snapshotResult();
    }

    if (_canceledTaskIds.contains(spec.taskId)) {
      _transition(CaptureSyncState.canceled);
      return _snapshotResult();
    }

    _transition(CaptureSyncState.waitingForExport);

    int exitCode;
    try {
      exitCode = await runner.run(spec);
      _lastProcessExitCode = exitCode;
    } on ShebaError catch (error) {
      if (_canceledTaskIds.contains(spec.taskId)) {
        _transition(CaptureSyncState.canceled);
        return _snapshotResult();
      }
      _lastError = error;
      _transition(CaptureSyncState.failed);
      return _snapshotResult();
    } catch (error) {
      if (_canceledTaskIds.contains(spec.taskId)) {
        _transition(CaptureSyncState.canceled);
        return _snapshotResult();
      }
      _lastError = ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: '外部采集进程执行失败。',
        diagnosticDetail: 'runner_exception: ${error.runtimeType}',
        causeCode: 'fgocapture.runner_exception',
      );
      _transition(CaptureSyncState.failed);
      return _snapshotResult();
    }

    if (_canceledTaskIds.contains(spec.taskId)) {
      _transition(CaptureSyncState.canceled);
      return _snapshotResult();
    }

    // Locate fresh, write-stable exports only inside this task's isolated dir.
    final locatedFiles = await locator.scanStableExports(
      taskId: spec.taskId,
      isolatedOutputDir: spec.isolatedOutputDir,
      taskStartedAtUtc: startedAt,
      isCanceled: () => _canceledTaskIds.contains(spec.taskId),
    );

    if (_canceledTaskIds.contains(spec.taskId)) {
      _candidates.clear();
      _transition(CaptureSyncState.canceled);
      return _snapshotResult();
    }

    if (locatedFiles.isEmpty) {
      _lastError = ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: exitCode == 0
            ? '采集工具已退出（退出码 0），但未生成有效的账号导出文件。'
            : '采集工具异常退出（退出码 $exitCode），且未生成有效的账号导出文件。',
        nextAction: '请确认模拟器已登录至公告页后重试，或使用「导入导出文件」手动导入。',
        causeCode: exitCode == 0
            ? 'fgocapture.exit_zero_no_exports'
            : 'fgocapture.process_failed_no_exports',
      );
      _transition(CaptureSyncState.failed);
      return _snapshotResult();
    }

    _transition(CaptureSyncState.parsing);

    final parsedPairs = <(LocatedExportFile, TParsed?, ShebaError?)>[];
    for (final file in locatedFiles) {
      if (_canceledTaskIds.contains(spec.taskId)) {
        _candidates.clear();
        _transition(CaptureSyncState.canceled);
        return _snapshotResult();
      }
      try {
        final parsed = await parseFile(file);
        parsedPairs.add((file, parsed, null));
      } on ShebaError catch (error) {
        parsedPairs.add((file, null, error));
      } catch (error) {
        parsedPairs.add((
          file,
          null,
          ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '解析导出文件 ${file.fileName} 失败。',
            diagnosticDetail: 'parse_exception: ${error.runtimeType}',
            causeCode: 'fgocapture.parse_failed',
          ),
        ));
      }
    }

    if (_canceledTaskIds.contains(spec.taskId)) {
      _candidates.clear();
      _transition(CaptureSyncState.canceled);
      return _snapshotResult();
    }

    _transition(CaptureSyncState.validating);

    final builtCandidates = <CaptureValidatedCandidate<TValidated>>[];
    for (var i = 0; i < parsedPairs.length; i++) {
      if (_canceledTaskIds.contains(spec.taskId)) {
        _candidates.clear();
        _transition(CaptureSyncState.canceled);
        return _snapshotResult();
      }
      final (file, parsed, parseErr) = parsedPairs[i];
      final candidateId = '${spec.taskId}_cand_$i';
      if (parseErr != null || parsed == null) {
        builtCandidates.add(
          CaptureValidatedCandidate<TValidated>(
            candidateId: candidateId,
            taskId: spec.taskId,
            locatedFile: file,
            error: parseErr,
          ),
        );
        continue;
      }
      try {
        final validated = await validateParsed(file, parsed);
        builtCandidates.add(
          CaptureValidatedCandidate<TValidated>(
            candidateId: candidateId,
            taskId: spec.taskId,
            locatedFile: file,
            validated: validated,
          ),
        );
      } on ShebaError catch (error) {
        builtCandidates.add(
          CaptureValidatedCandidate<TValidated>(
            candidateId: candidateId,
            taskId: spec.taskId,
            locatedFile: file,
            error: error,
          ),
        );
      } catch (error) {
        builtCandidates.add(
          CaptureValidatedCandidate<TValidated>(
            candidateId: candidateId,
            taskId: spec.taskId,
            locatedFile: file,
            error: ShebaError(
              kind: ShebaFailureKind.invalidInput,
              summary: '校验导出文件 ${file.fileName} 失败。',
              diagnosticDetail: 'validate_exception: ${error.runtimeType}',
              causeCode: 'fgocapture.validate_failed',
            ),
          ),
        );
      }
    }

    if (_canceledTaskIds.contains(spec.taskId)) {
      _candidates.clear();
      _transition(CaptureSyncState.canceled);
      return _snapshotResult();
    }

    _candidates
      ..clear()
      ..addAll(builtCandidates);

    final hasAnyValid = _candidates.any((c) => c.isValid);
    if (!hasAnyValid) {
      _lastError = _candidates.first.error ??
          const ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: '本次采集产物未通过校验，未写入任何快照。',
            causeCode: 'fgocapture.no_valid_candidates',
          );
      _transition(CaptureSyncState.failed);
      return _snapshotResult();
    }

    // Stay in `validating` until the user explicitly confirms each candidate.
    return _snapshotResult();
  }

  /// Cancels the active capture task (or a specific [taskId]), terminates only
  /// that task's runner process, clears pending candidates, and discards any
  /// late files written after cancellation.
  Future<void> cancel([String? taskId]) async {
    final targetTaskId = taskId ?? _activeTaskId;
    if (targetTaskId == null) {
      return;
    }
    _canceledTaskIds.add(targetTaskId);
    await runner.cancel(targetTaskId);
    if (_activeTaskId == targetTaskId) {
      _candidates.clear();
      _lastError = null;
      _transition(CaptureSyncState.canceled);
    }
  }

  /// Explicitly rejects late files delivered for a canceled or mismatched task.
  bool acceptLateCandidate(String taskId, LocatedExportFile file) {
    if (_canceledTaskIds.contains(taskId) ||
        _state == CaptureSyncState.canceled ||
        _activeTaskId != taskId) {
      return false;
    }
    return true;
  }

  /// Commits a single explicitly confirmed candidate (never "latest wins").
  ///
  /// Transitions the task to [CaptureSyncState.committed] once every valid
  /// candidate in the task has been committed.
  Future<TCommitResult?> commitCandidate<TCommitResult>({
    required String candidateId,
    required FutureOr<TCommitResult> Function(
      CaptureValidatedCandidate<TValidated> candidate,
    ) onCommit,
  }) async {
    if (_activeTaskId == null ||
        _canceledTaskIds.contains(_activeTaskId) ||
        _state == CaptureSyncState.canceled ||
        _state == CaptureSyncState.failed) {
      return null;
    }
    final index = _candidates.indexWhere((c) => c.candidateId == candidateId);
    if (index < 0) {
      return null;
    }
    final candidate = _candidates[index];
    if (!candidate.isValid || candidate.committed) {
      return null;
    }

    final result = await onCommit(candidate);
    if (_canceledTaskIds.contains(candidate.taskId) ||
        _state == CaptureSyncState.canceled) {
      return null;
    }

    _candidates[index] = candidate.copyWith(committed: true);
    final allValidCommitted =
        _candidates.where((c) => c.isValid).every((c) => c.committed);
    if (allValidCommitted) {
      _transition(CaptureSyncState.committed);
    }
    return result;
  }

  CaptureSyncRunResult<TValidated> _snapshotResult() =>
      CaptureSyncRunResult<TValidated>(
        taskId: _activeTaskId ?? '',
        state: _state,
        stateHistory: _stateHistory,
        candidates: _candidates,
        processExitCode: _lastProcessExitCode,
        error: _lastError,
      );
}
