// SPDX-License-Identifier: AGPL-3.0-only
// Port-backed logger shim forwarding Laplace logs to `BattleLoggerPort`.
// ignore_for_file: type=lint

import '../../ports/session_context.dart';

class SilentException implements Exception {
  final Object? message;
  const SilentException([this.message]);

  @override
  String toString() => message == null ? 'SilentException' : 'SilentException: $message';
}

class _HeadlessLogger {
  const _HeadlessLogger();

  void _emit(String level, Object? message, [Object? error, StackTrace? stackTrace]) {
    final ctx = LaplaceSessionContext.current;
    final detail = error == null ? '$message' : '$message ($error)';
    ctx.loggerPort.recordEvent(
      wave: ctx.currentWave,
      turn: ctx.currentTurn,
      category: 'laplace.$level',
      message: detail,
    );
  }

  void t(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('trace', message, error, stackTrace);
  void d(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('debug', message, error, stackTrace);
  void i(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('info', message, error, stackTrace);
  void w(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('warn', message, error, stackTrace);
  void e(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('error', message, error, stackTrace);
  void f(Object? message, [Object? error, StackTrace? stackTrace]) => _emit('fatal', message, error, stackTrace);
}

const _HeadlessLogger logger = _HeadlessLogger();
