// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_script/sheba_script.dart';
import 'package:test/test.dart';

void main() {
  const String sampleJson =
      '{"master_equip":7,"assistIdx":2,"round1_turns":1,"round1_turn0_np":[1],'
      '"vendorExt":{"keep":true}}';

  test(
    'atomic export writes .tmp, re-reads & audits 100%, renames cleanly; cancel/failure leaves existing file byte-identical and cleans .tmp',
    () {
      final Directory tmpDir = Directory.systemTemp.createTempSync('sheba_p604_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final String targetPath =
          '${tmpDir.path}${Platform.pathSeparator}user_export.json';
      final File targetFile = File(targetPath);
      const String preExisting = '{"original":"must-not-change"}';
      targetFile.writeAsStringSync(preExisting);

      final BbScriptDocument doc = BbScriptDocument.parseString(sampleJson);

      // 1. Canceled export leaves existing file byte-identical & cleans .tmp.
      int cancelChecks = 0;
      expect(
        () => BbScriptExporter.exportAtomic(
          document: doc,
          targetPath: targetPath,
          isCanceled: () => ++cancelChecks >= 2,
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.export_canceled',
          ),
        ),
      );
      expect(targetFile.readAsStringSync(), equals(preExisting));
      expect(
        tmpDir.listSync().where((e) => e.path.endsWith('.tmp')),
        isEmpty,
      );

      // 2. Simulated failure before rename leaves existing file byte-identical & cleans .tmp.
      expect(
        () => BbScriptExporter.exportAtomic(
          document: doc,
          targetPath: targetPath,
          beforeAtomicRenameForTest: (_) =>
              throw const FileSystemException('simulated_disk_full'),
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.export_io_failure',
          ),
        ),
      );
      expect(targetFile.readAsStringSync(), equals(preExisting));
      expect(
        tmpDir.listSync().where((e) => e.path.endsWith('.tmp')),
        isEmpty,
      );

      // 3. Blocking audit issue prevents lossy export.
      expect(
        () => BbScriptExporter.exportAtomic(
          document: doc,
          targetPath: targetPath,
          preExportAudit: const <ExportAuditEntry>[
            ExportAuditEntry(
              actionId: 'a1',
              targetPaths: <String>['round1_turn0_skill'],
              expected: 'mapped',
              actual: null,
              issueCode: 'unmapped_servant',
              blocking: true,
              summary: '缺失从者映射',
            ),
          ],
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.lossy_export_blocked',
          ),
        ),
      );
      expect(targetFile.readAsStringSync(), equals(preExisting));

      // 4. BBChannel program/config directory is strictly forbidden.
      expect(
        () => BbScriptExporter.exportAtomic(
          document: doc,
          targetPath: '${tmpDir.path}${Platform.pathSeparator}BBChannel${Platform.pathSeparator}script.json',
        ),
        throwsA(
          isA<ShebaError>().having(
            (ShebaError e) => e.causeCode,
            'causeCode',
            'script.bb_directory_forbidden',
          ),
        ),
      );

      // 5. Clean atomic export succeeds, re-reads 100%, and leaves zero .tmp files.
      final BbExportResult res = BbScriptExporter.exportAtomic(
        document: doc,
        targetPath: targetPath,
      );
      expect(res.rereadVerified, isTrue);
      expect(res.roundTripReport.passed, isTrue);
      expect(targetFile.readAsStringSync(), equals(sampleJson));
      expect(
        tmpDir.listSync().where((e) => e.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );

  test(
    '4-track compatibility ledger separates automated checks from user-external confirmation',
    () {
      final BbCompatibilityLedger ledger = BbCompatibilityLedger();

      // Automated check sets ONLY syntheticParse & losslessRoundTrip.
      final BbCompatibilityRecord autoRec = ledger.recordAutomatedCheck(
        region: Region.cn,
        bbVersion: '3.87',
        syntheticParsePassed: true,
        losslessRoundTripPassed: true,
      );
      expect(autoRec.isAutomatedVerified, isTrue);
      expect(autoRec.userImportConfirmation, equals(BbCompatTrackStatus.unverified));
      expect(autoRec.realRunFeedback, equals(BbCompatTrackStatus.unverified));
      expect(autoRec.isUserExternallyCertified, isFalse);

      // Explicit user confirmation updates user tracks without touching JP.
      final BbCompatibilityRecord userRec =
          ledger.recordUserExternalConfirmation(
        region: Region.cn,
        bbVersion: '3.87',
        importConfirmed: true,
        realRunConfirmed: false,
        note: '用户已在本机导入核验',
      );
      expect(userRec.userImportConfirmation, equals(BbCompatTrackStatus.passed));
      expect(userRec.realRunFeedback, equals(BbCompatTrackStatus.unverified));
      expect(userRec.isUserExternallyCertified, isFalse);

      // JP remains completely isolated & unverified.
      final BbCompatibilityRecord jpRec = ledger.getOrDefault(Region.jp, '3.87');
      expect(jpRec.syntheticParse, equals(BbCompatTrackStatus.unverified));
      expect(jpRec.userImportConfirmation, equals(BbCompatTrackStatus.unverified));

      // JSON roundtrip preserves all 4 tracks truthfully.
      final BbCompatibilityLedger restored =
          BbCompatibilityLedger.fromJson(ledger.toJson());
      expect(
        restored.getOrDefault(Region.cn, '3.87').userImportConfirmation,
        equals(BbCompatTrackStatus.passed),
      );
      expect(
        restored.getOrDefault(Region.cn, '3.87').realRunFeedback,
        equals(BbCompatTrackStatus.unverified),
      );
    },
  );
}
