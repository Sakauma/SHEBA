// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

List<int> _curve15() => const <int>[
      1000,
      2500,
      5000,
      8000,
      12000,
      25000,
      45000,
      70000,
      100000,
      140000,
      240000,
      360000,
      500000,
      660000,
      850000,
    ];

final class _SyntheticP302CatalogTransport implements CatalogTransportPort {
  Map<String, Uint8List> _shards() {
    final List<Map<String, Object?>> servants = <Map<String, Object?>>[
      <String, Object?>{
        'id': 701,
        'collectionNo': 701,
        'name': '前排主手701',
        'classId': 3,
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _curve15(),
      },
      <String, Object?>{
        'id': 702,
        'collectionNo': 702,
        'name': '后排羁绊702',
        'classId': 5,
        'rarity': 5,
        'cost': 16,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _curve15(),
      },
      <String, Object?>{
        'id': 704,
        'collectionNo': 704,
        'name': '后排羁绊704',
        'classId': 2,
        'rarity': 1,
        'cost': 3,
        'regions': <String>['CN', 'JP'],
        'bondGrowth': _curve15(),
      },
    ];
    final List<Map<String, Object?>> ces = <Map<String, Object?>>[
      <String, Object?>{
        'id': 9403560,
        'collectionNo': 891,
        'name': '迦勒底下午茶时间',
        'rarity': 5,
        'cost': 12,
        'regions': <String>['CN', 'JP'],
      },
      <String, Object?>{
        'id': 9401760,
        'collectionNo': 345,
        'name': '迦勒底午餐时光',
        'rarity': 5,
        'cost': 12,
        'regions': <String>['CN', 'JP'],
      },
      <String, Object?>{
        'id': 9409990,
        'collectionNo': 999,
        'name': '活动掉落加成礼装',
        'rarity': 5,
        'cost': 12,
        'regions': <String>['CN', 'JP'],
      },
    ];
    final Map<String, String> map = <String, String>{
      'servants.json': jsonEncode(servants),
      'craft_essences.json': jsonEncode(ces),
      'command_codes.json': jsonEncode(const <Object?>[]),
      'mystic_codes.json': jsonEncode(const <String, Object?>{}),
      'items.json': jsonEncode(<String, Object?>{
        '2': <String, Object?>{
          'id': 2,
          'name': '圣晶石',
          'category': 'special',
          'priority': 2,
        },
        '1000': <String, Object?>{
          'id': 1000,
          'name': '迦勒底梦火',
          'category': 'special',
          'priority': 1,
        },
      }),
    };
    return <String, Uint8List>{
      for (final MapEntry<String, String> e in map.entries)
        e.key: Uint8List.fromList(utf8.encode(e.value)),
    };
  }

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async {
    final Map<String, Uint8List> shards = _shards();
    final Map<String, String> keyMap = <String, String>{
      'servants.json': 'servants',
      'craft_essences.json': 'craftEssences',
      'command_codes.json': 'commandCodes',
      'mystic_codes.json': 'mysticCodes',
      'items.json': 'items',
    };
    final Map<String, Object?> files = <String, Object?>{
      for (final MapEntry<String, Uint8List> e in shards.entries)
        e.key: <String, Object?>{
          'key': keyMap[e.key],
          'filename': e.key,
          'size': e.value.length,
          'timestamp': 1796000400,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    };
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'timestamp': 1796000400,
          'dataVersion': region == Region.cn ? '2026.p302.cn' : '2026.p302.jp',
          'regions': <String>['CN', 'JP'],
          'files': files,
        }),
      ),
    );
  }

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async =>
      _shards()[shard.filename]!;
}

void main() {
  group('P3.02 Desktop Team Template, Conflict Diagnostics & Candidates UI', () {
    testWidgets(
      'edits locked/anchor/explicitEmpty slots, surfaces required∩excluded and CE multiset conflicts without silent override, persists Layer-3 across Layer-2 snapshot refresh, isolates CN/JP, and fits 800x600',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final AppDependencies deps = AppDependencies.forTest(
          catalogTransport: _SyntheticP302CatalogTransport(),
        );
        addTearDown(deps.dispose);

        final cn = deps.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '200001',
          alias: '国服编队号',
        )!;
        final jp = deps.workspaceController.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '200001',
          alias: '日服编队号',
        )!;

        deps.workspaceController.selectCatalogRegion(Region.cn);
        expect(await deps.workspaceController.refreshCatalog(), isTrue);
        deps.workspaceController.selectCatalogRegion(Region.jp);
        expect(await deps.workspaceController.refreshCatalog(), isTrue);
        deps.workspaceController.selectCatalogRegion(Region.cn);

        final DateTime t1 = DateTime.utc(2026, 7, 1, 12);
        final DateTime t2 = DateTime.utc(2026, 7, 2, 12);

        // CN snapshot 1: owns 1 MLB Teatime (9403560) and 1 MLB Event Drop CE (9409990).
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-p302-1',
            accountKey: cn.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.02',
            dataVersion: '2026.p302.cn',
            completeness: SnapshotCompleteness.complete,
            ownedCards: <SnapshotOwnedCardEntry>[
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('9001'),
                cardKind: OwnedCardKind.craftEssence,
                svtId: DecimalId('9403560'),
                limitCount: 4,
              ),
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('9002'),
                cardKind: OwnedCardKind.craftEssence,
                svtId: DecimalId('9409990'),
                limitCount: 4,
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(69000),
                rank: const DataPresence<int>.present(7),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                status: 2,
                points: const DataPresence<int>.present(44000),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('704'),
                svtId: DecimalId('704'),
                status: 2,
                points: const DataPresence<int>.present(11500),
                rank: const DataPresence<int>.present(4),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 1),
        );

        // JP snapshot: only servant 701.
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-p302-1',
            accountKey: jp.accountKey,
            serverAtUtc: t1,
            importedAtUtc: t1,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.02',
            dataVersion: '2026.p302.jp',
            completeness: SnapshotCompleteness.complete,
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(10000),
                rank: const DataPresence<int>.present(4),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: jp.accountKey, requestId: 1),
        );

        deps.workspaceController.refreshAccounts();
        deps.workspaceController.selectAccount(cn.accountKey);

        await tester.pumpWidget(ShebaApp(dependencies: deps));
        await tester.pumpAndSettle();

        // Navigate to 羁绊 -> switch to 编队与候选.
        await tester.tap(find.byKey(const Key('nav_bond')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bond_tab_formation')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bond_formation_view')), findsOneWidget);
        expect(
          find.byKey(const Key('bond_formation_conflicts_banner')),
          findsNothing,
        );

        // Lock 701 on slot 0 with Order-Change anchor & set slot 4 to explicitEmpty.
        deps.workspaceController.updateBondTemplateSlot(
          0,
          TeamSlotSpec(
            slotIndex: 0,
            role: SlotRole.fixedOwned,
            lockServant: true,
            isOrderChangeAnchor: true,
            servantId: DecimalId('701'),
            ceId: DecimalId('9403560'),
            ceMlb: true,
            lockCe: true,
          ),
        );
        deps.workspaceController.updateBondTemplateSlot(
          4,
          TeamSlotSpec(
            slotIndex: 4,
            role: SlotRole.explicitEmpty,
          ),
        );
        await tester.pumpAndSettle();

        // Verify candidate preview preserves locked 701 at slot 1 & explicitEmpty at slot 5!
        final CandidateGenerationResult? initialRes =
            deps.workspaceController.activeBondCandidateResult;
        expect(initialRes, isNotNull);
        expect(initialRes!.hasValidCandidates, isTrue);
        for (final CandidateSegment seg in initialRes.candidates) {
          expect(seg.members[0], equals(DecimalId('701')));
          expect(seg.members[4], isNull);
        }
        // Pareto frontier retains event-drop CE candidate alongside Teatime!
        expect(
          initialRes.candidates
              .any((c) => c.materialProfile.eventDropBonusPerStack >= 2),
          isTrue,
        );

        // 1) Trigger required ∩ excluded conflict on 702 via UI taps -> explicit banner!
        await tester.ensureVisible(find.byKey(const Key('bond_policy_req_702')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bond_policy_req_702')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('bond_policy_excl_702')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bond_policy_excl_702')));
        await tester.pumpAndSettle();

        expect(
          deps.workspaceController.activeBondCandidateResult!.templateValidation
              .isValid,
          isFalse,
        );
        expect(
          deps.workspaceController.activeBondCandidateResult!.templateValidation
              .errors
              .map((e) => e.code),
          contains('formation.policy_required_excluded_conflict'),
        );

        // Pinned conflict banner is immediately visible at top without scrolling!
        expect(
          find.byKey(const Key('bond_formation_conflicts_banner')),
          findsOneWidget,
        );

        // 800x600 compact check while conflict banner is visible -> zero overflow!
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();

        // Clear conflict by toggling excluded off -> candidates recover!
        deps.workspaceController.toggleBondServantExcluded(DecimalId('702'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bond_formation_conflicts_banner')),
          findsNothing,
        );
        expect(
          deps.workspaceController.activeBondCandidateResult!.hasValidCandidates,
          isTrue,
        );

        // 2) Trigger CE multiset violation: equip 1 owned MLB 9403560 on BOTH owned slot 0 and slot 2!
        deps.workspaceController.updateBondTemplateSlot(
          2,
          TeamSlotSpec(
            slotIndex: 2,
            role: SlotRole.adjustableBond,
            ceId: DecimalId('9403560'),
            ceMlb: true,
            lockCe: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bond_formation_conflicts_banner')),
          findsOneWidget,
        );
        expect(
          deps.workspaceController.activeBondCandidateResult!.templateValidation
              .errors
              .map((e) => e.code),
          contains('formation.ce_instance_insufficient'),
        );

        // Clear slot 2 CE and put 9403560 on SUPPORT slot 1 -> valid!
        deps.workspaceController.updateBondTemplateSlot(
          2,
          TeamSlotSpec(slotIndex: 2, role: SlotRole.adjustableBond),
        );
        deps.workspaceController.updateBondTemplateSlot(
          1,
          TeamSlotSpec(
            slotIndex: 1,
            role: SlotRole.support,
            ceId: DecimalId('9403560'),
            ceMlb: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bond_formation_conflicts_banner')),
          findsNothing,
        );

        // 3) Commit a newer Layer-2 snapshot -> Layer-3 template & policy MUST survive untouched!
        final int savedRev =
            deps.workspaceController.activeBondTemplateState.template.revision;
        deps.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-p302-2',
            accountKey: cn.accountKey,
            serverAtUtc: t2,
            importedAtUtc: t2,
            sourceKind: SnapshotSourceKind.syntheticFixture,
            sourceVersion: 'p3.02',
            dataVersion: '2026.p302.cn',
            completeness: SnapshotCompleteness.complete,
            ownedCards: <SnapshotOwnedCardEntry>[
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('9001'),
                cardKind: OwnedCardKind.craftEssence,
                svtId: DecimalId('9403560'),
                limitCount: 4,
              ),
              SnapshotOwnedCardEntry(
                instanceId: DecimalId('9002'),
                cardKind: OwnedCardKind.craftEssence,
                svtId: DecimalId('9409990'),
                limitCount: 4,
              ),
            ],
            bonds: <SnapshotBondEntry>[
              SnapshotBondEntry(
                bondGroupId: DecimalId('701'),
                svtId: DecimalId('701'),
                status: 2,
                points: const DataPresence<int>.present(72000),
                rank: const DataPresence<int>.present(8),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('702'),
                svtId: DecimalId('702'),
                status: 2,
                points: const DataPresence<int>.present(46000),
                rank: const DataPresence<int>.present(6),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
              SnapshotBondEntry(
                bondGroupId: DecimalId('704'),
                svtId: DecimalId('704'),
                status: 2,
                points: const DataPresence<int>.present(13000),
                rank: const DataPresence<int>.present(5),
                exceedCount: const DataPresence<int>.present(0),
                unlockedMaxRank: const DataPresence<int>.present(10),
              ),
            ],
          ),
          requestContext: RequestContext(accountKey: cn.accountKey, requestId: 2),
        );
        deps.workspaceController.refreshAccounts();
        await tester.pumpAndSettle();

        final TeamTemplate afterSync =
            deps.workspaceController.activeBondTemplateState.template;
        expect(afterSync.revision, equals(savedRev));
        expect(afterSync.slots[0].servantId, equals(DecimalId('701')));
        expect(afterSync.slots[0].isOrderChangeAnchor, isTrue);
        expect(afterSync.slots[4].role, equals(SlotRole.explicitEmpty));
        expect(
          deps.workspaceController.activeBondTemplateState.policy
              .requiredServants,
          contains(DecimalId('702')),
        );

        // Verify persisted revision exists in SQLite Layer 3 (`account_plan_revisions`)!
        final List<AccountPlanRevisionRecord> persistedRevs =
            deps.accountStore!.listPlanRevisions(
          accountKey: cn.accountKey,
          planId: 'bond_team_templates',
        );
        expect(persistedRevs, isNotEmpty);

        // 4) Switch to JP account -> strictly isolated (default clean template, no CN locks!).
        deps.workspaceController.selectAccount(jp.accountKey);
        await tester.pumpAndSettle();
        final TeamTemplate jpTemplate =
            deps.workspaceController.activeBondTemplateState.template;
        expect(jpTemplate.slots[0].servantId, isNull);
        expect(jpTemplate.slots[4].role, equals(SlotRole.adjustableBond));
        expect(
          deps.workspaceController.activeBondTemplateState.policy
              .requiredServants,
          isEmpty,
        );

        // Switch back to CN -> CN Layer-3 template still intact!
        deps.workspaceController.selectAccount(cn.accountKey);
        await tester.pumpAndSettle();
        expect(
          deps.workspaceController.activeBondTemplateState.template.slots[0]
              .servantId,
          equals(DecimalId('701')),
        );

        // Final 800x600 check with full candidate cards rendered -> zero overflow!
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
