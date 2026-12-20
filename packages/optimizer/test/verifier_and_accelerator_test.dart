// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

/// Deterministic PRNG (Mulberry32) for reproducible 120-seed verification.
final class _SeededRng {
  _SeededRng(int seed) : _state = seed & 0xFFFFFFFF;
  int _state;

  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t ^ (t + _imul(t ^ (t >>> 7), t | 61))) & 0xFFFFFFFF;
    return (t ^ (t >>> 14)) & 0xFFFFFFFF;
  }

  int nextInt(int maxExclusive) => nextUint32() % maxExclusive;
  bool nextBool() => (nextUint32() & 1) == 1;

  static int _imul(int a, int b) {
    final al = a & 0xFFFF;
    final ah = (a >>> 16) & 0xFFFF;
    final bl = b & 0xFFFF;
    final bh = (b >>> 16) & 0xFFFF;
    return ((al * bl) + (((ah * bl + al * bh) & 0xFFFF) << 16)) & 0xFFFFFFFF;
  }
}

/// Real Node-backed [SolverWorkerPort] invoking `packages/optimizer/src/sheba.js`.
final class _NodeSolverWorker implements SolverWorkerPort {
  Process? _activeProcess;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    final payload = jsonEncode(<String, Object?>{
      'input': request.inputJson,
      'options': request.options.toJson(),
    });
    final proc = await Process.start(
      'node',
      <String>[
        '-e',
        'const fs=require("fs"),s=require("./src/sheba.js");'
            'const d=fs.readFileSync(0,"utf8");'
            'process.stdout.write(s.solveJSON(d));',
      ],
      workingDirectory: Directory.current.path,
    );
    _activeProcess = proc;
    proc.stdin.write(payload);
    await proc.stdin.close();

    final stdoutStr = await proc.stdout.transform(utf8.decoder).join();
    final stderrStr = await proc.stderr.transform(utf8.decoder).join();
    final exitCode = await proc.exitCode;
    if (identical(_activeProcess, proc)) {
      _activeProcess = null;
    }
    if (exitCode != 0) {
      throw ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'Node solver exited with code $exitCode: $stderrStr',
        causeCode: 'test.node_exit',
      );
    }
    final raw = Map<String, Object?>.from(jsonDecode(stdoutStr) as Map);
    return SolverSolveResponse.fromRaw(stamp: request.stamp, raw: raw);
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) {
    throw UnimplementedError();
  }

  @override
  Future<void> cancelActive() async {
    final p = _activeProcess;
    _activeProcess = null;
    p?.kill();
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await cancelActive();
  }
}

/// Batch-solves a list of `(SolverRequest, SolverOptions)` via ONE Node process
/// calling `src/sheba.js` so 120 seeded cross-checks run in < 2 seconds.
Future<List<SolverSolveResponse>> _solveBatchNode(
  List<(SolverRequest, SolverOptions)> jobs,
) async {
  final payload = jsonEncode(<Object?>[
    for (final (req, opts) in jobs)
      <String, Object?>{
        'input': req.toJson(),
        'options': opts.toJson(),
      },
  ]);
  final proc = await Process.start(
    'node',
    <String>[
      '-e',
      'const fs=require("fs"),s=require("./src/sheba.js");'
          'const list=JSON.parse(fs.readFileSync(0,"utf8"));'
          'const out=list.map(x=>s.solve(x.input,x.options));'
          'process.stdout.write(JSON.stringify(out));',
    ],
    workingDirectory: Directory.current.path,
  );
  proc.stdin.write(payload);
  await proc.stdin.close();
  final stdoutStr = await proc.stdout.transform(utf8.decoder).join();
  final stderrStr = await proc.stderr.transform(utf8.decoder).join();
  final code = await proc.exitCode;
  if (code != 0) {
    throw StateError('Node batch solve failed ($code): $stderrStr');
  }
  final decoded = jsonDecode(stdoutStr) as List<Object?>;
  return <SolverSolveResponse>[
    for (var i = 0; i < decoded.length; i++)
      SolverSolveResponse.fromRaw(
        stamp: SolverJobStamp(
          requestId: i + 1,
          accountKey: AccountKey('acc-verify-$i'),
          snapshotId: null,
          planRevision: 1,
          dataVersion: 'test',
          ruleVersion: 'v1',
          inputHash: 'seed-$i',
        ),
        raw: Map<String, Object?>.from(decoded[i]! as Map),
      ),
  ];
}

/// Generates a rich seeded multi-window / multi-apple / expiring-tea /
/// reward-return / lock / multi-stone / mutually-exclusive-track instance.
(SolverRequest, SolverOptions) _generateSeededInstance(int seed) {
  final rng = _SeededRng(seed * 7919 + 17);
  final modes = SolverMode.values;
  final mode = modes[seed % modes.length];
  final stonesFirst = rng.nextBool();
  final twoWindows = seed % 5 != 0; // 80% 2-window, 20% 3-window
  final numWindows = twoWindows ? 2 : 3;

  final w1Ap = <int>[0, 40, 80][rng.nextInt(3)];
  final w2Ap = <int>[0, 40][rng.nextInt(2)];
  final w3Ap = <int>[0, 40][rng.nextInt(2)];
  final hasTea = rng.nextBool();
  final teaCarries = hasTea && rng.nextBool();
  final useSegApple = seed % 4 == 0;

  final windows = <SolverWindow>[
    SolverWindow(
      id: 'W1',
      ap: w1Ap,
      maxRuns: 2 + rng.nextInt(2), // 2..3
      tea: hasTea ? 1 : 0,
      teaUntil: hasTea ? (teaCarries ? 'W2' : 'W1') : null,
      appleMin: useSegApple ? const <String, int>{'bronze': 1} : const {},
      appleMax: useSegApple ? const <String, int>{'gold': 1} : const {},
    ),
    SolverWindow(
      id: 'W2',
      ap: w2Ap,
      maxRuns: 2,
      carryCap: rng.nextBool() ? 40 : null,
    ),
    if (numWindows == 3)
      SolverWindow(
        id: 'W3',
        ap: w3Ap,
        maxRuns: 1,
        carryCap: rng.nextBool() ? 40 : null,
      ),
  ];

  final apples = <SolverApple>[
    SolverApple(
      id: 'gold',
      ap: 120,
      stock: 1 + rng.nextInt(2),
      reserve: rng.nextInt(2),
      limit: rng.nextBool() ? 2 : null,
    ),
    SolverApple(
      id: 'silver',
      ap: 60,
      stock: rng.nextInt(2),
      reserve: 0,
    ),
    SolverApple(
      id: 'bronze',
      ap: 40,
      stock: useSegApple ? 1 + rng.nextInt(2) : rng.nextInt(2),
      reserve: 0,
    ),
  ];

  final targets = <SolverTarget>[
    SolverTarget(
      id: 'X',
      need: 1000 + rng.nextInt(3) * 1000,
      priority: 2,
      hard: rng.nextBool(),
    ),
    SolverTarget(
      id: 'Y',
      need: 1000 + rng.nextInt(2) * 1000,
      priority: 1,
      hard: false,
    ),
  ];

  final people = <SolverPerson>[
    SolverPerson(
      id: 'A',
      remaining: 500 + rng.nextInt(3) * 200,
      weight: 1 + rng.nextInt(2),
      stones: const <SolverStoneMilestone>[
        SolverStoneMilestone(at: 200, amount: 1),
        SolverStoneMilestone(at: 400, amount: 3),
      ],
    ),
    SolverPerson(
      id: 'B',
      remaining: 400 + rng.nextInt(2) * 200,
      weight: 1,
      stones: const <SolverStoneMilestone>[
        SolverStoneMilestone(at: 300, amount: 2),
      ],
    ),
  ];

  final choices = <SolverChoice>[
    SolverChoice(
      id: 'w1_c1',
      event: 'E1',
      window: 'W1',
      quest: 'Q1',
      team: 'T1',
      setup: 'S1',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: <String, int>{'X': 500 + rng.nextInt(2) * 500},
      tracks: const <String, int>{'tr1': 1},
      bond: <String, int>{'A': 100 + rng.nextInt(2) * 50},
    ),
    if (hasTea)
      SolverChoice(
        id: 'w1_c1_tea',
        event: 'E1',
        window: 'W1',
        quest: 'Q1',
        team: 'T1',
        setup: 'S1',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: <String, int>{'X': 500 + rng.nextInt(2) * 500},
        tracks: const <String, int>{'tr1': 1},
        bond: const <String, int>{'A': 250},
        tea: true,
      ),
    SolverChoice(
      id: 'w2_c1',
      event: 'E1',
      window: 'W2',
      quest: 'Q2',
      team: 'T2',
      setup: 'S2',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: const <String, int>{'X': 500, 'Y': 500},
      tracks: const <String, int>{'tr2': 1},
      bond: const <String, int>{'A': 100, 'B': 150},
    ),
    if (teaCarries)
      SolverChoice(
        id: 'w2_c1_tea',
        event: 'E1',
        window: 'W2',
        quest: 'Q2',
        team: 'T2',
        setup: 'S2',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 500, 'Y': 500},
        tracks: const <String, int>{'tr2': 1},
        bond: const <String, int>{'A': 200, 'B': 300},
        tea: true,
      ),
    SolverChoice(
      id: 'w2_c2',
      event: 'E1',
      window: 'W2',
      quest: 'Q2',
      team: 'T3',
      setup: 'S3',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: const <String, int>{'Y': 1000},
      bond: const <String, int>{'B': 200},
    ),
    if (numWindows == 3)
      SolverChoice(
        id: 'w3_c1',
        event: 'E2',
        window: 'W3',
        quest: 'Q3',
        team: 'T2',
        setup: 'S2',
        source: 'chaldea',
        samples: 100,
        approved: true,
        ap: 40,
        items: const <String, int>{'X': 1000},
        bond: const <String, int>{'A': 150, 'B': 150},
      ),
  ];

  final locks = <SolverLock>[
    if (seed % 3 == 0)
      SolverLock(
        id: 'lock_w1_min1',
        choices: <String>['w1_c1', if (hasTea) 'w1_c1_tea'],
        min: 1,
      ),
    if (seed % 7 == 0)
      SolverLock(
        id: 'exclude_t3',
        choices: const <String>['w2_c2'],
        max: 0,
      ),
  ];

  final tracks = const <SolverTrack>[
    SolverTrack(id: 'tr1'),
    SolverTrack(id: 'tr2'),
  ];

  final rewards = <SolverReward>[
    SolverReward(
      id: 'rew_w1_box',
      track: 'tr1',
      first: 2,
      every: 2,
      limit: 2,
      items: const <String, int>{'Y': 500},
      apples: const <String, int>{'bronze': 1},
    ),
    if (rng.nextBool())
      SolverReward(
        id: 'rew_w2_shop_branch',
        track: 'tr2',
        first: 1,
        every: 2,
        limit: 1,
        items: const <String, int>{'X': 500},
      ),
  ];

  final req = SolverRequest(
    selectedEvents: <String>['E1', if (numWindows == 3) 'E2'],
    targets: targets,
    people: people,
    apples: apples,
    windows: windows,
    choices: choices,
    locks: locks,
    tracks: tracks,
    rewards: rewards,
  );
  final opts = SolverOptions(
    mode: mode,
    beam: 0,
    stonesFirst: stonesFirst,
    grossLimit: rng.nextBool() ? (80 + rng.nextInt(4) * 40) : null,
  );
  return (req, opts);
}

/// Builds a realistic long-horizon benchmark: 3 events, 10 distinct templates,
/// 1,200 total runs (`400` runs per event window), 4 apple types, repeating
/// rewards, multi-stone bond milestones, and run locks.
SolverRequest _buildLongHorizonBenchmarkRequest() {
  final windows = <SolverWindow>[
    SolverWindow(id: 'EV1_W1', ap: 400, maxRuns: 400),
    SolverWindow(id: 'EV2_W2', ap: 400, maxRuns: 400),
    SolverWindow(id: 'EV3_W3', ap: 400, maxRuns: 400),
  ];

  final apples = const <SolverApple>[
    SolverApple(id: 'golden', ap: 140, stock: 400, reserve: 10),
    SolverApple(id: 'silver', ap: 70, stock: 200, reserve: 0),
    SolverApple(id: 'bronze', ap: 10, stock: 300, reserve: 0),
    SolverApple(id: 'cobalt', ap: 40, stock: 100, reserve: 0),
  ];

  final targets = const <SolverTarget>[
    SolverTarget(id: 'bone', need: 600000, priority: 2, hard: true),
    SolverTarget(id: 'fang', need: 400000, priority: 1, hard: false),
    SolverTarget(id: 'dust', need: 300000, priority: 0, hard: false),
  ];

  final people = <SolverPerson>[
    SolverPerson(
      id: 'svt_1',
      remaining: 1500000,
      weight: 2,
      stones: const <SolverStoneMilestone>[
        SolverStoneMilestone(at: 200000, amount: 30),
        SolverStoneMilestone(at: 600000, amount: 30),
        SolverStoneMilestone(at: 1000000, amount: 30),
      ],
    ),
    SolverPerson(
      id: 'svt_2',
      remaining: 1000000,
      weight: 1,
      stones: const <SolverStoneMilestone>[
        SolverStoneMilestone(at: 300000, amount: 30),
      ],
    ),
  ];

  // 10 distinct approved Chaldea templates distributed across 3 events (3+4+3).
  final choices = <SolverChoice>[
    // Event 1 (3 templates)
    for (var i = 1; i <= 3; i++)
      SolverChoice(
        id: 'ev1_t$i',
        event: 'ev1',
        window: 'EV1_W1',
        quest: 'EV1_90PP',
        team: 'T$i',
        setup: 'SETUP_E1_$i',
        source: 'chaldea',
        samples: 500,
        approved: true,
        ap: 40,
        items: <String, int>{'bone': 700 + i * 100, 'fang': 200},
        tracks: const <String, int>{'ev1_box': 1},
        bond: <String, int>{'svt_1': 1000 + i * 100, 'svt_2': 800},
      ),
    // Event 2 (4 templates)
    for (var i = 4; i <= 7; i++)
      SolverChoice(
        id: 'ev2_t$i',
        event: 'ev2',
        window: 'EV2_W2',
        quest: 'EV2_90PP',
        team: 'T$i',
        setup: 'SETUP_E2_$i',
        source: 'chaldea',
        samples: 500,
        approved: true,
        ap: 40,
        items: <String, int>{'bone': 500, 'fang': 600 + (i - 3) * 100},
        tracks: const <String, int>{'ev2_pts': 1},
        bond: <String, int>{'svt_1': 900, 'svt_2': 1000 + (i - 3) * 50},
      ),
    // Event 3 (3 templates)
    for (var i = 8; i <= 10; i++)
      SolverChoice(
        id: 'ev3_t$i',
        event: 'ev3',
        window: 'EV3_W3',
        quest: 'EV3_90PP',
        team: 'T$i',
        setup: 'SETUP_E3_$i',
        source: 'chaldea',
        samples: 500,
        approved: true,
        ap: 40,
        items: <String, int>{'bone': 400, 'dust': 700 + (i - 7) * 100},
        tracks: const <String, int>{'ev3_box': 1},
        bond: <String, int>{'svt_1': 1100, 'svt_2': 950},
      ),
    // Extra excluded / unselected choice to exercise ChoicePreFilter caching.
    SolverChoice(
      id: 'unselected_ev4',
      event: 'ev4_unselected',
      window: 'EV1_W1',
      quest: 'Q_NO',
      team: 'T_NO',
      setup: 'SETUP_NO',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: const <String, int>{'bone': 9999},
    ),
  ];

  final locks = <SolverLock>[
    SolverLock(
      id: 'ev1_min_200',
      choices: const <String>['ev1_t1', 'ev1_t2', 'ev1_t3'],
      min: 200,
    ),
    SolverLock(
      id: 'ev2_min_400',
      choices: const <String>['ev2_t4', 'ev2_t5', 'ev2_t6', 'ev2_t7'],
      min: 400,
    ),
    SolverLock(
      id: 'ev3_min_400',
      choices: const <String>['ev3_t8', 'ev3_t9', 'ev3_t10'],
      min: 400,
    ),
  ];

  return SolverRequest(
    selectedEvents: const <String>['ev1', 'ev2', 'ev3'],
    targets: targets,
    people: people,
    apples: apples,
    windows: windows,
    choices: choices,
    locks: locks,
    tracks: const <SolverTrack>[
      SolverTrack(id: 'ev1_box'),
      SolverTrack(id: 'ev2_pts'),
      SolverTrack(id: 'ev3_box'),
    ],
    rewards: <SolverReward>[
      SolverReward(
        id: 'ev1_box_ret',
        track: 'ev1_box',
        first: 50,
        every: 50,
        limit: 8,
        items: const <String, int>{'bone': 5000},
        apples: const <String, int>{'cobalt': 2},
      ),
      SolverReward(
        id: 'ev3_box_ret',
        track: 'ev3_box',
        first: 50,
        every: 50,
        limit: 8,
        items: const <String, int>{'dust': 4000},
        apples: const <String, int>{'bronze': 3},
      ),
    ],
  );
}

/// Synthetic worker used to prove strict monotonicity & cancellation behavior.
final class _MonotonicityTestWorker implements SolverWorkerPort {
  _MonotonicityTestWorker({
    required this.stage1ResponseBuilder,
    required this.stage2ResponseBuilder,
    this.stage2Delay = Duration.zero,
  });

  final SolverSolveResponse Function(SolverJobRequest req) stage1ResponseBuilder;
  final SolverSolveResponse Function(SolverJobRequest req) stage2ResponseBuilder;
  final Duration stage2Delay;
  int _callCount = 0;
  bool canceled = false;
  bool _disposed = false;
  Completer<void>? _cancelSignal;

  bool get isDisposed => _disposed;

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    _callCount++;
    if (_callCount == 1) {
      return stage1ResponseBuilder(request);
    }
    if (stage2Delay > Duration.zero) {
      _cancelSignal = Completer<void>();
      await Future.any<void>(<Future<void>>[
        Future<void>.delayed(stage2Delay),
        _cancelSignal!.future,
      ]);
      if (canceled) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: 'Canceled stage 2',
          causeCode: 'test.canceled',
        );
      }
    }
    return stage2ResponseBuilder(request);
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) {
    throw UnimplementedError();
  }

  @override
  Future<void> cancelActive() async {
    canceled = true;
    if (_cancelSignal != null && !_cancelSignal!.isCompleted) {
      _cancelSignal!.complete();
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
  }
}

void main() {
  group('P4.06 Independent Dart Verifier & Anytime Long-Horizon Accelerator', () {
    test(
      'cross-checks 120 seeded multi-window/multi-apple/tea/return/lock/multi-stone instances against live Node sheba.js with 0 mismatches',
      () async {
        const totalSeeds = 120;
        final jobs = <(SolverRequest, SolverOptions)>[
          for (var s = 1; s <= totalSeeds; s++) _generateSeededInstance(s),
        ];

        final nodeResponses = await _solveBatchNode(jobs);
        expect(nodeResponses.length, totalSeeds);

        var optimalCount = 0;
        var infeasibleCount = 0;
        var totalStatesExplored = 0;
        final failures = <String>[];

        for (var i = 0; i < totalSeeds; i++) {
          final (req, opts) = jobs[i];
          final resp = nodeResponses[i];
          final check = IndependentPlanVerifier.crossCheckAgainstExact(
            request: req,
            response: resp,
            options: opts,
          );
          totalStatesExplored += check.exactResult.statesExplored;
          if (resp.status == 'optimal') {
            optimalCount++;
          } else if (resp.status == 'infeasible') {
            infeasibleCount++;
          }
          if (!check.passed) {
            failures.add('Seed ${i + 1}: ${check.mismatches.join("; ")}');
          }
        }

        expect(
          failures,
          isEmpty,
          reason: 'Mismatches found:\n${failures.take(10).join("\n")}',
        );
        expect(optimalCount, greaterThan(40));
        expect(infeasibleCount, greaterThan(0));
        expect(totalStatesExplored, greaterThan(1000));
      },
    );

    test(
      'catches false-optimal claims and summary/liquidity tampering in IndependentPlanVerifier',
      () async {
        final (req, opts) = _generateSeededInstance(2);
        final resps = await _solveBatchNode(<(SolverRequest, SolverOptions)>[
          (req, opts),
        ]);
        final good = resps.first;
        expect(good.plan, isNotNull);

        // Tamper 1: claim optimal while truncated=true.
        final falseOpt = SolverSolveResponse(
          stamp: good.stamp,
          status: 'optimal',
          exhaustive: false,
          truncated: true,
          pruned: true,
          visited: good.visited,
          skipped: good.skipped,
          plan: good.plan,
          closest: null,
          beforeSwitchReduction: null,
          frontier: good.frontier,
          rawResult: good.rawResult,
        );
        final r1 = IndependentPlanVerifier.verifySolverResponse(
          request: req,
          response: falseOpt,
          options: opts,
        );
        expect(r1.isValid, isFalse);
        expect(r1.issues.any((i) => i.code == 'false_optimal_claim'), isTrue);

        // Tamper 2: mutate reported usedAp to disagree with step replay.
        final badPlan = Map<String, Object?>.from(good.plan!)
          ..['usedAp'] = 999999;
        final badResp = SolverSolveResponse(
          stamp: good.stamp,
          status: good.status,
          exhaustive: good.exhaustive,
          truncated: good.truncated,
          pruned: good.pruned,
          visited: good.visited,
          skipped: good.skipped,
          plan: badPlan,
          closest: null,
          beforeSwitchReduction: null,
          frontier: good.frontier,
          rawResult: good.rawResult,
        );
        final r2 = IndependentPlanVerifier.verifySolverResponse(
          request: req,
          response: badResp,
          options: opts,
        );
        expect(r2.isValid, isFalse);
        expect(
          r2.issues.any((i) => i.code == 'summary_mismatch_usedAp'),
          isTrue,
        );
      },
    );

    test(
      'AnytimeSolverAccelerator enforces strict monotonicity, never claims optimal on pruned search, and preserves Stage-1 incumbent on cancel',
      () async {
        final req = SolverRequest(
          selectedEvents: const <String>['e1'],
          targets: const <SolverTarget>[
            SolverTarget(id: 'X', need: 2000, hard: true),
          ],
          people: <SolverPerson>[
            SolverPerson(id: 'P', remaining: 1000),
          ],
          apples: const <SolverApple>[
            SolverApple(id: 'gold', ap: 120, stock: 2),
          ],
          windows: <SolverWindow>[
            SolverWindow(id: 'W1', ap: 80, maxRuns: 3),
          ],
          choices: <SolverChoice>[
            SolverChoice(
              id: 'c_good',
              event: 'e1',
              window: 'W1',
              quest: 'Q1',
              team: 'T1',
              setup: 'S1',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'X': 1000},
              bond: const <String, int>{'P': 300},
            ),
            SolverChoice(
              id: 'c_worse',
              event: 'e1',
              window: 'W1',
              quest: 'Q1',
              team: 'T2',
              setup: 'S2',
              source: 'chaldea',
              samples: 100,
              approved: true,
              ap: 40,
              items: const <String, int>{'X': 1000},
              bond: const <String, int>{'P': 100},
            ),
          ],
        );

        final opts = SolverOptions(mode: SolverMode.material, beam: 16);
        final goodPlan = <String, Object?>{
          'runs': 2,
          'usedAp': 80,
          'grossAppleAp': 0,
          'netAppleAp': 0,
          'leftAp': 0,
          'materials': <String, int>{'X': 2000},
          'bond': <String, int>{'P': 600},
          'totalBond': 600,
          'weightedBond': 600,
          'stones': 0,
          'switches': 0,
          'steps': <Object?>[
            <String, Object?>{
              'window': 'W1',
              'choice': 'c_good',
              'quest': 'Q1',
              'team': 'T1',
              'setup': 'S1',
              'tea': false,
              'runs': 2,
              'after': <String, Object?>{
                'runs': 2,
                'usedAp': 80,
                'apples': <String, int>{'gold': 0},
              },
            },
          ],
        };
        final worsePlan = <String, Object?>{
          'runs': 2,
          'usedAp': 80,
          'grossAppleAp': 0,
          'netAppleAp': 0,
          'leftAp': 0,
          'materials': <String, int>{'X': 2000},
          'bond': <String, int>{'P': 200},
          'totalBond': 200,
          'weightedBond': 200,
          'stones': 0,
          'switches': 0,
          'steps': <Object?>[
            <String, Object?>{
              'window': 'W1',
              'choice': 'c_worse',
              'quest': 'Q1',
              'team': 'T2',
              'setup': 'S2',
              'tea': false,
              'runs': 2,
              'after': <String, Object?>{
                'runs': 2,
                'usedAp': 80,
                'apples': <String, int>{'gold': 0},
              },
            },
          ],
        };

        // 1. Monotonicity: Stage 2 returns worse feasible plan -> Stage 1 kept!
        final monoWorker = _MonotonicityTestWorker(
          stage1ResponseBuilder: (r) => SolverSolveResponse(
            stamp: r.stamp,
            status: 'candidate',
            exhaustive: false,
            truncated: false,
            pruned: true,
            visited: 10,
            skipped: const <String>[],
            plan: goodPlan,
            frontier: const <Map<String, Object?>>[],
            rawResult: const <String, Object?>{},
          ),
          stage2ResponseBuilder: (r) => SolverSolveResponse(
            stamp: r.stamp,
            status: 'candidate',
            exhaustive: false,
            truncated: false,
            pruned: true,
            visited: 50,
            skipped: const <String>[],
            plan: worsePlan,
            frontier: const <Map<String, Object?>>[],
            rawResult: const <String, Object?>{},
          ),
        );
        final acc = AnytimeSolverAccelerator(worker: monoWorker);
        final monoRes = await acc.run(
          accountKey: AccountKey('acc-mono'),
          request: req,
          baseOptions: opts,
        );
        expect(monoRes.status, 'candidate');
        expect(monoRes.exhaustive, isFalse);
        expect(monoRes.bestResponse!.plan!['totalBond'], 600);
        expect(monoRes.stages.length, 2);
        expect(monoRes.stages[0].improvedIncumbent, isTrue);
        expect(monoRes.stages[1].improvedIncumbent, isFalse);

        // 2. Cancellation during Stage 2 preserves Stage-1 incumbent cleanly.
        final cancelWorker = _MonotonicityTestWorker(
          stage1ResponseBuilder: (r) => SolverSolveResponse(
            stamp: r.stamp,
            status: 'candidate',
            exhaustive: false,
            truncated: false,
            pruned: true,
            visited: 10,
            skipped: const <String>[],
            plan: goodPlan,
            frontier: const <Map<String, Object?>>[],
            rawResult: const <String, Object?>{},
          ),
          stage2ResponseBuilder: (r) => SolverSolveResponse(
            stamp: r.stamp,
            status: 'candidate',
            exhaustive: false,
            truncated: false,
            pruned: true,
            visited: 50,
            skipped: const <String>[],
            plan: worsePlan,
            frontier: const <Map<String, Object?>>[],
            rawResult: const <String, Object?>{},
          ),
          stage2Delay: const Duration(seconds: 3),
        );
        final token = AnytimeCancellationToken();
        final cancelAcc = AnytimeSolverAccelerator(worker: cancelWorker);
        final cancelRes = await cancelAcc.run(
          accountKey: AccountKey('acc-cancel'),
          request: req,
          baseOptions: opts,
          cancelToken: token,
          onStageComplete: (stage, _) {
            if (stage.stageIndex == 1) {
              Future<void>.delayed(
                const Duration(milliseconds: 20),
                token.cancel,
              );
            }
          },
        );
        expect(cancelRes.canceled, isTrue);
        expect(cancelWorker.canceled, isTrue);
        expect(cancelRes.bestResponse, isNotNull);
        expect(cancelRes.bestResponse!.plan!['totalBond'], 600);
        expect(cancelRes.cancelLatencyMs, isNotNull);
        expect(cancelRes.cancelLatencyMs!, lessThan(500));
      },
    );

    test(
      'benchmarks real 3-event, 10-template, 1200-run long-horizon solve with safe macro-batching, independent verification, pre-filter caching, and cancel response',
      () async {
        final req = _buildLongHorizonBenchmarkRequest();
        final worker = _NodeSolverWorker();
        addTearDown(worker.dispose);

        final acc = AnytimeSolverAccelerator(worker: worker);
        final opts = SolverOptions(
          mode: SolverMode.material,
          stonesFirst: true,
        );

        // Run 1: full 2-stage anytime benchmark (Stage 1: G=50, Stage 2: G=25).
        final res1 = await acc.run(
          accountKey: AccountKey('acc-bench'),
          request: req,
          baseOptions: opts,
          stage1Beam: 16,
          stage1MaxNodes: 10000,
          stage1BlockSize: 50,
          stage2Beam: 32,
          stage2MaxNodes: 30000,
          stage2BlockSize: 25,
        );

        expect(
          res1.status,
          'candidate',
          reason:
              'stages=${res1.stages.map((s) => '${s.label}:status=${s.status},visited=${s.visited},valid=${s.verifiedValid},blocks=${s.blockSizes},ms=${s.elapsedMs}').toList()}',
        );
        expect(res1.exhaustive, isFalse);
        expect(res1.isHeuristicAccelerated, isTrue);
        expect(res1.removedChoicesByPreFilter, 1);
        expect(res1.preFilterCacheHit, isFalse);
        expect(res1.bestResponse, isNotNull);
        expect(res1.bestResponse!.plan, isNotNull);
        expect(res1.firstFeasibleMs, isNotNull);

        final bestPlan = res1.bestResponse!.plan!;
        final totalRuns = (bestPlan['runs'] as num).toInt();
        expect(totalRuns, greaterThanOrEqualTo(1000));

        // Independent 1-run step verification of the expanded 1,000+ run plan!
        final verifyReport = IndependentPlanVerifier.verifySolverResponse(
          request: req,
          response: res1.bestResponse!,
          options: opts,
        );
        expect(
          verifyReport.isValid,
          isTrue,
          reason: 'Verification issues: ${verifyReport.issues}',
        );
        expect(verifyReport.replayedRuns, totalRuns);

        // Run 2: repeat to verify ChoicePreFilter cache hit + real mid-run cancel.
        final cancelToken = AnytimeCancellationToken();
        final res2 = await acc.run(
          accountKey: AccountKey('acc-bench'),
          request: req,
          baseOptions: opts,
          stage1Beam: 16,
          stage1MaxNodes: 10000,
          stage1BlockSize: 50,
          stage2Beam: 64,
          stage2MaxNodes: 80000,
          stage2BlockSize: 10,
          cancelToken: cancelToken,
          onStageComplete: (stage, _) {
            if (stage.stageIndex == 1) {
              Future<void>.delayed(
                const Duration(milliseconds: 10),
                cancelToken.cancel,
              );
            }
          },
        );
        expect(res2.preFilterCacheHit, isTrue);
        expect(res2.canceled, isTrue);
        expect(res2.bestResponse, isNotNull);
        expect((res2.bestResponse!.plan!['runs'] as num).toInt(),
            greaterThanOrEqualTo(1000));

        // Print truthful measured benchmark telemetry for artifacts/P4.06.
        final rssMiB = (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1);
        stdout.writeln(
          '[P4.06 BENCHMARK] OS=${Platform.operatingSystem} '
          '(${Platform.operatingSystemVersion}) CPUs=${Platform.numberOfProcessors} '
          'RSS=${rssMiB}MiB | 3 events, 10 templates, $totalRuns runs | '
          'Stage1=${res1.stages[0].elapsedMs}ms (visited=${res1.stages[0].visited}, blocks=${res1.stages[0].blockSizes}) | '
          'Stage2=${res1.stages.length > 1 ? res1.stages[1].elapsedMs : 0}ms '
          '(visited=${res1.stages.length > 1 ? res1.stages[1].visited : 0}) | '
          'firstFeasible=${res1.firstFeasibleMs}ms total=${res1.totalElapsedMs}ms | '
          'cancelLatency=${res2.cancelLatencyMs}ms',
        );
      },
    );
  });
}
