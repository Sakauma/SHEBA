// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:sheba_adapter_js_host/sheba_adapter_js_host.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

/// Production [SolverWorkerPort] backed by P0.05 [QuickJsHost] (`adapters/js_host`).
///
/// Safety & lifecycle guarantees (`02-OPTIMIZER.md` § P4.02):
/// - Loads ONLY the SHA-256-pinned built-in `sheba_optimizer.js` asset
///   ([TrustedJsAssets.optimizer]) into an isolated worker Isolate.
/// - Dispatches `SHEBA.solveJSON` via safe `callJSON('solve', ...)` — zero `eval`.
/// - On [cancelActive] or timeout, disposes the active worker Isolate cleanly
///   and lazily spawns a fresh worker on the next request (never claiming
///   mid-search resume).
final class QuickJsSolverWorker implements SolverWorkerPort {
  QuickJsSolverWorker({
    JsHostPort Function()? hostFactory,
    this.bundle,
    this.assetLoader,
    this.validateSchemaBeforeDispatch = true,
  }) : _hostFactory = hostFactory ?? QuickJsHost.new;

  final JsHostPort Function() _hostFactory;
  final AssetBundle? bundle;
  final Future<String> Function(String assetKey)? assetLoader;
  final bool validateSchemaBeforeDispatch;

  JsHostPort? _host;
  bool _loaded = false;
  bool _disposed = false;
  int _epoch = 0;
  int _spawnCount = 0;

  /// Number of worker Isolates spawned across the lifetime of this adapter
  /// (useful for verifying clean worker recycling after cancel/timeout).
  int get spawnCount => _spawnCount;

  Future<JsHostPort> _ensureHost(int expectedEpoch) async {
    _checkActive(expectedEpoch);
    JsHostPort? host = _host;
    if (host == null) {
      host = _hostFactory();
      _host = host;
      _loaded = false;
      _spawnCount++;
    }
    if (!_loaded) {
      await host.loadFixedAsset(
        TrustedJsAssets.optimizer,
        bundle: bundle ?? (assetLoader == null ? rootBundle : null),
        assetLoader: assetLoader,
      );
      _checkActive(expectedEpoch);
      _loaded = true;
    }
    return host;
  }

  @override
  Future<SolverSolveResponse> solve(SolverJobRequest request) async {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'QuickJS 求解工作单元已释放。',
        causeCode: 'solver_js.disposed',
      );
    }
    if (validateSchemaBeforeDispatch) {
      SolverSchemaValidator.validateRawJsonMap(request.inputJson);
    }

    final int myEpoch = _epoch;
    try {
      final JsHostPort host = await _ensureHost(myEpoch);
      final Map<String, Object?> raw = await host.callJSON(
        'solve',
        <String, Object?>{
          'input': request.inputJson,
          'options': request.options.toJson(),
        },
        timeout: request.timeout,
      );
      _checkActive(myEpoch);
      return SolverSolveResponse.fromRaw(stamp: request.stamp, raw: raw);
    } on TimeoutException {
      if (_epoch == myEpoch) {
        await cancelActive();
      }
      throw const ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: 'QuickJS 后台求解超时，已回收工作单元。',
        causeCode: 'solver_js.timeout',
      );
    } on ShebaError catch (error) {
      if (_epoch != myEpoch || _disposed) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: '求解请求已取消并回收工作单元。',
          causeCode: 'solver_js.canceled',
        );
      }
      if (error.causeCode == 'js_host.timeout') {
        await cancelActive();
        throw const ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: 'QuickJS 后台求解超时，已回收工作单元。',
          causeCode: 'solver_js.timeout',
        );
      }
      rethrow;
    } catch (error) {
      if (_epoch != myEpoch || _disposed) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: '求解请求已取消并回收工作单元。',
          causeCode: 'solver_js.canceled',
        );
      }
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'QuickJS 求解执行失败。',
        diagnosticDetail: error.toString(),
        causeCode: 'solver_js.execution_failed',
      );
    }
  }

  @override
  Future<SolverCurveResponse> curve(SolverCurveRequest request) async {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'QuickJS 求解工作单元已释放。',
        causeCode: 'solver_js.disposed',
      );
    }
    if (validateSchemaBeforeDispatch) {
      SolverSchemaValidator.validateRawJsonMap(request.inputJson);
    }
    for (final int b in request.budgets) {
      if (b < 0 || b > kJsMaxSafeInteger) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '预算曲线格点必须为非负安全整数（$b）。',
          causeCode: 'solver_js.invalid_budget',
        );
      }
    }

    // Exact match to `sheba.js` `curve()`: deduplicate & sort budgets ascending.
    final List<int> sortedBudgets = request.budgets.toSet().toList()..sort();
    final int myEpoch = _epoch;
    final List<SolverCurvePoint> points = <SolverCurvePoint>[];

    try {
      final JsHostPort host = await _ensureHost(myEpoch);
      final Map<String, Object?> baseOptions = request.options.toJson();

      for (final int axisValue in sortedBudgets) {
        _checkActive(myEpoch);
        final Map<String, Object?> pointOptions = Map<String, Object?>.of(
          baseOptions,
        );
        if (request.budgetIsAppleCount) {
          pointOptions.remove('grossLimit');
          pointOptions['appleCountLimit'] = axisValue;
        } else {
          pointOptions.remove('appleCountLimit');
          pointOptions['grossLimit'] = axisValue;
        }
        final Map<String, Object?> raw = await host.callJSON(
          'solve',
          <String, Object?>{
            'input': request.inputJson,
            'options': pointOptions,
          },
          timeout: request.timeoutPerPoint,
        );
        _checkActive(myEpoch);
        final SolverSolveResponse resp = SolverSolveResponse.fromRaw(
          stamp: request.stamp,
          raw: raw,
        );
        points.add(
          SolverCurvePoint(
            grossLimit: axisValue,
            status: resp.status,
            plan: resp.plan,
          ),
        );
      }
      return SolverCurveResponse(stamp: request.stamp, points: points);
    } on TimeoutException {
      if (_epoch == myEpoch) {
        await cancelActive();
      }
      throw const ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: 'QuickJS 预算曲线求解超时，已回收工作单元。',
        causeCode: 'solver_js.timeout',
      );
    } on ShebaError catch (error) {
      if (_epoch != myEpoch || _disposed) {
        throw const ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: '预算曲线求解已取消并回收工作单元。',
          causeCode: 'solver_js.canceled',
        );
      }
      if (error.causeCode == 'js_host.timeout') {
        await cancelActive();
        throw const ShebaError(
          kind: ShebaFailureKind.externalSourceUnavailable,
          summary: 'QuickJS 预算曲线求解超时，已回收工作单元。',
          causeCode: 'solver_js.timeout',
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> cancelActive() async {
    _epoch++;
    final JsHostPort? old = _host;
    _host = null;
    _loaded = false;
    if (old != null) {
      await old.dispose();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await cancelActive();
  }

  void _checkActive(int expectedEpoch) {
    if (_disposed || _epoch != expectedEpoch) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: '求解请求已取消或被更新请求取代。',
        causeCode: 'solver_js.canceled',
      );
    }
  }
}
