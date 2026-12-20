// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('fgocapture contract', () {
    test('pins exact fgocapture commit and sensitive exclusions', () {
      expect(FgoCaptureUpstreamPin.sourceId, 'capture');
      expect(FgoCaptureUpstreamPin.repo, 'Ankler-wood/fgocapture');
      expect(
        FgoCaptureUpstreamPin.commit,
        'a95bdce8bebcde3c59d64a0e091eee70edf0f123',
      );
      expect(FgoCaptureUpstreamPin.license, 'MIT');
      expect(FgoCaptureUpstreamPin.anchor, 'README.md');
      expect(
        FgoCaptureUpstreamPin.excludedSensitiveFilenames,
        containsAll(<String>['auth.json', 'auth_full.json', 'errors.log']),
      );
    });

    test('builds fixed argv and rejects reparse points or auth.json', () {
      final spec = FgoCaptureLaunchSpec(
        taskId: 'task-001',
        executablePath: r'D:\tools\fgocapture\FGOCapture.exe',
        isolatedOutputDir: r'D:\tmp\task-001',
        durationSeconds: 120,
      );
      expect(
        spec.toArgv(),
        <String>['--out', r'D:\tmp\task-001', '--duration', '120', '--auto-stop'],
      );

      final nowUtc = DateTime.now().toUtc();
      expect(
        () => LocatedExportFile(
          taskId: 'task-001',
          fileName: 'auth.json',
          filePath: r'D:\tmp\task-001\auth.json',
          byteLength: 128,
          modifiedAtUtc: nowUtc,
          isReparsePoint: false,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'fgocapture.excluded_file_rejected',
          ),
        ),
      );

      expect(
        () => LocatedExportFile(
          taskId: 'task-001',
          fileName: 'README.txt',
          filePath: r'D:\tmp\task-001\README.txt',
          byteLength: 64,
          modifiedAtUtc: nowUtc,
          isReparsePoint: false,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'fgocapture.excluded_file_rejected',
          ),
        ),
      );

      expect(
        () => LocatedExportFile(
          taskId: 'task-001',
          fileName: 'jp_export.json',
          filePath: r'D:\tmp\task-001\jp_export.json',
          byteLength: 1024,
          modifiedAtUtc: nowUtc,
          isReparsePoint: true,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'fgocapture.reparse_point_rejected',
          ),
        ),
      );
    });
  });
}
