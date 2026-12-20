// SPDX-License-Identifier: MIT
// Minimal Dart Native Assets FFI bindings to verified Windows x64
// `quickjs_c_bridge.dll` (ElvynForge/flutter_js@94bb036a50ad79aa95b0a7fb67c1ddd560774f40).
// Deliberately omits `jsSetMemoryLimit` (absent from Windows DLL export table).
@DefaultAsset('package:sheba_adapter_js_host/src/quickjs_bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Opaque QuickJS native structs.
abstract final class JSRuntime extends Opaque {}

abstract final class JSContext extends Opaque {}

abstract final class JSValue extends Opaque {}

/// Native callback signature required by `jsNewRuntime`.
typedef JSChannelNative = Pointer<JSValue> Function(
  Pointer<JSContext> ctx,
  IntPtr type,
  Pointer<JSValue> argv,
);

@Native<Pointer<JSValue> Function()>(symbol: 'jsUNDEFINED')
external Pointer<JSValue> jsUNDEFINED();

@Native<
    Pointer<JSRuntime> Function(
      Pointer<NativeFunction<JSChannelNative>>,
      Int64,
    )>(symbol: 'jsNewRuntime')
external Pointer<JSRuntime> jsNewRuntimeNative(
  Pointer<NativeFunction<JSChannelNative>> channel,
  int timeout,
);

@Native<Void Function(Pointer<JSRuntime>, IntPtr)>(symbol: 'jsSetMaxStackSize')
external void jsSetMaxStackSize(Pointer<JSRuntime> rt, int stackSize);

@Native<Void Function(Pointer<JSRuntime>)>(symbol: 'jsFreeRuntime')
external void jsFreeRuntime(Pointer<JSRuntime> rt);

@Native<Pointer<JSContext> Function(Pointer<JSRuntime>)>(symbol: 'jsNewContext')
external Pointer<JSContext> jsNewContext(Pointer<JSRuntime> rt);

@Native<Void Function(Pointer<JSContext>)>(symbol: 'jsFreeContext')
external void jsFreeContext(Pointer<JSContext> ctx);

@Native<
    Pointer<JSValue> Function(
      Pointer<JSContext>,
      Pointer<Utf8>,
      IntPtr,
      Pointer<Utf8>,
      Int32,
    )>(symbol: 'jsEval')
external Pointer<JSValue> jsEvalNative(
  Pointer<JSContext> ctx,
  Pointer<Utf8> input,
  int inputLen,
  Pointer<Utf8> filename,
  int evalFlags,
);

@Native<Pointer<JSValue> Function(Pointer<JSContext>, Pointer<Utf8>)>(
  symbol: 'jsNewString',
)
external Pointer<JSValue> jsNewStringNative(
  Pointer<JSContext> ctx,
  Pointer<Utf8> str,
);

@Native<Pointer<Utf8> Function(Pointer<JSContext>, Pointer<JSValue>)>(
  symbol: 'jsToCString',
)
external Pointer<Utf8> jsToCStringNative(
  Pointer<JSContext> ctx,
  Pointer<JSValue> val,
);

@Native<Void Function(Pointer<JSContext>, Pointer<Utf8>)>(
  symbol: 'jsFreeCString',
)
external void jsFreeCString(Pointer<JSContext> ctx, Pointer<Utf8> ptr);

@Native<Void Function(Pointer<JSContext>, Pointer<JSValue>, Int32)>(
  symbol: 'jsFreeValue',
)
external void jsFreeValueNative(
  Pointer<JSContext> ctx,
  Pointer<JSValue> val,
  int free,
);

@Native<Pointer<JSValue> Function(Pointer<JSContext>, Pointer<JSValue>)>(
  symbol: 'jsDupValue',
)
external Pointer<JSValue> jsDupValue(
  Pointer<JSContext> ctx,
  Pointer<JSValue> val,
);

@Native<Int32 Function(Pointer<JSContext>, Pointer<JSValue>)>(
  symbol: 'jsIsFunction',
)
external int jsIsFunction(Pointer<JSContext> ctx, Pointer<JSValue> val);

@Native<Int32 Function(Pointer<JSValue>)>(symbol: 'jsIsException')
external int jsIsException(Pointer<JSValue> val);

@Native<Pointer<JSValue> Function(Pointer<JSContext>)>(symbol: 'jsGetException')
external Pointer<JSValue> jsGetException(Pointer<JSContext> ctx);

@Native<Int32 Function(Pointer<JSRuntime>)>(symbol: 'jsExecutePendingJob')
external int jsExecutePendingJob(Pointer<JSRuntime> rt);

@Native<Uint32 Function()>(symbol: 'sizeOfJSValue')
external int sizeOfJSValue();

@Native<Void Function(Pointer<JSValue>, Uint32, Pointer<JSValue>)>(
  symbol: 'setJSValueList',
)
external void setJSValueList(
  Pointer<JSValue> list,
  int index,
  Pointer<JSValue> val,
);

@Native<
    Pointer<JSValue> Function(
      Pointer<JSContext>,
      Pointer<JSValue>,
      Pointer<JSValue>,
      Int32,
      Pointer<JSValue>,
    )>(symbol: 'jsCall')
external Pointer<JSValue> jsCallNative(
  Pointer<JSContext> ctx,
  Pointer<JSValue> funcObj,
  Pointer<JSValue> thisObj,
  int argc,
  Pointer<JSValue> argv,
);
