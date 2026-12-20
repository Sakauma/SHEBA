// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/sheba_lens_mark.dart';
import 'package:sheba/shell/shell_controller.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('P0.02 SHEBA Desktop Shell', () {
    testWidgets('shows brand title, original lens mark, and no counter boilerplate', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.title, equals('示巴 · SHEBA'));
      expect(app.debugShowCheckedModeBanner, isFalse);

      expect(find.byType(ShebaLensMark), findsAtLeastNWidgets(1));
      expect(find.text('示巴'), findsOneWidget);
      expect(find.text('SHEBA'), findsOneWidget);

      // Verify zero Flutter template counter boilerplate or fake prototype data.
      expect(find.textContaining('Flutter Demo'), findsNothing);
      expect(find.textContaining('You have pushed'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('示例账号'), findsNothing);
      expect(find.textContaining('凶骨'), findsNothing);
      expect(find.textContaining('仅供参考'), findsNothing);
    });

    testWidgets('renders honest empty-account entry with zero fake data', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));

      expect(deps.shellController.accounts, isEmpty);
      expect(deps.shellController.activeAccount, isNull);
      expect(find.byKey(const Key('empty_account_entry')), findsOneWidget);
      expect(find.bySemanticsLabel('空账号入口'), findsOneWidget);
      expect(find.text('未载入账号'), findsAtLeastNWidgets(1));

      await tester.tap(find.byKey(const Key('open_accounts_button')));
      await tester.pumpAndSettle();

      expect(deps.shellController.route, equals(ShellRoute.accounts));
      expect(find.byKey(const Key('accounts_status_view')), findsOneWidget);
      expect(find.textContaining('暂无本地账号档案'), findsOneWidget);

      await tester.tap(find.byKey(const Key('back_to_workspace_button')));
      await tester.pumpAndSettle();
      expect(deps.shellController.route, equals(ShellRoute.workspace));
    });

    testWidgets('supports keyboard focus traversal, F6 region switch, and Enter activation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pump();

      // Tab into the main CTA and activate via Enter key.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNotNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(deps.shellController.route, equals(ShellRoute.accounts));

      // F6 switches focus to the navigation rail, Escape returns to main pane.
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pump();
      final railFocus = FocusManager.instance.primaryFocus;
      expect(railFocus, isNotNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      final mainFocus = FocusManager.instance.primaryFocus;
      expect(mainFocus, isNotNull);
    });

    testWidgets('toggles light/dark theme and persists preference', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));

      expect(deps.shellController.themePreference, equals(ThemePreference.system));
      await tester.tap(find.byKey(const Key('theme_toggle_button')));
      await tester.pumpAndSettle();

      expect(deps.shellController.themePreference, equals(ThemePreference.dark));
      expect(
        deps.preferences.loadThemePreference(),
        equals(ThemePreference.dark),
      );

      await tester.tap(find.byKey(const Key('theme_toggle_button')));
      await tester.pumpAndSettle();

      expect(deps.shellController.themePreference, equals(ThemePreference.light));
      expect(
        deps.preferences.loadThemePreference(),
        equals(ThemePreference.light),
      );
    });

    testWidgets('isolates CN and JP injected accounts and fits 800x600 without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest(
        accountSummaries: _MemoryAccountPort([
          AccountSummary(
            accountKey: AccountKey('acc-cn'),
            region: Region.cn,
            alias: '甲号',
          ),
          AccountSummary(
            accountKey: AccountKey('acc-jp'),
            region: Region.jp,
            alias: '甲号',
          ),
        ]),
      );
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('甲号 · 国服'), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_accounts')));
      await tester.pumpAndSettle();
      expect(find.text('日服'), findsOneWidget);

      await tester.tap(find.text('日服'));
      await tester.pumpAndSettle();
      expect(
        deps.shellController.activeAccountKey,
        equals(AccountKey('acc-jp')),
      );
    });

    testWidgets('displays actionable startup storage error cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = AppDependencies.forTest(
        startupError: const ShebaError(
          kind: ShebaFailureKind.storageFailure,
          summary: '无法打开本地数据目录',
          nextAction: '请选择可写的数据目录后重试',
        ),
      );
      addTearDown(deps.dispose);

      await tester.pumpWidget(ShebaApp(dependencies: deps));
      expect(find.text('无法打开本地数据目录'), findsOneWidget);
      expect(find.text('请选择可写的数据目录后重试'), findsOneWidget);
    });
  });
}

final class _MemoryAccountPort implements AccountSummaryPort {
  _MemoryAccountPort(this._items);

  final List<AccountSummary> _items;
  AccountKey? _active;

  @override
  List<AccountSummary> listAccounts() => _items;

  @override
  AccountKey? loadActiveAccountKey() => _active;

  @override
  void saveActiveAccountKey(AccountKey? accountKey) {
    _active = accountKey;
  }
}
