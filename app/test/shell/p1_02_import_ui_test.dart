// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('P1.02 Desktop Export File Import & Validation Preview', () {
    testWidgets(
      'previews valid synthetic Base64 export with warnings and commits cleanly into SQLite on confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        final fixturePath = p.normalize(
          p.join(
            Directory.current.path,
            '..',
            'tests',
            'fixtures',
            'account',
            'synthetic_cn_snapshot_b64.txt',
          ),
        );

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_accounts_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('import_export_file_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('import_export_dialog')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('import_file_path_field')),
          fixturePath,
        );
        await tester.tap(find.byKey(const Key('import_parse_button')));
        await tester.pumpAndSettle();

        // Preview displays parsed stats & missing-bond warning with ZERO DB writes yet.
        expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
        expect(find.byKey(const Key('import_warnings_list')), findsOneWidget);
        expect(find.textContaining('账号 ID 100001'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('import_preview_card')),
            matching: find.textContaining('Base64 JSON'),
          ),
          findsOneWidget,
        );
        expect(deps.workspaceController.accounts, isEmpty);

        // Confirm commit -> registers account + writes immutable snapshot.
        await tester.tap(find.byKey(const Key('import_commit_button')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(deps.workspaceController.accounts, hasLength(1));
        final activeKey = deps.workspaceController.activeAccountKey!;
        final profile = deps.accountStore!.getAccount(activeKey)!;
        expect(profile.gameUserId, equals(DecimalId('100001')));
        expect(profile.activeSnapshotId, isNotNull);
        final snap = deps.accountStore!.getSnapshot(
          accountKey: activeKey,
          snapshotId: profile.activeSnapshotId!,
        )!;
        expect(snap.totalStone, equals(const DataPresence<int>.present(120)));
        expect(snap.ownedCards, hasLength(4));
      },
    );

    testWidgets(
      'rejects credentials file and Chaldea personal backup with actionable errors and zero DB writes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir =
            Directory.systemTemp.createTempSync('sheba_p102_ui_reject_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final credFile = File(p.join(tempDir.path, 'cred_sample.json'))
          ..writeAsStringSync(
            jsonEncode(<String, Object?>{'authkey': 'tok1', 'uid': '100001'}),
          );
        final chaldeaFile = File(p.join(tempDir.path, 'chaldea_personal.json'))
          ..writeAsStringSync(
            jsonEncode(<String, Object?>{
              'version': 4,
              'curUserKey': 0,
              'users': const <Object?>[],
            }),
          );

        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_accounts_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('import_export_file_button')));
        await tester.pumpAndSettle();

        // 1. Credentials payload rejected cleanly.
        await tester.enterText(
          find.byKey(const Key('import_file_path_field')),
          credFile.path,
        );
        await tester.tap(find.byKey(const Key('import_parse_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('import_error_view')), findsOneWidget);
        expect(find.byKey(const Key('import_preview_card')), findsNothing);
        expect(
          deps.workspaceController.importError?.causeCode,
          equals('import.credentials_rejected'),
        );
        expect(deps.workspaceController.accounts, isEmpty);

        // 2. Chaldea personal backup rejected cleanly.
        await tester.enterText(
          find.byKey(const Key('import_file_path_field')),
          chaldeaFile.path,
        );
        await tester.tap(find.byKey(const Key('import_parse_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('import_error_view')), findsOneWidget);
        expect(
          deps.workspaceController.importError?.causeCode,
          equals('import.chaldea_backup_rejected'),
        );
        expect(deps.workspaceController.accounts, isEmpty);

        // 3. Unsupported NA region (`globalUser`) surfaces visible validation error
        // inside dialog and keeps commit button disabled with zero DB writes.
        final naFile = File(p.join(tempDir.path, 'na_sample.json'))
          ..writeAsStringSync(
            jsonEncode(<String, Object?>{
              'cache': <String, Object?>{
                'replaced': <String, Object?>{
                  'globalUser': <Object?>[
                    <String, Object?>{'id': 1},
                  ],
                  'userGame': <Object?>[
                    <String, Object?>{'userId': '400001', 'stone': 30},
                  ],
                  'userItem': const <Object?>[],
                  'userSvt': const <Object?>[],
                  'userSvtCollection': const <Object?>[],
                },
              },
            }),
          );
        await tester.enterText(
          find.byKey(const Key('import_file_path_field')),
          naFile.path,
        );
        await tester.tap(find.byKey(const Key('import_parse_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('import_validation_errors_list')),
          findsOneWidget,
        );
        expect(find.textContaining('NA'), findsOneWidget);
        final commitBtn = tester.widget<FilledButton>(
          find.byKey(const Key('import_commit_button')),
        );
        expect(commitBtn.onPressed, isNull);
        expect(deps.workspaceController.accounts, isEmpty);
      },
    );
  });
}
