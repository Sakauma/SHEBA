// SPDX-License-Identifier: AGPL-3.0-only

/// Integer AP quantity (may be zero; must not be negative).
final class ApAmount implements Comparable<ApAmount> {
  ApAmount(this.value) {
    if (value < 0) {
      throw RangeError.value(value, 'value', 'ApAmount must be non-negative');
    }
  }

  final int value;

  ApAmount operator +(ApAmount other) => ApAmount(value + other.value);

  @override
  int compareTo(ApAmount other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is ApAmount && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '$value AP';
}

/// Integer Saint Quartz quantity (must not be negative).
final class QuartzAmount implements Comparable<QuartzAmount> {
  QuartzAmount(this.value) {
    if (value < 0) {
      throw RangeError.value(
        value,
        'value',
        'QuartzAmount must be non-negative',
      );
    }
  }

  final int value;

  QuartzAmount operator +(QuartzAmount other) =>
      QuartzAmount(value + other.value);

  @override
  int compareTo(QuartzAmount other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is QuartzAmount && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '$value SQ';
}

/// Exact integer scaled value for fixed-point resource quantities (e.g. x1000).
final class FixedQuantity implements Comparable<FixedQuantity> {
  FixedQuantity({required this.scaledValue, required this.scale}) {
    if (scale <= 0) {
      throw RangeError.value(scale, 'scale', 'scale must be positive');
    }
  }

  final int scaledValue;
  final int scale;

  double toDisplayDouble() => scaledValue / scale;

  FixedQuantity operator +(FixedQuantity other) {
    if (scale != other.scale) {
      throw ArgumentError(
        'Cannot add FixedQuantity with mismatched scales: $scale vs ${other.scale}',
      );
    }
    return FixedQuantity(
      scaledValue: scaledValue + other.scaledValue,
      scale: scale,
    );
  }

  @override
  int compareTo(FixedQuantity other) {
    final lhs = BigInt.from(scaledValue) * BigInt.from(other.scale);
    final rhs = BigInt.from(other.scaledValue) * BigInt.from(scale);
    return lhs.compareTo(rhs);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FixedQuantity &&
          other.scaledValue == scaledValue &&
          other.scale == scale;

  @override
  int get hashCode => Object.hash(scaledValue, scale);
}

/// Lossless rational quantity for drop rates (drops / samples).
final class RationalQuantity implements Comparable<RationalQuantity> {
  RationalQuantity._(this.numerator, this.denominator);

  factory RationalQuantity(int numerator, int denominator) {
    if (denominator == 0) {
      throw ArgumentError.value(
        denominator,
        'denominator',
        'denominator must not be zero',
      );
    }
    var n = numerator;
    var d = denominator;
    if (d < 0) {
      n = -n;
      d = -d;
    }
    final g = _gcd(n.abs(), d);
    return RationalQuantity._(n ~/ g, d ~/ g);
  }

  final int numerator;
  final int denominator;

  RationalQuantity operator +(RationalQuantity other) {
    final n = BigInt.from(numerator) * BigInt.from(other.denominator) +
        BigInt.from(other.numerator) * BigInt.from(denominator);
    final d = BigInt.from(denominator) * BigInt.from(other.denominator);
    final g = n.abs().gcd(d);
    final divisor = g == BigInt.zero ? BigInt.one : g;
    return RationalQuantity._((n ~/ divisor).toInt(), (d ~/ divisor).toInt());
  }

  RationalQuantity operator *(RationalQuantity other) {
    final n = BigInt.from(numerator) * BigInt.from(other.numerator);
    final d = BigInt.from(denominator) * BigInt.from(other.denominator);
    final g = n.abs().gcd(d);
    final divisor = g == BigInt.zero ? BigInt.one : g;
    return RationalQuantity._((n ~/ divisor).toInt(), (d ~/ divisor).toInt());
  }

  RationalQuantity multiplyInt(int factor) =>
      this * RationalQuantity(factor, 1);

  double toDisplayDouble() => numerator / denominator;

  FixedQuantity toFixed(int scale) {
    if (scale <= 0) {
      throw RangeError.value(scale, 'scale', 'scale must be positive');
    }
    final scaled = ((numerator * scale) / denominator).round();
    return FixedQuantity(scaledValue: scaled, scale: scale);
  }

  static int _gcd(int a, int b) {
    var x = a;
    var y = b;
    while (y != 0) {
      final t = x % y;
      x = y;
      y = t;
    }
    return x == 0 ? 1 : x;
  }

  @override
  int compareTo(RationalQuantity other) {
    final lhs = BigInt.from(numerator) * BigInt.from(other.denominator);
    final rhs = BigInt.from(other.numerator) * BigInt.from(denominator);
    return lhs.compareTo(rhs);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RationalQuantity &&
          other.numerator == numerator &&
          other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => '$numerator/$denominator';
}
