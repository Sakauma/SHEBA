// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'contract.dart';

/// Function signature matching `Process.start` (injectable for unit tests).
typedef FgoCaptureProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  bool runInShell,
});

/// Standalone external process runner for user-configured FGOCapture binaries.
///
/// Safety guarantees:
/// - Always passes `runInShell: false` with a fixed argv list (`--out`,
///   `--duration`, `--auto-stop`, optional `--only`) — zero shell interpolation.
/// - Tracks active child process PID strictly by `taskId`; [cancel] terminates
///   only that task's child process and never kills sibling instances.
/// - Never logs or persists raw stdout/stderr payloads or user credentials.
final class ProcessFgoCaptureRunner implements FgoCaptureRunnerPort {
  ProcessFgoCaptureRunner({
    FgoCaptureProcessStarter? processStarter,
    this.graceBuffer = const Duration(seconds: 30),
  }) : _processStarter = processStarter ?? _defaultProcessStarter;

  static Future<Process> _defaultProcessStarter(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    bool runInShell = false,
  }) =>
      Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        runInShell: runInShell,
      );

  final FgoCaptureProcessStarter _processStarter;

  /// Extra timeout margin above `spec.durationSeconds` before force-stopping a
  /// hung child process owned by this task.
  final Duration graceBuffer;

  final Map<String, Process> _activeProcesses = <String, Process>{};
  final Set<String> _canceledTasks = <String>{};

  /// Returns the OS PID of an active task, or `null` if not running.
  int? pidForTask(String taskId) => _activeProcesses[taskId]?.pid;

  /// Returns whether [taskId] currently owns an active child process.
  bool isRunning(String taskId) => _activeProcesses.containsKey(taskId);

  @override
  Future<int> run(FgoCaptureLaunchSpec spec) async {
    if (_activeProcesses.containsKey(spec.taskId)) {
      throw ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '采集任务 ${spec.taskId} 已在运行中。',
        nextAction: '请等待当前任务完成或取消后再启动。',
        causeCode: 'fgocapture.task_already_running',
      );
    }

    final exeFile = File(spec.executablePath);
    if (!exeFile.existsSync()) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '未找到外部采集程序：${spec.executablePath}',
        nextAction: '请重新选择本地 FGOCapture 可执行文件路径，或改用手动导入导出文件。',
        causeCode: 'fgocapture.executable_not_found',
      );
    }

    final outDir = Directory(spec.isolatedOutputDir);
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }

    _canceledTasks.remove(spec.taskId);

    final Process process;
    try {
      process = await _processStarter(
        spec.executablePath,
        spec.toArgv(),
        workingDirectory: exeFile.parent.path,
        runInShell: false,
      );
    } on ProcessException catch (error) {
      throw ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: '无法启动外部采集程序。',
        nextAction: '请检查可执行文件权限与路径，或改用手动导入导出文件。',
        diagnosticDetail: 'process_start_failed: ${error.errorCode}',
        causeCode: 'fgocapture.process_start_failed',
      );
    }

    _activeProcesses[spec.taskId] = process;

    // Drain stdout/stderr without retaining raw payload text in memory or logs
    // so child processes never block on full OS pipes.
    final stdoutSub = process.stdout.listen((_) {}, onError: (_) {});
    final stderrSub = process.stderr.listen((_) {}, onError: (_) {});

    final hardTimeout = Duration(seconds: spec.durationSeconds) + graceBuffer;

    try {
      final exitCode = await process.exitCode.timeout(
        hardTimeout,
        onTimeout: () {
          _terminateProcess(process);
          throw ShebaError(
            kind: ShebaFailureKind.externalSourceUnavailable,
            summary: '外部采集任务超时，已停止本次启动的子进程。',
            nextAction: '请确认模拟器已登录至游戏公告页后重试，或手动导入导出文件。',
            causeCode: 'fgocapture.process_timeout',
          );
        },
      );
      return exitCode;
    } finally {
      _activeProcesses.remove(spec.taskId);
      await stdoutSub.cancel();
      await stderrSub.cancel();
    }
  }

  @override
  Future<void> cancel(String taskId) async {
    _canceledTasks.add(taskId);
    final process = _activeProcesses[taskId];
    if (process == null) {
      return;
    }
    _terminateProcess(process);
  }

  static void _terminateProcess(Process process) {
    try {
      process.kill(ProcessSignal.sigterm);
    } catch (_) {
      try {
        process.kill();
      } catch (_) {}
    }
  }
}
