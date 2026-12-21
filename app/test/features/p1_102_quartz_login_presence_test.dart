// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/quartz/quartz_snapshot_mapper.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_quartz/sheba_quartz.dart';

final class _LedgerObservation {
  const _LedgerObservation({
    required this.baseline,
    required this.timeline,
    required this.entries,
  });

  final QuartzSnapshotBaseline baseline;
  final BannerTimelineResult timeline;
  final List<LedgerEntry> entries;
}

_LedgerObservation _rebuildThroughProductionController({
  required String gameUserId,
  required DataPresence<int> totalLoginCount,
  required DataPresence<int> seqLoginCount,
}) {
  final AppDependencies deps = AppDependencies.forTest();
  addTearDown(deps.dispose);
  final controller = deps.workspaceController;
  final account = controller.registerAccount(
    region: Region.cn,
    channel: AccountChannel.bilibiliAndroid,
    rawGameUserId: gameUserId,
    alias: '合成攒石号',
  )!;
  final DateTime snapshotAt = DateTime.utc(2026, 7, 31, 4);
  deps.accountStore!.commitSnapshot(
    snapshot: AccountSnapshotRecord(
      snapshotId: 'snap-login-$gameUserId',
      accountKey: account.accountKey,
      serverAtUtc: snapshotAt,
      importedAtUtc: snapshotAt,
      sourceKind: SnapshotSourceKind.syntheticFixture,
      sourceVersion: 'p1.102',
      dataVersion: '2026.p1102',
      completeness: SnapshotCompleteness.complete,
      freeStone: const DataPresence<int>.present(100),
      chargeStone: const DataPresence<int>.present(0),
      totalStone: const DataPresence<int>.present(100),
      totalLoginCount: totalLoginCount,
      seqLoginCount: seqLoginCount,
      inventory: <SnapshotInventoryEntry>[
        SnapshotInventoryEntry(
          itemId: DecimalId('4001'),
          quantity: const DataPresence<int>.present(2),
        ),
      ],
    ),
    requestContext: RequestContext(
      accountKey: account.accountKey,
      requestId: 1,
    ),
  );
  controller.refreshAccounts();
  controller.selectAccount(account.accountKey);
  controller.upsertQuartzBanner(
    BannerBudgetPlan(
      bannerId: 'synthetic-banner',
      name: '合成预算',
      region: Region.cn,
      spendAtUtc: DateTime.utc(2026, 8, 7, 12),
      plannedFreeStone: 0,
    ),
  );
  controller.upsertQuartzCustomEntry(
    LedgerEntry(
      sourceKey: 'cn/campaign/known_7',
      availableAtUtc: DateTime.utc(2026, 8, 2),
      currency: QuartzCurrency.freeStone,
      quantity: 7,
      evidenceLayer: LedgerEvidenceLayer.confirmedSchedule,
      status: LedgerEntryStatus.active,
      accountKey: account.accountKey,
      scenarioId: 'synthetic-known',
      label: '已知确认日程',
    ),
  );
  controller.setQuartzIncludeRecurring(true);
  final baseline = controller.activeQuartzBaseline!;
  final timeline = controller.activeQuartzTimeline!;
  return _LedgerObservation(
    baseline: baseline,
    timeline: timeline,
    entries: timeline.ledger.entries,
  );
}

void main() {
  group('P1.102 login count presence through production quartz wiring', () {
    test(
      'unknown login counts do not fabricate daily or total-login income',
      () {
        final result = _rebuildThroughProductionController(
          gameUserId: '410001',
          totalLoginCount: const DataPresence<int>.missing(),
          seqLoginCount: const DataPresence<int>.missing(),
        );

        expect(result.baseline.totalLoginCount.isPresent, isFalse);
        expect(result.baseline.seqLoginCount.isPresent, isFalse);
        final List<String> keys = result.entries
            .map((e) => e.sourceKey)
            .toList(growable: false);
        expect(keys.where((k) => k.startsWith('CN/daily_login')), isEmpty);
        expect(keys.where((k) => k.startsWith('CN/total_login/')), isEmpty);
        expect(keys, contains('cn/campaign/known_7'));
        expect(
          keys.where((k) => k.startsWith('CN/weekly_mission/')),
          hasLength(1),
        );
        expect(
          keys.where((k) => k.startsWith('CN/monthly_shop_tickets/')),
          hasLength(1),
        );
        expect(result.baseline.inventory.freeStone, 100);
        expect(result.timeline.endingFreeStone, 110);
        expect(result.timeline.endingTickets, 7);
      },
    );

    test('confirmed zero login counts are preserved and expand the cycle', () {
      final result = _rebuildThroughProductionController(
        gameUserId: '410002',
        totalLoginCount: const DataPresence<int>.present(0),
        seqLoginCount: const DataPresence<int>.present(0),
      );

      expect(
        result.baseline.totalLoginCount,
        const DataPresence<int>.present(0),
      );
      expect(result.baseline.seqLoginCount, const DataPresence<int>.present(0));
      final List<String> keys = result.entries
          .map((e) => e.sourceKey)
          .toList(growable: false);
      expect(keys.where((k) => k.startsWith('CN/daily_login/')), hasLength(3));
      expect(
        keys.where((k) => k.startsWith('CN/daily_login_ticket/')),
        hasLength(1),
      );
      expect(keys.where((k) => k.startsWith('CN/total_login/')), isEmpty);
      expect(keys, contains('cn/campaign/known_7'));
      expect(result.timeline.endingFreeStone, 114);
      expect(result.timeline.endingTickets, 8);
    });

    test(
      'confirmed nonzero login counts drive daily and total-login rewards',
      () {
        final result = _rebuildThroughProductionController(
          gameUserId: '410003',
          totalLoginCount: const DataPresence<int>.present(99),
          seqLoginCount: const DataPresence<int>.present(3),
        );

        expect(
          result.baseline.totalLoginCount,
          const DataPresence<int>.present(99),
        );
        expect(
          result.baseline.seqLoginCount,
          const DataPresence<int>.present(3),
        );
        final List<String> keys = result.entries
            .map((e) => e.sourceKey)
            .toList(growable: false);
        expect(
          keys.where((k) => k.startsWith('CN/daily_login/')),
          hasLength(3),
        );
        expect(
          keys.where((k) => k.startsWith('CN/daily_login_ticket/')),
          hasLength(1),
        );
        final List<LedgerEntry> milestones = result.entries
            .where((e) => e.sourceKey.startsWith('CN/total_login/'))
            .toList(growable: false);
        expect(milestones, hasLength(1));
        expect(milestones.single.sourceKey, 'CN/total_login/100');
        expect(milestones.single.quantity, 30);
        expect(result.timeline.endingFreeStone, 144);
        expect(result.timeline.endingTickets, 8);
      },
    );
  });
}
