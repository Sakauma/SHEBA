// SPDX-License-Identifier: AGPL-3.0-only
// Headless no-op shim replacing `flutter_easyloading`.
// ignore_for_file: type=lint

import '../../ports/session_context.dart';

enum EasyLoadingMaskType { none, clear, black, custom }

class _EasyLoadingSession {
  const _EasyLoadingSession(this.id);
  final int id;
}

class _EasyLoadingRuntime {
  const _EasyLoadingRuntime();
  bool get isShow => false;
  _EasyLoadingSession? get session => null;
  Future<void> dismiss({bool animation = true}) async {}
}

const _EasyLoadingRuntime easyLoadingRuntime = _EasyLoadingRuntime();

class EasyLoading {
  const EasyLoading._();

  static bool get isShow => false;

  static Future<void> show({
    String? status,
    Object? indicator,
    EasyLoadingMaskType? maskType,
    bool? dismissOnTap,
  }) async {
    if (status != null) {
      final ctx = LaplaceSessionContext.current;
      ctx.loggerPort.recordEvent(
        wave: ctx.currentWave,
        turn: ctx.currentTurn,
        category: 'easyloading.show',
        message: status,
      );
    }
  }

  static Future<void> showError(
    String status, {
    Duration? duration,
    EasyLoadingMaskType? maskType,
    bool? dismissOnTap,
  }) async {
    final ctx = LaplaceSessionContext.current;
    ctx.loggerPort.recordEvent(
      wave: ctx.currentWave,
      turn: ctx.currentTurn,
      category: 'easyloading.error',
      message: status,
    );
  }

  static Future<void> showToast(
    String status, {
    Duration? duration,
    Object? toastPosition,
    EasyLoadingMaskType? maskType,
    bool? dismissOnTap,
  }) async {
    final ctx = LaplaceSessionContext.current;
    ctx.loggerPort.recordEvent(
      wave: ctx.currentWave,
      turn: ctx.currentTurn,
      category: 'easyloading.toast',
      message: status,
    );
  }

  static Future<void> showInfo(
    String status, {
    Duration? duration,
    EasyLoadingMaskType? maskType,
    bool? dismissOnTap,
  }) async {
    final ctx = LaplaceSessionContext.current;
    ctx.loggerPort.recordEvent(
      wave: ctx.currentWave,
      turn: ctx.currentTurn,
      category: 'easyloading.info',
      message: status,
    );
  }

  static Future<void> showSuccess(
    String status, {
    Duration? duration,
    EasyLoadingMaskType? maskType,
    bool? dismissOnTap,
  }) async {}

  static Future<void> dismiss({bool animation = true}) async {}
}
