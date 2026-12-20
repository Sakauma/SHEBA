// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  testWidgets(
    'P6.04 desktop export-only BB script flow: blocks BBChannel dir, atomically exports to user temp path with re-read badge, displays 4-track compatibility truthfully, isolates CN/JP, fits 800x600',
    (WidgetTester tester) async {
      final Directory tmpDir =
          Directory.systemTemp.createTempSync('sheba_p604_ui_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final AppDependencies deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '国服导出测试',
      )!;
      final jp = deps.workspaceController.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '20002',
        alias: '日服导出测试',
      )!;
      deps.workspaceController.selectAccount(cn.accountKey);

      const String sampleScript =
          '{"master_equip":7,"assistIdx":2,"round1_turns":1,"round1_turn0_np":[1],"vendorExt":{"keep":true}}';

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Open 战斗 -> BB 脚本无损编辑 and load sample script.
      await tester.tap(find.byKey(const Key('nav_battle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('battle_tab_script_editor')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('script_import_input')),
        sampleScript,
      );
      await tester.tap(find.byKey(const Key('script_import_btn')));
      await tester.pumpAndSettle();

      // Forbidden BBChannel directory rejected cleanly.
      final String badPath =
          '${tmpDir.path}${Platform.pathSeparator}BBChannel${Platform.pathSeparator}out.json';
      await tester.enterText(
        find.byKey(const Key('script_export_path_input')),
        badPath,
      );
      await tester.tap(find.byKey(const Key('script_export_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('script_import_error')), findsOneWidget);
      expect(File(badPath).existsSync(), isFalse);

      // Valid user path succeeds with atomic export + 100% re-read audit.
      final String goodPath =
          '${tmpDir.path}${Platform.pathSeparator}my_script.json';
      await tester.enterText(
        find.byKey(const Key('script_export_path_input')),
        goodPath,
      );
      await tester.tap(find.byKey(const Key('script_export_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('script_import_error')), findsNothing);
      expect(find.byKey(const Key('script_export_result_badge')), findsOneWidget);
      expect(find.textContaining('重读复核：100% 通过'), findsOneWidget);
      expect(File(goodPath).readAsStringSync(), equals(sampleScript));

      // 4-track compatibility: automated tracks passed, user-external tracks STILL unverified!
      expect(find.byKey(const Key('script_compat_panel')), findsOneWidget);
      expect(
        find.text('自动轨 — 合成解析: 已通过 · 2x 无损往返: 已通过'),
        findsOneWidget,
      );
      expect(
        find.text('用户外部轨 — 外部导入确认: 未核验 · 真实运行反馈: 未核验'),
        findsOneWidget,
      );

      // 800x600 compact viewport zero overflow.
      await tester.binding.setSurfaceSize(const Size(800, 600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to JP account -> strictly isolated (zero CN script/export state).
      deps.workspaceController.selectAccount(jp.accountKey);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('script_doc_panel')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
