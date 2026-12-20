// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

void main() {
  group('P1.03 Desktop Account Report, Snapshot History, Diff & Revert UI', () {
    testWidgets(
      'displays report (confirmed vs missing vs unknown), execution reconciliation, two-snapshot net diff (净变动 -20), reverts active snapshot, fits 800x600 without overflow, and isolates CN/JP switches',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        final store = deps.accountStore!;
        final cn = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('100001'),
          alias: '国服报告号',
        );
        final jp = store.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          gameUserId: DecimalId('100001'),
          alias: '日服报告号',
        );

        final t1 = DateTime.utc(2026, 5, 1, 12);
        final t2 = DateTime.utc(2026, 5, 2, 12);

        store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-old',
            accountKey: cn.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p1.03',
            dataVersion: '2026.01.01',
            completeness: SnapshotCompleteness.complete,
            totalStone: const DataPresence<int>.present(100),
            freeStone: const DataPresence<int>.present(100),
            chargeStone: const DataPresence<int>.present(0),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(100),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-new',
            accountKey: cn.accountKey,
            serverAtUtc: t2,
            importedAtUtc: t2,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p1.03',
            dataVersion: '2026.01.01',
            completeness: SnapshotCompleteness.complete,
            totalStone: const DataPresence<int>.present(103),
            freeStone: const DataPresence<int>.present(103),
            chargeStone: const DataPresence<int>.present(0),
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(80),
              ),
              SnapshotInventoryEntry(
                itemId: DecimalId('7999'),
                quantity: const DataPresence<int>.present(1),
                itemKind: InventoryItemKind.unknown,
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('504500'),
                svtId: DecimalId('504500'),
                status: 2,
                points: const DataPresence<int>.missing(reason: 'omitted'),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.missing(reason: 'omitted'),
                unlockedMaxRank:
                    const DataPresence<int>.missing(reason: 'omitted'),
              ),
            ],
            gachaRecords: <SnapshotGachaEntry>[
              SnapshotGachaEntry(gachaId: DecimalId('90001'), num: 33),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
        );

        // Layer-3 plan & pending execution progress (500 planned -> 200 executed -> 300 remaining).
        store.savePlanRevision(
          revision: AccountPlanRevisionRecord(
            accountKey: cn.accountKey,
            planId: 'plan-cn-lotto',
            revision: 1,
            baseSnapshotId: 'snap-cn-old',
            ruleVersion: 'v1',
            dataVersion: '2026.01.01',
            inputsJson: '{"targetRuns":500}',
            locksJson: '{}',
            createdAtUtc: t1,
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 3),
        );
        store.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: cn.accountKey,
            planId: 'plan-cn-lotto',
            stepId: 'step-1',
            eventId: 'exec-200',
            runsDelta: 200,
            recordedAtUtc: t2,
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 4),
        );

        store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-only',
            accountKey: jp.accountKey,
            serverAtUtc: t2,
            importedAtUtc: t2,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p1.03',
            dataVersion: '2026.01.01',
            completeness: SnapshotCompleteness.complete,
            totalStone: const DataPresence<int>.present(555),
          ),
          requestContext: RequestContext(accountKey: jp.accountKey, requestId: 1),
        );

        deps.workspaceController.refreshAccounts();
        deps.workspaceController.selectAccount(cn.accountKey);
        deps.workspaceController.selectRoute(ShellRoute.accounts);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('account_report_panel')), findsOneWidget);
        expect(find.byKey(const Key('account_report_summary')), findsOneWidget);
        expect(
          find.byKey(const Key('account_report_missing_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('account_report_unknown_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('account_report_gacha_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('account_report_executions_section')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('snapshot_history_panel')), findsOneWidget);
        expect(find.byKey(const Key('snapshot_diff_panel')), findsOneWidget);

        // Verify inventory 100 -> 80 renders strictly as `净变动 -20`, NEVER `消耗 20`!
        final invDeltaText = tester.widget<Text>(
          find.byKey(const Key('diff_inventory_6501')),
        );
        expect(invDeltaText.data, contains('净变动 -20'));
        expect(find.textContaining('消耗 20'), findsNothing);

        final stoneText = tester.widget<Text>(
          find.byKey(const Key('report_total_stone')),
        );
        expect(stoneText.data, contains('103'));

        // Verify Layer-3 execution reconciliation & confirmation button without altering snapshot stone.
        expect(find.textContaining('已记 200'), findsOneWidget);
        expect(find.textContaining('剩余 300'), findsOneWidget);
        expect(find.textContaining('待同步 200'), findsOneWidget);
        final confirmBtn = find.byKey(const Key('confirm_exec_plan-cn-lotto'));
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('已确认'), findsOneWidget);
        expect(find.byKey(const Key('confirm_exec_plan-cn-lotto')), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const Key('report_total_stone'))).data,
          contains('103'),
        );

        // Verify interactive diff pair selector switching (same snapshot -> no delta, then back).
        deps.workspaceController.selectDiffPair(
          olderSnapshotId: 'snap-cn-old',
          newerSnapshotId: 'snap-cn-old',
        );
        await tester.pumpAndSettle();
        expect(find.text('两份快照业务数据无变动。'), findsOneWidget);
        deps.workspaceController.selectDiffPair(
          olderSnapshotId: 'snap-cn-old',
          newerSnapshotId: 'snap-cn-new',
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('diff_inventory_6501'))).data,
          contains('净变动 -20'),
        );

        // Verify compact 800x600 viewport has zero overflow on the Accounts Archive view.
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Revert active snapshot to snap-cn-old via button -> totalStone updates to 100.
        final revertBtn = find.byKey(const Key('revert_snapshot_snap-cn-old'));
        await tester.ensureVisible(revertBtn);
        await tester.tap(revertBtn);
        await tester.pumpAndSettle();

        expect(
          deps.accountStore!.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-cn-old'),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('report_total_stone'))).data,
          contains('100'),
        );

        // Switch to JP account -> CN diff & history MUST NOT leak into JP!
        deps.workspaceController.selectAccount(jp.accountKey);
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('report_total_stone'))).data,
          contains('555'),
        );
        expect(find.byKey(const Key('snapshot_diff_panel')), findsNothing);
        expect(find.byKey(const Key('snapshot_row_snap-cn-new')), findsNothing);
        expect(find.byKey(const Key('snapshot_row_snap-jp-only')), findsOneWidget);
      },
    );
  });
}
