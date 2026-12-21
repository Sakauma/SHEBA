// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_bond/sheba_bond.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_material/sheba_material.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

QuestProfile _quest(String id) => QuestProfile(
      region: Region.cn,
      eventId: DecimalId('9001'),
      eventName: 'Event 9001',
      questId: DecimalId(id),
      questName: 'Quest $id',
      phase: 1,
      enemyVersion: 'default',
      window: CatalogEventWindow(
        region: Region.cn,
        evidenceKind: TimeEvidenceKind.confirmed,
        farmingStartUtc: DateTime.utc(2026, 12, 1),
        farmingEndUtc: DateTime.utc(2026, 12, 15),
      ),
      apCost: 1,
      entryCap: const QuestEntryCap(
        hasNonApEntryCost: false,
        hasSharedRunCap: false,
      ),
      baseBond: 100,
      dropStatProvenance: DropStatProvenance(
        source: 'chaldea',
        sampleRegion: Region.jp,
        runs: 100,
        isSmallSample: false,
        dataVersion: '2026.p4104',
        ruleVersion: 'chaldea-drop-v1',
      ),
      effectiveRatesByItem: <DecimalId, EffectiveDropRate>{
        DecimalId('6501'): EffectiveDropRate(
          itemId: DecimalId('6501'),
          itemCategory: 'material',
          basePerRun: RationalQuantity(1, 1),
          groupsPerRun: const DataPresence<RationalQuantity>.missing(),
          flatBonusPerStack: 0,
          percentBonus: 0,
          effectivePerRun: RationalQuantity(1, 1),
          flatBonusDisabledMissingGroups: false,
        ),
      },
    );

CatalogEvent _shopEvent({
  required List<CatalogEventShopEntry> entries,
}) =>
    CatalogEvent(
      eventId: DecimalId('9001'),
      name: 'P4.104 shop',
      warIds: <DecimalId>[DecimalId('9101')],
      windowsByRegion: <Region, CatalogEventWindow>{
        Region.cn: CatalogEventWindow(
          region: Region.cn,
          evidenceKind: TimeEvidenceKind.confirmed,
          farmingStartUtc: DateTime.utc(2026, 12, 1),
          farmingEndUtc: DateTime.utc(2026, 12, 15),
        ),
      },
      shopEntries: entries,
    );

CatalogEventShopEntry _entry(
  String shopId,
  String currencyId,
  int price,
  int limit,
  String itemId,
) =>
    CatalogEventShopEntry(
      shopId: DecimalId(shopId),
      name: 'shop $shopId',
      currencyItemId: DecimalId(currencyId),
      unitPrice: price,
      limitNum: limit,
      rewardItems: <DecimalId, int>{DecimalId(itemId): 1},
    );

String _branchKey(CompiledRewardBranch b) {
  final immediate = <String>[
    for (final e in b.immediateShopPurchasesByShopId.entries)
      if (e.value > 0) '${e.key.value}x${e.value}',
  ]..sort();
  final farmed = <String>[
    for (final r in b.rewards)
      if (r.track.contains('/shop_cur/')) '${r.id}@${r.first}x${r.limit}',
  ]..sort();
  return 'I:${immediate.join(',')}|R:${farmed.join(',')}';
}

String _bruteKey(
  List<CatalogEventShopEntry> entries,
  Map<String, int> purchased,
  Set<String> claimed,
  int balance,
) {
  final eligible = <List<int>>[];
  for (final e in entries) {
    final ords = <int>[];
    for (var u = 1; u <= e.limitNum - (purchased[e.shopId.value] ?? 0); u++) {
      final rid = CanonicalRewardId.shop(
        region: Region.cn,
        eventId: DecimalId('9001'),
        shopId: e.shopId,
        ordinal: (purchased[e.shopId.value] ?? 0) + u,
      );
      if (!claimed.contains(rid)) ords.add((purchased[e.shopId.value] ?? 0) + u);
    }
    eligible.add(ords);
  }
  final keys = <String>{};
  String makeKey(List<int> order, List<int> counts) {
    var remaining = balance;
    var cumulative = 0;
    final imm = <String, int>{};
    final rewards = <String>[];
    for (var oi = 0; oi < order.length; oi++) {
      final i = order[oi];
      final e = entries[i];
      for (var u = 0; u < counts[oi]; u++) {
        if (remaining >= e.unitPrice && cumulative == 0) {
          remaining -= e.unitPrice;
          imm[e.shopId.value] = (imm[e.shopId.value] ?? 0) + 1;
        } else {
          final need = e.unitPrice - remaining;
          cumulative += need < 1 ? 1 : need;
          remaining = 0;
          rewards.add(
            'cn/9001/shop/${e.shopId.value}/${eligible[i][u]}@${cumulative}x1',
          );
        }
      }
    }
    return _branchKeyString(imm, rewards);
  }

  void emit(Map<int, int> selected) {
    final active = selected.keys.where((i) => selected[i]! > 0).toList()..sort();
    if (active.isEmpty) {
      keys.add(_branchKeyString(<String, int>{}, const <String>[]));
      return;
    }
    void perm(List<int> order, int start) {
      if (start == order.length) {
        keys.add(
          makeKey(
            order,
            <int>[for (final i in order) selected[i]!],
          ),
        );
        return;
      }
      for (var i = start; i < order.length; i++) {
        final swap = order[start];
        order[start] = order[i];
        order[i] = swap;
        perm(order, start + 1);
        order[i] = order[start];
        order[start] = swap;
      }
    }

    perm(List<int>.of(active), 0);
  }

  void vectors(int index, Map<int, int> selected) {
    if (index == entries.length) {
      emit(selected);
      return;
    }
    for (var c = 0; c <= eligible[index].length; c++) {
      selected[index] = c;
      vectors(index + 1, selected);
    }
    selected[index] = 0;
  }

  vectors(0, <int, int>{});
  return (keys.toList()..sort()).join(';');
}

String _branchKeyString(Map<String, int> imm, List<String> rewards) {
  final im = <String>[
    for (final e in imm.entries)
      if (e.value > 0) '${e.key}x${e.value}',
  ]..sort();
  final r = List<String>.of(rewards)..sort();
  return 'I:${im.join(',')}|R:${r.join(',')}';
}

SolverSolveResponse _response(SolverJobStamp stamp, Map<String, Object?> plan) =>
    SolverSolveResponse(
      stamp: stamp,
      status: 'optimal',
      exhaustive: true,
      truncated: false,
      pruned: false,
      visited: 1,
      skipped: const <String>[],
      plan: plan,
      frontier: const <Map<String, Object?>>[],
      rawResult: const <String, Object?>{},
    );

void main() {
  test(
    '16 coins / two price-8 hard-missing items finds mixed (1,1), not only (2,0)/(0,2); 10 coins never yields (1,1)',
    () {
      final itemA = DecimalId('6501');
      final itemB = DecimalId('6502');
      final entries = <CatalogEventShopEntry>[
        _entry('601', '9402', 8, 2, '6501'),
        _entry('602', '9402', 8, 2, '6502'),
      ];
      final mixedEvent = _shopEvent(entries: entries);
      final mixedBaseline = EventRewardEngine.initialState(
        region: Region.cn,
        event: mixedEvent,
        currencyBalances: <DecimalId, int>{DecimalId('9402'): 16},
      );
      final compiled = RewardCompiler.compileEventBranches(
        event: mixedEvent,
        baselineState: mixedBaseline,
      );
      expect(compiled.wasTruncated, isFalse);
      final mixed = compiled.branches.where(
        (b) =>
            b.immediateShopPurchasesByShopId[DecimalId('601')] == 1 &&
            b.immediateShopPurchasesByShopId[DecimalId('602')] == 1,
      );
      expect(mixed, isNotEmpty);
      expect(
        mixed.any((b) => !b.rewards.any((r) => r.track.contains('/shop_cur/'))),
        isTrue,
      );
      for (final b in compiled.branches) {
        final a = b.immediateShopPurchasesByShopId[DecimalId('601')] ?? 0;
        final cc = b.immediateShopPurchasesByShopId[DecimalId('602')] ?? 0;
        expect(a * 8 + cc * 8, lessThanOrEqualTo(16));
      }

      final stamp = SolverJobStamp(
        requestId: 1,
        accountKey: AccountKey('cn:p4104'),
        snapshotId: 'snap-p4104',
        planRevision: 1,
        dataVersion: '2026.p4104',
        ruleVersion: 'v1',
        inputHash: 'h',
      );
      final emptyPlan = <String, Object?>{
        'runs': 0,
        'usedAp': 0,
        'grossAppleAp': 0,
        'netAppleAp': 0,
        'leftAp': 0,
        'weightedBond': 0,
        'stones': 0,
        'materials': const <String, Object?>{},
      };
      final selected = RewardCompiler.selectBestBranch(
        results: <BranchSolveResult>[
          for (final b in compiled.branches)
            BranchSolveResult(branch: b, response: _response(stamp, emptyPlan)),
        ],
        originalTargetNeeds: <DecimalId, int>{itemA: 1, itemB: 1},
        scaleTable: FixedScaleTable(const <String, FixedScaleEntry>{}),
        wasTruncated: compiled.wasTruncated,
      );
      expect(selected.effectiveStatus, 'optimal');
      expect(
        selected.selected!.branch.immediateShopPurchasesByShopId,
        <DecimalId, int>{DecimalId('601'): 1, DecimalId('602'): 1},
      );
      expect(selected.unifiedMaterialUtility, closeTo(1.0, 1e-9));

      final tenEvent = _shopEvent(entries: entries);
      final tenCompiled = RewardCompiler.compileEventBranches(
        event: tenEvent,
        baselineState: EventRewardEngine.initialState(
          region: Region.cn,
          event: tenEvent,
          currencyBalances: <DecimalId, int>{DecimalId('9402'): 10},
        ),
      );
      expect(
        tenCompiled.branches.any(
          (b) =>
              (b.immediateShopPurchasesByShopId[DecimalId('601')] ?? 0) >= 1 &&
              (b.immediateShopPurchasesByShopId[DecimalId('602')] ?? 0) >= 1,
        ),
        isFalse,
      );
      expect(
        tenCompiled.branches.where(
          (b) => b.rewards.any((r) => r.track.contains('/shop_cur/')),
        ),
        isNotEmpty,
      );
    },
  );

  test(
    'independent brute-force purchase enumeration matches compiler across prices, purchased, shared currency and claimed ordinals',
    () {
      final cases = <({
        List<CatalogEventShopEntry> entries,
        int balance,
        Map<String, int> purchased,
        Set<String> claimed,
      })>[
        (
          entries: <CatalogEventShopEntry>[
            _entry('601', '9402', 8, 2, '6501'),
            _entry('602', '9402', 8, 2, '6502'),
          ],
          balance: 16,
          purchased: <String, int>{},
          claimed: <String>{},
        ),
        (
          entries: <CatalogEventShopEntry>[
            _entry('601', '9402', 5, 3, '6501'),
            _entry('602', '9402', 7, 2, '6502'),
            _entry('603', '9402', 4, 2, '6503'),
          ],
          balance: 13,
          purchased: <String, int>{'601': 1, '603': 1},
          claimed: <String>{'cn/9001/shop/601/2'},
        ),
        (
          entries: <CatalogEventShopEntry>[
            _entry('601', '9402', 3, 2, '6501'),
            _entry('602', '9402', 5, 1, '6502'),
            _entry('603', '9402', 7, 1, '6503'),
          ],
          balance: 7,
          purchased: <String, int>{'602': 1},
          claimed: <String>{},
        ),
      ];
      for (final c in cases) {
        final event = _shopEvent(entries: c.entries);
        final compiled = RewardCompiler.compileEventBranches(
          event: event,
          baselineState: EventRewardEngine.initialState(
            region: Region.cn,
            event: event,
            currencyBalances: <DecimalId, int>{DecimalId('9402'): c.balance},
            shopPurchasedCounts: <DecimalId, int>{
              for (final e in c.purchased.entries) DecimalId(e.key): e.value,
            },
            preClaimedRewardIds: c.claimed,
          ),
          maxBranches: 200,
        );
        expect(compiled.wasTruncated, isFalse);
        final actual = (compiled.branches.map(_branchKey).toSet().toList()
              ..sort())
            .join(';');
        final expected = _bruteKey(
          c.entries,
          c.purchased,
          c.claimed,
          c.balance,
        );
        expect(actual, expected);
      }
    },
  );

  test(
    'cashflow replay rejects expired/unavailable tea and zero-startup borrowing, while accepting carried tea and bond conservation',
    () {
      final itemX = DecimalId('6501');
      CompiledSolverBundle build({required bool carryTea, required int naturalAp}) {
        final segment = CandidateSegment(
          segmentId: 'seg',
          questRef: '910101',
          templateId: 'T1',
          templateRevision: 1,
          members: const <DecimalId?>[null, null, null, null, null, null],
          ceInstances: const <CePlacement>[],
          cost: 32,
          materialProfile: const CandidateMaterialProfile(),
          bondByGroup: const <DecimalId, int>{},
          overflowBondByGroup: const <DecimalId, int>{},
          teaBatchId: 'tea-1',
          teaMultiplier: 2,
          nextBoundary: const SegmentBoundary(
            kind: SegmentBoundaryKind.runLimit,
            runsUntilBoundary: 10,
            description: 'test',
          ),
          projectedQuartzAtBoundary: 0,
          crossedRewardIdsAtBoundary: const <String>[],
          constraints: const <String>[],
          provenance: 'test',
        );
        return OptimizerInputBuilder.compile(
          OptimizerCompileInput(
            accountKey: AccountKey('cn:p4104-replay'),
            region: Region.cn,
            planRevision: 1,
            dataVersion: '2026.p4104',
            selectedEventIds: <DecimalId>{DecimalId('9001')},
            demandLines: <DemandLine>[
              DemandLine(
                itemId: itemX,
                source: DemandSource.manual,
                requested: 1,
                baseStock: const DataPresence<int>.present(0),
                hard: true,
              ),
            ],
            bondCatalogBySvtId: const <DecimalId, BondServantCatalog>{},
            bondServants: const <BondAccountServantInput>[],
            appleBudgets: const <AppleKind, AppleBudgetSpec>{},
            appleApValues: AppleApValues(maxAp: 120),
            windows: <CompilerWindowSpec>[
              CompilerWindowSpec(
                windowId: 'W1',
                naturalAp: 0,
                maxRuns: 1,
                teaCount: 1,
                teaUntilWindowId: carryTea ? 'W2' : 'W1',
              ),
              CompilerWindowSpec(
                windowId: 'W2',
                naturalAp: naturalAp,
                maxRuns: 2,
              ),
            ],
            candidates: <CompilerQuestCandidate>[
              CompilerQuestCandidate(
                choiceId: 'c1',
                windowId: 'W2',
                questProfile: _quest('910101'),
                segment: segment,
                approved: true,
              ),
            ],
          ),
        );
      }

      final stamp = SolverJobStamp(
        requestId: 7,
        accountKey: AccountKey('cn:p4104-replay'),
        snapshotId: 'snap',
        planRevision: 1,
        dataVersion: '2026.p4104',
        ruleVersion: 'v1',
        inputHash: 'h',
      );
      Map<String, Object?> plan() => <String, Object?>{
            'runs': 1,
            'usedAp': 1,
            'grossAppleAp': 0,
            'netAppleAp': 0,
            'leftAp': 0,
            'totalBond': 0,
            'weightedBond': 0,
            'stones': 0,
            'apples': const <String, Object?>{},
            'returned': const <String, Object?>{},
            'materials': <String, Object?>{'6501': 1},
            'steps': <Object?>[
              <String, Object?>{
                'window': 'W2',
                'choice': 'c1',
                'runs': 1,
                'after': <String, Object?>{
                  'apples': const <String, Object?>{},
                  'materials': <String, Object?>{'6501': 1},
                },
              },
            ],
          };
      final validBundle = build(carryTea: true, naturalAp: 1);
      final valid = CashflowReplayVerifier.verify(
        bundle: validBundle,
        response: _response(stamp, plan()),
        questProfileByChoiceId: <String, QuestProfile>{
          'c1': _quest('910101'),
        },
        grossLimit: 0,
      );
      expect(valid.isValid, isTrue, reason: valid.violations.join('\n'));
      expect(valid.totalRuns, 1);

      final expired = CashflowReplayVerifier.verify(
        bundle: build(carryTea: false, naturalAp: 1),
        response: _response(stamp, plan()),
        questProfileByChoiceId: <String, QuestProfile>{},
      );
      expect(
        expired.violations.any((v) => v.contains('tea unavailable or expired')),
        isTrue,
        reason: expired.violations.join('\n'),
      );
      final zeroStart = CashflowReplayVerifier.verify(
        bundle: build(carryTea: true, naturalAp: 0),
        response: _response(stamp, plan()),
        questProfileByChoiceId: const <String, QuestProfile>{},
      );
      expect(
        zeroStart.violations.any(
          (v) => v.contains('insufficient AP liquidity'),
        ),
        isTrue,
        reason: zeroStart.violations.join('\n'),
      );
    },
  );
}
