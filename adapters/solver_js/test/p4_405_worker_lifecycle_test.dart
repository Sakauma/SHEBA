// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_solver_js/sheba_adapter_solver_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

SolverRequest _request() => SolverRequest(
  selectedEvents: const <String>['ev'],
  targets: const <SolverTarget>[
    SolverTarget(id: 'bone', need: 1, hard: true),
  ],
  people: <SolverPerson>[SolverPerson(id: 'p', remaining: 100)],
  apples: const <SolverApple>[
    SolverApple(id: 'gold', ap: 40, stock: 1),
  ],
  windows: <SolverWindow>[
    SolverWindow(id: 'W', ap: 40, maxRuns: 2),
  ],
  choices: <SolverChoice>[
    SolverChoice(
      id: 'c1',
      event: 'ev',
      window: 'W',
      quest: 'Q',
      team: 'T',
      setup: 'S',
      source: 'chaldea',
      samples: 100,
      approved: true,
      ap: 40,
      items: const <String, int>{'bone': 1},
    ),
  ],
);

SolverJobRequest _job(int id) => SolverJobRequest(
  stamp: SolverJobStamp(
    requestId: id,
    accountKey: AccountKey('p405'),
    snapshotId: 'snap',
    planRevision: 1,
    dataVersion: 'v1',
    ruleVersion: 'p405',
    inputHash: 'hash-$id',
  ),
  inputJson: _request().toJson(),
  options: SolverOptions(mode: SolverMode.material, beam: 64),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P4.405 QuickJsSolverWorker cancel/dispose ownership', () {
    test('three close/reopen cycles solve and dispose with shared completion', () async {
      for (var cycle = 0; cycle < 3; cycle++) {
        final worker = QuickJsSolverWorker(bundle: rootBundle);
        final response = await worker.solve(_job(cycle + 1));
        expect(response.plan?['runs'], 1);
        final d1 = worker.dispose();
        final d2 = worker.dispose();
        expect(identical(d1, d2), isTrue);
        await Future.wait(<Future<void>>[d1, d2]);
        expect(worker.spawnCount, 1);
        await expectLater(
          () => worker.solve(_job(cycle + 10)),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'solver_js.disposed',
            ),
          ),
        );
      }
    });

    test('cancelActive during initialization aborts that call and next solve respawns cleanly', () async {
      final worker = QuickJsSolverWorker(bundle: rootBundle);
      final pending = worker.solve(_job(1));
      final pendingExpect = expectLater(
        pending,
        throwsA(
          isA<ShebaError>().having(
            (e) => e.kind,
            'kind',
            ShebaFailureKind.userCanceled,
          ),
        ),
      );
      final cancelFuture = worker.cancelActive();
      await cancelFuture;
      final cancelAgain = worker.cancelActive();
      await cancelAgain;
      await pendingExpect;
      final response = await worker.solve(_job(2));
      expect(response.plan?['runs'], 1);
      expect(worker.spawnCount, 2);
      await worker.dispose();
    });

    test('dispose while solve is in flight fails canceled, concurrent dispose shares future and late result cannot revive', () async {
      final worker = QuickJsSolverWorker(bundle: rootBundle);
      final pending = worker.solve(_job(1));
      final pendingExpect = expectLater(
        pending,
        throwsA(
          isA<ShebaError>().having(
            (e) => e.kind,
            'kind',
            ShebaFailureKind.userCanceled,
          ),
        ),
      );
      final d1 = worker.dispose();
      final d2 = worker.dispose();
      expect(identical(d1, d2), isTrue);
      await Future.wait(<Future<void>>[d1, d2]);
      await pendingExpect;
      expect(worker.spawnCount, 1);
      await worker.dispose();
    });

    test('coordinator concurrent dispose shares completion and discards in-flight outcome', () async {
      final worker = QuickJsSolverWorker(bundle: rootBundle);
      final coordinator = SolverJobCoordinator(worker: worker);
      final pending = coordinator.submitSolve(_job(1));
      final d1 = coordinator.dispose();
      final d2 = coordinator.dispose();
      expect(identical(d1, d2), isTrue);
      await Future.wait(<Future<void>>[d1, d2]);
      final outcome = await pending;
      expect(outcome.isAccepted, isFalse);
      expect(coordinator.lastVerifiedSolve, isNull);
      await coordinator.dispose();
      await expectLater(
        () => coordinator.submitSolve(_job(2)),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'optimizer.coordinator_disposed',
          ),
        ),
      );
    });
  });
}
