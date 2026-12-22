// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:sheba_contracts/sheba_contracts.dart';

import 'models.dart';

/// Immutable 7-tuple stamping every solver request and response so stale or
/// cross-account/cross-revision replies are strictly discarded (`02-OPTIMIZER.md`).
final class SolverJobStamp {
  const SolverJobStamp({
    required this.requestId,
    required this.accountKey,
    required this.snapshotId,
    required this.planRevision,
    required this.dataVersion,
    required this.ruleVersion,
    required this.inputHash,
  });

  final int requestId;
  final AccountKey accountKey;
  final String? snapshotId;
  final int planRevision;
  final String dataVersion;
  final String ruleVersion;
  final String inputHash;

  bool matchesExact(SolverJobStamp other) =>
      requestId == other.requestId &&
      accountKey == other.accountKey &&
      snapshotId == other.snapshotId &&
      planRevision == other.planRevision &&
      dataVersion == other.dataVersion &&
      ruleVersion == other.ruleVersion &&
      inputHash == other.inputHash;
}

/// Request payload dispatched to a [SolverWorkerPort.solve] implementation.
final class SolverJobRequest {
  SolverJobRequest({
    required this.stamp,
    required Map<String, Object?> inputJson,
    SolverOptions? options,
    this.timeout,
  }) : inputJson = Map<String, Object?>.unmodifiable(inputJson),
       options = options ?? SolverOptions();

  factory SolverJobRequest.fromBundle({
    required int requestId,
    required CompiledSolverBundle bundle,
    SolverOptions? options,
    Duration? timeout,
  }) {
    return SolverJobRequest(
      stamp: SolverJobStamp(
        requestId: requestId,
        accountKey: bundle.accountKey,
        snapshotId: bundle.baseSnapshotId,
        planRevision: bundle.planRevision,
        dataVersion: bundle.dataVersion,
        ruleVersion: bundle.ruleVersion,
        inputHash: bundle.inputHash,
      ),
      inputJson: jsonDecode(bundle.canonicalJson) as Map<String, Object?>,
      options: options,
      timeout: timeout,
    );
  }

  final SolverJobStamp stamp;
  final Map<String, Object?> inputJson;
  final SolverOptions options;
  final Duration? timeout;
}

/// Budget marginal curve request dispatched to [SolverWorkerPort.curve].
final class SolverCurveRequest {
  SolverCurveRequest({
    required this.stamp,
    required Map<String, Object?> inputJson,
    required List<int> budgets,
    SolverOptions? options,
    this.timeoutPerPoint,
    this.budgetIsAppleCount = false,
  }) : inputJson = Map<String, Object?>.unmodifiable(inputJson),
       budgets = List<int>.unmodifiable(budgets),
       options = options ?? SolverOptions();

  factory SolverCurveRequest.fromBundle({
    required int requestId,
    required CompiledSolverBundle bundle,
    required List<int> budgets,
    SolverOptions? options,
    Duration? timeoutPerPoint,
    bool budgetIsAppleCount = false,
  }) {
    return SolverCurveRequest(
      stamp: SolverJobStamp(
        requestId: requestId,
        accountKey: bundle.accountKey,
        snapshotId: bundle.baseSnapshotId,
        planRevision: bundle.planRevision,
        dataVersion: bundle.dataVersion,
        ruleVersion: bundle.ruleVersion,
        inputHash: bundle.inputHash,
      ),
      inputJson: jsonDecode(bundle.canonicalJson) as Map<String, Object?>,
      budgets: budgets,
      options: options,
      timeoutPerPoint: timeoutPerPoint,
      budgetIsAppleCount: budgetIsAppleCount,
    );
  }

  final SolverJobStamp stamp;
  final Map<String, Object?> inputJson;
  final List<int> budgets;
  final SolverOptions options;
  final Duration? timeoutPerPoint;
  final bool budgetIsAppleCount;
}

/// Typed solver response preserving the full raw JSON map for exact parity checks.
final class SolverSolveResponse {
  SolverSolveResponse({
    required this.stamp,
    required this.status,
    required this.exhaustive,
    required this.truncated,
    required this.pruned,
    required this.visited,
    required List<String> skipped,
    this.plan,
    this.closest,
    this.beforeSwitchReduction,
    required List<Map<String, Object?>> frontier,
    required Map<String, Object?> rawResult,
  }) : skipped = List<String>.unmodifiable(skipped),
       frontier = List<Map<String, Object?>>.unmodifiable(frontier),
       rawResult = Map<String, Object?>.unmodifiable(rawResult);

  factory SolverSolveResponse.fromRaw({
    required SolverJobStamp stamp,
    required Map<String, Object?> raw,
  }) {
    final List<Object?> rawSkipped =
        (raw['skipped'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> rawFrontier =
        (raw['frontier'] as List<Object?>?) ?? const <Object?>[];
    return SolverSolveResponse(
      stamp: stamp,
      status: (raw['status'] as String?) ?? 'unknown',
      exhaustive: (raw['exhaustive'] as bool?) ?? false,
      truncated: (raw['truncated'] as bool?) ?? false,
      pruned: (raw['pruned'] as bool?) ?? false,
      visited: (raw['visited'] as num?)?.toInt() ?? 0,
      skipped: <String>[for (final Object? s in rawSkipped) s.toString()],
      plan: _asStringMap(raw['plan']),
      closest: _asStringMap(raw['closest']),
      beforeSwitchReduction: _asStringMap(raw['beforeSwitchReduction']),
      frontier: <Map<String, Object?>>[
        for (final Object? f in rawFrontier)
          if (f is Map<Object?, Object?>) _asStringMap(f)!,
      ],
      rawResult: raw,
    );
  }

  final SolverJobStamp stamp;
  final String status;
  final bool exhaustive;
  final bool truncated;
  final bool pruned;
  final int visited;
  final List<String> skipped;
  final Map<String, Object?>? plan;
  final Map<String, Object?>? closest;
  final Map<String, Object?>? beforeSwitchReduction;
  final List<Map<String, Object?>> frontier;
  final Map<String, Object?> rawResult;
}

/// Single gross-budget point on the marginal solver curve.
final class SolverCurvePoint {
  const SolverCurvePoint({
    required this.grossLimit,
    required this.status,
    this.plan,
  });

  final int grossLimit;
  final String status;
  final Map<String, Object?>? plan;

  Map<String, Object?> toJson() => <String, Object?>{
    'grossLimit': grossLimit,
    'status': status,
    'plan': plan,
  };
}

/// Complete budget marginal curve response.
final class SolverCurveResponse {
  SolverCurveResponse({
    required this.stamp,
    required List<SolverCurvePoint> points,
  }) : points = List<SolverCurvePoint>.unmodifiable(points);

  final SolverJobStamp stamp;
  final List<SolverCurvePoint> points;
}

/// Abstract worker boundary separating pure-Dart orchestration from the
/// Flutter/QuickJS isolate adapter (`adapters/solver_js`).
abstract interface class SolverWorkerPort {
  Future<SolverSolveResponse> solve(SolverJobRequest request);

  Future<SolverCurveResponse> curve(SolverCurveRequest request);

  /// Cancels any active synchronous JS solve by recycling/disposing the
  /// background worker unit cleanly (never claiming mid-search resume).
  Future<void> cancelActive();

  Future<void> dispose();
}

/// Optional synchronous abort for owner teardown paths that cannot await
/// (for example Flutter [ChangeNotifier.dispose]). It must release isolates,
/// ports and timers immediately and make all pending calls fail as canceled.
abstract interface class SyncAbortableSolverWorker {
  void abortSync();
}

/// Outcome status returned by [SolverJobCoordinator].
enum SolverOutcomeStatus {
  accepted,
  staleDiscarded,
  canceled,
  timedOut,
  failed,
}

/// Result wrapper emitted by [SolverJobCoordinator] for every submitted job.
final class SolverDispatchOutcome<T> {
  const SolverDispatchOutcome({
    required this.status,
    required this.stamp,
    this.response,
    this.error,
  });

  final SolverOutcomeStatus status;
  final SolverJobStamp stamp;
  final T? response;
  final ShebaError? error;

  bool get isAccepted => status == SolverOutcomeStatus.accepted;
}

/// Coordinates background solver execution with monotonic `requestId`s, strict
/// 7-tuple staleness validation, worker recycling on cancel/timeout, and
/// preservation of the last verified result (`02-OPTIMIZER.md` § P4.02).
final class SolverJobCoordinator {
  SolverJobCoordinator({required this.worker});

  final SolverWorkerPort worker;

  int _nextRequestId = 0;
  int _submissionGeneration = 0;
  SolverJobStamp? _activeStamp;
  SolverSolveResponse? _lastVerifiedSolve;
  SolverCurveResponse? _lastVerifiedCurve;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  int get latestRequestId => _nextRequestId;
  SolverJobStamp? get activeStamp => _activeStamp;
  SolverSolveResponse? get lastVerifiedSolve => _lastVerifiedSolve;
  SolverCurveResponse? get lastVerifiedCurve => _lastVerifiedCurve;

  /// Submits a single solve job from a compiled bundle, superseding any older
  /// in-flight request and validating the full 7-tuple stamp before accepting.
  Future<SolverDispatchOutcome<SolverSolveResponse>> submitBundleSolve({
    required CompiledSolverBundle bundle,
    SolverOptions? options,
    Duration? timeout,
  }) {
    final int id = ++_nextRequestId;
    final SolverJobRequest request = SolverJobRequest.fromBundle(
      requestId: id,
      bundle: bundle,
      options: options,
      timeout: timeout,
    );
    return submitSolve(request);
  }

  /// Submits a single [SolverJobRequest], superseding any older in-flight
  /// request and discarding stale/mismatched 7-tuple responses cleanly.
  Future<SolverDispatchOutcome<SolverSolveResponse>> submitSolve(
    SolverJobRequest request,
  ) async {
    _ensureNotDisposed();
    final generation = ++_submissionGeneration;
    if (request.stamp.requestId > _nextRequestId) {
      _nextRequestId = request.stamp.requestId;
    }
    if (_activeStamp != null) {
      await worker.cancelActive();
    }
    if (_disposed || generation != _submissionGeneration) {
      return SolverDispatchOutcome<SolverSolveResponse>(
        status: SolverOutcomeStatus.staleDiscarded,
        stamp: request.stamp,
      );
    }
    _activeStamp = request.stamp;

    try {
      final SolverSolveResponse response = await worker.solve(request);
      final bool isStillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (isStillActive) {
        _activeStamp = null;
      }
      if (_disposed ||
          !isStillActive ||
          !request.stamp.matchesExact(response.stamp)) {
        return SolverDispatchOutcome<SolverSolveResponse>(
          status: SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
        );
      }
      _lastVerifiedSolve = response;
      return SolverDispatchOutcome<SolverSolveResponse>(
        status: SolverOutcomeStatus.accepted,
        stamp: request.stamp,
        response: response,
      );
    } on TimeoutException {
      final bool stillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (stillActive) {
        _activeStamp = null;
        await worker.cancelActive();
      }
      return SolverDispatchOutcome<SolverSolveResponse>(
        status: stillActive
            ? SolverOutcomeStatus.timedOut
            : SolverOutcomeStatus.staleDiscarded,
        stamp: request.stamp,
        error: const ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: '后台求解超时，已回收工作单元并保留上次已验证结果。',
          causeCode: 'optimizer.worker_timeout',
        ),
      );
    } on ShebaError catch (error) {
      final bool stillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (error.kind == ShebaFailureKind.userCanceled) {
        if (stillActive) {
          _activeStamp = null;
        }
        return SolverDispatchOutcome<SolverSolveResponse>(
          status: stillActive
              ? SolverOutcomeStatus.canceled
              : SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
          error: error,
        );
      }
      if (!stillActive) {
        return SolverDispatchOutcome<SolverSolveResponse>(
          status: SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
        );
      }
      _activeStamp = null;
      if (error.causeCode == 'solver_js.timeout') {
        await worker.cancelActive();
        return SolverDispatchOutcome<SolverSolveResponse>(
          status: SolverOutcomeStatus.timedOut,
          stamp: request.stamp,
          error: error,
        );
      }
      return SolverDispatchOutcome<SolverSolveResponse>(
        status: SolverOutcomeStatus.failed,
        stamp: request.stamp,
        error: error,
      );
    }
  }

  /// Submits a budget marginal curve job with the same 7-tuple isolation.
  Future<SolverDispatchOutcome<SolverCurveResponse>> submitCurve(
    SolverCurveRequest request,
  ) async {
    _ensureNotDisposed();
    final generation = ++_submissionGeneration;
    if (request.stamp.requestId > _nextRequestId) {
      _nextRequestId = request.stamp.requestId;
    }
    if (_activeStamp != null) {
      await worker.cancelActive();
    }
    if (_disposed || generation != _submissionGeneration) {
      return SolverDispatchOutcome<SolverCurveResponse>(
        status: SolverOutcomeStatus.staleDiscarded,
        stamp: request.stamp,
      );
    }
    _activeStamp = request.stamp;

    try {
      final SolverCurveResponse response = await worker.curve(request);
      final bool isStillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (isStillActive) {
        _activeStamp = null;
      }
      if (_disposed ||
          !isStillActive ||
          !request.stamp.matchesExact(response.stamp)) {
        return SolverDispatchOutcome<SolverCurveResponse>(
          status: SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
        );
      }
      _lastVerifiedCurve = response;
      return SolverDispatchOutcome<SolverCurveResponse>(
        status: SolverOutcomeStatus.accepted,
        stamp: request.stamp,
        response: response,
      );
    } on TimeoutException {
      final bool stillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (stillActive) {
        _activeStamp = null;
        await worker.cancelActive();
      }
      return SolverDispatchOutcome<SolverCurveResponse>(
        status: stillActive
            ? SolverOutcomeStatus.timedOut
            : SolverOutcomeStatus.staleDiscarded,
        stamp: request.stamp,
        error: const ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: '预算曲线求解超时，已回收工作单元并保留上次已验证结果。',
          causeCode: 'optimizer.worker_timeout',
        ),
      );
    } on ShebaError catch (error) {
      final bool stillActive =
          generation == _submissionGeneration &&
          _activeStamp != null &&
          _activeStamp!.matchesExact(request.stamp);
      if (error.kind == ShebaFailureKind.userCanceled) {
        if (stillActive) {
          _activeStamp = null;
        }
        return SolverDispatchOutcome<SolverCurveResponse>(
          status: stillActive
              ? SolverOutcomeStatus.canceled
              : SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
          error: error,
        );
      }
      if (!stillActive) {
        return SolverDispatchOutcome<SolverCurveResponse>(
          status: SolverOutcomeStatus.staleDiscarded,
          stamp: request.stamp,
        );
      }
      _activeStamp = null;
      return SolverDispatchOutcome<SolverCurveResponse>(
        status: error.causeCode == 'solver_js.timeout'
            ? SolverOutcomeStatus.timedOut
            : SolverOutcomeStatus.failed,
        stamp: request.stamp,
        error: error,
      );
    }
  }

  /// Invalidates any in-flight job (e.g. on account/tab/snapshot/revision switch)
  /// and recycles the worker while preserving the last verified result.
  Future<void> cancelActive() async {
    if (_disposed) {
      return;
    }
    _submissionGeneration++;
    _activeStamp = null;
    await worker.cancelActive();
  }

  /// Clears active context (e.g., on account switch), cancelling any in-flight
  /// job so its late response is discarded and never contaminates the new account.
  Future<void> invalidateContext({bool clearVerifiedCache = false}) async {
    if (_disposed) {
      return;
    }
    _submissionGeneration++;
    _activeStamp = null;
    if (clearVerifiedCache) {
      _lastVerifiedSolve = null;
      _lastVerifiedCurve = null;
    }
    await worker.cancelActive();
  }

  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) {
      return existing;
    }
    _disposed = true;
    _activeStamp = null;
    _submissionGeneration++;
    final future = worker.dispose();
    _disposeFuture = future;
    return future;
  }

  /// Synchronous owner teardown: abort the owned worker without awaiting and
  /// leave the coordinator permanently disposed.
  void disposeNow() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _activeStamp = null;
    _submissionGeneration++;
    final ownedWorker = worker;
    if (ownedWorker is SyncAbortableSolverWorker) {
      (ownedWorker as SyncAbortableSolverWorker).abortSync();
      _disposeFuture ??= Future<void>.value();
    } else {
      final future = ownedWorker.dispose();
      _disposeFuture ??= future;
      unawaited(future.catchError((Object _) {}));
    }
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '求解协调器已释放。',
        causeCode: 'optimizer.coordinator_disposed',
      );
    }
  }
}

Map<String, Object?>? _asStringMap(Object? raw) {
  if (raw is! Map<Object?, Object?>) {
    return null;
  }
  return <String, Object?>{
    for (final MapEntry<Object?, Object?> e in raw.entries)
      e.key.toString(): e.value,
  };
}
