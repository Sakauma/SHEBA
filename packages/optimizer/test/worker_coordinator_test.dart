// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

SolverJobStamp _stamp({
  required int requestId,
  String accountKey = 'acct-cn',
  String? snapshotId = 'snap-1',
  int planRevision = 1,
  String dataVersion = '2026.12.v1',
  String ruleVersion = 'p4.02-v1',
  String inputHash = 'hash-a',
}) {
  return SolverJobStamp(
    requestId: requestId,
    accountKey: AccountKey(accountKey),
    snapshotId: snapshotId,
    planRevision: planRevision,
    dataVersion: dataVersion,
    ruleVersion: ruleVersion,
    inputHash: inputHash,
  );
}

SolverSolveResponse _okResponse(SolverJobStamp stamp, {required int runs}) {
  return SolverSolveResponse(
    stamp: stamp,
    status: 'optimal',
    exhaustive: true,
    truncated: false,
    pruned: false,
    visited: 12,
    skipped: const <String>[],
    plan: <String, Object?>{'runs': runs},
    frontier: const <Map<String, Object?>>[],
    rawResult: <String, Object?>{
      'version': 1,
      'status': 'optimal',
      'plan': <String, Object?>{'runs': runs},
    },
  );
}

void main() {
  group('P4.02 SolverJobCoordinator 7-Tuple Isolation & Worker Recycle', () {
    test(
      'discards mismatched 7-tuple responses (account, snapshot, revision, inputHash) and keeps last verified result intact',
      () async {
        final _ControlledFakeWorker worker = _ControlledFakeWorker();
        final SolverJobCoordinator coordinator =
            SolverJobCoordinator(worker: worker);
        addTearDown(coordinator.dispose);

        // 1. Baseline accepted solve.
        final SolverJobStamp s1 = _stamp(requestId: 1);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f1 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s1, inputJson: const <String, Object?>{}),
        );
        worker.completeSolve(1, _okResponse(s1, runs: 5));
        final SolverDispatchOutcome<SolverSolveResponse> out1 = await f1;
        expect(out1.isAccepted, isTrue);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 5);

        // 2. Worker replies with mutated accountKey -> discarded!
        final SolverJobStamp s2 = _stamp(requestId: 2);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f2 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s2, inputJson: const <String, Object?>{}),
        );
        worker.completeSolve(
          2,
          _okResponse(_stamp(requestId: 2, accountKey: 'acct-jp'), runs: 99),
        );
        final SolverDispatchOutcome<SolverSolveResponse> out2 = await f2;
        expect(out2.status, SolverOutcomeStatus.staleDiscarded);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 5);

        // 3. Worker replies with mutated snapshotId -> discarded!
        final SolverJobStamp s3 = _stamp(requestId: 3);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f3 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s3, inputJson: const <String, Object?>{}),
        );
        worker.completeSolve(
          3,
          _okResponse(_stamp(requestId: 3, snapshotId: 'snap-old'), runs: 77),
        );
        expect((await f3).status, SolverOutcomeStatus.staleDiscarded);

        // 4. Worker replies with mutated planRevision or inputHash -> discarded!
        final SolverJobStamp s4 = _stamp(requestId: 4);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f4 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s4, inputJson: const <String, Object?>{}),
        );
        worker.completeSolve(
          4,
          _okResponse(
            _stamp(requestId: 4, planRevision: 9, inputHash: 'hash-stale'),
            runs: 88,
          ),
        );
        expect((await f4).status, SolverOutcomeStatus.staleDiscarded);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 5);
      },
    );

    test(
      'supersedes older slower job when newer fast job arrives and discards late older completion',
      () async {
        final _ControlledFakeWorker worker = _ControlledFakeWorker();
        final SolverJobCoordinator coordinator =
            SolverJobCoordinator(worker: worker);
        addTearDown(coordinator.dispose);

        final SolverJobStamp slowStamp =
            _stamp(requestId: 1, inputHash: 'slow-hash');
        final Future<SolverDispatchOutcome<SolverSolveResponse>> slowFuture =
            coordinator.submitSolve(
          SolverJobRequest(
            stamp: slowStamp,
            inputJson: const <String, Object?>{},
          ),
        );

        final SolverJobStamp fastStamp =
            _stamp(requestId: 2, inputHash: 'fast-hash');
        final Future<SolverDispatchOutcome<SolverSolveResponse>> fastFuture =
            coordinator.submitSolve(
          SolverJobRequest(
            stamp: fastStamp,
            inputJson: const <String, Object?>{},
          ),
        );

        // Newer fast job completes first (yield microtask so cancelActive finishes).
        await Future<void>.delayed(Duration.zero);
        worker.completeSolve(2, _okResponse(fastStamp, runs: 7));
        final SolverDispatchOutcome<SolverSolveResponse> fastOut =
            await fastFuture;
        expect(fastOut.isAccepted, isTrue);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 7);

        // Older slower job resolves late -> strictly discarded; verified stays 7.
        worker.completeSolve(1, _okResponse(slowStamp, runs: 999));
        final SolverDispatchOutcome<SolverSolveResponse> slowOut =
            await slowFuture;
        expect(slowOut.status, SolverOutcomeStatus.staleDiscarded);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 7);
        expect(worker.cancelCount, greaterThanOrEqualTo(1));
      },
    );

    test(
      'cancel and timeout recycle worker cleanly while preserving last verified result',
      () async {
        final _ControlledFakeWorker worker = _ControlledFakeWorker();
        final SolverJobCoordinator coordinator =
            SolverJobCoordinator(worker: worker);
        addTearDown(coordinator.dispose);

        // Establish verified result (runs: 6).
        final SolverJobStamp s1 = _stamp(requestId: 1);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f1 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s1, inputJson: const <String, Object?>{}),
        );
        worker.completeSolve(1, _okResponse(s1, runs: 6));
        expect((await f1).isAccepted, isTrue);

        // Cancel in-flight job 2.
        final SolverJobStamp s2 = _stamp(requestId: 2);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f2 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s2, inputJson: const <String, Object?>{}),
        );
        await coordinator.cancelActive();
        worker.failSolve(
          2,
          const ShebaError(
            kind: ShebaFailureKind.userCanceled,
            summary: 'canceled',
            causeCode: 'solver_js.canceled',
          ),
        );
        final SolverDispatchOutcome<SolverSolveResponse> out2 = await f2;
        expect(out2.status, SolverOutcomeStatus.staleDiscarded);
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 6);
        final int cancelsAfterCancel = worker.cancelCount;
        expect(cancelsAfterCancel, greaterThanOrEqualTo(1));

        // Timeout in-flight job 3 -> triggers worker recycle and preserves runs: 6.
        final SolverJobStamp s3 = _stamp(requestId: 3);
        final Future<SolverDispatchOutcome<SolverSolveResponse>> f3 =
            coordinator.submitSolve(
          SolverJobRequest(stamp: s3, inputJson: const <String, Object?>{}),
        );
        worker.failSolve(3, TimeoutException('exceeded'));
        final SolverDispatchOutcome<SolverSolveResponse> out3 = await f3;
        expect(out3.status, SolverOutcomeStatus.timedOut);
        expect(worker.cancelCount, greaterThan(cancelsAfterCancel));
        expect(coordinator.lastVerifiedSolve?.plan?['runs'], 6);
      },
    );
  });
}

final class _ControlledFakeWorker implements SolverWorkerPort {
  final Map<int, Completer<SolverSolveResponse>> _pending =
      <int, Completer<SolverSolveResponse>>{};
  int cancelCount = 0;
  bool disposed = false;

  void completeSolve(int requestId, SolverSolveResponse response) {
    final Completer<SolverSolveResponse>? c = _pending.remove(requestId);
    if (c != null && !c.isCompleted) {
      c.complete(response);
    }
  }

  void failSolve(int requestId, Object error) {
    final Completer<SolverSolveResponse>? c = _pending.remove(requestId);
    if (c != null && !c.isCompleted) {
      c.completeError(error);
    }
  }

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) {
    final Completer<SolverSolveResponse> completer =
        Completer<SolverSolveResponse>();
    _pending[request.stamp.requestId] = completer;
    return completer.future;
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
    cancelCount++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}
