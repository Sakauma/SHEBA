// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

final class _FakeCaptureRunner implements FgoCaptureRunnerPort {
  _FakeCaptureRunner(this._onRun, {this.onCancel});

  final Future<int> Function(FgoCaptureLaunchSpec spec) _onRun;
  final Future<void> Function(String taskId)? onCancel;

  final List<FgoCaptureLaunchSpec> launchedSpecs = <FgoCaptureLaunchSpec>[];
  final List<String> canceledTasks = <String>[];

  @override
  Future<int> run(FgoCaptureLaunchSpec spec) {
    launchedSpecs.add(spec);
    return _onRun(spec);
  }

  @override
  Future<void> cancel(String taskId) async {
    canceledTasks.add(taskId);
    if (onCancel != null) {
      await onCancel!(taskId);
    }
  }
}

final class _FakeProcess implements Process {
  _FakeProcess(this.pid);

  @override
  final int pid;

  final Completer<int> _exitCodeCompleter = Completer<int>();
  bool killed = false;
  ProcessSignal? lastSignal;

  @override
  Future<int> get exitCode => _exitCodeCompleter.future;

  void complete(int code) {
    if (!_exitCodeCompleter.isCompleted) {
      _exitCodeCompleter.complete(code);
    }
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    lastSignal = signal;
    if (!_exitCodeCompleter.isCompleted) {
      _exitCodeCompleter.complete(-1);
    }
    return true;
  }

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
}

Map<String, Object?> _decodeSyntheticPayload(LocatedExportFile file) {
  final raw = File(file.filePath).readAsStringSync().trim();
  final decoded = jsonDecode(raw) as Map<String, Object?>;
  if (!decoded.containsKey('regionHint') || !decoded.containsKey('uid')) {
    throw const ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: 'Synthetic payload missing required fields.',
      causeCode: 'test.invalid_payload',
    );
  }
  return decoded;
}

String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

void main() {
  group('P1.04 FGOCapture Isolated File Bridge — FakeRunner 6-Case Matrix', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('sheba_fgocap_p104_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test(
      'Case 1: half-written file waits for write completion and 2-poll stability before delivering complete payload',
      () async {
        final taskDir = _join(tempRoot.path, 'case1_half_written');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );
        final targetPath = _join(exportDir, 'cn_toplogin.json');
        final completeJson = jsonEncode(<String, Object?>{
          'regionHint': 'cn',
          'uid': '100001',
          'stone': 103,
        });

        final locator = FgoCaptureOutputLocator(
          pollInterval: const Duration(milliseconds: 25),
          requiredStablePolls: 2,
          maxStabilityAttempts: 20,
        );

        final runner = _FakeCaptureRunner((spec) async {
          Directory(exportDir).createSync(recursive: true);
          // Write truncated/partial bytes first; complete asynchronously while
          // locator is polling stability.
          File(targetPath).writeAsStringSync('{"regionHint":"cn",');
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 35), () {
              File(targetPath).writeAsStringSync(completeJson);
            }),
          );
          return 0;
        });

        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: locator,
          parseFile: _decodeSyntheticPayload,
          validateParsed: (_, parsed) => parsed,
        );

        final result = await coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case1',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
          ),
        );

        expect(result.state, equals(CaptureSyncState.validating));
        expect(result.candidates, hasLength(1));
        expect(result.candidates.single.isValid, isTrue);
        expect(result.candidates.single.validated!['uid'], equals('100001'));
        expect(result.candidates.single.validated!['stone'], equals(103));
        // Ensure original export file on disk is untouched (never deleted).
        expect(File(targetPath).existsSync(), isTrue);
      },
    );

    test(
      'Case 2: normal single export transitions cleanly through idle -> starting -> waitingForExport -> parsing -> validating -> committed',
      () async {
        final taskDir = _join(tempRoot.path, 'case2_normal');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );
        final targetPath = _join(exportDir, 'jp_toplogin.json');

        final runner = _FakeCaptureRunner((spec) async {
          expect(
            spec.toArgv(),
            equals(<String>[
              '--out',
              taskDir,
              '--duration',
              '90',
              '--auto-stop',
              '--only',
              'jp',
            ]),
          );
          Directory(exportDir).createSync(recursive: true);
          File(targetPath).writeAsStringSync(
            jsonEncode(<String, Object?>{
              'regionHint': 'jp',
              'uid': '200002',
              'stone': 450,
            }),
          );
          return 0;
        });

        final observedStates = <CaptureSyncState>[];
        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 10),
          ),
          parseFile: _decodeSyntheticPayload,
          validateParsed: (_, parsed) => parsed,
          onStateChanged: observedStates.add,
        );

        final result = await coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case2',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
            durationSeconds: 90,
            onlyServerKey: 'jp',
          ),
        );

        expect(result.state, equals(CaptureSyncState.validating));
        expect(result.candidates, hasLength(1));
        expect(result.candidates.single.isValid, isTrue);

        final committed = await coordinator.commitCandidate<String>(
          candidateId: result.candidates.single.candidateId,
          onCommit: (cand) => 'snap-${cand.validated!['uid']}',
        );
        expect(committed, equals('snap-200002'));
        expect(coordinator.state, equals(CaptureSyncState.committed));
        expect(
          coordinator.stateHistory,
          equals(<CaptureSyncState>[
            CaptureSyncState.idle,
            CaptureSyncState.starting,
            CaptureSyncState.waitingForExport,
            CaptureSyncState.parsing,
            CaptureSyncState.validating,
            CaptureSyncState.committed,
          ]),
        );
        expect(observedStates.last, equals(CaptureSyncState.committed));
      },
    );

    test(
      'Case 3: stale files (mtime < taskStart), credentials (auth.json/auth_full.json), auxiliary logs/meta/decoded/_raw, and reparse points are strictly excluded',
      () async {
        final taskDir = _join(tempRoot.path, 'case3_exclusions');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );
        final rawDir = _join(taskDir, '_raw');
        final fallbackChaldeaDir = _join(_join(taskDir, 'jp'), 'chaldea');
        final taskStartUtc = DateTime.now().toUtc();
        final staleTime = taskStartUtc.subtract(const Duration(minutes: 10));

        final stalePath = _join(exportDir, 'stale_toplogin.json');
        final symlinkSimPath = _join(exportDir, 'linked_toplogin.json');
        final decodedPath = _join(fallbackChaldeaDir, 'toplogin_1.decoded.json');
        final freshFallbackPath = _join(fallbackChaldeaDir, 'toplogin_2.json');

        final parsedPaths = <String>[];
        final runner = _FakeCaptureRunner((spec) async {
          Directory(exportDir).createSync(recursive: true);
          Directory(rawDir).createSync(recursive: true);
          Directory(fallbackChaldeaDir).createSync(recursive: true);

          // Excluded sensitive & auxiliary files (never read!).
          for (final excluded in <String>[
            'auth.json',
            'auth_full.json',
            'README.txt',
            'errors.log',
            '_engines.log',
            'index.csv',
            'summary.md',
            'status.json',
            'meta.json',
          ]) {
            File(_join(exportDir, excluded))
                .writeAsStringSync('{"note":"excluded"}');
            File(_join(taskDir, excluded))
                .writeAsStringSync('{"note":"excluded"}');
          }

          // Excluded _raw/ directory and *.decoded.json file.
          File(_join(rawDir, 'raw_toplogin.json')).writeAsStringSync(
            jsonEncode(<String, Object?>{'regionHint': 'cn', 'uid': '999999'}),
          );
          File(decodedPath).writeAsStringSync(
            jsonEncode(<String, Object?>{'regionHint': 'jp', 'uid': '888888'}),
          );

          // Stale file written with mtime strictly older than task start.
          final staleFile = File(stalePath);
          staleFile.writeAsStringSync(
            jsonEncode(<String, Object?>{'regionHint': 'cn', 'uid': '111111'}),
          );
          staleFile.setLastModifiedSync(staleTime);

          // Simulated reparse point / symlink inside primary folder.
          File(symlinkSimPath).writeAsStringSync(
            jsonEncode(<String, Object?>{'regionHint': 'cn', 'uid': '222222'}),
          );

          // Single valid fresh fallback export under `<taskDir>/jp/chaldea/toplogin_2.json`.
          File(freshFallbackPath).writeAsStringSync(
            jsonEncode(<String, Object?>{
              'regionHint': 'jp',
              'uid': '300003',
              'stone': 77,
            }),
          );
          return 0;
        });

        final locator = FgoCaptureOutputLocator(
          pollInterval: const Duration(milliseconds: 10),
          clockSkewTolerance: Duration.zero,
          reparsePointDetector: (path) => path == symlinkSimPath,
        );

        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: locator,
          parseFile: (file) {
            parsedPaths.add(file.filePath);
            return _decodeSyntheticPayload(file);
          },
          validateParsed: (_, parsed) => parsed,
        );

        final result = await coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case3',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
          ),
          taskStartedAtUtc: taskStartUtc,
        );

        expect(result.state, equals(CaptureSyncState.validating));
        expect(result.candidates, hasLength(1));
        expect(parsedPaths, equals(<String>[freshFallbackPath]));
        expect(result.candidates.single.validated!['uid'], equals('300003'));
        // User's files remain untouched (never deleted by SHEBA).
        expect(File(stalePath).existsSync(), isTrue);
        expect(File(_join(exportDir, 'auth.json')).existsSync(), isTrue);
      },
    );

    test(
      'Case 4: process exit code 0 with zero valid export files MUST fail (exit 0 != sync success)',
      () async {
        final taskDir = _join(tempRoot.path, 'case4_empty_exit0');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );

        final runner = _FakeCaptureRunner((spec) async {
          Directory(exportDir).createSync(recursive: true);
          // Only README.txt and status.json exist — zero export files.
          File(_join(exportDir, 'README.txt')).writeAsStringSync('readme');
          File(_join(taskDir, 'status.json')).writeAsStringSync('{}');
          return 0;
        });

        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 10),
          ),
          parseFile: _decodeSyntheticPayload,
          validateParsed: (_, parsed) => parsed,
        );

        final result = await coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case4',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
          ),
        );

        expect(result.processExitCode, equals(0));
        expect(result.state, equals(CaptureSyncState.failed));
        expect(result.candidates, isEmpty);
        expect(result.error, isNotNull);
        expect(result.error!.causeCode, equals('fgocapture.exit_zero_no_exports'));
        expect(
          result.stateHistory,
          equals(<CaptureSyncState>[
            CaptureSyncState.idle,
            CaptureSyncState.starting,
            CaptureSyncState.waitingForExport,
            CaptureSyncState.failed,
          ]),
        );
      },
    );

    test(
      'Case 5: dual CN + JP exports in same task are isolated and surfaced separately for per-account confirmation (never latest-wins)',
      () async {
        final taskDir = _join(tempRoot.path, 'case5_dual_cn_jp');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );

        final runner = _FakeCaptureRunner((spec) async {
          Directory(exportDir).createSync(recursive: true);
          File(_join(exportDir, 'cn_bili_toplogin.json')).writeAsStringSync(
            jsonEncode(<String, Object?>{
              'regionHint': 'cn',
              'uid': '100001',
              'stone': 120,
            }),
          );
          File(_join(exportDir, 'jp_official_toplogin.json')).writeAsStringSync(
            jsonEncode(<String, Object?>{
              'regionHint': 'jp',
              'uid': '100001',
              'stone': 555,
            }),
          );
          return 0;
        });

        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 10),
          ),
          parseFile: _decodeSyntheticPayload,
          validateParsed: (_, parsed) => parsed,
        );

        final result = await coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case5',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
          ),
        );

        expect(result.state, equals(CaptureSyncState.validating));
        expect(result.candidates, hasLength(2));
        final regions = result.candidates
            .map((c) => c.validated!['regionHint']! as String)
            .toSet();
        expect(regions, equals(<String>{'cn', 'jp'}));

        // Commit CN first -> JP remains uncommitted and task stays `validating`.
        final cnCand = result.candidates.firstWhere(
          (c) => c.validated!['regionHint'] == 'cn',
        );
        final jpCand = result.candidates.firstWhere(
          (c) => c.validated!['regionHint'] == 'jp',
        );

        final committedRegions = <String>[];
        await coordinator.commitCandidate<void>(
          candidateId: cnCand.candidateId,
          onCommit: (c) => committedRegions.add(c.validated!['regionHint']! as String),
        );
        expect(committedRegions, equals(<String>['cn']));
        expect(coordinator.state, equals(CaptureSyncState.validating));
        expect(
          coordinator.candidates
              .firstWhere((c) => c.candidateId == jpCand.candidateId)
              .committed,
          isFalse,
        );

        // Commit JP explicitly -> both committed, task transitions to `committed`.
        await coordinator.commitCandidate<void>(
          candidateId: jpCand.candidateId,
          onCommit: (c) => committedRegions.add(c.validated!['regionHint']! as String),
        );
        expect(committedRegions, equals(<String>['cn', 'jp']));
        expect(coordinator.state, equals(CaptureSyncState.committed));
      },
    );

    test(
      'Case 6: late file written after cancel(taskId) is discarded cleanly with zero state mutation',
      () async {
        final taskDir = _join(tempRoot.path, 'case6_cancel_late');
        final exportDir = _join(
          taskDir,
          FgoCaptureUpstreamPin.exportSummarySubdir,
        );
        final started = Completer<void>();
        final exitCompleter = Completer<int>();

        final runner = _FakeCaptureRunner(
          (spec) async {
            started.complete();
            return exitCompleter.future;
          },
          onCancel: (taskId) async {
            // Simulate a late export landing AFTER cancel was requested.
            Directory(exportDir).createSync(recursive: true);
            File(_join(exportDir, 'late_toplogin.json')).writeAsStringSync(
              jsonEncode(<String, Object?>{
                'regionHint': 'cn',
                'uid': '100001',
                'stone': 999,
              }),
            );
            if (!exitCompleter.isCompleted) {
              exitCompleter.complete(0);
            }
          },
        );

        var parseCalls = 0;
        final coordinator = FgoCaptureSyncCoordinator<
            Map<String, Object?>, Map<String, Object?>>(
          runner: runner,
          locator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 10),
          ),
          parseFile: (file) {
            parseCalls++;
            return _decodeSyntheticPayload(file);
          },
          validateParsed: (_, parsed) => parsed,
        );

        final runFuture = coordinator.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-case6',
            executablePath: _join(tempRoot.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: taskDir,
          ),
        );

        await started.future;
        await coordinator.cancel('task-case6');
        final result = await runFuture;

        expect(runner.canceledTasks, equals(<String>['task-case6']));
        expect(result.state, equals(CaptureSyncState.canceled));
        expect(result.candidates, isEmpty);
        expect(parseCalls, equals(0));
        expect(
          coordinator.acceptLateCandidate(
            'task-case6',
            LocatedExportFile(
              taskId: 'task-case6',
              fileName: 'late_toplogin.json',
              filePath: _join(exportDir, 'late_toplogin.json'),
              byteLength: 64,
              modifiedAtUtc: DateTime.now().toUtc(),
              isReparsePoint: false,
            ),
          ),
          isFalse,
        );
      },
    );

    test(
      'ProcessFgoCaptureRunner launches with runInShell=false, fixed argv, and cancel(taskId) kills ONLY that task',
      () async {
        final fakeExe = File(_join(tempRoot.path, 'FGOCapture.exe'))
          ..writeAsStringSync('stub');
        final proc1 = _FakeProcess(4101);
        final proc2 = _FakeProcess(4102);
        final startedCalls = <(String, List<String>, bool)>[];

        var callIdx = 0;
        final runner = ProcessFgoCaptureRunner(
          processStarter: (exe, args, {workingDirectory, runInShell = false}) async {
            startedCalls.add((exe, List<String>.from(args), runInShell));
            callIdx++;
            return callIdx == 1 ? proc1 : proc2;
          },
        );

        final f1 = runner.run(
          FgoCaptureLaunchSpec(
            taskId: 'task-a',
            executablePath: fakeExe.path,
            isolatedOutputDir: _join(tempRoot.path, 'out_a'),
            durationSeconds: 120,
            onlyServerKey: 'bilibili',
          ),
        );
        final f2 = runner.run(
          FgoCaptureLaunchSpec(
            taskId: 'task-b',
            executablePath: fakeExe.path,
            isolatedOutputDir: _join(tempRoot.path, 'out_b'),
            durationSeconds: 120,
          ),
        );

        // Let both microtasks register active PIDs.
        await Future<void>.delayed(Duration.zero);
        expect(runner.pidForTask('task-a'), equals(4101));
        expect(runner.pidForTask('task-b'), equals(4102));
        expect(startedCalls, hasLength(2));
        expect(startedCalls[0].$3, isFalse); // runInShell == false
        expect(startedCalls[1].$3, isFalse); // runInShell == false
        expect(
          startedCalls[0].$2,
          containsAllInOrder(<String>[
            '--out',
            _join(tempRoot.path, 'out_a'),
            '--duration',
            '120',
            '--auto-stop',
            '--only',
            'bilibili',
          ]),
        );

        // Canceling task-a MUST kill only proc1 and NEVER touch proc2!
        await runner.cancel('task-a');
        await f1;
        expect(proc1.killed, isTrue);
        expect(proc2.killed, isFalse);
        expect(runner.isRunning('task-a'), isFalse);
        expect(runner.isRunning('task-b'), isTrue);

        proc2.complete(0);
        expect(await f2, equals(0));
        expect(runner.isRunning('task-b'), isFalse);

        // Missing executable rejected cleanly without spawning.
        await expectLater(
          () => runner.run(
            FgoCaptureLaunchSpec(
              taskId: 'task-missing',
              executablePath: _join(tempRoot.path, 'does_not_exist.exe'),
              isolatedOutputDir: _join(tempRoot.path, 'out_missing'),
            ),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'fgocapture.executable_not_found',
            ),
          ),
        );
      },
    );
  });
}
