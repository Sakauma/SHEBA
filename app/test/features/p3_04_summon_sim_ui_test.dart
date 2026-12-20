// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

void main() {
  group('P3.04 Desktop Summon Simulator & Budget Isolation UI', () {
    testWidgets(
      'runs deterministic seeded replay and Monte Carlo percentiles, preserves official vs simulated rate separation, isolates main ledger until explicit adoption, isolates CN/JP, and fits 800x600 without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppDependencies deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        final cn = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '400001',
          alias: '国服模拟号',
        )!;
        final jp = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '400001',
          alias: '日服模拟号',
        )!;

        final DateTime t1 = DateTime.utc(2026, 7, 1, 0, 0);

        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-sim-1',
            accountKey: cn.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.04',
            dataVersion: '2026.p304.cn',
            completeness: SnapshotCompleteness.complete,
            freeStone: const DataPresence<int>.present(300),
            chargeStone: const DataPresence<int>.present(15),
            totalStone: const DataPresence<int>.present(315),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('4001'),
                quantity: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-sim-1',
            accountKey: jp.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.04',
            dataVersion: '2026.p304.jp',
            completeness: SnapshotCompleteness.complete,
            freeStone: const DataPresence<int>.present(90),
            chargeStone: const DataPresence<int>.present(0),
            totalStone: const DataPresence<int>.present(90),
          ),
          requestContext: RequestContext(accountKey: jp.accountKey, requestId: 1),
        );

        deps.workspaceController.refreshAccounts();
        deps.workspaceController.selectAccount(cn.accountKey);

        // Configure 2 banners on CN account in P3.03 ledger.
        deps.workspaceController.upsertQuartzBanner(
          BannerBudgetPlan(
            bannerId: 'sim_banner_a',
            name: '模拟 A 池',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 10, 12, 0),
            plannedFreeStone: 180,
            plannedTickets: 10,
          ),
        );
        deps.workspaceController.upsertQuartzBanner(
          BannerBudgetPlan(
            bannerId: 'sim_banner_b',
            name: '模拟 B 池',
            region: Region.cn,
            spendAtUtc: DateTime.utc(2026, 7, 20, 12, 0),
            plannedFreeStone: 120,
          ),
        );
        final int revBeforeSim =
            deps.workspaceController.activeQuartzPlanState.revision;

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Navigate to 召唤 -> switch to 抽卡模拟.
        await tester.tap(find.byKey(const Key('nav_summon')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('quartz_tab_simulator')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('summon_simulator_view')), findsOneWidget);

        // Run deterministic seeded replay!
        await tester.enterText(
          find.byKey(const Key('summon_seed_field')),
          '20260701',
        );
        await tester.tap(find.byKey(const Key('summon_run_replay_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('summon_replay_panel')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('summon_replay_meta'))).data,
          allOf(contains('20260701'), contains('sheba-mulberry32-v1')),
        );
        final String firstBannerReplayText = tester
            .widget<Text>(
              find.byKey(const Key('summon_replay_banner_sim_banner_a')),
            )
            .data!;

        // Re-running with the same seed reproduces the exact identical output!
        await tester.tap(find.byKey(const Key('summon_run_replay_button')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('summon_replay_banner_sim_banner_a')),
              )
              .data,
          equals(firstBannerReplayText),
        );

        // Run Monte Carlo (100 trials) -> official 0.80% separated from simulated rate!
        await tester.tap(find.byKey(const Key('summon_trials_100')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('summon_run_mc_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('summon_mc_panel')), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('summon_mc_banner_sim_banner_a')),
              )
              .data,
          allOf(contains('官方单抽概率 0.80%'), contains('模拟目标达成率')),
        );

        // Main P3.03 ledger revision & real snapshot balance MUST still be UNTOUCHED!
        expect(
          deps.workspaceController.activeQuartzPlanState.revision,
          equals(revBeforeSim),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('quartz_free_stone_readout')))
              .data,
          equals('300 石'),
        );

        // Compact 800x600 viewport check with both replay & MC panels open -> zero overflow!
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Explicitly adopt simulated spend into a NEW Layer-3 budget revision!
        await tester.tap(find.byKey(const Key('summon_adopt_replay_button')));
        await tester.pumpAndSettle();
        expect(
          deps.workspaceController.activeQuartzPlanState.revision,
          equals(revBeforeSim + 1),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('quartz_free_stone_readout')))
              .data,
          equals('300 石'),
          reason: 'Real snapshot balance must never be mutated by simulation adoption',
        );

        // Switch to JP account -> CN simulation results cleared & strictly isolated!
        deps.workspaceController.selectAccount(jp.accountKey);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('summon_replay_panel')), findsNothing);
        expect(find.byKey(const Key('summon_mc_panel')), findsNothing);
        expect(
          find.byKey(const Key('summon_empty_banners_panel')),
          findsOneWidget,
        );
      },
    );
  });
}
