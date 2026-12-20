// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  testWidgets(
    'P6.03 desktop lossless BB script editor: loads advanced script with unknown fields, rejects duplicate keys, patch-edits strategy preserving unknown fields, passes 2x round-trip, isolates CN/JP, fits 800x600',
    (WidgetTester tester) async {
      final AppDependencies deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '国服脚本测试',
      )!;
      final jp = deps.workspaceController.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '20002',
        alias: '日服脚本测试',
      )!;
      deps.workspaceController.selectAccount(cn.accountKey);

      const String advancedJson =
          '{"master_equip":7,"assistIdx":2,"round1_turns":2,"round2_turns":1,"round3_turns":1,'
          '"vendorCustomExt":{"keep":true},"explicitNull":null,'
          '"round1_turn0_strategy":{"card1":{"type":0,"cards":[1],"criticalStar":0,"more_or_less":true},'
          '"card2":{"type":1,"cards":["2A"],"criticalStar":0,"more_or_less":true},'
          '"card3":{"type":1,"cards":["3B"],"criticalStar":0,"more_or_less":true},'
          '"breakpoint":[false,true],"colorFirst":false,"specialKeys":[2],"unknownHint":"preserve"}}';

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      // Navigate to 战斗 -> BB 脚本无损编辑.
      await tester.tap(find.byKey(const Key('nav_battle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('battle_tab_script_editor')));
      await tester.pumpAndSettle();

      // Duplicate JSON key is rejected cleanly.
      await tester.enterText(
        find.byKey(const Key('script_import_input')),
        '{"master_equip":7,"master_equip":8}',
      );
      await tester.tap(find.byKey(const Key('script_import_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('script_import_error')), findsOneWidget);

      // Load valid advanced BB JSON with unknown fields.
      await tester.enterText(
        find.byKey(const Key('script_import_input')),
        advancedJson,
      );
      await tester.tap(find.byKey(const Key('script_import_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('script_import_error')), findsNothing);
      expect(find.text('状态：原样未改（字节恒等）'), findsOneWidget);
      expect(find.textContaining('vendorCustomExt'), findsOneWidget);
      expect(find.textContaining('unknownHint'), findsOneWidget);

      // Patch-edit colorFirst -> true while preserving unknown fields & breakpoint!
      await tester.tap(find.byKey(const Key('script_toggle_color_first')));
      await tester.pumpAndSettle();
      expect(find.text('状态：已补丁修改'), findsOneWidget);
      expect(find.textContaining('colorFirst=true'), findsOneWidget);
      expect(find.textContaining('breakpoint=[false, true]'), findsOneWidget);
      expect(find.textContaining('vendorCustomExt'), findsOneWidget);
      expect(find.textContaining('unknownHint'), findsOneWidget);

      // Run 2x lossless round-trip verification.
      await tester.tap(find.byKey(const Key('script_verify_rt_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('2x 无损往返校验通过'), findsOneWidget);

      // 800x600 compact viewport zero overflow.
      await tester.binding.setSurfaceSize(const Size(800, 600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to JP account -> strictly isolated (zero CN script loaded).
      deps.workspaceController.selectAccount(jp.accountKey);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('script_doc_panel')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
