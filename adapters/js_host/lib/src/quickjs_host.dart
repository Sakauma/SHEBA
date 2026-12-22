// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:sheba_contracts/sheba_contracts.dart';

import 'bundle_digests.dart';
import 'quickjs_bindings.dart';

/// Public host interface required by P0.05 (`loadFixedAsset`, `callJSON`, `dispose`).
abstract interface class JsHostPort {
  Future<void> loadFixedAsset(
    TrustedJsAsset asset, {
    AssetBundle? bundle,
    Future<String> Function(String assetKey)? assetLoader,
  });

  Future<Map<String, Object?>> callJSON(
    String functionName,
    Map<String, Object?> payload, {
    Duration? timeout,
  });

  Future<void> dispose();
}

/// Embedded QuickJS host executing SHA-256-verified built-in JS assets inside a
/// dedicated background worker [Isolate].
///
/// Safety properties:
/// - `loadFixedAsset` verifies exact SHA-256 digest and allowlist membership
///   before sending any script into QuickJS.
/// - `callJSON` invokes `globalThis.__shebaDispatch(fnName, payloadJson)` via
///   direct `jsCall` with native `jsNewString` arguments — user input is never
///   interpolated into `eval`.
/// - `memoryLimit` is deliberately left unset because Windows `quickjs_c_bridge.dll`
///   does not export `jsSetMemoryLimit`.
/// - `dispose()` frees all native QuickJS handles and terminates the worker.
final class QuickJsHost implements JsHostPort {
  QuickJsHost({this.stackSizeBytes = 4 * 1024 * 1024});

  // Verified script text is immutable for a pinned asset id/digest. Keeping it
  // process-wide avoids re-reading (and racing) the Flutter asset channel on
  // every worker recycle after cancellation.
  static final Map<String, String> _verifiedScriptTextByAssetId =
      <String, String>{};

  final int stackSizeBytes;

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _exitPort;
  bool _disposed = false;
  bool _assetLoaded = false;
  String? _loadedAssetId;

  bool get isDisposed => _disposed;
  bool get isLoaded => _assetLoaded;
  String? get loadedAssetId => _loadedAssetId;

  Future<SendPort> _ensureWorker() async {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'JS host has already been disposed.',
        causeCode: 'js_host.disposed',
      );
    }
    if (_workerPort != null) {
      return _workerPort!;
    }
    final ReceivePort readyPort = ReceivePort();
    final ReceivePort exitPort = ReceivePort();
    _exitPort = exitPort;
    _isolate = await Isolate.spawn<Map<String, Object?>>(
      _quickJsWorkerMain,
      <String, Object?>{
        'replyPort': readyPort.sendPort,
        'stackSizeBytes': stackSizeBytes,
      },
      onExit: exitPort.sendPort,
      errorsAreFatal: true,
    );
    final Object? first = await readyPort.first;
    readyPort.close();
    if (first is Map<String, Object?> && first['error'] != null) {
      await dispose();
      throw ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: 'Failed to initialize QuickJS worker isolate.',
        diagnosticDetail: '${first['error']}',
        causeCode: 'js_host.worker_init_failed',
      );
    }
    _workerPort = first! as SendPort;
    return _workerPort!;
  }

  @override
  Future<void> loadFixedAsset(
    TrustedJsAsset asset, {
    AssetBundle? bundle,
    Future<String> Function(String assetKey)? assetLoader,
  }) async {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'Cannot load JS asset into a disposed host.',
        causeCode: 'js_host.disposed',
      );
    }

    final TrustedJsAsset? pinned = TrustedJsAssets.byId[asset.id];
    if (pinned == null ||
        pinned.assetKey != asset.assetKey ||
        pinned.expectedSha256 != asset.expectedSha256) {
      throw ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary: 'Untrusted or unpinned JS asset requested: ${asset.id}.',
        nextAction: 'Load only verified built-in SHEBA JS assets.',
        causeCode: 'js_host.untrusted_asset',
      );
    }

    final bool allowStaticCache =
        assetLoader == null && (bundle == null || identical(bundle, rootBundle));
    String? scriptText = allowStaticCache
        ? _verifiedScriptTextByAssetId[asset.id]
        : null;
    if (scriptText != null &&
        sha256.convert(utf8.encode(scriptText)).toString() !=
            pinned.expectedSha256) {
      _verifiedScriptTextByAssetId.remove(asset.id);
      scriptText = null;
    }
    if (scriptText == null) {
      try {
        if (assetLoader != null) {
          scriptText = await assetLoader(asset.assetKey);
        } else {
          final AssetBundle effectiveBundle = bundle ?? rootBundle;
          scriptText = await _loadBundleString(effectiveBundle, asset.assetKey);
        }
      } catch (e) {
        throw ShebaError(
          kind: ShebaFailureKind.missingData,
          summary: 'Built-in JS asset missing: ${asset.assetKey}.',
          diagnosticDetail: '$e',
          causeCode: 'js_host.asset_missing',
        );
      }

      final String actualSha256 =
          sha256.convert(utf8.encode(scriptText)).toString();
      if (actualSha256 != pinned.expectedSha256) {
        throw ShebaError(
          kind: ShebaFailureKind.versionMismatch,
          summary: 'SHA-256 digest mismatch for JS asset ${asset.id}.',
          nextAction: 'Rebuild bundles with adapters/js_host/tool/build_bundles.cjs.',
          diagnosticDetail:
              'expected=${pinned.expectedSha256}, actual=$actualSha256',
          causeCode: 'js_host.digest_mismatch',
        );
      }
      if (allowStaticCache) {
        _verifiedScriptTextByAssetId[asset.id] = scriptText;
      }
    }

    final SendPort port = await _ensureWorker();
    final Map<String, Object?> response = await _sendCommand(
      port,
      <String, Object?>{
        'cmd': 'load',
        'name': asset.id,
        'script': scriptText,
      },
    );
    if (response['ok'] != true) {
      throw ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: 'QuickJS failed to initialize script ${asset.id}.',
        diagnosticDetail: '${response['error']}',
        causeCode: 'js_host.load_failed',
      );
    }

    _assetLoaded = true;
    _loadedAssetId = asset.id;
  }

  @override
  Future<Map<String, Object?>> callJSON(
    String functionName,
    Map<String, Object?> payload, {
    Duration? timeout,
  }) async {
    if (_disposed) {
      throw const ShebaError(
        kind: ShebaFailureKind.userCanceled,
        summary: 'Cannot invoke JS function on a disposed host.',
        causeCode: 'js_host.disposed',
      );
    }
    if (!_assetLoaded || _workerPort == null) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'No JS asset loaded in host before callJSON.',
        nextAction: 'Call loadFixedAsset before invoking callJSON.',
        causeCode: 'js_host.not_loaded',
      );
    }
    if (functionName.trim().isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'JS functionName must not be empty.',
        causeCode: 'js_host.empty_function_name',
      );
    }

    final String encodedPayload;
    try {
      encodedPayload = jsonEncode(payload);
    } catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Payload for $functionName is not JSON-serializable.',
        diagnosticDetail: '$e',
        causeCode: 'js_host.invalid_payload',
      );
    }

    final Future<Map<String, Object?>> callFuture = _sendCommand(
      _workerPort!,
      <String, Object?>{
        'cmd': 'call',
        'fn': functionName,
        'payload': encodedPayload,
      },
    );

    final Map<String, Object?> response;
    if (timeout != null) {
      try {
        response = await callFuture.timeout(timeout);
      } on TimeoutException {
        await dispose();
        throw ShebaError(
          kind: ShebaFailureKind.userCanceled,
          summary: 'QuickJS call "$functionName" timed out after $timeout.',
          causeCode: 'js_host.timeout',
        );
      }
    } else {
      response = await callFuture;
    }

    if (response['ok'] != true) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'QuickJS invocation "$functionName" threw an error.',
        diagnosticDetail: '${response['error']}',
        causeCode: 'js_host.js_exception',
      );
    }

    final String rawResult = response['result']! as String;
    try {
      final Object? decoded = jsonDecode(rawResult);
      if (decoded is Map<Object?, Object?>) {
        return <String, Object?>{
          for (final MapEntry<Object?, Object?> e in decoded.entries)
            '${e.key}': e.value,
        };
      }
      return <String, Object?>{'value': decoded};
    } catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.externalSourceUnavailable,
        summary: 'QuickJS call "$functionName" returned invalid JSON.',
        diagnosticDetail: '$e',
        causeCode: 'js_host.invalid_json_output',
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _assetLoaded = false;
    final SendPort? port = _workerPort;
    final Isolate? iso = _isolate;
    final ReceivePort? exitPort = _exitPort;
    _workerPort = null;
    _isolate = null;
    _exitPort = null;

    if (port != null) {
      try {
        await _sendCommand(
          port,
          const <String, Object?>{'cmd': 'dispose'},
        ).timeout(const Duration(seconds: 2));
      } catch (_) {
        iso?.kill(priority: Isolate.immediate);
      }
    } else {
      iso?.kill(priority: Isolate.immediate);
    }

    if (exitPort != null) {
      try {
        await exitPort.first.timeout(const Duration(seconds: 2));
      } catch (_) {
        // Ignore shutdown timeout if isolate already exited.
      } finally {
        exitPort.close();
      }
    }
  }

  static const String _packageAssetPrefix = 'packages/sheba_adapter_js_host/';

  static Future<String> _loadBundleString(
    AssetBundle bundle,
    String assetKey,
  ) async {
    try {
      return await bundle.loadString(assetKey);
    } catch (_) {
      if (assetKey.startsWith(_packageAssetPrefix)) {
        return bundle.loadString(
          assetKey.substring(_packageAssetPrefix.length),
        );
      }
      rethrow;
    }
  }

  Future<Map<String, Object?>> _sendCommand(
    SendPort port,
    Map<String, Object?> command,
  ) async {
    final ReceivePort reply = ReceivePort();
    try {
      port.send(<String, Object?>{
        ...command,
        'reply': reply.sendPort,
      });
      final Object? raw = await reply.first;
      return Map<String, Object?>.from(raw! as Map<Object?, Object?>);
    } finally {
      reply.close();
    }
  }
}

Pointer<JSValue> _noopChannel(
  Pointer<JSContext> ctx,
  int type,
  Pointer<JSValue> argv,
) {
  return jsUNDEFINED();
}

void _quickJsWorkerMain(Map<String, Object?> init) {
  final SendPort parentReply = init['replyPort']! as SendPort;
  final int stackSizeBytes = init['stackSizeBytes']! as int;

  Pointer<JSRuntime>? rt;
  Pointer<JSContext>? ctx;
  Pointer<JSValue>? dispatchFn;

  void freeAll() {
    if (ctx != null && dispatchFn != null && dispatchFn != nullptr) {
      jsFreeValueNative(ctx!, dispatchFn!, 1);
      dispatchFn = null;
    }
    if (ctx != null && ctx != nullptr) {
      jsFreeContext(ctx!);
      ctx = null;
    }
    if (rt != null && rt != nullptr) {
      jsFreeRuntime(rt!);
      rt = null;
    }
  }

  String readException(Pointer<JSContext> c) {
    final Pointer<JSValue> exc = jsGetException(c);
    try {
      final Pointer<Utf8> msgPtr = jsToCStringNative(c, exc);
      if (msgPtr == nullptr) return 'Unknown QuickJS exception';
      try {
        return msgPtr.toDartString();
      } finally {
        jsFreeCString(c, msgPtr);
      }
    } finally {
      jsFreeValueNative(c, exc, 1);
    }
  }

  void drainJobs(Pointer<JSRuntime> r) {
    int guard = 0;
    while (guard < 10000) {
      final int status = jsExecutePendingJob(r);
      if (status <= 0) break;
      guard++;
    }
  }

  Pointer<JSValue> evalText(Pointer<JSContext> c, String code, String name) {
    final Pointer<Utf8> codePtr = code.toNativeUtf8();
    final Pointer<Utf8> namePtr = name.toNativeUtf8();
    try {
      return jsEvalNative(c, codePtr, codePtr.length, namePtr, 0);
    } finally {
      malloc.free(codePtr);
      malloc.free(namePtr);
    }
  }

  try {
    final Pointer<NativeFunction<JSChannelNative>> cb =
        Pointer.fromFunction<JSChannelNative>(_noopChannel);
    final Pointer<JSRuntime> runtime = jsNewRuntimeNative(cb, 0);
    rt = runtime;
    if (runtime == nullptr) {
      parentReply.send(const <String, Object?>{
        'error': 'jsNewRuntime returned nullptr',
      });
      return;
    }
    if (stackSizeBytes > 0) {
      jsSetMaxStackSize(runtime, stackSizeBytes);
    }
    ctx = jsNewContext(runtime);
    if (ctx == nullptr) {
      freeAll();
      parentReply.send(const <String, Object?>{
        'error': 'jsNewContext returned nullptr',
      });
      return;
    }
  } catch (e) {
    freeAll();
    parentReply.send(<String, Object?>{'error': '$e'});
    return;
  }

  final int valSize = sizeOfJSValue();
  final ReceivePort cmdPort = ReceivePort();
  parentReply.send(cmdPort.sendPort);

  cmdPort.listen((Object? message) {
    final Map<Object?, Object?> msg = message! as Map<Object?, Object?>;
    final SendPort reply = msg['reply']! as SendPort;
    final String cmd = msg['cmd']! as String;

    if (cmd == 'dispose') {
      freeAll();
      reply.send(const <String, Object?>{'ok': true});
      cmdPort.close();
      return;
    }

    final Pointer<JSRuntime>? curRt = rt;
    final Pointer<JSContext>? curCtx = ctx;
    if (curRt == null || curCtx == null) {
      reply.send(const <String, Object?>{
        'ok': false,
        'error': 'QuickJS runtime is closed',
      });
      return;
    }

    if (cmd == 'load') {
      final String name = msg['name']! as String;
      final String script = msg['script']! as String;
      if (dispatchFn != null && dispatchFn != nullptr) {
        jsFreeValueNative(curCtx, dispatchFn!, 1);
        dispatchFn = null;
      }

      final Pointer<JSValue> evalRet = evalText(curCtx, script, name);
      try {
        if (jsIsException(evalRet) != 0) {
          reply.send(<String, Object?>{
            'ok': false,
            'error': readException(curCtx),
          });
          return;
        }
      } finally {
        jsFreeValueNative(curCtx, evalRet, 1);
      }
      drainJobs(curRt);

      final Pointer<JSValue> fnHandle = evalText(
        curCtx,
        'globalThis.__shebaDispatch',
        '<dispatch_lookup>',
      );
      if (jsIsException(fnHandle) != 0) {
        jsFreeValueNative(curCtx, fnHandle, 1);
        reply.send(<String, Object?>{
          'ok': false,
          'error': readException(curCtx),
        });
        return;
      }
      if (jsIsFunction(curCtx, fnHandle) == 0) {
        jsFreeValueNative(curCtx, fnHandle, 1);
        reply.send(const <String, Object?>{
          'ok': false,
          'error': 'Bundle did not register globalThis.__shebaDispatch',
        });
        return;
      }
      dispatchFn = fnHandle;
      reply.send(const <String, Object?>{'ok': true});
      return;
    }

    if (cmd == 'call') {
      final Pointer<JSValue>? fn = dispatchFn;
      if (fn == null || fn == nullptr) {
        reply.send(const <String, Object?>{
          'ok': false,
          'error': 'No JS dispatcher loaded',
        });
        return;
      }
      final String fnName = msg['fn']! as String;
      final String payloadJson = msg['payload']! as String;

      final Pointer<Utf8> fnUtf8 = fnName.toNativeUtf8();
      final Pointer<Utf8> payloadUtf8 = payloadJson.toNativeUtf8();
      final Pointer<JSValue> jsFnArg = jsNewStringNative(curCtx, fnUtf8);
      final Pointer<JSValue> jsPayloadArg =
          jsNewStringNative(curCtx, payloadUtf8);
      malloc.free(fnUtf8);
      malloc.free(payloadUtf8);

      final Pointer<JSValue> argv =
          calloc<Uint8>(valSize * 2).cast<JSValue>();
      setJSValueList(argv, 0, jsFnArg);
      setJSValueList(argv, 1, jsPayloadArg);

      final Pointer<JSValue> fnKeepAlive = jsDupValue(curCtx, fn);
      final Pointer<JSValue> callRet = jsCallNative(
        curCtx,
        fn,
        jsUNDEFINED(),
        2,
        argv,
      );
      jsFreeValueNative(curCtx, fnKeepAlive, 1);
      malloc.free(argv);
      jsFreeValueNative(curCtx, jsFnArg, 1);
      jsFreeValueNative(curCtx, jsPayloadArg, 1);
      drainJobs(curRt);

      try {
        if (jsIsException(callRet) != 0) {
          reply.send(<String, Object?>{
            'ok': false,
            'error': readException(curCtx),
          });
          return;
        }
        final Pointer<Utf8> strPtr = jsToCStringNative(curCtx, callRet);
        if (strPtr == nullptr) {
          reply.send(const <String, Object?>{
            'ok': false,
            'error': 'Dispatcher returned non-string result',
          });
          return;
        }
        try {
          reply.send(<String, Object?>{
            'ok': true,
            'result': strPtr.toDartString(),
          });
        } finally {
          jsFreeCString(curCtx, strPtr);
        }
      } finally {
        jsFreeValueNative(curCtx, callRet, 1);
      }
      return;
    }

    reply.send(<String, Object?>{
      'ok': false,
      'error': 'Unknown worker command: $cmd',
    });
  });
}
