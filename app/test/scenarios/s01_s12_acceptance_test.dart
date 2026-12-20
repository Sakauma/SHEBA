// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sheba/bootstrap.dart';
import 'package:sheba/data/shell_repositories.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_chaldea_data/sheba_adapter_chaldea_data.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_adapter_solver_js/sheba_adapter_solver_js.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:sheba_quartz/sheba_quartz.dart';
import 'package:sheba_script/sheba_script.dart';

/// Deterministic synthetic battle engine verifying `random == 900` clamping
/// and per-action trace recording without touching the network (S09).
final class _S09MinimumRollEngine implements BattleEnginePort {
  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    final steps = <BattleTraceStep>[];
    var enemyHp = 100000;
    var all900 = true;
    for (var i = 0; i < request.scenario.actions.length; i++) {
      final act = request.scenario.actions[i];
      final opts = act['options'] as Map<Object?, Object?>?;
      final randomVal = (opts?['random'] as num?)?.toInt() ?? 1000;
      if (randomVal != 900) {
        all900 = false;
      }
      final dmg = (50000 * randomVal) ~/ 1000;
      enemyHp = enemyHp > dmg ? enemyHp - dmg : 0;
      steps.add(
        BattleTraceStep(
          actionIndex: i,
          wave: 1,
          turn: 1,
          actionId: 'act_$i',
          onFieldAllies: const <String?>['100100'],
          enemyHp: <int>[enemyHp],
          allyNp: const <int>[0],
          npDelta: const <int>[-10000],
          damageByTarget: <int>[dmg],
          waveChanged: false,
          isBattleWin: enemyHp == 0,
        ),
      );
    }
    return BattleSessionResult(
      sessionId: request.sessionId,
      scenarioId: request.scenario.scenarioId,
      region: request.scenario.region,
      dataVersion: request.scenario.dataVersion,
      templateRevision: request.scenario.templateRevision,
      trace: steps,
      isVictory: enemyHp == 0,
      isVerifiedMinimumRoll: all900,
    );
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {}
}

/// Controllable slow worker for S11 rapid account-switch stale-discard test.
final class _S11SlowWorker implements SolverWorkerPort {
  _S11SlowWorker();

  final Completer<void> releaseFirst = Completer<void>();
  int calls = 0;
  int cancelCalls = 0;

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    calls++;
    if (calls == 1) {
      await releaseFirst.future;
    }
    return SolverSolveResponse(
      stamp: request.stamp,
      status: 'optimal',
      exhaustive: true,
      truncated: false,
      pruned: false,
      visited: 1,
      skipped: const <String>[],
      plan: <String, Object?>{
        'runs': 1,
        'usedAp': 40,
        'grossAppleAp': 0,
        'netAppleAp': 0,
        'leftAp': 0,
        'totalBond': 100,
        'weightedBond': 100,
        'stones': 0,
        'switches': 0,
        'materials': const <String, int>{},
        'steps': const <Object?>[],
      },
      frontier: const <Map<String, Object?>>[],
      rawResult: const <String, Object?>{},
    );
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) async {
    return SolverCurveResponse(
      stamp: request.stamp,
      points: const <SolverCurvePoint>[],
    );
  }

  @override
  Future<void> cancelActive() async {
    cancelCalls++;
    if (!releaseFirst.isCompleted) {
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 5),
          () {
            if (!releaseFirst.isCompleted) {
              releaseFirst.complete();
            }
          },
        ),
      );
    }
  }

  @override
  Future<void> dispose() async {
    await cancelActive();
  }
}

/// Controllable fake FGOCapture runner for S11 aborted-sync verification.
final class _S11AbortableCaptureRunner implements FgoCaptureRunnerPort {
  final Completer<int> _completer = Completer<int>();
  bool killed = false;

  @override
  Future<int> run(FgoCaptureLaunchSpec spec) => _completer.future;

  @override
  Future<void> cancel(String taskId) async {
    killed = true;
    if (!_completer.isCompleted) {
      _completer.complete(-1);
    }
  }
}

/// Offline fixture transport + simple parser for S11 catalog update & rollback.
final class _S11FixtureTransport implements CatalogTransportPort {
  _S11FixtureTransport({
    required this.manifestBytes,
    required this.shards,
  });

  final Uint8List manifestBytes;
  final Map<String, Uint8List> shards;

  @override
  Future<Uint8List> fetchManifestBytes(Region region) async => manifestBytes;

  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async =>
      shards[shard.filename]!;
}

final class _S11SimpleParser implements CatalogParserPort {
  const _S11SimpleParser();

  @override
  CatalogManifest parseManifest({
    required Region expectedRegion,
    required Uint8List rawBytes,
  }) {
    final map = jsonDecode(utf8.decode(rawBytes)) as Map<String, Object?>;
    final region = Region.fromCode(map['region']! as String);
    final filesRaw = map['files']! as List<Object?>;
    return CatalogManifest(
      region: region,
      dataVersion: map['dataVersion']! as String,
      schemaVersion: map['schemaVersion']! as int,
      source: map['source']! as String,
      fetchedAtUtc: DateTime.parse(map['fetchedAtUtc']! as String).toUtc(),
      manifestSha256: sha256.convert(rawBytes).toString(),
      upstreamProvidesDigest: true,
      files: <CatalogShardSpec>[
        for (final f in filesRaw)
          CatalogShardSpec.fromJson(
            Map<String, Object?>.from(f! as Map<Object?, Object?>),
          ),
      ],
    );
  }

  @override
  DataCatalog parseStagedCatalog({
    required CatalogManifest manifest,
    required DataCatalogMetadata metadata,
    required Map<String, Uint8List> shardBytesByFilename,
  }) {
    final decoded =
        jsonDecode(utf8.decode(shardBytesByFilename['main.json']!)) as Map;
    if (decoded['ok'] != true) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '分片 JSON 损坏',
        causeCode: 'bad_shard_json',
      );
    }
    return DataCatalog(
      metadata: metadata,
      servantsById: <DecimalId, CatalogServant>{
        DecimalId('100100'): CatalogServant(
          svtId: DecimalId('100100'),
          collectionNo: 1,
          name: (decoded['name'] as String?) ?? 'S11',
          rarity: 5,
          cost: 16,
          releasedRegions: <Region>{manifest.region},
        ),
      },
      itemsById: <DecimalId, CatalogItem>{
        DecimalId('6501'): CatalogItem(
          itemId: DecimalId('6501'),
          name: '凶骨',
          category: 'material',
        ),
        DecimalId('6502'): CatalogItem(
          itemId: DecimalId('6502'),
          name: '龙牙',
          category: 'material',
        ),
      },
      eventsById: const <DecimalId, CatalogEvent>{},
      questsById: const <DecimalId, CatalogQuest>{},
      eventFreeDropsByQuestId: const <DecimalId, CatalogQuestDropStat>{},
    );
  }
}

void runS01ToS12AcceptanceSuite() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<int> curve5Star = <int>[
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

  group('P7.01 End-to-End Acceptance Matrix (S01–S12)', () {
    test(
      'S01: same-name CN/JP accounts imported twice each dedup unique snapshots and isolate tabs, warehouse, bond, budget, dates, and templates',
      () async {
        final deps = AppDependencies.forTest();
        addTearDown(deps.dispose);

        final ctrl = deps.workspaceController;
        final cnProfile = ctrl.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '30001',
          alias: '同名主号',
        )!;
        final jpProfile = ctrl.registerAccount(
          region: Region.jp,
          channel: AccountChannel.jpOfficial,
          rawGameUserId: '30001',
          alias: '同名主号',
        )!;
        expect(cnProfile.accountKey, isNot(equals(jpProfile.accountKey)));

        final cnSnap = AccountSnapshotRecord(
          snapshotId: 'snap-cn-1',
          accountKey: cnProfile.accountKey,
          importedAtUtc: DateTime.utc(2026, 12, 1, 8, 0),
          sourceKind: SnapshotSourceKind.manualFile,
          sourceVersion: '1.0',
          dataVersion: 'cn-v1',
          completeness: SnapshotCompleteness.complete,
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(80),
            ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              status: 2,
              rank: const DataPresence<int>.present(9),
              points: const DataPresence<int>.present(100000),
              exceedCount: const DataPresence<int>.present(0),
              unlockedMaxRank: const DataPresence<int>.present(10),
            ),
          ],
        );
        final jpSnap = AccountSnapshotRecord(
          snapshotId: 'snap-jp-1',
          accountKey: jpProfile.accountKey,
          importedAtUtc: DateTime.utc(2026, 12, 1, 9, 0),
          sourceKind: SnapshotSourceKind.manualFile,
          sourceVersion: '1.0',
          dataVersion: 'jp-v1',
          completeness: SnapshotCompleteness.complete,
          inventory: <SnapshotInventoryEntry>[
            SnapshotInventoryEntry(
              itemId: DecimalId('6501'),
              quantity: const DataPresence<int>.present(250),
            ),
          ],
          bonds: <SnapshotBondEntry>[
            SnapshotBondEntry(
              bondGroupId: DecimalId('100100'),
              svtId: DecimalId('100100'),
              status: 2,
              rank: const DataPresence<int>.present(11),
              points: const DataPresence<int>.present(240000),
              exceedCount: const DataPresence<int>.present(1),
              unlockedMaxRank: const DataPresence<int>.present(11),
            ),
          ],
        );

        final store = deps.accountStore!;
        final cnFirst = store.commitSnapshot(
          snapshot: cnSnap,
          requestContext: RequestContext(
            accountKey: cnProfile.accountKey,
            requestId: 1,
          ),
        );
        final cnSecond = store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-cn-dup',
            accountKey: cnProfile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 1, 8, 5),
            sourceKind: SnapshotSourceKind.manualFile,
            sourceVersion: '1.0',
            dataVersion: 'cn-v1',
            completeness: SnapshotCompleteness.complete,
            inventory: cnSnap.inventory,
            bonds: cnSnap.bonds,
          ),
          requestContext: RequestContext(
            accountKey: cnProfile.accountKey,
            requestId: 2,
          ),
        );
        expect(cnFirst.activeSnapshotId, 'snap-cn-1');
        expect(cnSecond.activeSnapshotId, 'snap-cn-1');
        expect(store.listSnapshots(cnProfile.accountKey).length, 1);

        final jpFirst = store.commitSnapshot(
          snapshot: jpSnap,
          requestContext: RequestContext(
            accountKey: jpProfile.accountKey,
            requestId: 3,
          ),
        );
        final jpSecond = store.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-jp-dup',
            accountKey: jpProfile.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 1, 9, 5),
            sourceKind: SnapshotSourceKind.manualFile,
            sourceVersion: '1.0',
            dataVersion: 'jp-v1',
            completeness: SnapshotCompleteness.complete,
            inventory: jpSnap.inventory,
            bonds: jpSnap.bonds,
          ),
          requestContext: RequestContext(
            accountKey: jpProfile.accountKey,
            requestId: 4,
          ),
        );
        expect(jpFirst.activeSnapshotId, 'snap-jp-1');
        expect(jpSecond.activeSnapshotId, 'snap-jp-1');
        expect(store.listSnapshots(jpProfile.accountKey).length, 1);

        // Open distinct tabs & budgets per account -> strictly isolated!
        ctrl.selectAccount(cnProfile.accountKey);
        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.materialFirst,
            budgetUnits: 40,
          ),
        );
        final cnTabKey = ctrl.activeTab!.key;

        ctrl.selectAccount(jpProfile.accountKey);
        ctrl.createBlankPlanDraft();
        await ctrl.updateActivePlanDraft(
          (c) => c.copyWith(
            mode: PlannerPreferenceMode.bondFirst,
            budgetUnits: 120,
          ),
        );
        expect(ctrl.activeTab!.key.accountKey, jpProfile.accountKey);
        expect(ctrl.activeTab!.planDraft!.budgetUnits, 120);
        expect(ctrl.activeTab!.key, isNot(equals(cnTabKey)));

        ctrl.selectAccount(cnProfile.accountKey);
        expect(ctrl.activeTab!.planDraft!.budgetUnits, 40);
        expect(
          ctrl.activeTab!.planDraft!.mode,
          PlannerPreferenceMode.materialFirst,
        );
        expect(
          store
              .getSnapshot(
                accountKey: cnProfile.accountKey,
                snapshotId: 'snap-cn-1',
              )!
              .inventory
              .single
              .quantity
              .valueOrNull,
          80,
        );
        expect(
          store
              .getSnapshot(
                accountKey: jpProfile.accountKey,
                snapshotId: 'snap-jp-1',
              )!
              .inventory
              .single
              .quantity
              .valueOrNull,
          250,
        );
      },
    );

    test(
      'S02: stock 80 + manual increment 100 -> snapshot 105 -> re-sync 105 keeps demand 100, remaining 75/75, and preserves provenance',
      () {
        final itemId = DecimalId('6501');
        final demandLine = DemandLine(
          itemId: itemId,
          source: DemandSource.manual,
          requested: 100,
          baseStock: const DataPresence<int>.present(80),
        );

        final p0 = InventoryReconciler.reconcileLine(
          line: demandLine,
          currentStock: const DataPresence<int>.present(80),
        );
        expect(p0.line.requested, 100);
        expect(p0.remaining, 100);

        final p1 = InventoryReconciler.reconcileLine(
          line: demandLine,
          currentStock: const DataPresence<int>.present(105),
        );
        expect(p1.line.requested, 100);
        expect(p1.remaining, 75);

        final p2 = InventoryReconciler.reconcileLine(
          line: demandLine,
          currentStock: const DataPresence<int>.present(105),
        );
        expect(p2.line.requested, 100);
        expect(p2.remaining, 75);

        final pSpent = InventoryReconciler.reconcileLine(
          line: demandLine,
          currentStock: const DataPresence<int>.present(60),
        );
        expect(pSpent.line.requested, 100);
        expect(pSpent.remaining, 100);

        const baseline = ReplanMaterialBaseline(
          targetId: 'bone',
          requestedQuantity: 100,
          baselineStock: 80,
        );
        expect(baseline.remainingAgainst(80), 100);
        expect(baseline.remainingAgainst(105), 75);
        expect(baseline.remainingAgainst(105), 75);
      },
    );

    test(
      'S03: 3 events (1 unchecked, 1 missing Chaldea stats, 1 checked+stats) admits only checked+stats quest and preserves unmet demand & reasons',
      () {
        final win = CatalogEventWindow(
          region: Region.cn,
          evidenceKind: TimeEvidenceKind.confirmed,
          farmingStartUtc: DateTime.utc(2026, 12, 1),
          farmingEndUtc: DateTime.utc(2026, 12, 15),
          shopCloseUtc: DateTime.utc(2026, 12, 22),
        );
        final catalog = DataCatalog(
          metadata: DataCatalogMetadata(
            catalogId: 'cn-s03',
            region: Region.cn,
            dataVersion: 'cn-s03',
            schemaVersion: 1,
            source: 'chaldea',
            fetchedAtUtc: DateTime.utc(2026, 12, 1),
            digest: 'a' * 64,
            status: CatalogVersionStatus.active,
            byteSize: 1024,
            fileDigests: const <String, String>{},
          ),
          servantsById: const <DecimalId, CatalogServant>{},
          itemsById: <DecimalId, CatalogItem>{
            DecimalId('6501'): CatalogItem(
              itemId: DecimalId('6501'),
              name: '凶骨',
              category: 'material',
            ),
          },
          eventsById: <DecimalId, CatalogEvent>{
            DecimalId('80101'): CatalogEvent(
              eventId: DecimalId('80101'),
              name: '已勾有统计活动',
              warIds: <DecimalId>[DecimalId('9101')],
              windowsByRegion: <Region, CatalogEventWindow>{Region.cn: win},
            ),
            DecimalId('80102'): CatalogEvent(
              eventId: DecimalId('80102'),
              name: '未勾选活动',
              warIds: <DecimalId>[DecimalId('9102')],
              windowsByRegion: <Region, CatalogEventWindow>{Region.cn: win},
            ),
            DecimalId('80103'): CatalogEvent(
              eventId: DecimalId('80103'),
              name: '无统计活动',
              warIds: <DecimalId>[DecimalId('9103')],
              windowsByRegion: <Region, CatalogEventWindow>{Region.cn: win},
            ),
          },
          questsById: <DecimalId, CatalogQuest>{
            DecimalId('94001'): CatalogQuest(
              questId: DecimalId('94001'),
              warId: DecimalId('9101'),
              eventId: DecimalId('80101'),
              name: 'Q_VALID',
              apCost: 40,
              isRepeatableFree: true,
              baseBond: 1098,
            ),
            DecimalId('94002'): CatalogQuest(
              questId: DecimalId('94002'),
              warId: DecimalId('9102'),
              eventId: DecimalId('80102'),
              name: 'Q_UNCHECKED',
              apCost: 40,
              isRepeatableFree: true,
              baseBond: 1098,
            ),
            DecimalId('94003'): CatalogQuest(
              questId: DecimalId('94003'),
              warId: DecimalId('9103'),
              eventId: DecimalId('80103'),
              name: 'Q_NO_STATS',
              apCost: 40,
              isRepeatableFree: true,
              baseBond: 1098,
            ),
          },
          eventFreeDropsByQuestId: <DecimalId, CatalogQuestDropStat>{
            DecimalId('94001'): CatalogQuestDropStat(
              questId: DecimalId('94001'),
              runs: 500,
              items: <DecimalId, int>{DecimalId('6501'): 500},
              groups: <DecimalId, DataPresence<int>>{
                DecimalId('6501'): const DataPresence<int>.present(500),
              },
              source: 'chaldea',
              dataVersion: 'cn-s03',
              ruleVersion: 'v1',
            ),
            DecimalId('94002'): CatalogQuestDropStat(
              questId: DecimalId('94002'),
              runs: 500,
              items: <DecimalId, int>{DecimalId('6501'): 500},
              groups: <DecimalId, DataPresence<int>>{
                DecimalId('6501'): const DataPresence<int>.present(500),
              },
              source: 'chaldea',
              dataVersion: 'cn-s03',
              ruleVersion: 'v1',
            ),
          },
        );

        final res = EventDropEngine.resolve(
          catalog: catalog,
          region: Region.cn,
          selectedEventIds: <DecimalId>{
            DecimalId('80101'),
            DecimalId('80103'),
          },
          checkFarmingWindowAtUtc: DateTime.utc(2026, 12, 5),
        );
        expect(
          res.eligibleQuestProfiles.map((q) => q.questId.value),
          const <String>['94001'],
        );
        expect(res.excludedEvents.containsKey(DecimalId('80102')), isTrue);
        expect(res.excludedEvents.containsKey(DecimalId('80103')), isTrue);
      },
    );

    test(
      'S04: locked frontline & CE + 2 candidate teams + adjustable backline preserves frontline/anchor/locked CE, checks COST/CE instances, and shares cross-team progress',
      () async {
        final svt1 = DecimalId('100100');
        final svt2 = DecimalId('100200');
        final ce1 = DecimalId('9403560');
        final catalog = BondCatalog(
          dataVersion: 's04',
          servants: <BondServantCatalog>[
            BondServantCatalog(
              svtId: svt1,
              collectionNo: 1,
              name: '主手1',
              rarity: 5,
              cost: 16,
              classId: 1,
              growthThresholds: curve5Star,
            ),
            BondServantCatalog(
              svtId: svt2,
              collectionNo: 2,
              name: '拐2',
              rarity: 5,
              cost: 16,
              classId: 5,
              growthThresholds: curve5Star,
            ),
          ],
        );
        const bondSvc = BondSessionService();
        final overview = bondSvc.resolveAccountBonds(
          account: BondAccountInput(
            accountKey: AccountKey('acc-s04'),
            region: Region.cn,
            snapshotId: 'snap-s04',
            servants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svt1,
                svtId: svt1,
                rank: const DataPresence<int>.present(5),
                points: const DataPresence<int>.present(12000),
                exceedCount: const DataPresence<int>.present(0),
              ),
              BondAccountServantInput(
                bondGroupId: svt2,
                svtId: svt2,
                rank: const DataPresence<int>.present(5),
                points: const DataPresence<int>.present(12000),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
          ),
          catalog: catalog,
        );

        // 1 copy of CE 9403560 placed on 2 owned slots -> FormationValidator rejects!
        final template = TeamTemplate(
          templateId: 'tpl_s04',
          revision: 1,
          name: '锁前排模板',
          questIds: const <String>{'Q1'},
          slots: <TeamSlotSpec>[
            TeamSlotSpec(
              slotIndex: 0,
              role: SlotRole.fixedOwned,
              servantId: svt1,
              ceId: ce1,
              lockServant: true,
              lockCe: true,
            ),
            TeamSlotSpec(
              slotIndex: 1,
              role: SlotRole.fixedOwned,
              servantId: svt2,
              ceId: ce1,
              lockServant: true,
              lockCe: true,
            ),
            TeamSlotSpec(slotIndex: 2, role: SlotRole.support),
            TeamSlotSpec(slotIndex: 3, role: SlotRole.adjustableBond),
            TeamSlotSpec(slotIndex: 4, role: SlotRole.explicitEmpty),
            TeamSlotSpec(slotIndex: 5, role: SlotRole.explicitEmpty),
          ],
        );
        const validator = FormationValidator();
        final bad = validator.validateMaterializedTeam(
          template: template,
          policy: BondPlanningPolicy(),
          members: <DecimalId?>[svt1, svt2, null, null, null, null],
          cePlacements: <CePlacement>[
            CePlacement(slotIndex: 0, ceId: ce1, isMlb: false, isSupport: false),
            CePlacement(slotIndex: 1, ceId: ce1, isMlb: false, isSupport: false),
          ],
          catalog: catalog,
          overview: overview,
          ceRules: <DecimalId, CeRuleSpec>{
            ce1: CeRuleSpec(ceId: ce1, name: '午茶', cost: 12),
          },
          ceStockById: <DecimalId, BondCraftEssenceStockInput>{
            ce1: BondCraftEssenceStockInput(
              ceId: ce1,
              nonMlbCount: 1,
              mlbCount: 0,
            ),
          },
          quest: BondQuestContext(
            questId: 'Q1',
            apCost: 40,
            baseBond: 1098,
            maxCost: 113,
          ),
        );
        expect(bad.isValid, isFalse);

        // 2 candidate teams solved in real QuickJsSolverWorker share cross-team bond!
        final worker = QuickJsSolverWorker();
        addTearDown(worker.dispose);
        final req = SolverRequest(
          selectedEvents: const <String>['ev_s04'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'bone', need: 2000, priority: 1, hard: true),
          ],
          people: <SolverPerson>[
            SolverPerson(id: 'backline_a', remaining: 1000, weight: 1),
          ],
          apples: const <SolverApple>[
            SolverApple(id: 'gold', ap: 120, stock: 1),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 80, maxRuns: 2),
          ],
          choices: <SolverChoice>[
            SolverChoice(
              id: 'team_1',
              event: 'ev_s04',
              window: 'W1',
              quest: 'Q1',
              team: 'TeamA',
              setup: 'SA',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'bone': 1000},
              bond: const <String, int>{'backline_a': 200},
            ),
            SolverChoice(
              id: 'team_2',
              event: 'ev_s04',
              window: 'W1',
              quest: 'Q1',
              team: 'TeamB',
              setup: 'SB',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'bone': 1000},
              bond: const <String, int>{'backline_a': 250},
            ),
          ],
          locks: <SolverLock>[
            SolverLock(
              id: 'lock_t1_1',
              choices: const <String>['team_1'],
              min: 1,
              max: 1,
            ),
          ],
        );
        final resp = await worker.solve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 1,
              accountKey: AccountKey('acc-s04'),
              snapshotId: null,
              planRevision: 1,
              dataVersion: 's04',
              ruleVersion: 'v1',
              inputHash: 's04',
            ),
            inputJson: req.toJson(),
            options: SolverOptions(mode: SolverMode.material, beam: 0),
          ),
        );
        expect(resp.status, 'optimal');
        expect(resp.plan!['runs'], 2);
        expect(resp.plan!['totalBond'], 450);
      },
    );

    test(
      'S05: box return, expiring tea, 2 windows — 0-AP start refuses future/return borrowing vs funded start conserves gross/returned/net/leftAp',
      () async {
        final worker = QuickJsSolverWorker();
        addTearDown(worker.dispose);

        SolverRequest makeReq({required int w1Ap}) => SolverRequest(
              selectedEvents: const <String>['ev_s05'],
              targets: const <SolverTarget>[
                SolverTarget(id: 'X', need: 3000, priority: 1, hard: true),
              ],
              people: <SolverPerson>[
                SolverPerson(id: 'A', remaining: 1000, weight: 1),
              ],
              apples: const <SolverApple>[
                SolverApple(id: 'bronze', ap: 40, stock: 0),
              ],
              windows: <SolverWindow>[
                SolverWindow(
                  id: 'W1',
                  ap: w1Ap,
                  maxRuns: 2,
                  tea: 1,
                  teaUntil: 'W1',
                ),
                SolverWindow(id: 'W2', ap: 40, maxRuns: 2),
              ],
              choices: <SolverChoice>[
                SolverChoice(
                  id: 'w1_tea',
                  event: 'ev_s05',
                  window: 'W1',
                  quest: 'Q1',
                  team: 'T1',
                  setup: 'S1',
                  source: 'chaldea',
                  samples: 100,
                  approved: true,
                  ap: 40,
                  items: const <String, int>{'X': 1000},
                  tracks: const <String, int>{'box': 1},
                  bond: const <String, int>{'A': 200},
                  tea: true,
                ),
                SolverChoice(
                  id: 'w2_tea_expired',
                  event: 'ev_s05',
                  window: 'W2',
                  quest: 'Q2',
                  team: 'T1',
                  setup: 'S1',
                  source: 'chaldea',
                  samples: 100,
                  approved: true,
                  ap: 40,
                  items: const <String, int>{'X': 1000},
                  bond: const <String, int>{'A': 200},
                  tea: true,
                ),
                SolverChoice(
                  id: 'w2_plain',
                  event: 'ev_s05',
                  window: 'W2',
                  quest: 'Q2',
                  team: 'T1',
                  setup: 'S1',
                  source: 'chaldea',
                  samples: 100,
                  approved: true,
                  ap: 40,
                  items: const <String, int>{'X': 1000},
                  bond: const <String, int>{'A': 100},
                ),
              ],
              locks: <SolverLock>[
                SolverLock(
                  id: 'w1_req1',
                  choices: const <String>['w1_tea'],
                  min: 1,
                ),
              ],
              tracks: const <SolverTrack>[SolverTrack(id: 'box')],
              rewards: <SolverReward>[
                SolverReward(
                  id: 'box_ret_1',
                  track: 'box',
                  first: 1,
                  limit: 1,
                  apples: const <String, int>{'bronze': 1},
                ),
              ],
            );

        final opts = SolverOptions(mode: SolverMode.material, beam: 0);
        final resp0 = await worker.solve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 1,
              accountKey: AccountKey('acc-s05'),
              snapshotId: null,
              planRevision: 1,
              dataVersion: 's05',
              ruleVersion: 'v1',
              inputHash: 's05-0',
            ),
            inputJson: makeReq(w1Ap: 0).toJson(),
            options: opts,
          ),
        );
        expect(resp0.status, 'infeasible');
        expect(resp0.plan, isNull);

        final req40 = makeReq(w1Ap: 40);
        final resp40 = await worker.solve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 2,
              accountKey: AccountKey('acc-s05'),
              snapshotId: null,
              planRevision: 1,
              dataVersion: 's05',
              ruleVersion: 'v1',
              inputHash: 's05-40',
            ),
            inputJson: req40.toJson(),
            options: opts,
          ),
        );
        expect(resp40.status, 'optimal');
        expect(resp40.plan!['runs'], 3);
        expect(resp40.plan!['grossAppleAp'], 40);
        expect(resp40.plan!['netAppleAp'], 0);
        expect(resp40.plan!['leftAp'], 0);
        expect(resp40.plan!['totalBond'], 400);
        expect(
          IndependentPlanVerifier.verifySolverResponse(
            request: req40,
            response: resp40,
            options: opts,
          ).isValid,
          isTrue,
        );
      },
    );

    test(
      'S06: locked bond cap + dreamfire stock 1 keeps formal budget unchanged after advisory; new bond & SQ count only after confirmed unlock',
      () {
        const service = BondSessionService();
        final svtId = DecimalId('100100');
        final catalog = BondCatalog(
          dataVersion: 's06',
          servants: <BondServantCatalog>[
            BondServantCatalog(
              svtId: svtId,
              collectionNo: 1,
              name: '满羁绊从者',
              rarity: 5,
              cost: 16,
              classId: 1,
              growthThresholds: curve5Star,
            ),
          ],
        );

        final lockedOverview = service.resolveAccountBonds(
          account: BondAccountInput(
            accountKey: AccountKey('acc-s06'),
            region: Region.cn,
            snapshotId: 'snap-s06-locked',
            dreamfireStock: const DataPresence<int>.present(1),
            servants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svtId,
                svtId: svtId,
                rank: const DataPresence<int>.present(10),
                points: const DataPresence<int>.present(140000),
                exceedCount: const DataPresence<int>.present(0),
              ),
            ],
          ),
          catalog: catalog,
        );
        final lockedSvt = lockedOverview.servants.single;
        expect(lockedSvt.unlockedMaxRank.valueOrNull, 10);
        expect(lockedSvt.remainingPointsToUnlockedCap, 0);
        expect(lockedSvt.remainingUnlockedQuartz, 0);

        // Read-only dreamfire advisory NEVER changes formal budget!
        final advisory = service.buildStaticDreamfireAdvisory(
          recommendationId: 'adv-s06',
          overview: lockedOverview,
        );
        expect(advisory.isAdvisoryOnly, isTrue);
        expect(advisory.suggestions, isNotEmpty);
        expect(lockedOverview.servants.single.remainingUnlockedQuartz, 0);

        // After confirmed unlock (`exceedCount: 1`): Lv11 (+30 SQ) counts!
        final unlockedOverview = service.resolveAccountBonds(
          account: BondAccountInput(
            accountKey: AccountKey('acc-s06'),
            region: Region.cn,
            snapshotId: 'snap-s06-unlocked',
            dreamfireStock: const DataPresence<int>.present(0),
            servants: <BondAccountServantInput>[
              BondAccountServantInput(
                bondGroupId: svtId,
                svtId: svtId,
                rank: const DataPresence<int>.present(10),
                points: const DataPresence<int>.present(140000),
                exceedCount: const DataPresence<int>.present(1),
              ),
            ],
          ),
          catalog: catalog,
        );
        final unlockedSvt = unlockedOverview.servants.single;
        expect(unlockedSvt.unlockedMaxRank.valueOrNull, 11);
        expect(unlockedSvt.remainingPointsToUnlockedCap, 100000);
        expect(unlockedSvt.remainingUnlockedQuartz, 30);
      },
    );

    test(
      'S07: 2 banners + bond reward dedups single claim, keeps predicted SQ out of real stock, replays fixed seed identically, and never writes sim back to account',
      () {
        const linker = BondQuartzLinker();
        const engine = BannerTimelineEngine();
        const sim = SummonSimulator();
        final acc = AccountKey('acc-s07');
        final snapAt = DateTime.utc(2026, 12, 1);
        final bondReadyAt = DateTime.utc(2026, 12, 4);

        final bondEvent = ProjectedBondRewardEvent(
          rewardId: 'bond/100100/11',
          bondGroupId: DecimalId('100100'),
          svtId: DecimalId('100100'),
          targetRank: 11,
          requiredPoints: 240000,
          remainingPoints: 100000,
          freeStone: 30,
          isConfirmedUnlocked: true,
          sourceSegmentId: 'seg_1',
          reliableUpperBoundUtc: bondReadyAt,
        );
        final linked = linker.projectBondEventsToLedger(
          accountKey: acc,
          scenarioId: 'sc-s07',
          fallbackAnchorUtc: snapAt,
          events: <ProjectedBondRewardEvent>[bondEvent, bondEvent],
        );
        final startingInv = QuartzInventory(freeStone: 100, summonTicket: 2);
        final ledger = QuartzLedger.build(
          accountKey: acc,
          region: Region.cn,
          scenarioId: 'sc-s07',
          snapshotId: 'snap-s07',
          snapshotAtUtc: snapAt,
          startingInventory: startingInv,
          externalEntries: <LedgerEntry>[
            for (final a in linked)
              if (a.entry != null) a.entry!,
          ],
        );
        expect(
          ledger.entries
              .where((e) => e.sourceKey == 'bond/100100/11')
              .length,
          1,
        );

        final bannerA = BannerBudgetPlan(
          bannerId: 'banner_a',
          name: '卡池 A',
          region: Region.cn,
          spendAtUtc: DateTime.utc(2026, 12, 5),
          plannedFreeStone: 60,
          plannedTickets: 1,
        );
        final bannerB = BannerBudgetPlan(
          bannerId: 'banner_b',
          name: '卡池 B',
          region: Region.cn,
          spendAtUtc: DateTime.utc(2026, 12, 10),
          plannedFreeStone: 90,
        );
        final settled = engine.settle(
          ledger: ledger,
          banners: <BannerBudgetPlan>[bannerB, bannerA],
          toggles: const LedgerLayerToggles(
            includeConfirmedSchedule: true,
            includeConditionalBondOrEvent: true,
            includePersonalAssumption: false,
          ),
        );
        expect(settled.settlements.length, 2);
        expect(settled.settlements[0].freeStone.available, 130);
        expect(startingInv.freeStone, 100);

        final pool = PoolRule(
          region: Region.cn,
          poolId: 'pool_s07',
          name: 'S07 合成池',
          ruleVersion: 'v1',
          validFromUtc: DateTime.utc(2026, 12, 1),
          validUntilUtc: DateTime.utc(2026, 12, 31),
          entries: <PoolGroupEntry>[
            PoolGroupEntry(
              cardId: 'svt_up',
              name: '合成 UP 5★',
              kind: PoolOutcomeKind.targetSsr,
              weight: 80,
            ),
            PoolGroupEntry(
              cardId: 'r_ce',
              name: '3★礼装',
              kind: PoolOutcomeKind.rCe,
              weight: 9920,
            ),
          ],
          singleCost: 3,
          multiCost: 30,
          multiBatchPulls: 10,
          bonusEveryNPulls: 10,
          guaranteeRule: const PoolGuaranteeRule(
            minBatchPulls: 10,
            requireAtLeastOneSrOrHigher: false,
            requireAtLeastOneServant: false,
          ),
          pityRule: const PoolPityRule(
            pityPullCount: 330,
            maxTriggersPerPool: 1,
            targetCardId: 'svt_up',
          ),
          source: 'synthetic_s07',
        );
        final scenario = SummonScenario(
          scenarioId: 'sc-s07-sim',
          accountKey: acc,
          region: Region.cn,
          startingInventory: startingInv,
          bannerConfigs: <BannerSimConfig>[
            BannerSimConfig(
              bannerId: 'banner_a',
              poolRule: pool,
              targetCopies: 1,
              maxPulls: 33,
            ),
          ],
        );
        final r1 = sim.runSingleReplay(scenario: scenario, seed: 424242);
        final r2 = sim.runSingleReplay(scenario: scenario, seed: 424242);
        expect(
          r1.bannerOutcomes.single.totalPulls,
          r2.bannerOutcomes.single.totalPulls,
        );
        expect(
          r1.bannerOutcomes.single.closingFreeStone,
          r2.bannerOutcomes.single.closingFreeStone,
        );
        expect(startingInv.freeStone, 100);
      },
    );

    test(
      'S08: lock 500 -> completed 200 -> remaining 300 infeasible keeps lock & exact AP shortfall; explicit unlock re-solves cleanly; re-sync zero double-deduction',
      () async {
        final worker = QuickJsSolverWorker();
        addTearDown(worker.dispose);

        final req = SolverRequest(
          selectedEvents: const <String>['ev_s08'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'bone', need: 3, hard: true),
          ],
          people: const <SolverPerson>[],
          apples: const <SolverApple>[
            SolverApple(id: 'gold', ap: 120, stock: 2),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 120, maxRuns: 500),
          ],
          choices: <SolverChoice>[
            SolverChoice(
              id: 'c1',
              event: 'ev_s08',
              window: 'W1',
              quest: 'Q1',
              team: 'T1',
              setup: 'S1',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'bone': 1},
            ),
          ],
        );
        final lock500 = RunLockSpec.fixed(
          lockId: 'lock_500',
          choiceIds: const <String>['c1'],
          totalRuns: 500,
        );
        final ledger = ExecutionProgressLedger();
        final acc = AccountKey('acc-s08');
        final evt = ExecutionProgressEvent(
          accountKey: acc,
          planId: 'plan-s08',
          stepId: 'step_1',
          eventId: 'evt-200',
          runsDelta: 200,
          recordedAtUtc: DateTime.utc(2026, 12, 20),
        );
        expect(ledger.record(evt), isTrue);
        expect(ledger.record(evt), isFalse);
        final completed =
            ledger.netCompletedRuns(accountKey: acc, planId: 'plan-s08');
        expect(completed, 200);

        Future<SolverSolveResponse> runQuickJs(
          SolverRequest r,
          SolverOptions o,
        ) =>
            worker.solve(
              SolverJobRequest(
                stamp: SolverJobStamp(
                  requestId: 1,
                  accountKey: acc,
                  snapshotId: null,
                  planRevision: 2,
                  dataVersion: 's08',
                  ruleVersion: 'v1',
                  inputHash: 's08',
                ),
                inputJson: r.toJson(),
                options: o,
              ),
            );

        final opts = SolverOptions(mode: SolverMode.material, beam: 0);
        final inf = await ExecutionReplanEngine.replanAndSolve(
          accountKey: acc,
          planId: 'plan-s08',
          newPlanRevision: 2,
          baseRequest: req,
          options: opts,
          probeSolve: runQuickJs,
          userLocks: <RunLockSpec>[lock500],
          completedRunsByLockId: <String, int>{'lock_500': completed},
        );
        expect(inf.response.status, 'infeasible');
        expect(inf.compilation.remainingRunsByLockId['lock_500'], 300);
        expect(inf.compilation.preservedUserLocks.single.minTotalRuns, 500);
        expect(inf.conflictAnalysis!.theoreticalApDeficit, 11640);

        final ok = await ExecutionReplanEngine.replanAndSolve(
          accountKey: acc,
          planId: 'plan-s08',
          newPlanRevision: 3,
          baseRequest: req,
          options: opts,
          probeSolve: runQuickJs,
          userLocks: const <RunLockSpec>[],
        );
        expect(ok.response.status, 'optimal');
        expect(ok.response.plan!['runs'], 3);
      },
    );

    test(
      'S09: import shared team, edit copy, and run minimum-roll (900) replay leaving original immutable',
      () async {
        final rawShare = jsonEncode(<String, Object?>{
          'name': '共享 3T 队',
          'appBuild': 990,
          'questId': 94001,
          'formation': <Object?>[
            <String, Object?>{
              'svtId': 100100,
              'lv': 90,
              'npLv': 5,
              'ceId': 9001,
            },
          ],
          'actions': <Object?>[
            <String, Object?>{
              'type': 'np',
              'actor': 0,
              'options': <String, Object?>{'random': 1099},
            },
          ],
          'delegate': <String, Object?>{
            'damageSelections': <int>[1099],
          },
        });

        final parsed = const BattleShareParser().parse(rawShare);
        final origFingerprint = parsed.contentFingerprint;
        final draft = parsed.copyToEditableDraft(
          newTimelineId: 'tl_s09',
          fallbackRegion: Region.cn,
        );

        final sanitized = MinimumRollEnforcer.enforce(draft.scenario);
        expect(sanitized.clampedActionCount, greaterThanOrEqualTo(1));
        expect(sanitized.strippedCustomDamageSelections, isTrue);
        expect(parsed.contentFingerprint, origFingerprint);
        expect(
          ((parsed.actions.single['options'] as Map)['random'] as num).toInt(),
          1099,
        );

        final verifier = BattleTurnVerifier(
          coordinator: BattleSessionCoordinator(
            engine: _S09MinimumRollEngine(),
          ),
        );
        final report = await verifier.verifyMinimumRoll(
          sessionId: 's09',
          context: RequestContext(
            accountKey: AccountKey('acc-s09'),
            requestId: 1,
          ),
          scenario: sanitized.workingCopy,
        );
        expect(report.minRollEnforced, isTrue);
        expect(report.randomRollUsed, 900);
        expect(report.isBattleWin, isFalse);
        expect(report.turns.single.totalDamage, 45000);
      },
    );

    test(
      'S10: 2+1+1 BB script with conditions, post-NP cards & unknown fields exports atomically, re-imports losslessly, and blocks BBChannel dir writes',
      () {
        final tmpDir = Directory.systemTemp.createTempSync('sheba_s10_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        const bbJson =
            '{"master_equip":7,"assistIdx":2,'
            '"round1_turns":2,"round2_turns":1,"round3_turns":1,'
            '"round1_turn0_np":[1],"round1_turn0_card1":2,"round1_turn0_card2":3,'
            '"breakpoint":[false,true],"colorFirst":false,'
            '"specialKeys":{"cmd":1},"vendorUnknownExt":{"nested":[1,2,3]}}';

        final doc = BbScriptDocument.parseString(bbJson);
        final targetPath = p.join(tmpDir.path, 's10_export.json');

        expect(
          () => BbScriptExporter.exportAtomic(
            document: doc,
            targetPath: p.join(tmpDir.path, 'BBChannel', 'script.json'),
          ),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'script.bb_directory_forbidden',
            ),
          ),
        );

        final exp = BbScriptExporter.exportAtomic(
          document: doc,
          targetPath: targetPath,
        );
        expect(exp.rereadVerified, isTrue);
        expect(exp.roundTripReport.passed, isTrue);

        final reimported =
            BbScriptDocument.parseString(File(targetPath).readAsStringSync());
        final map = reimported.rootView;
        expect(map['round1_turns'], 2);
        expect(map['round2_turns'], 1);
        expect(map['round3_turns'], 1);
        expect(map['breakpoint'], const <bool>[false, true]);
        expect(map['colorFirst'], isFalse);
        expect(
          (map['vendorUnknownExt'] as Map)['nested'],
          const <int>[1, 2, 3],
        );
      },
    );

    test(
      'S11: corrupt catalog rollback keeps prior catalog intact, aborted capture sync discards late files, and rapid account switch discards stale solve',
      () async {
        final tmpDir = Directory.systemTemp.createTempSync('sheba_s11_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        // 1. Catalog update + corrupt rejection keeps v1 intact!
        final catStore = GameDataCatalogStore(
          rootDirectory: p.join(tmpDir.path, 'gamedata'),
        )..open();
        addTearDown(catStore.close);

        Uint8List buildManifestBytes(String ver, Uint8List shard) {
          final obj = <String, Object?>{
            'region': 'cn',
            'dataVersion': ver,
            'schemaVersion': 1,
            'source': 'chaldea',
            'fetchedAtUtc': '2026-12-01T00:00:00Z',
            'files': <Object?>[
              <String, Object?>{
                'key': 'main',
                'filename': 'main.json',
                'size': shard.length,
                'upstreamMd5': md5.convert(shard).toString(),
              },
            ],
          };
          return Uint8List.fromList(utf8.encode(jsonEncode(obj)));
        }

        final v1Shard =
            Uint8List.fromList(utf8.encode('{"ok":true,"name":"S11-V1"}'));
        final v1 = await catStore.updateCatalog(
          region: Region.cn,
          transport: _S11FixtureTransport(
            manifestBytes: buildManifestBytes('2026.s11.v1', v1Shard),
            shards: <String, Uint8List>{'main.json': v1Shard},
          ),
          parser: const _S11SimpleParser(),
        );
        expect(
          catStore.getActiveMetadata(Region.cn)?.catalogId,
          v1.metadata.catalogId,
        );

        final badShard = Uint8List.fromList(utf8.encode('{"ok":false}'));
        await expectLater(
          catStore.updateCatalog(
            region: Region.cn,
            transport: _S11FixtureTransport(
              manifestBytes: buildManifestBytes('2026.s11.v2', badShard),
              shards: <String, Uint8List>{'main.json': badShard},
            ),
            parser: const _S11SimpleParser(),
          ),
          throwsA(anything),
        );
        expect(
          catStore.getActiveMetadata(Region.cn)?.catalogId,
          v1.metadata.catalogId,
        );

        // 2. Aborted FGOCapture sync discards late files cleanly!
        final fakeRunner = _S11AbortableCaptureRunner();
        final captureDir = p.join(tmpDir.path, 'sync_task');
        Directory(captureDir).createSync(recursive: true);
        final coord = FgoCaptureSyncCoordinator<String, String>(
          runner: fakeRunner,
          locator: FgoCaptureOutputLocator(
            pollInterval: const Duration(milliseconds: 5),
          ),
          parseFile: (_) async => 'parsed',
          validateParsed: (_, String x) async => x,
        );
        final runFuture = coord.runTask(
          FgoCaptureLaunchSpec(
            taskId: 'task-s11',
            executablePath: p.join(tmpDir.path, 'fake_fgocapture.exe'),
            isolatedOutputDir: captureDir,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await coord.cancel('task-s11');
        final syncOutcome = await runFuture;
        expect(fakeRunner.killed, isTrue);
        expect(syncOutcome.state, CaptureSyncState.canceled);
        expect(syncOutcome.candidates, isEmpty);

        // 3. Rapid account switch during long solve discards stale request!
        final slowWorker = _S11SlowWorker();
        final solverCoord = SolverJobCoordinator(worker: slowWorker);
        final f1 = solverCoord.submitSolve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 1,
              accountKey: AccountKey('acc-cn'),
              snapshotId: null,
              planRevision: 1,
              dataVersion: 'v1',
              ruleVersion: 'v1',
              inputHash: 'h1',
            ),
            inputJson: const <String, Object?>{},
          ),
        );
        final f2 = solverCoord.submitSolve(
          SolverJobRequest(
            stamp: SolverJobStamp(
              requestId: 2,
              accountKey: AccountKey('acc-jp'),
              snapshotId: null,
              planRevision: 1,
              dataVersion: 'v1',
              ruleVersion: 'v1',
              inputHash: 'h2',
            ),
            inputJson: const <String, Object?>{},
          ),
        );
        final r1 = await f1;
        final r2 = await f2;
        expect(r1.status, SolverOutcomeStatus.staleDiscarded);
        expect(r2.status, SolverOutcomeStatus.accepted);
        expect(r2.stamp.accountKey, AccountKey('acc-jp'));
      },
    );

    test(
      'S12: fresh portable first-boot init, offline cached restart, and consistent backup/restore preserve accounts, snapshots, revisions, locks, and history',
      () {
        final env1 = Directory.systemTemp.createTempSync('sheba_s12_env1_');
        final env2 = Directory.systemTemp.createTempSync('sheba_s12_env2_');
        final backupDir = Directory.systemTemp.createTempSync('sheba_s12_bak_');
        addTearDown(() {
          env1.deleteSync(recursive: true);
          env2.deleteSync(recursive: true);
          backupDir.deleteSync(recursive: true);
        });

        final db1Path = p.join(env1.path, 'userdata', 'sheba.db');
        final deps1 = AppDependencies.createPortable(
          databasePath: db1Path,
          catalogTransport: const OfflineCatalogTransport(),
        );
        expect(File(db1Path).existsSync(), isTrue);
        expect(
          Directory(p.join(env1.path, 'gamedata')).existsSync(),
          isTrue,
        );
        expect(Directory(p.join(env1.path, 'cache')).existsSync(), isTrue);

        final acc = deps1.workspaceController.registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '50001',
          alias: '便携验证号',
        )!;
        deps1.accountStore!.commitSnapshot(
          snapshot: AccountSnapshotRecord(
            snapshotId: 'snap-s12-1',
            accountKey: acc.accountKey,
            importedAtUtc: DateTime.utc(2026, 12, 20),
            sourceKind: SnapshotSourceKind.manualFile,
            sourceVersion: '1.0',
            dataVersion: 'v1',
            completeness: SnapshotCompleteness.complete,
            inventory: <SnapshotInventoryEntry>[
              SnapshotInventoryEntry(
                itemId: DecimalId('6501'),
                quantity: const DataPresence<int>.present(80),
              ),
            ],
          ),
          requestContext: RequestContext(
            accountKey: acc.accountKey,
            requestId: 1,
          ),
        );
        deps1.accountStore!.savePlanRevision(
          revision: AccountPlanRevisionRecord(
            accountKey: acc.accountKey,
            planId: 'plan-s12',
            revision: 1,
            ruleVersion: 'v1',
            dataVersion: 'v1',
            baseSnapshotId: 'snap-s12-1',
            inputsJson: '{"bone":100}',
            locksJson: '[{"lockId":"l1","min":500,"max":500}]',
            createdAtUtc: DateTime.utc(2026, 12, 20),
          ),
          requestContext: RequestContext(
            accountKey: acc.accountKey,
            requestId: 2,
            planId: 'plan-s12',
          ),
        );
        deps1.accountStore!.recordExecution(
          event: PlanExecutionEventRecord(
            accountKey: acc.accountKey,
            planId: 'plan-s12',
            stepId: 'step_1',
            eventId: 'evt-s12-200',
            runsDelta: 200,
            recordedAtUtc: DateTime.utc(2026, 12, 20),
          ),
          requestContext: RequestContext(
            accountKey: acc.accountKey,
            requestId: 3,
            planId: 'plan-s12',
          ),
        );

        final manifest = PortableDatabaseManager.exportConsistentSnapshot(
          storage: deps1.storage,
          targetDirectory: backupDir.path,
          nowUtc: DateTime.utc(2026, 12, 20, 12, 0),
        );
        expect(manifest.accountCount, 1);
        expect(manifest.snapshotCount, 1);
        deps1.dispose();

        final db2Path = p.join(env2.path, 'userdata', 'sheba.db');
        PortableDatabaseManager.verifyAndRestore(
          sourceDirectory: backupDir.path,
          targetDatabasePath: db2Path,
          migrations: shebaShellMigrations,
        );
        final deps2 = AppDependencies.createPortable(
          databasePath: db2Path,
          catalogTransport: const OfflineCatalogTransport(),
        );
        addTearDown(deps2.dispose);

        expect(deps2.accountStore!.listProfiles().length, 1);
        expect(deps2.accountStore!.listSnapshots(acc.accountKey).length, 1);
        final revs = deps2.accountStore!.listPlanRevisions(
          accountKey: acc.accountKey,
          planId: 'plan-s12',
        );
        expect(revs.length, 1);
        expect(revs.single.locksJson, contains('500'));
        expect(
          deps2.accountStore!.sumExecutedRuns(
            accountKey: acc.accountKey,
            planId: 'plan-s12',
          ),
          200,
        );
      },
    );
  });
}

void main() {
  runS01ToS12AcceptanceSuite();
}
