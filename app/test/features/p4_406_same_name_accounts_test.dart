// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_controller.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

int _epoch(int y, int m, int d) =>
    DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 1000;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _flush(WidgetTester tester, {int ticks = 12}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

String _writeRaw(String dir, String name, String userId, int apples) {
  final path = '$dir/$name';
  File(path).writeAsStringSync(
    jsonEncode(<String, Object?>{
      'cache': <String, Object?>{
        'serverTime': _epoch(2026, 12, 5),
        'replaced': <String, Object?>{
          'userGame': <Object?>[
            <String, Object?>{
              'userId': userId,
              'name': 'FIXTURE',
              'lv': '70',
              'qp': '1000',
              'actMax': '40',
            },
          ],
          'userItem': <Object?>[
            for (final e in <String, int>{
              '6501': 0,
              '6502': 0,
              '100': apples,
              '101': 0,
              '102': 0,
              '104': 0,
            }.entries)
              <String, Object?>{'itemId': e.key, 'num': '${e.value}'},
          ],
          'userSvt': <Object?>[],
          'userSvtCollection': <Object?>[],
        },
        'updated': <String, Object?>{},
        'deleted': <String, Object?>{},
      },
    }),
  );
  return path;
}

Future<void> _importViaPage(
  WidgetTester tester,
  String path, {
  bool jp = false,
}) async {
  await _tap(tester, find.byKey(const Key('import_export_file_button')));
  await _enter(tester, 'import_file_path_field', path);
  await _tap(tester, find.byKey(const Key('import_parse_button')));
  expect(find.byKey(const Key('import_preview_card')), findsOneWidget);
  if (jp) {
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const Key('import_export_dialog')),
        matching: find.text('日服'),
      ),
    );
  }
  await _tap(tester, find.byKey(const Key('import_commit_button')));
  await _flush(tester);
}

Future<void> _registerAccount(
  WidgetTester tester, {
  required bool jp,
  required String uid,
  required String alias,
}) async {
  await _tap(tester, find.byKey(const Key('create_account_button')));
  expect(find.byKey(const Key('register_account_dialog')), findsOneWidget);
  if (jp) {
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const Key('register_account_dialog')),
        matching: find.text('日服'),
      ),
    );
  }
  await _enter(tester, 'register_account_uid_field', uid);
  await _enter(tester, 'register_account_alias_field', alias);
  await _tap(tester, find.byKey(const Key('register_account_submit_button')));
  await _flush(tester);
}

Future<void> _createSavedDraftWithBudget(
  WidgetTester tester,
  WorkspaceController ctrl, {
  required int increments,
}) async {
  await _tap(tester, find.byKey(const Key('nav_workspace')));
  if (find.byKey(const Key('create_plan_draft_button')).evaluate().isNotEmpty) {
    await _tap(tester, find.byKey(const Key('create_plan_draft_button')));
  }
  expect(ctrl.activeTab?.planDraft, isNotNull);
  for (var i = 0; i < increments; i++) {
    await _tap(tester, find.byKey(const Key('budget_increment_button')));
    await _flush(tester, ticks: 3);
  }
  expect(ctrl.activeTab!.planDraft!.budgetUnits, increments);
  await _tap(tester, find.byKey(const Key('save_draft_button')));
  await _flush(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'P4.406 same-alias CN/JP accounts register and switch through page tiles, keep distinct drafts/budgets and survive cold reopen',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('sheba_p4406_same_name_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final dbPath = '${dir.path}/userdata/sheba.db';
      var deps = AppDependencies.createPortable(databasePath: dbPath);
      var depsClosed = false;
      addTearDown(() {
        if (!depsClosed) {
          depsClosed = true;
          deps.dispose();
        }
      });
      var ctrl = deps.workspaceController;
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('open_accounts_button')));

      await _registerAccount(
        tester,
        jp: false,
        uid: '40001',
        alias: '同名主号',
      );
      await _registerAccount(
        tester,
        jp: true,
        uid: '40002',
        alias: '同名主号',
      );
      expect(ctrl.accounts, hasLength(2));
      final cnKey = ctrl.accounts
          .firstWhere((a) => a.region == Region.cn)
          .accountKey;
      final jpKey = ctrl.accounts
          .firstWhere((a) => a.region == Region.jp)
          .accountKey;
      expect(cnKey, isNot(jpKey));
      for (final key in <AccountKey>[cnKey, jpKey]) {
        expect(
          find.descendant(
            of: find.byKey(Key('account_tile_${key.value}')),
            matching: find.text('同名主号'),
          ),
          findsOneWidget,
        );
      }

      final rawCn = _writeRaw(dir.path, 'raw-cn.json', '40001', 1);
      final rawJp = _writeRaw(dir.path, 'raw-jp.json', '40002', 2);
      // CN: select tile, import 1 apple snapshot, draft budget 1, save.
      await _tap(tester, find.byKey(Key('account_tile_${cnKey.value}')));
      await _importViaPage(tester, rawCn);
      expect(ctrl.activeAccountKey, cnKey);
      expect(
        ctrl.activeAccountSnapshot!.inventory
            .firstWhere((e) => e.itemId.value == '100')
            .quantity
            .valueOrNull,
        1,
      );
      await _createSavedDraftWithBudget(tester, ctrl, increments: 1);

      // JP: select tile, import 2 apple snapshot, draft budget 2, save.
      await _tap(tester, find.byKey(const Key('nav_accounts')));
      await _tap(tester, find.byKey(Key('account_tile_${jpKey.value}')));
      await _importViaPage(tester, rawJp, jp: true);
      expect(ctrl.activeAccountKey, jpKey);
      expect(
        ctrl.activeAccountSnapshot!.inventory
            .firstWhere((e) => e.itemId.value == '100')
            .quantity
            .valueOrNull,
        2,
      );
      await _createSavedDraftWithBudget(tester, ctrl, increments: 2);
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);

      // Destroy and cold reopen same root.
      await tester.pumpWidget(const SizedBox.shrink());
      deps.dispose();
      depsClosed = true;
      deps = AppDependencies.createPortable(databasePath: dbPath);
      depsClosed = false;
      ctrl = deps.workspaceController;
      ctrl.setEvaluationClock(() => DateTime.utc(2026, 12, 5));
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();
      await _flush(tester);
      expect(ctrl.accounts, hasLength(2));
      await _tap(tester, find.byKey(const Key('nav_accounts')));
      for (final key in <AccountKey>[cnKey, jpKey]) {
        expect(
          find.descendant(
            of: find.byKey(Key('account_tile_${key.value}')),
            matching: find.text('同名主号'),
          ),
          findsOneWidget,
        );
      }
      await _tap(tester, find.byKey(Key('account_tile_${cnKey.value}')));
      await _tap(tester, find.byKey(const Key('nav_workspace')));
      await _flush(tester);
      expect(ctrl.activeAccountKey, cnKey);
      expect(
        ctrl.activeAccountSnapshot!.inventory
            .firstWhere((e) => e.itemId.value == '100')
            .quantity
            .valueOrNull,
        1,
      );
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 1);

      await _tap(tester, find.byKey(const Key('nav_accounts')));
      await _tap(tester, find.byKey(Key('account_tile_${jpKey.value}')));
      await _tap(tester, find.byKey(const Key('nav_workspace')));
      await _flush(tester);
      expect(ctrl.activeAccountKey, jpKey);
      expect(
        ctrl.activeAccountSnapshot!.inventory
            .firstWhere((e) => e.itemId.value == '100')
            .quantity
            .valueOrNull,
        2,
      );
      expect(ctrl.activeTab!.planDraft!.budgetUnits, 2);
      // ignore: avoid_print
      print('P4.406 same-name CN=${cnKey.value} budget=1 snapshot=${ctrl.activeAccountSnapshot!.snapshotId} / JP=${jpKey.value} budget=2 restored');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
