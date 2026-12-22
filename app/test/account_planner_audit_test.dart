// SPDX-License-Identifier: AGPL-3.0-only
// ignore_for_file: directives_ordering, prefer_interpolation_to_compose_strings, avoid_print
// SHEBA independent product-contract probes. Run in an isolated checkout, from app/.
// All writes use per-test temporary directories. No game clients, live accounts or network.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:sheba_adapter_chaldea_data/sheba_adapter_chaldea_data.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';

Uint8List encode(Object object) =>
    Uint8List.fromList(utf8.encode(jsonEncode(object)));

int countQuests({required bool nested}) {
  const parser = ChaldeaCatalogParser();
  final quests = [
    {'id': 100001, 'warId': 100, 'name': 'X', 'type': 'free', 'consume': 21},
  ];
  final wars = encode([
    {
      'id': 100,
      if (nested)
        'spots': [
          {'id': 42, 'quests': quests},
        ]
      else
        'quests': quests,
    },
  ]);
  final m = parser.parseManifest(
    expectedRegion: Region.jp,
    rawBytes: encode({
      'timestamp': 1796083200,
      'utc': '2026-12-01',
      'files': {
        'wars.json': {
          'key': 'wars',
          'filename': 'wars.json',
          'size': wars.length,
        },
      },
    }),
  );
  final c = parser.parseStagedCatalog(
    manifest: m,
    metadata: DataCatalogMetadata(
      catalogId: 'audit',
      region: Region.jp,
      dataVersion: m.dataVersion,
      schemaVersion: m.schemaVersion,
      source: m.source,
      fetchedAtUtc: m.fetchedAtUtc,
      digest: m.manifestSha256,
      status: CatalogVersionStatus.active,
      byteSize: 0,
      fileDigests: const {},
    ),
    shardBytesByFilename: {'wars.json': wars},
  );
  return c.questsForWar(DecimalId('100')).length;
}

// Small synthetic dataset following the flattened format accepted by current P2.03.
// Only the transport is replaced. No precompiled candidates, plans or reports.
final class AuditCatalog implements CatalogTransportPort {
  final data = <String, Uint8List>{
    'servants': encode([
      {
        'id': 100100,
        'collectionNo': 2,
        'name': 'AuditSvt',
        'rarity': 5,
        'cost': 16,
        'regions': ['CN', 'JP'],
      },
    ]),
    'items': encode({
      '6501': {'id': 6501, 'name': 'A', 'category': 'material'},
      '94001': {'id': 94001, 'name': 'B', 'category': 'event'},
    }),
    'events': encode({
      '8001': {
        'id': 8001,
        'name': 'Ev',
        'startedAt': 1764547200,
        'endedAt': 1765756800,
        'warIds': [9101],
      },
    }),
    'wiki.events': encode({
      '8001': {
        'id': 8001,
        'startTime': {'cn': 1796083200},
        'endTime': {'cn': 1797292800},
      },
    }),
    'wars': encode({
      '9101': {
        'id': 9101,
        'quests': [
          {
            'id': 910101,
            'warId': 9101,
            'name': 'q',
            'type': 'free',
            'consume': 40,
            'bond': 1318,
          },
        ],
      },
    }),
    'dropData': encode({
      'freeDrops': {
        '91010101': {
          'runs': 100,
          'sampleRegion': 'JP',
          'items': {'6501': 120},
          'groups': {'6501': 120},
        },
      },
    }),
  };
  @override
  Future<Uint8List> fetchManifestBytes(Region region) async => encode({
    'timestamp': 1796000400,
    'dataVersion': 'audit-v1',
    'regions': ['CN', 'JP'],
    'files': {
      for (final e in data.entries)
        e.key + '.json': {
          'key': e.key,
          'filename': e.key + '.json',
          'size': e.value.length,
          'timestamp': 1796000400,
          'hash': crypto.md5.convert(e.value).toString(),
        },
    },
  });
  @override
  Future<Uint8List> fetchShardBytes({
    required Region region,
    required CatalogShardSpec shard,
  }) async => data[shard.filename.replaceFirst('.json', '')]!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late AppDependencies deps;
  late AccountKey account;
  AppDependencies open() => AppDependencies.createPortable(
    databasePath: tmp.path + '/userdata/sheba.db',
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sheba-audit-');
    deps = open();
    account = deps.workspaceController
        .registerAccount(
          region: Region.cn,
          channel: AccountChannel.bilibiliAndroid,
          rawGameUserId: '10001',
          alias: 'audit',
        )!
        .accountKey;
    deps.workspaceController.selectAccount(account);
  });
  tearDown(() {
    deps.dispose();
    tmp.deleteSync(recursive: true);
  });

  test('A05 war.spots[].quests and flat war.quests keep one quest each', () {
    final flat = countQuests(nested: false);
    final nested = countQuests(nested: true);
    print('AUDIT A05 flat=$flat nested=$nested');
    expect([flat, nested], [1, 1]);
  });

  test('A07 two disjoint locks: A x2 must not decrement B', () async {
    final c = deps.workspaceController;
    c.createBlankPlanDraft(title: 'locks');
    final ids = ['A', 'B'];
    final request = SolverRequest(
      selectedEvents: ['ev'],
      targets: const [
        SolverTarget(id: 'bone', need: 100, priority: 1, hard: true),
      ],
      people: [],
      apples: [],
      windows: [SolverWindow(id: 'W', ap: 400, maxRuns: 10)],
      choices: [
        for (final id in ids)
          SolverChoice(
            id: id,
            event: 'ev',
            window: 'W',
            quest: 'Q' + id,
            team: 'team' + id,
            setup: 'U' + id,
            source: 'chaldea',
            samples: 100,
            approved: true,
            ap: 40,
            items: {'bone': 10},
          ),
      ],
    );
    final initial = c.plannerProblemForAccount(account);
    await c.setPlannerProblemForAccount(
      account,
      PlannerProblemContext(
        request: request,
        userLocks: [
          for (final id in ids)
            RunLockSpec.fixed(lockId: id, choiceIds: [id], totalRuns: 5),
        ],
      ),
    );
    final steps =
        c.activeTab!.evaluation!.solverPayload!.stepBreakdowns;
    final stepA = steps.firstWhere((step) => step.choiceId == 'A');
    expect(
      await c.recordActivePlanProgress(
        stepId: 'step_${stepA.stepIndex}',
        actualChoiceId: 'A',
        runsDelta: 2,
        eventId: 'evt',
      ),
      isTrue,
    );
    final left = c.lastReplanCompilation!.remainingRunsByLockId;
    print(
      'AUDIT A07 beforeInjection=$initial initial={A:5,B:5} completed={A:2} left=$left',
    );
    expect(left, {'A': 3, 'B': 5});
  });

  test('A08 with 16 coins and costs of 8, include the A+B purchase split', () {
    final coin = DecimalId('3001');
    final event = CatalogEvent(
      eventId: DecimalId('9001'),
      name: 'test',
      warIds: [DecimalId('9101')],
      windowsByRegion: {
        Region.cn: CatalogEventWindow(
          region: Region.cn,
          evidenceKind: TimeEvidenceKind.confirmed,
          farmingStartUtc: DateTime.utc(2026, 12, 1),
          farmingEndUtc: DateTime.utc(2026, 12, 15),
        ),
      },
      shopEntries: [
        for (final item in ['601', '602'])
          CatalogEventShopEntry(
            shopId: DecimalId(item),
            name: item,
            currencyItemId: coin,
            unitPrice: 8,
            limitNum: 2,
            rewardItems: {DecimalId('65' + item): 1},
          ),
      ],
    );
    final state = EventRewardEngine.initialState(
      region: Region.cn,
      event: event,
      currencyBalances: {coin: 16},
    );
    final compiled = RewardCompiler.compileEventBranches(
      event: event,
      baselineState: state,
    );
    final counts = [
      for (final b in compiled.branches)
        [
          for (final id in ['601', '602'])
            b.immediateShopPurchasesByShopId[DecimalId(id)] ?? 0,
        ],
    ];
    print(
      'AUDIT A08 coin=16 price=8 limits=[2,2] truncated=' +
          compiled.wasTruncated.toString() +
          ' combinations=$counts',
    );
    expect(counts.any((p) => p[0] == 1 && p[1] == 1), isTrue);
  });

  test('A09 rank 6 reached after 8 points, claimed rank must not be forecast twice', () {
    final claimed = BondRewardRuleTable.rewardIdFor(DecimalId('702'), 6);
    final req = SolverRequest(
      selectedEvents: ['ev'],
      targets: [],
      people: [
        SolverPerson(
          id: '702',
          remaining: 100,
          stones: const [SolverStoneMilestone(at: 8, amount: 3)],
        ),
      ],
      apples: [],
      windows: [SolverWindow(id: 'W', ap: 40, maxRuns: 1)],
      choices: [
        SolverChoice(
          id: 'A',
          event: 'ev',
          window: 'W',
          quest: 'Q',
          team: 'T',
          setup: 'S',
          source: 'chaldea',
          samples: 100,
          approved: true,
          ap: 40,
          bond: {'702': 8},
        ),
      ],
    );
    final result = ExecutionReplanEngine.replan(
      accountKey: account,
      planId: 'plan-1',
      newPlanRevision: 2,
      baseRequest: req,
      claimedCanonicalRewardIds: {claimed},
    );
    final left = result.replannedRequest.people.single.stones
        .map((s) => s.at)
        .toList();
    print('AUDIT A09 claimed=$claimed originalAt=8 stillForecastAt=$left');
    expect(left, isEmpty);
  });

  Future<void> loadSnapshotAndCatalog() async {
    deps.dispose();
    deps = AppDependencies.createPortable(
      databasePath: tmp.path + '/userdata/sheba.db',
      catalogTransport: AuditCatalog(),
    );
    final c = deps.workspaceController;
    c.selectAccount(account);
    final refreshed = await c.refreshCatalog();
    final err = c.catalogError;
    expect(
      refreshed,
      isTrue,
      reason: '${err?.causeCode} ${err?.summary} ${err?.diagnosticDetail}',
    );
    expect(c.activeRosterCatalog, isNotNull);
    final file = File(
      '../tests/fixtures/account/synthetic_cn_snapshot_plain.json',
    );
    final doc = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    doc['cache']['replaced']['userGame'][0]['userId'] = '10001';
    final input = File(tmp.path + '/synthetic.json')
      ..writeAsBytesSync(encode(doc));
    final preview = c.previewExportFile(
      filePath: input.path,
      confirmedRegion: Region.cn,
      confirmedChannel: AccountChannel.bilibiliAndroid,
    );
    expect(preview?.isValid, isTrue);
    expect(
      c.commitPendingImport(
        region: Region.cn,
        channel: AccountChannel.bilibiliAndroid,
      ),
      isNotNull,
    );
    expect(c.activeAccountKey, account);
    expect(c.activeAccountSnapshot, isNotNull);
  }

  test('A10 persisted event selection should be available in a new planning draft', () async {
    await loadSnapshotAndCatalog();
    final c = deps.workspaceController;
    c.setEventEvaluationTimeUtc(DateTime.utc(2026, 12, 5));
    expect(c.setEventSelected(DecimalId('8001'), true), isTrue);
    expect(
      c.upsertManualDemandLine(itemId: DecimalId('6501'), requested: 100),
      isTrue,
    );
    final scope = c.activeEventScopeState.selectedEventIds
        .map((id) => id.value)
        .toList();
    final eligible = c.activeEventDropResolution.eligibleQuestProfiles.length;
    expect(scope, contains('8001'));
    expect(eligible, 1);
    c.createBlankPlanDraft();
    await c.updateActivePlanDraft((d) => d.copyWith(budgetUnits: 100));
    final t = c.activeTab!;
    final events = t.planDraft!.events.map((e) => e.eventId).toList();
    final problem = c.plannerProblemForAccount(account);
    final status = t.jobStatus;
    final targets = t.planDraft!.targets.length;
    print(
      'AUDIT A10 selected=$scope eligible=$eligible draftEvents=$events targets=$targets problem=$problem status=$status',
    );
    // No team was bound here: this assertion is only about exposing selected events, not immediate solve.
    expect(events, contains('8001'));
  });

  test('A11 account report includes a servant present in both catalog and snapshot', () async {
    await loadSnapshotAndCatalog();
    final c = deps.workspaceController;
    final cards = c.activeAccountSnapshot!.ownedCards
        .where((s) => s.svtId == DecimalId('100100'))
        .toList();
    final known =
        c.activeRosterCatalog!.findServant(DecimalId('100100')) != null;
    final total = c.activeAccountReport!.cardDistribution.totalServantInstances;
    final kinds = cards.map((s) => s.cardKind.name).toList();
    print('AUDIT A11 known=$known kinds=$kinds reportServants=$total');
    expect(known, isTrue);
    expect(cards, isNotEmpty);
    expect(total, greaterThanOrEqualTo(1));
  });
}
