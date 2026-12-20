// SPDX-License-Identifier: AGPL-3.0-only

/// Deterministic PRNG port injected into every gacha draw and shuffle step
/// (`03-MODULES.md` § P3.04 item 3).
abstract interface class SummonRandomPort {
  int get seed;
  String get algorithmVersion;

  /// Returns an integer uniformly in `[0, max)`.
  int nextInt(int max);

  /// Returns a double in `[0.0, 1.0)`.
  double nextDouble();
}

/// Pure-Dart, cross-platform 32-bit Mulberry32 deterministic PRNG.
///
/// Uses explicit 32-bit unsigned masking (`& 0xFFFFFFFF`) so replay streams are
/// 100% identical across Windows x64, Dart VM, and JS/Web runtimes.
final class SeededMulberry32Rng implements SummonRandomPort {
  SeededMulberry32Rng(this.seed) : _state = seed & 0xFFFFFFFF;

  static const String kAlgorithmVersion = 'sheba-mulberry32-v1';

  @override
  final int seed;

  @override
  String get algorithmVersion => kAlgorithmVersion;

  int _state;

  int _nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    int t = _state;
    t = _imul32(t ^ (t >>> 15), t | 1);
    t = (t ^ (t + _imul32(t ^ (t >>> 7), t | 61))) & 0xFFFFFFFF;
    return (t ^ (t >>> 14)) & 0xFFFFFFFF;
  }

  /// Exact 32-bit integer multiplication (`Math.imul` equivalent).
  static int _imul32(int a, int b) {
    final int aHi = (a >>> 16) & 0xFFFF;
    final int aLo = a & 0xFFFF;
    final int bHi = (b >>> 16) & 0xFFFF;
    final int bLo = b & 0xFFFF;
    return ((aLo * bLo) + (((aHi * bLo + aLo * bHi) << 16) & 0xFFFFFFFF)) &
        0xFFFFFFFF;
  }

  @override
  int nextInt(int max) {
    if (max <= 0) {
      throw RangeError.value(max, 'max', 'must be > 0');
    }
    return _nextUint32() % max;
  }

  @override
  double nextDouble() => _nextUint32() / 4294967296.0;
}
