// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('P1.03 SnapshotDiffEngine — Net Deltas & DataPresence Semantics', () {
    test(
      'formats 100 -> 80 strictly as net delta (净变动 -20, never 消耗 20) and never treats DataMissing as 0',
      () {
        final accKey = AccountIdentityResolver.deriveAccountKey(
          AccountIdentityKey(
            region: Region.cn,
            channel: AccountChannel.bilibiliAndroid,
            gameUserId: DecimalId('100001'),
          ),
        );
        final t1 = DateTime.utc(2026, 5, 1, 12);
        final t2 = DateTime.utc(2026, 5, 2, 12);

        final older = AccountSnapshotRecord(
          snapshotId: 'snap-1',
          accountKey: accKey,
          serverAtUtc: t1,
          importedAtUtc: t1,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: '1.0',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.complete,
          totalStone: const DataPresence<int>.present(100),
          freeStone: const DataPresence<int>.present(100),
          chargeStone: const DataPresence<int>.present(0),
          qp: const DataPresence<int>.missing(reason: 'omitted'),
          manaPrism: const DataPresence<int>.present(500),
          rarePrism: const DataPresence<int>.missing(reason: 'omitted'),
          actMax: const DataPresence<int>.inherited(
            value: 142,
            fromSnapshotId: 'snap-0',
          ),
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(100),
            ),
            SnapshotInventoryEntry(
              itemId: DecimalId('6502'),
              quantity: const DataPresence<int>.present(10),
            ),
            SnapshotInventoryEntry(
              itemId: DecimalId('6503'),
              quantity: const DataPresence<int>.missing(reason: 'omitted'),
            ),
          ],
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500001'),
              svtId: DecimalId('100100'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              skillLv1: 9,
              skillLv2: 9,
              skillLv3: 9,
              npLv: 1,
            ),
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500002'),
              svtId: DecimalId('100200'),
              cardKind: OwnedCardKind.servant,
              lv: 70,
            ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              status: 2,
              points: const DataPresence<int>.present(1095000),
              rank: const DataPresence<int>.present(9),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
              unlockedRankSource: 'default10+exceed',
            ),
          ],
          gachaRecords: <SnapshotGachaEntry>[
            SnapshotGachaEntry(gachaId: DecimalId('90001'), num: 33),
          ],
        );

        final newer = AccountSnapshotRecord(
          snapshotId: 'snap-2',
          accountKey: accKey,
          serverAtUtc: t2,
          importedAtUtc: t2,
          sourceKind: SnapshotSourceKind.syntheticFixture,
          sourceVersion: '1.0',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.complete,
          totalStone: const DataPresence<int>.present(80),
          freeStone: const DataPresence<int>.present(80),
          chargeStone: const DataPresence<int>.present(0),
          qp: const DataPresence<int>.present(5000000),
          manaPrism: const DataPresence<int>.missing(reason: 'omitted'),
          rarePrism: const DataPresence<int>.missing(reason: 'omitted'),
          actMax: const DataPresence<int>.present(142),
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(80),
            ),
            // 6502 omitted -> disappeared (NOT 0!)
            SnapshotInventoryEntry(
              itemId: DecimalId('6503'),
              quantity: const DataPresence<int>.present(5),
            ),
          ],
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500001'),
              svtId: DecimalId('100100'),
              cardKind: OwnedCardKind.servant,
              lv: 100,
              skillLv1: 10,
              skillLv2: 10,
              skillLv3: 10,
              npLv: 2,
              grailExceedCount: 2,
              isGrand: true,
            ),
            // 500002 removed; 500003 added
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500003'),
              svtId: DecimalId('504500'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
            ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              status: 2,
              points: const DataPresence<int>.present(1200000),
              rank: const DataPresence<int>.present(10),
              exceedCount: const DataPresence<int>.present(1),
              unlockedMaxRank: const DataPresence<int>.present(11),
              unlockedRankSource: 'default10+exceed',
            ),
          ],
          gachaRecords: <SnapshotGachaEntry>[
            SnapshotGachaEntry(gachaId: DecimalId('90001'), num: 44),
          ],
        );

        final diff = SnapshotDiffEngine.compare(older: older, newer: newer);
        expect(diff.isEmpty, isFalse);

        // Inventory 100 -> 80 MUST be `净变动 -20` and NEVER `消耗 20`!
        final item6501 = diff.inventoryDeltas.firstWhere(
          (d) => d.itemId == DecimalId('6501'),
        );
        expect(item6501.kind, equals(PresenceDeltaKind.numericDelta));
        expect(item6501.delta, equals(-20));
        expect(item6501.formatNetDeltaLabel(), equals('净变动 -20'));
        expect(item6501.formatNetDeltaLabel().contains('消耗'), isFalse);

        // Omitted in newer -> disappeared (delta == null, NOT -10).
        final item6502 = diff.inventoryDeltas.firstWhere(
          (d) => d.itemId == DecimalId('6502'),
        );
        expect(item6502.kind, equals(PresenceDeltaKind.disappeared));
        expect(item6502.delta, isNull);

        // Missing -> present -> appeared (delta == null, NOT +5).
        final item6503 = diff.inventoryDeltas.firstWhere(
          (d) => d.itemId == DecimalId('6503'),
        );
        expect(item6503.kind, equals(PresenceDeltaKind.appeared));
        expect(item6503.delta, isNull);

        // Header presence semantics.
        final stoneDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'totalStone',
        );
        expect(stoneDelta.delta, equals(-20));
        expect(stoneDelta.formatNetDeltaLabel(), equals('净变动 -20'));

        final chargeDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'chargeStone',
        );
        expect(chargeDelta.kind, equals(PresenceDeltaKind.unchanged));
        expect(chargeDelta.delta, equals(0));

        final qpDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'qp',
        );
        expect(qpDelta.kind, equals(PresenceDeltaKind.appeared));

        final manaDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'manaPrism',
        );
        expect(manaDelta.kind, equals(PresenceDeltaKind.disappeared));

        final rareDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'rarePrism',
        );
        expect(rareDelta.kind, equals(PresenceDeltaKind.bothMissing));
        expect(rareDelta.formatNetDeltaLabel(), equals('待补充'));

        final actMaxDelta = diff.currencyDeltas.firstWhere(
          (d) => d.fieldKey == 'actMax',
        );
        expect(actMaxDelta.kind, equals(PresenceDeltaKind.inheritedTransition));

        // Card deltas: modified (500001), removed (500002), added (500003).
        expect(diff.cardDeltas, hasLength(3));
        final modCard = diff.cardDeltas.firstWhere(
          (c) => c.instanceId == DecimalId('500001'),
        );
        expect(modCard.changeKind, equals(CardChangeKind.modified));
        expect(modCard.changedFields['lv'], equals('90 → 100'));
        expect(modCard.changedFields['npLv'], equals('1 → 2'));
        expect(modCard.changedFields['isGrand'], equals('false → true'));
        expect(
          diff.cardDeltas
              .firstWhere((c) => c.instanceId == DecimalId('500002'))
              .changeKind,
          equals(CardChangeKind.removed),
        );
        expect(
          diff.cardDeltas
              .firstWhere((c) => c.instanceId == DecimalId('500003'))
              .changeKind,
          equals(CardChangeKind.added),
        );

        // Bond delta tracks points, rank, exceedCount, and unlockedMaxRank.
        expect(diff.bondDeltas, hasLength(1));
        final bd = diff.bondDeltas.single;
        expect(bd.pointsDelta.delta, equals(105000));
        expect(bd.rankDelta.delta, equals(1));
        expect(bd.exceedCountDelta.delta, equals(1));
        expect(bd.unlockedMaxRankDelta.delta, equals(1));

        // Raw gacha counter delta.
        expect(diff.gachaDeltas, hasLength(1));
        expect(diff.gachaDeltas.single.delta, equals(11));
        expect(diff.gachaDeltas.single.formatNetDeltaLabel(), equals('净变动 +11'));
      },
    );

    test('rejects cross-account snapshot comparisons', () {
      final cnKey = AccountIdentityResolver.deriveAccountKey(
        AccountIdentityKey(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('100001'),
        ),
      );
      final jpKey = AccountIdentityResolver.deriveAccountKey(
        AccountIdentityKey(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          gameUserId: DecimalId('100001'),
        ),
      );
      final ts = DateTime.utc(2026, 5, 1);
      final sCn = AccountSnapshotRecord(
        snapshotId: 's-cn',
        accountKey: cnKey,
        importedAtUtc: ts,
        sourceKind: SnapshotSourceKind.syntheticFixture,
        sourceVersion: '1.0',
        dataVersion: '2026.01.01',
        completeness: SnapshotCompleteness.complete,
      );
      final sJp = AccountSnapshotRecord(
        snapshotId: 's-jp',
        accountKey: jpKey,
        importedAtUtc: ts,
        sourceKind: SnapshotSourceKind.syntheticFixture,
        sourceVersion: '1.0',
        dataVersion: '2026.01.01',
        completeness: SnapshotCompleteness.complete,
      );

      expect(
        () => SnapshotDiffEngine.compare(older: sCn, newer: sJp),
        throwsA(
          isA<ShebaError>()
              .having((e) => e.kind, 'kind', ShebaFailureKind.inputConflict)
              .having(
                (e) => e.causeCode,
                'causeCode',
                'diff.cross_account_rejected',
              ),
        ),
      );
    });
  });

  group('P1.03 Sync Invariants, Conflict Preview, Report & Execution Reconciliation', () {
    test(
      'preserves 103 SQ across duplicate & out-of-order imports, builds conflict diff preview, reconciles 500-200=300 executions, and supports revert',
      () {
        final db = AccountSqliteDatabase.inMemory(
          migrations: shebaAccountStandaloneMigrations,
        );
        addTearDown(db.close);
        db.open();
        final store = AccountStore(db);

        final cn = store.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          gameUserId: DecimalId('100001'),
          alias: '报告测试号',
        );
        final ctx = RequestContext(accountKey: cn.accountKey, requestId: 1);

        // 1. Commit primary snapshot with 103 SQ + unknown item + missing bond.
        final tNow = DateTime.utc(2026, 5, 10, 12);
        final snap103 = AccountSnapshotRecord(
          snapshotId: 'snap-103',
          accountKey: cn.accountKey,
          serverAtUtc: tNow,
          importedAtUtc: tNow,
          sourceKind: SnapshotSourceKind.manualFile,
          sourceVersion: 'p1.03',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.complete,
          totalStone: const DataPresence<int>.present(103),
          freeStone: const DataPresence<int>.present(103),
          chargeStone: const DataPresence<int>.present(0),
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(100),
            ),
            SnapshotInventoryEntry(
              itemId: DecimalId('7999'),
              quantity: const DataPresence<int>.present(2),
              itemKind: InventoryItemKind.unknown,
            ),
          ],
          ownedCards: <SnapshotOwnedCardEntry>[
            SnapshotOwnedCardEntry(
              instanceId: DecimalId('500001'),
              svtId: DecimalId('100100'),
              cardKind: OwnedCardKind.servant,
              lv: 90,
              skillLv1: 10,
              skillLv2: 10,
              skillLv3: 10,
              npLv: 2,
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
              unlockedMaxRank: const DataPresence<int>.missing(reason: 'omitted'),
            ),
          ],
          gachaRecords: <SnapshotGachaEntry>[
            SnapshotGachaEntry(gachaId: DecimalId('90001'), num: 33),
          ],
        );
        store.commitSnapshot(snapshot: snap103, requestContext: ctx);

        // 2. Duplicate re-import -> 103 stays 103 (never 206).
        final dupCommit = store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-103-dup',
            accountKey: cn.accountKey,
            serverAtUtc: tNow,
            importedAtUtc: tNow.add(const Duration(minutes: 5)),
            sourceKind: SnapshotSourceKind.manualFile,
            sourceVersion: 'p1.03',
            dataVersion: '2026.01.01',
            completeness: SnapshotCompleteness.complete,
            totalStone: const DataPresence<int>.present(103),
            freeStone: const DataPresence<int>.present(103),
            chargeStone: const DataPresence<int>.present(0),
            inventory: snap103.inventory,
            ownedCards: snap103.ownedCards,
            bonds: snap103.bonds,
            gachaRecords: snap103.gachaRecords,
          ),
          requestContext: ctx.nextRequest(requestId: 2),
        );
        expect(dupCommit.outcome, equals(SyncOutcome.duplicateNoop));

        // 3. Out-of-order older snapshot (100 SQ) -> historicalOnly, active remains 103!
        final tOlder = DateTime.utc(2026, 5, 1, 12);
        final snap100 = AccountSnapshotRecord(
          snapshotId: 'snap-100-old',
          accountKey: cn.accountKey,
          serverAtUtc: tOlder,
          importedAtUtc: tNow.add(const Duration(minutes: 10)),
          sourceKind: SnapshotSourceKind.manualFile,
          sourceVersion: 'p1.03',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.complete,
          totalStone: const DataPresence<int>.present(100),
          freeStone: const DataPresence<int>.present(100),
          chargeStone: const DataPresence<int>.present(0),
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(120),
            ),
          ],
        );
        final oldCommit = store.commitSnapshot(
          snapshot: snap100,
          requestContext: ctx.nextRequest(requestId: 3),
        );
        expect(oldCommit.outcome, equals(SyncOutcome.historicalOnly));
        expect(
          store.getAccount(cn.accountKey)!.activeSnapshotId,
          equals('snap-103'),
        );

        // 4. Same-timestamp different-content conflict -> blocked & diff previewable!
        final conflicting = AccountSnapshotRecord(
          snapshotId: 'snap-103-conflict',
          accountKey: cn.accountKey,
          serverAtUtc: tNow,
          importedAtUtc: tNow.add(const Duration(minutes: 15)),
          sourceKind: SnapshotSourceKind.manualFile,
          sourceVersion: 'p1.03',
          dataVersion: '2026.01.01',
          completeness: SnapshotCompleteness.complete,
          totalStone: const DataPresence<int>.present(150),
          freeStone: const DataPresence<int>.present(150),
          chargeStone: const DataPresence<int>.present(0),
        );
        expect(
          () => store.commitSnapshot(
            snapshot: conflicting,
            requestContext: ctx.nextRequest(requestId: 4),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'snapshot.same_timestamp_conflict',
            ),
          ),
        );
        final existingSameTs = store.findSameTimestampSnapshot(
          accountKey: cn.accountKey,
          serverAtUtc: tNow,
        )!;
        final conflictDiff = SnapshotDiffEngine.compare(
          older: existingSameTs,
          newer: conflicting,
        );
        expect(
          conflictDiff.currencyDeltas
              .firstWhere((d) => d.fieldKey == 'totalStone')
              .delta,
          equals(47),
        );

        // 5. Execution progress: 500 planned -> 200 executed -> 300 remaining;
        // replay same eventId stays 300; snapshot inventory & SQ untouched!
        store.savePlanRevision(
          revision: AccountPlanRevisionRecord(
            accountKey: cn.accountKey,
            planId: 'plan-500',
            revision: 1,
            baseSnapshotId: 'snap-103',
            ruleVersion: 'v1',
            dataVersion: '2026.01.01',
            inputsJson: '{"targetRuns":500}',
            locksJson: '{}',
            createdAtUtc: tNow,
          ),
          requestContext: ctx.nextRequest(requestId: 5),
        );
        final ev200 = PlanExecutionEventRecord(
          accountKey: cn.accountKey,
          planId: 'plan-500',
          stepId: 'step-1',
          eventId: 'ev-200',
          runsDelta: 200,
          recordedAtUtc: tNow.add(const Duration(hours: 1)),
        );
        expect(
          store.recordExecution(
            event: ev200,
            requestContext: ctx.nextRequest(requestId: 6),
          ),
          isTrue,
        );
        expect(
          store.recordExecution(
            event: ev200,
            requestContext: ctx.nextRequest(requestId: 7),
          ),
          isFalse,
        );

        final reportBeforeConfirm = AccountReportBuilder.buildFromStore(
          store: store,
          accountKey: cn.accountKey,
        )!;
        expect(
          reportBeforeConfirm.activeSnapshot!.totalStone,
          equals(const DataPresence<int>.present(103)),
        );
        expect(reportBeforeConfirm.snapshotHistoryCount, equals(2));
        expect(
          reportBeforeConfirm.latestDiff!.inventoryDeltas
              .firstWhere((d) => d.itemId == DecimalId('6501'))
              .formatNetDeltaLabel(),
          equals('净变动 -20'),
        );
        expect(reportBeforeConfirm.cardDistribution.maxSkillServants, equals(1));
        expect(reportBeforeConfirm.bondDistribution.missingBondCount, equals(1));
        expect(
          reportBeforeConfirm.missingFields
              .any((m) => m.fieldKey == 'bond:504500'),
          isTrue,
        );
        expect(
          reportBeforeConfirm.unknownCatalogEntries
              .any((u) => u.externalId == DecimalId('7999')),
          isTrue,
        );
        expect(reportBeforeConfirm.gachaRecords.single.num, equals(33));

        final execSummary = reportBeforeConfirm.executionProgress.single;
        expect(execSummary.plannedRuns, equals(500));
        expect(execSummary.pendingSyncRuns, equals(200));
        expect(execSummary.confirmedRuns, equals(0));
        expect(execSummary.remainingRuns, equals(300));

        // 6. Confirm pending execution against snapshot -> confirmedRuns = 200,
        // pendingSyncRuns = 0, remainingRuns still 300!
        final confirmedCount = store.confirmExecutionsCoveredBySnapshot(
          accountKey: cn.accountKey,
          planId: 'plan-500',
          snapshotId: 'snap-103',
          eventIds: const <String>['ev-200'],
          requestContext: ctx.nextRequest(requestId: 8),
        );
        expect(confirmedCount, equals(1));

        final reportAfterConfirm = AccountReportBuilder.buildFromStore(
          store: store,
          accountKey: cn.accountKey,
          filterFromUtc: DateTime.utc(2026, 5, 5),
        )!;
        expect(reportAfterConfirm.filteredHistory, hasLength(1));
        expect(
          reportAfterConfirm.executionProgress.single.confirmedRuns,
          equals(200),
        );
        expect(
          reportAfterConfirm.executionProgress.single.pendingSyncRuns,
          equals(0),
        );
        expect(
          reportAfterConfirm.executionProgress.single.remainingRuns,
          equals(300),
        );

        // 7. Revert active snapshot back to snap-100-old -> report updates cleanly.
        store.revertActiveSnapshot(
          accountKey: cn.accountKey,
          targetSnapshotId: 'snap-100-old',
          requestContext: ctx.nextRequest(requestId: 9),
        );
        final revertedReport = AccountReportBuilder.buildFromStore(
          store: store,
          accountKey: cn.accountKey,
        )!;
        expect(
          revertedReport.activeSnapshot!.snapshotId,
          equals('snap-100-old'),
        );
        expect(
          revertedReport.activeSnapshot!.totalStone,
          equals(const DataPresence<int>.present(100)),
        );
      },
    );
  });
}
