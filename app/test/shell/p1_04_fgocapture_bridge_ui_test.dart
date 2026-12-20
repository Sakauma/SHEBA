// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

final class _TestFakeCaptureRunner implements FgoCaptureRunnerPort {
  Future<int> Function(FgoCaptureLaunchSpec spec)? onRun;
  Future<void> Function(String taskId)? onCancel;

  final List<FgoCaptureLaunchSpec> runs = <FgoCaptureLaunchSpec>[];
  final List<String> cancels = <String>[];

  @override
  Future<int> run(FgoCaptureLaunchSpec spec) {
    runs.add(spec);
    return onRun!(spec);
  }

  @override
  Future<void> cancel(String taskId) async {
    cancels.add(taskId);
    if (onCancel != null) {
      await onCancel!(taskId);
    }
  }
}

String _syntheticExportJson({
  required int userId,
  required String masterName,
  required int stone,
  required int serverTimeSec,
  bool includeCnBiliHost = false,
}) {
  final body = <String, Object?>{
    'cache': <String, Object?>{
      'serverTime': serverTimeSec,
      'replaced': <String, Object?>{
        'userGame': <Object?>[
          <String, Object?>{
            'userId': userId,
            'name': masterName,
            'lv': 150,
            'qp': 123456,
            'stone': stone,
            'freeStone': stone,
            'chargeStone': 0,
            'mana': 500,
            'rarePri': 10,
            'actMax': 142,
          },
        ],
        'userItem': <Object?>[
          <String, Object?>{'itemId': 6501, 'num': 42},
        ],
      },
    },
  };
  if (includeCnBiliHost) {
    body['serverHost'] = 'le1-bili-fate.biligame.net';
  }
  return jsonEncode(body);
}

void main() {
  group('P1.04 Desktop FGOCapture Bridge UI & Coexistence', () {
    testWidgets(
      'supports manual import without exe, fails on exit-0 empty output, discards late files after cancel, confirms dual CN/JP separately, and fits 800x600 without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('sheba_p104_ui_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            try {
              tempDir.deleteSync(recursive: true);
            } catch (_) {}
          }
        });

        final fakeRunner = _TestFakeCaptureRunner();
        final deps = AppDependencies.forTest(
          captureRunner: fakeRunner,
          captureLocator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 10),
          ),
          captureTasksRootDir: p.join(tempDir.path, 'sync_tasks'),
        );
        addTearDown(deps.dispose);

        deps.workspaceController.selectRoute(ShellRoute.accounts);
        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // 1. Manual import button stays independently available when no exe is configured.
        expect(deps.workspaceController.captureExecutablePath, isNull);
        expect(find.byKey(const Key('import_export_file_button')), findsOneWidget);
        expect(find.byKey(const Key('open_capture_bridge_button')), findsOneWidget);

        // Open FGOCapture bridge dialog.
        await tester.tap(find.byKey(const Key('open_capture_bridge_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('fgocapture_bridge_dialog')), findsOneWidget);

        // Start button disabled until exe path + one-time env confirmation are set.
        expect(
          tester.widget<FilledButton>(find.byKey(const Key('capture_start_button'))).onPressed,
          isNull,
        );

        final fakeExePath = p.join(tempDir.path, 'FGOCapture.exe');
        await tester.enterText(
          find.byKey(const Key('capture_exe_path_field')),
          fakeExePath,
        );
        await tester.tap(find.byKey(const Key('capture_save_exe_button')));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.captureExecutablePath, equals(fakeExePath));

        // Still disabled before one-time env confirmation.
        expect(
          tester.widget<FilledButton>(find.byKey(const Key('capture_start_button'))).onPressed,
          isNull,
        );
        await tester.tap(find.byKey(const Key('capture_env_confirm_checkbox')));
        await tester.pumpAndSettle();
        expect(deps.workspaceController.captureEnvConfirmed, isTrue);

        // 2. Exit 0 with zero valid export files MUST fail visibly.
        fakeRunner.onRun = (spec) async => 0;
        await tester.tap(find.byKey(const Key('capture_start_button')));
        await tester.pumpAndSettle();

        expect(deps.workspaceController.captureSyncState, equals(CaptureSyncState.failed));
        expect(find.byKey(const Key('capture_error_view')), findsOneWidget);
        expect(
          deps.workspaceController.captureError?.causeCode,
          equals('fgocapture.exit_zero_no_exports'),
        );
        expect(deps.accountStore!.listProfiles(), isEmpty);

        // 3. Cancel mid-run + late export written after cancel MUST be discarded.
        final cancelRunStarted = Completer<void>();
        final cancelRunExit = Completer<int>();
        late String canceledOutDir;
        fakeRunner.onRun = (spec) async {
          canceledOutDir = spec.isolatedOutputDir;
          cancelRunStarted.complete();
          return cancelRunExit.future;
        };
        fakeRunner.onCancel = (taskId) async {
          final summaryDir = Directory(
            p.join(canceledOutDir, FgoCaptureUpstreamPin.exportSummarySubdir),
          )..createSync(recursive: true);
          File(p.join(summaryDir.path, 'late_toplogin.json')).writeAsStringSync(
            _syntheticExportJson(
              userId: 100001,
              masterName: 'LateMaster',
              stone: 999,
              serverTimeSec: 1777636800,
            ),
          );
          if (!cancelRunExit.isCompleted) {
            cancelRunExit.complete(0);
          }
        };

        await tester.tap(find.byKey(const Key('capture_start_button')));
        await tester.pump();
        await cancelRunStarted.future;
        await tester.pump();

        expect(
          deps.workspaceController.captureSyncState,
          equals(CaptureSyncState.waitingForExport),
        );

        await tester.tap(find.byKey(const Key('capture_cancel_button')));
        await tester.pumpAndSettle();

        expect(
          deps.workspaceController.captureSyncState,
          equals(CaptureSyncState.canceled),
        );
        expect(find.byKey(const Key('capture_candidates_list')), findsNothing);
        expect(deps.accountStore!.listProfiles(), isEmpty);

        // 4. Dual CN + JP exports in same task -> surfaced separately for per-account confirmation.
        String? dualCnFilePath;
        String? dualJpFilePath;
        fakeRunner.onRun = (spec) async {
          final summaryDir = Directory(
            p.join(spec.isolatedOutputDir, FgoCaptureUpstreamPin.exportSummarySubdir),
          )..createSync(recursive: true);

          // Excluded files that MUST be ignored.
          File(p.join(summaryDir.path, 'auth.json'))
              .writeAsStringSync('{"note":"excluded"}');
          File(p.join(summaryDir.path, 'README.txt'))
              .writeAsStringSync('readme');

          // Base64-encoded CN export.
          final cnJson = _syntheticExportJson(
            userId: 100001,
            masterName: '国服御主',
            stone: 120,
            serverTimeSec: 1777636800,
            includeCnBiliHost: true,
          );
          dualCnFilePath = p.join(summaryDir.path, '01_cn_toplogin.json');
          File(dualCnFilePath!).writeAsStringSync(
            base64Encode(utf8.encode(cnJson)),
          );

          // Plain-JSON JP export (same numeric userId 100001, different region!).
          final jpJson = _syntheticExportJson(
            userId: 100001,
            masterName: '日服御主',
            stone: 555,
            serverTimeSec: 1777636800,
          );
          dualJpFilePath = p.join(summaryDir.path, '02_jp_toplogin.json');
          File(dualJpFilePath!).writeAsStringSync(jpJson);
          return 0;
        };
        fakeRunner.onCancel = null;

        await tester.tap(find.byKey(const Key('capture_start_button')));
        await tester.pumpAndSettle();

        expect(
          deps.workspaceController.captureSyncState,
          equals(CaptureSyncState.validating),
        );
        expect(find.byKey(const Key('capture_candidates_list')), findsOneWidget);
        expect(find.byKey(const Key('capture_candidate_0')), findsOneWidget);
        expect(find.byKey(const Key('capture_candidate_1')), findsOneWidget);
        expect(deps.workspaceController.captureCandidates, hasLength(2));

        // Compact 800x600 viewport check while dual candidates are visible.
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Commit candidate 0 (CN) first -> candidate 1 (JP) stays uncommitted!
        final commitBtn0 = find.byKey(const Key('capture_commit_candidate_0'));
        await tester.ensureVisible(commitBtn0);
        await tester.tap(commitBtn0);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('capture_candidate_committed_0')),
          findsOneWidget,
        );
        expect(
          deps.workspaceController.captureSyncState,
          equals(CaptureSyncState.validating),
        );
        expect(deps.accountStore!.listProfiles(), hasLength(1));

        // Explicitly select JP on candidate 1 and commit.
        final cand1 = find.byKey(const Key('capture_candidate_1'));
        final jpToggle = find.descendant(
          of: cand1,
          matching: find.text('日服'),
        );
        await tester.ensureVisible(jpToggle);
        await tester.tap(jpToggle);
        await tester.pumpAndSettle();

        final commitBtn1 = find.byKey(const Key('capture_commit_candidate_1'));
        await tester.ensureVisible(commitBtn1);
        await tester.tap(commitBtn1);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('capture_candidate_committed_1')),
          findsOneWidget,
        );
        expect(
          deps.workspaceController.captureSyncState,
          equals(CaptureSyncState.committed),
        );

        // Both CN and JP exist independently with sourceKind=fgocaptureBridge.
        final profiles = deps.accountStore!.listProfiles();
        expect(profiles, hasLength(2));
        final cnProfile = profiles.firstWhere((p) => p.region == Region.cn);
        final jpProfile = profiles.firstWhere((p) => p.region == Region.jp);
        expect(cnProfile.accountKey, isNot(equals(jpProfile.accountKey)));

        final cnSnap = deps.accountStore!.getSnapshot(
          accountKey: cnProfile.accountKey,
          snapshotId: cnProfile.activeSnapshotId!,
        )!;
        final jpSnap = deps.accountStore!.getSnapshot(
          accountKey: jpProfile.accountKey,
          snapshotId: jpProfile.activeSnapshotId!,
        )!;
        expect(cnSnap.sourceKind, equals(SnapshotSourceKind.fgocaptureBridge));
        expect(jpSnap.sourceKind, equals(SnapshotSourceKind.fgocaptureBridge));
        expect(cnSnap.totalStone, equals(const DataPresence<int>.present(120)));
        expect(jpSnap.totalStone, equals(const DataPresence<int>.present(555)));

        // Original capture files on disk remain untouched (never deleted by SHEBA).
        expect(File(dualCnFilePath!).existsSync(), isTrue);
        expect(File(dualJpFilePath!).existsSync(), isTrue);
      },
    );
  });
}
