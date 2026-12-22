// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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

SolverRequest _request({required int appleLimit}) => SolverRequest(
  selectedEvents: <String>['ev7701'],
  targets: const <SolverTarget>[
    SolverTarget(id: 'itm7701', need: 3, hard: true),
    SolverTarget(id: 'itm7702', need: 2, hard: true),
  ],
  people: <SolverPerson>[
    SolverPerson(id: 'svt-u', remaining: 100),
    SolverPerson(id: 'svt-v', remaining: 200),
  ],
  apples: <SolverApple>[
    SolverApple(id: 'gold', ap: 30, stock: appleLimit, reserve: 0),
  ],
  windows: <SolverWindow>[
    SolverWindow(id: 'win-7701', ap: 30, maxRuns: 3),
  ],
  choices: <SolverChoice>[
    SolverChoice(
      id: 'a_u',
      event: 'ev7701',
      window: 'win-7701',
      quest: 'q880101',
      team: 'team-u',
      setup: 'setup-au',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 30,
      items: const <String, int>{'itm7701': 2},
      bond: const <String, int>{'svt-u': 100},
    ),
    SolverChoice(
      id: 'a_v',
      event: 'ev7701',
      window: 'win-7701',
      quest: 'q880101',
      team: 'team-v',
      setup: 'setup-av',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 30,
      items: const <String, int>{'itm7701': 2},
      bond: const <String, int>{'svt-v': 100},
    ),
    SolverChoice(
      id: 'b_u',
      event: 'ev7701',
      window: 'win-7701',
      quest: 'q880102',
      team: 'team-u',
      setup: 'setup-bu',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 30,
      items: const <String, int>{'itm7702': 2},
      bond: const <String, int>{'svt-u': 100},
    ),
  ],
);

void main() {
  test('P4.406 different IDs/quantities: independent hand enumeration matches Node solver and one-apple cap is infeasible', () async {
    // Independent oracle: brute force all run triples (aU, aV, bU).
    // Natural AP 30 + at most 2*30 apple AP => at most 3 runs of 30 AP.
    // Needs 3 X (2 per A run) and 2 Y (2 per B run); u cap 100, v cap 200.
    var bestBond = -1;
    var best = <int>[0, 0, 0];
    final feasible = <List<int>>[];
    for (var aU = 0; aU <= 3; aU++) {
      for (var aV = 0; aV <= 3; aV++) {
        for (var bU = 0; bU <= 3; bU++) {
          final totalRuns = aU + aV + bU;
          if (totalRuns == 0 || totalRuns > 3) continue;
          if (2 * (aU + aV) < 3 || 2 * bU < 2) continue;
          feasible.add(<int>[aU, aV, bU]);
          final u = math.min(100, 100 * (aU + bU));
          final v = math.min(200, 100 * aV);
          final bond = u + v;
          if (bond > bestBond) {
            bestBond = bond;
            best = <int>[aU, aV, bU];
          }
        }
      }
    }
    expect(feasible, isNotEmpty);
    expect(bestBond, 300);
    expect(best, <int>[0, 2, 1]);

    final options = SolverOptions(
      mode: SolverMode.material,
      beam: 64,
      maxNodes: 100000,
      appleCountLimit: 2,
    );
    final res = await _solve(_request(appleLimit: 2), options);
    expect(res['status'], 'optimal');
    final plan = res['plan']! as Map<String, Object?>;
    expect(plan['runs'], 3);
    expect(plan['grossAppleAp'], 60);
    expect(plan['apples'], <String, Object?>{'gold': 2});
    expect(plan['totalBond'], bestBond);
    expect(plan['bond'], <String, Object?>{'svt-u': 100, 'svt-v': 200});
    final materials = plan['materials']! as Map<String, Object?>;
    expect(materials['itm7701']! as int, greaterThanOrEqualTo(3));
    expect(materials['itm7702']! as int, greaterThanOrEqualTo(2));
    final counts = <String, int>{};
    for (final step in (plan['steps']! as List).cast<Map<String, Object?>>()) {
      counts[step['choice']! as String] =
          (counts[step['choice']! as String] ?? 0) + (step['runs']! as int);
    }
    expect(counts, <String, int>{'a_v': 2, 'b_u': 1});
    expect(counts['a_u'] ?? 0, 0);

    // Single-factor J1 analogue: only the apple cap changes to one (max 2 runs).
    final capped = await _solve(
      _request(appleLimit: 1),
      SolverOptions(
        mode: SolverMode.material,
        beam: 64,
        maxNodes: 100000,
        appleCountLimit: 1,
      ),
    );
    expect(capped['plan'], isNull);
    expect(capped['status'], anyOf('infeasible', 'unknown'));
  });
}
