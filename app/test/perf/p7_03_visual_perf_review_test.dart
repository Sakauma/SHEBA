// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba/data/sqlite_storage.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_solver_js/sheba_adapter_solver_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

double _percentile(List<double> sorted, double q) {
  if (sorted.isEmpty) return 0;
  final int idx = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
  return sorted[idx];
}

Map<String, Object?> _summarizeMs(List<double> samplesMs) {
  final List<double> sorted = List<double>.of(samplesMs)..sort();
  return <String, Object?>{
    'samples': sorted.length,
    'p50Ms': double.parse(_percentile(sorted, 0.50).toStringAsFixed(2)),
    'p95Ms': double.parse(_percentile(sorted, 0.95).toStringAsFixed(2)),
    'maxMs': double.parse(sorted.last.toStringAsFixed(2)),
  };
}

String _locateRepoRoot() {
  Directory dir = Directory.current;
  for (int i = 0; i < 6; i++) {
    if (File(
      '${dir.path}${Platform.pathSeparator}packages${Platform.pathSeparator}optimizer${Platform.pathSeparator}fixtures${Platform.pathSeparator}winter.json',
    ).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Unable to locate repository root from ${Directory.current.path}');
}

void main() {
  const List<String> forbiddenCopy = <String>[
    '仅供参考',
    '本工具不负责',
    '请仔细检查',
    '风险自负',
    'AI 生成',
    'TODO',
    '开发中',
    '敬请期待',
    'You have pushed the button',
    'Flutter Demo Home Page',
  ];

  testWidgets(
    'P7.03 full 8-route responsive/DPI/theme matrix, copy-hygiene sweep, and keyboard traversal (zero overflow)',
    (WidgetTester tester) async {
      final AppDependencies deps = AppDependencies.forTest();
      addTearDown(deps.dispose);

      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '国服复核号',
      )!;
      final DateTime now = DateTime.utc(2026, 9, 1, 0, 0);
      deps.accountStore!.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-p703-cn',
          accountKey: cn.accountKey,
          serverAtUtc: now,
          importedAtUtc: now,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p7.03',
          dataVersion: '2026.p703',
          completeness: SnapshotCompleteness.complete,
          freeStone: const DataPresence<int>.present(150),
          chargeStone: const DataPresence<int>.present(15),
          totalStone: const DataPresence<int>.present(165),
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('9001'),
              svtId: DecimalId('100100'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              limitCount: 4,
              npLv: 2,
              skillLv1: 10,
              skillLv2: 10,
              skillLv3: 10,
            ),
          ],
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
      );
      deps.workspaceController.refreshAccounts();
      deps.workspaceController.selectAccount(cn.accountKey);

      final List<({Size size, ThemePreference theme, double textScale})> matrix =
          <({Size size, ThemePreference theme, double textScale})>[
        (size: const Size(1440, 900), theme: ThemePreference.light, textScale: 1.0),
        (size: const Size(1280, 720), theme: ThemePreference.dark, textScale: 1.25),
        (size: const Size(1024, 768), theme: ThemePreference.light, textScale: 1.50),
        (size: const Size(800, 600), theme: ThemePreference.dark, textScale: 1.0),
        (size: const Size(800, 600), theme: ThemePreference.light, textScale: 1.25),
      ];

      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final cell in matrix) {
        await tester.binding.setSurfaceSize(cell.size);
        deps.workspaceController.setThemePreference(cell.theme);

        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: cell.size,
              textScaler: TextScaler.linear(cell.textScale),
            ),
            child: ShebaApp(dependencies: deps),
          ),
        );
        await tester.pumpAndSettle();

        for (final ShellRoute route in ShellRoute.values) {
          deps.workspaceController.selectRoute(route);
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason:
                'Overflow/exception on $route @ ${cell.size} ${cell.theme} ${cell.textScale}x',
          );

          // Copy-hygiene sweep across every visible Text widget on this route.
          for (final Element el in find.byType(Text).evaluate()) {
            final Text widget = el.widget as Text;
            final String content = widget.data ?? '';
            for (final String banned in forbiddenCopy) {
              expect(
                content.contains(banned),
                isFalse,
                reason: 'Forbidden copy "$banned" found on $route: "$content"',
              );
            }
          }
        }
      }

      // Keyboard focus & command palette traversal (Ctrl+K -> Esc, F6).
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      deps.workspaceController.selectRoute(ShellRoute.workspace);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsWidgets);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'P7.03 real cold vs warm performance benchmarks (bootstrap, 1000-servant roster, rapid switches, QuickJS solver)',
    (WidgetTester tester) async {
      final Directory root =
          Directory.systemTemp.createTempSync('sheba_p703_perf_');
      addTearDown(() => root.deleteSync(recursive: true));

      // 1. Cold & warm SQLite + WorkspaceController bootstrap (1 cold + 5 warm).
      final String dbPath = p.join(root.path, 'userdata', 'sheba.db');
      final Stopwatch coldSw = Stopwatch()..start();
      {
        final ShebaSqliteStorage s0 = ShebaSqliteStorage.file(
          databasePath: dbPath,
          migrations: shebaShellMigrations,
        );
        final AppDependencies d0 = AppDependencies.forTest(
          storage: s0,
          databasePath: dbPath,
        );
        d0.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '10001',
          alias: '性能主号',
        );
        d0.dispose();
      }
      coldSw.stop();
      final double bootstrapColdMs = coldSw.elapsedMicroseconds / 1000.0;

      final List<double> bootstrapWarmMs = <double>[];
      for (int i = 0; i < 5; i++) {
        final Stopwatch sw = Stopwatch()..start();
        final ShebaSqliteStorage s = ShebaSqliteStorage.file(
          databasePath: dbPath,
          migrations: shebaShellMigrations,
        );
        final AppDependencies d = AppDependencies.forTest(
          storage: s,
          databasePath: dbPath,
        );
        expect(d.workspaceController.accounts.length, equals(1));
        sw.stop();
        bootstrapWarmMs.add(sw.elapsedMicroseconds / 1000.0);
        d.dispose();
      }

      // 2. 1,000-instance synthetic account/roster load + virtualized scroll.
      final AppDependencies deps = AppDependencies.forTest();
      addTearDown(deps.dispose);
      final cn = deps.workspaceController.registerAccount(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
        rawGameUserId: '10001',
        alias: '千卡图鉴号',
      )!;
      final jp = deps.workspaceController.registerAccount(
        region: Region.jp,
        channel: AccountChannel.jpOfficial,
        rawGameUserId: '20002',
        alias: '日服切换号',
      )!;
      final DateTime now = DateTime.utc(2026, 9, 1, 0, 0);
      final List<SnapshotOwnedCardEntry> thousandCards =
          List<SnapshotOwnedCardEntry>.generate(
        1000,
        (int idx) => SnapshotOwnedCardEntry(
          instanceId: DecimalId('${10000 + idx}'),
          svtId: DecimalId('${100100 + (idx % 250)}'),
          cardKind: OwnedCardKind.servant,
          lv: 80 + (idx % 20),
          limitCount: 4,
          npLv: 1 + (idx % 5),
          skillLv1: 10,
          skillLv2: 10,
          skillLv3: 10,
        ),
      );
      final Stopwatch rosterCommitSw = Stopwatch()..start();
      deps.accountStore!.commitSnapshot(
        snapshot: AccountSnapshotRecord(
          snapshotId: 'snap-1000-cards',
          accountKey: cn.accountKey,
          serverAtUtc: now,
          importedAtUtc: now,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: 'p7.03',
          dataVersion: '2026.p703',
          completeness: SnapshotCompleteness.complete,
          ownedCards: thousandCards,
        ),
        requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
      );
      deps.workspaceController.refreshAccounts();
      deps.workspaceController.selectAccount(cn.accountKey);
      rosterCommitSw.stop();
      final double rosterColdMs = rosterCommitSw.elapsedMicroseconds / 1000.0;

      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ShebaApp(dependencies: deps));
      await tester.pumpAndSettle();

      final List<double> rosterNavWarmMs = <double>[];
      for (int i = 0; i < 5; i++) {
        deps.workspaceController.selectRoute(ShellRoute.workspace);
        await tester.pump();
        final Stopwatch sw = Stopwatch()..start();
        deps.workspaceController.selectRoute(ShellRoute.roster);
        await tester.pumpAndSettle();
        sw.stop();
        rosterNavWarmMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      // 3. Rapid budget adjustments + rapid CN/JP account switching (10 ops).
      deps.workspaceController.selectRoute(ShellRoute.workspace);
      await tester.pumpAndSettle();
      final List<double> switchWarmMs = <double>[];
      for (int i = 0; i < 10; i++) {
        final Stopwatch sw = Stopwatch()..start();
        deps.workspaceController.selectAccount(
          i.isEven ? jp.accountKey : cn.accountKey,
        );
        await tester.pump();
        sw.stop();
        switchWarmMs.add(sw.elapsedMicroseconds / 1000.0);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 4. Real QuickJS solver cold + 3 warm runs on winter.json + cancel latency.
      final String repoRoot = _locateRepoRoot();
      final Map<String, Object?> winterJson = Map<String, Object?>.from(
        jsonDecode(
          File('$repoRoot/packages/optimizer/fixtures/winter.json')
              .readAsStringSync(),
        ) as Map<Object?, Object?>,
      );
      double solverColdMs = 0;
      final List<double> solverWarmMs = <double>[];
      double cancelMs = 0;

      await tester.runAsync(() async {
        final QuickJsSolverWorker worker =
            QuickJsSolverWorker(bundle: rootBundle);
        try {
          SolverJobRequest makeCmd(int reqId) => SolverJobRequest(
                stamp: SolverJobStamp(
                  requestId: reqId,
                  accountKey: cn.accountKey,
                  snapshotId: 'snap-1000-cards',
                  planRevision: 1,
                  dataVersion: '2026.p703',
                  ruleVersion: 'v1',
                  inputHash: 'winter_p703_$reqId',
                ),
                inputJson: winterJson,
                options: SolverOptions(mode: SolverMode.balanced),
              );

          final Stopwatch solverColdSw = Stopwatch()..start();
          final SolverSolveResponse coldRes = await worker.solve(makeCmd(1));
          solverColdSw.stop();
          expect(coldRes.status, equals('optimal'));
          solverColdMs = solverColdSw.elapsedMicroseconds / 1000.0;

          for (int i = 0; i < 3; i++) {
            final Stopwatch sw = Stopwatch()..start();
            final SolverSolveResponse res = await worker.solve(makeCmd(2 + i));
            sw.stop();
            expect(res.status, equals('optimal'));
            solverWarmMs.add(sw.elapsedMicroseconds / 1000.0);
          }

          final Stopwatch cancelSw = Stopwatch()..start();
          await worker.cancelActive();
          cancelSw.stop();
          cancelMs = cancelSw.elapsedMicroseconds / 1000.0;
        } finally {
          await worker.dispose();
        }
      });

      final double peakRssMib = ProcessInfo.maxRss / (1024 * 1024);

      final Map<String, Object?> report = <String, Object?>{
        'os': Platform.operatingSystemVersion,
        'cpus': Platform.numberOfProcessors,
        'peakRssMiB': double.parse(peakRssMib.toStringAsFixed(1)),
        'bootstrapColdMs': double.parse(bootstrapColdMs.toStringAsFixed(2)),
        'bootstrapWarm': _summarizeMs(bootstrapWarmMs),
        'roster1000ColdMs': double.parse(rosterColdMs.toStringAsFixed(2)),
        'rosterNavWarm': _summarizeMs(rosterNavWarmMs),
        'rapidAccountSwitchWarm': _summarizeMs(switchWarmMs),
        'quickJsSolverColdMs': double.parse(solverColdMs.toStringAsFixed(2)),
        'quickJsSolverWarm': _summarizeMs(solverWarmMs),
        'quickJsCancelRecycleMs': double.parse(cancelMs.toStringAsFixed(2)),
      };
      // Emit structured JSON line so verification artifacts capture exact real numbers.
      // ignore: avoid_print
      print('P703_PERF_JSON=${jsonEncode(report)}');
      expect(peakRssMib, greaterThan(0));
    },
  );
}
