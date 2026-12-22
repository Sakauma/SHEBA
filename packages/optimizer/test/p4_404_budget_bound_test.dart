// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

Future<Map<String, Object?>> _solve(
  SolverRequest input,
  SolverOptions options,
) async {
  final child = await Process.start(
    'node',
    <String>[
      '-e',
      'const fs=require("node:fs");'
          'const api=require("./src/sheba.js");'
          'const d=JSON.parse(fs.readFileSync(0,"utf8"));'
          'process.stdout.write(JSON.stringify(api.solve(d.input,d.options)));',
    ],
    workingDirectory: Directory.current.path,
  );
  child.stdin.write(
    jsonEncode(<String, Object?>{
      'input': input.toJson(),
      'options': options.toJson(),
    }),
  );
  await child.stdin.close();
  final out = await child.stdout.transform(utf8.decoder).join();
  final err = await child.stderr.transform(utf8.decoder).join();
  final code = await child.exitCode;
  if (code != 0) {
    fail('Node sheba.js failed ($code): $err');
  }
  return jsonDecode(out) as Map<String, Object?>;
}

Future<List<Map<String, Object?>>> _curve(
  SolverRequest input,
  List<int> budgets,
  SolverOptions options,
) async {
  final child = await Process.start(
    'node',
    <String>[
      '-e',
      'const fs=require("node:fs");'
          'const api=require("./src/sheba.js");'
          'const d=JSON.parse(fs.readFileSync(0,"utf8"));'
          'process.stdout.write(JSON.stringify(api.curve(d.input,d.budgets,d.options)));',
    ],
    workingDirectory: Directory.current.path,
  );
  child.stdin.write(
    jsonEncode(<String, Object?>{
      'input': input.toJson(),
      'budgets': budgets,
      'options': options.toJson(),
    }),
  );
  await child.stdin.close();
  final out = await child.stdout.transform(utf8.decoder).join();
  final err = await child.stderr.transform(utf8.decoder).join();
  final code = await child.exitCode;
  if (code != 0) {
    fail('Node sheba.js curve failed ($code): $err');
  }
  return (jsonDecode(out) as List).cast<Map<String, Object?>>();
}

SolverChoice _choice(
  String id, {
  String window = 'W',
  String quest = 'Q',
  String team = 'T',
  String setup = 'S',
  int ap = 40,
  Map<String, int> items = const <String, int>{'bone': 1},
  Map<String, int> tracks = const <String, int>{},
  Map<String, int> bond = const <String, int>{},
}) => SolverChoice(
  id: id,
  event: 'ev',
  window: window,
  quest: quest,
  team: team,
  setup: setup,
  source: 'chaldea',
  samples: 100,
  approved: true,
  ap: ap,
  items: items,
  tracks: tracks,
  bond: bond,
);

SolverOptions _options({int? grossLimit, int? appleCountLimit}) =>
    SolverOptions(
      mode: SolverMode.material,
      beam: 64,
      maxNodes: 100000,
      grossLimit: grossLimit,
      appleCountLimit: appleCountLimit,
    );

void main() {
  group('P4.404 safe current-budget optimistic AP pruning', () {
    test('zero budget ignores owned apples: 30 variants stay optimal with bounded state visits and identical plan', () async {
      final choices = <SolverChoice>[
        for (var i = 0; i < 30; i++)
          _choice('c$i', team: 'T$i', setup: 'S$i'),
      ];
      SolverRequest req(int stock) => SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 1, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: stock, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 40, maxRuns: 2),
        ],
        choices: choices,
      );
      final options = _options(appleCountLimit: 0);
      final noStock = await _solve(req(0), options);
      final withStock = await _solve(req(1), options);
      expect(noStock['status'], 'optimal');
      expect(withStock['status'], 'optimal');
      expect((withStock['plan']! as Map)['runs'], 1);
      expect((withStock['plan']! as Map)['apples'], <String, Object?>{'gold': 0});
      expect((withStock['visited']! as int), lessThan(5000));
      expect(
        jsonEncode((noStock['plan']! as Map)['materials']),
        jsonEncode((withStock['plan']! as Map)['materials']),
      );
      expect(
        (noStock['plan']! as Map)['totalBond'],
        (withStock['plan']! as Map)['totalBond'],
      );
    });

    test('one allowed apple funds the second run while zero allowed makes the hard target honestly infeasible', () async {
      SolverRequest req() => SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 2, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 1, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 40, maxRuns: 2),
        ],
        choices: <SolverChoice>[
          _choice('c1'),
          _choice('c2', team: 'T2', setup: 'S2'),
        ],
      );
      final zero = await _solve(req(), _options(appleCountLimit: 0));
      final one = await _solve(req(), _options(appleCountLimit: 1));
      expect(zero['status'], 'infeasible');
      expect(zero['plan'], isNull);
      expect(one['status'], 'optimal');
      final plan = one['plan']! as Map<String, Object?>;
      expect(plan['runs'], 2);
      expect((plan['apples']! as Map)['gold'], 1);
      expect(plan['grossAppleAp'], 40);
      expect(plan['materials'], <String, Object?>{'bone': 2});
    });

    test('future window natural AP, future reward apple, remaining lock minimum, reserve and low-cost tail are not over-pruned', () async {
      // Future second window natural AP funds the second run at budget 0.
      final future = SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 2, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 5, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W1', ap: 40, maxRuns: 1),
          SolverWindow(id: 'W2', ap: 40, maxRuns: 2),
        ],
        choices: <SolverChoice>[
          _choice('c1', window: 'W1', team: 'T1'),
          _choice('c2', window: 'W2', team: 'T2'),
        ],
        locks: <SolverLock>[
          SolverLock(id: 'mustW2', choices: const <String>['c2'], min: 1),
        ],
      );
      final futureRes = await _solve(future, _options(appleCountLimit: 0));
      expect(futureRes['status'], 'optimal');
      final futurePlan = futureRes['plan']! as Map<String, Object?>;
      expect(futurePlan['runs'], 2);
      expect(futurePlan['grossAppleAp'], 0);
      expect(
        (futurePlan['steps']! as List)
            .map((s) => (s as Map)['window'])
            .toSet(),
        <String>{'W1', 'W2'},
      );
      expect(futurePlan['lockShortfall'], <String, Object?>{'mustW2': 0});

      // A reward apple (not stock) can arrive and fund the next run.
      final reward = SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 2, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 0, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 40, maxRuns: 2),
        ],
        choices: <SolverChoice>[
          _choice('c1', tracks: const <String, int>{'tr': 1}),
        ],
        tracks: <SolverTrack>[SolverTrack(id: 'tr')],
        rewards: <SolverReward>[
          SolverReward(
            id: 'r1',
            track: 'tr',
            first: 1,
            every: 1,
            limit: 1,
            apples: const <String, int>{'gold': 1},
          ),
        ],
      );
      final rewardRes = await _solve(reward, _options(appleCountLimit: 1));
      expect(rewardRes['status'], 'optimal');
      final rewardPlan = rewardRes['plan']! as Map<String, Object?>;
      expect(rewardPlan['runs'], 2);
      expect((rewardPlan['apples']! as Map)['gold'], 1);
      expect((rewardPlan['returned']! as Map)['gold'], 1);
      expect(rewardPlan['grossAppleAp'], 40);
      expect(rewardPlan['netAppleAp'], 0);

      // Reserve is excluded from spendable stock; limit caps uses per kind.
      final reserve = SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 2, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 10, reserve: 9, limit: 2),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 40, maxRuns: 2),
        ],
        choices: <SolverChoice>[_choice('c1')],
      );
      final reserveRes = await _solve(reserve, _options(appleCountLimit: 5));
      expect(reserveRes['status'], 'optimal');
      expect((reserveRes['plan']! as Map)['runs'], 2);
      expect(((reserveRes['plan']! as Map)['apples']! as Map)['gold'], 1);

      // Low-cost tail: cheap 10 AP run remains reachable after a 40 AP run.
      final tail = SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 11, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 0, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 50, maxRuns: 3),
        ],
        choices: <SolverChoice>[
          _choice('big', ap: 40, team: 'T1', setup: 'S1', items: const <String, int>{'bone': 10}),
          _choice('small', ap: 10, team: 'T1', setup: 'S1', items: const <String, int>{'bone': 1}),
        ],
      );
      final tailRes = await _solve(tail, _options(appleCountLimit: 0));
      expect(tailRes['status'], 'optimal');
      final tailPlan = tailRes['plan']! as Map<String, Object?>;
      expect(tailPlan['runs'], 2);
      expect(tailPlan['materials'], <String, Object?>{'bone': 11});
      expect(tailPlan['usedAp'], 50);
    });

    test('curve points match direct solve at every budget and do not force spending', () async {
      final request = SolverRequest(
        selectedEvents: const <String>['ev'],
        targets: const <SolverTarget>[
          SolverTarget(id: 'bone', need: 3, priority: 1, hard: true),
        ],
        people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
        apples: const <SolverApple>[
          SolverApple(id: 'gold', ap: 40, stock: 2, reserve: 0),
        ],
        windows: <SolverWindow>[
          SolverWindow(id: 'W', ap: 40, maxRuns: 4),
        ],
        choices: <SolverChoice>[
          _choice('c1'),
          _choice('c2', team: 'T2', setup: 'S2'),
        ],
      );
      final options = _options();
      const budgets = <int>[0, 40, 80, 120];
      final curve = await _curve(request, budgets, options);
      expect(curve.map((e) => e['grossLimit']).toList(), budgets);
      for (var i = 0; i < budgets.length; i++) {
        final direct = await _solve(
          request,
          _options(grossLimit: budgets[i]),
        );
        final point = curve[i];
        expect(point['status'], direct['status']);
        expect(
          (point['plan'] as Map?)?['runs'],
          (direct['plan'] as Map?)?['runs'],
        );
        expect(
          (point['plan'] as Map?)?['apples'],
          (direct['plan'] as Map?)?['apples'],
        );
      }
      expect((curve[2]['plan']! as Map)['runs'], 3);
      expect((curve[2]['plan']! as Map)['grossAppleAp'], 80);
      expect((curve[3]['plan']! as Map)['grossAppleAp'], 80);
    });
  });
}
