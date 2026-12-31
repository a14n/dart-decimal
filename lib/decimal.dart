// Copyright 2013 Alexandre Ardhuin
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:math';

import 'package:rational/rational.dart';

final _i0 = BigInt.zero;
final _i1 = BigInt.one;
final _i2 = BigInt.two;
final _i5 = BigInt.from(5);
final _i10 = BigInt.from(10);
final _r10 = Rational.fromInt(10);
const _p10 = [
  1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, //
  1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
];

// Scales stay within ±[_maxScale], so that negating one never overflows. On JS an
// [int] is a [double], which is exact up to 2^53; elsewhere the limit is 2^63 - 1.
const _maxScale = identical(0, 0.0) ? 9007199254740991 : ~(1 << 63);

/// A number that can be exactly written with a finite number of digits in the
/// decimal system.
class Decimal implements Comparable<Decimal> {
  Decimal._(this._value, this._scale);

  /// Create a new [Decimal] from a [BigInt].
  factory Decimal.fromBigInt(BigInt value) => Decimal._(value, 0);

  /// Create a new [Decimal] from an [int].
  factory Decimal.fromInt(int value) => Decimal.fromBigInt(BigInt.from(value));

  /// Create a new [Decimal] from its [String] representation.
  factory Decimal.fromJson(String value) => Decimal.parse(value);

  final BigInt _value;
  final int _scale;
  late final Rational _rational = _scale > 0
      ? Rational(_value, _i10.pow(_scale))
      : Rational(_value * _i10.pow(_scale.abs()));

  static final _pattern =
      RegExp(r'^([+-]?\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$');

  /// Parses [source] as a decimal literal and returns its value as [Decimal].
  static Decimal parse(String source) {
    final match = _pattern.firstMatch(source);
    if (match == null) {
      throw FormatException('$source is not a valid format');
    }
    final group1 = match.group(1);
    final group2 = match.group(2) ?? '';
    final group3 = match.group(3);

    var value = BigInt.parse('$group1$group2');
    final exponent = group3 == null ? 0 : int.parse(group3);
    if (exponent.abs() > _maxScale ||
        !_isScaleDifferenceValid(group2.length, exponent)) {
      throw FormatException('The exponent of $source is out of range');
    }
    return Decimal._(value, group2.length - exponent);
  }

  /// Parses [source] as a decimal literal and returns its value as [Decimal], or null if the parsing fails.
  static Decimal? tryParse(String source) {
    try {
      return Decimal.parse(source);
    } on FormatException {
      return null;
    }
  }

  /// The [Decimal] corresponding to `0`.
  static final zero = Decimal.fromInt(0);

  /// The [Decimal] corresponding to `1`.
  static final one = Decimal.fromInt(1);

  /// The [Decimal] corresponding to `10`.
  static final ten = Decimal.fromInt(10);

  /// The [Rational] corresponding to `this`.
  Rational toRational() => _rational;

  /// Returns `true` if `this` is an integer.
  bool get isInteger => _scale <= 0 || _rescaled._scale <= 0;

  /// Returns a [Rational] corresponding to `1/this`.
  Rational get inverse => _rational.inverse;

  @override
  bool operator ==(Object other) => other is Decimal && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(_rescaled._value, _rescaled._scale);

  /// Returns a [String] representation of `this`.
  @override
  String toString() {
    var d = _rescaled;
    var v = d._value.abs().toString();
    var s = d._scale;
    if (s <= 0) {
      v = v + '0' * -s;
    } else if (v.length <= s) {
      v = '0.${'0' * (s - v.length)}$v';
    } else {
      v = '${v.substring(0, v.length - s)}.${v.substring(v.length - s)}';
    }
    if (_value.isNegative) v = '-$v';
    return v;
  }

  /// Converts `this` to [String] by using [toString].
  String toJson() => toString();

  @override
  int compareTo(Decimal other) {
    if (_scale == other._scale) return _value.compareTo(other._value);
    return _scale > other._scale
        ? _compareToLowerScale(other)
        : 0 - other._compareToLowerScale(this);
  }

  // Since `10^n > 2^(3n)`, `this` is closer to zero than a non-zero [other] when
  // the scales differ by more than a third of the extra bits of `_value`. The
  // sign of [other] then gives the result without computing `10^scaleDiff`. For
  // close scales computing it is cheaper than reading the bit lengths.
  int _compareToLowerScale(Decimal other) {
    final scaleDiff = _scale - other._scale;
    // A negative difference is an overflow: the scales are extremely far apart.
    if (scaleDiff < 0 ||
        scaleDiff > 20 &&
            scaleDiff > (_value.bitLength - other._value.bitLength) ~/ 3) {
      final otherSign = other._value.sign;
      return otherSign == 0 ? _value.sign : -otherSign;
    }
    return _value.compareTo(other._value * _i10.pow(scaleDiff));
  }

  /// Addition operator.
  Decimal operator +(Decimal other) {
    var (d1, d2) = _unifyScale(this, other);
    return Decimal._(d1._value + d2._value, d1._scale);
  }

  /// Subtraction operator.
  Decimal operator -(Decimal other) => this + (-other);

  /// Multiplication operator.
  Decimal operator *(Decimal other) =>
      Decimal._(_value * other._value, _subtractScale(_scale, -other._scale));

  /// Euclidean modulo operator.
  ///
  /// See [num.operator%].
  Decimal operator %(Decimal other) {
    var (d1, d2) = _unifyScale(this, other);
    return Decimal._(d1._value % d2._value, d1._scale);
  }

  /// Division operator.
  Rational operator /(Decimal other) => _rational / other._rational;

  /// Truncating division operator.
  ///
  /// See [num.operator~/].
  BigInt operator ~/(Decimal other) {
    var (d1, d2) = _unifyScale(this, other);
    return d1._value ~/ d2._value;
  }

  /// Returns the negative value of this rational.
  Decimal operator -() => Decimal._(-_value, _scale);

  /// Return the remainder from dividing this [Decimal] by [other].
  Decimal remainder(Decimal other) {
    var (d1, d2) = _unifyScale(this, other);
    return Decimal._(d1._value.remainder(d2._value), d1._scale);
  }

  /// Whether this number is numerically smaller than [other].
  bool operator <(Decimal other) => compareTo(other) < 0;

  /// Whether this number is numerically smaller than or equal to [other].
  bool operator <=(Decimal other) => compareTo(other) <= 0;

  /// Whether this number is numerically greater than [other].
  bool operator >(Decimal other) => compareTo(other) > 0;

  /// Whether this number is numerically greater than or equal to [other].
  bool operator >=(Decimal other) => compareTo(other) >= 0;

  /// Returns the absolute value of `this`.
  Decimal abs() => Decimal._(_value.abs(), _scale);

  /// The signum function value of `this`.
  ///
  /// E.e. -1, 0 or 1 as the value of this [Decimal] is negative, zero or positive.
  int get sign => _value.sign;

  @Deprecated('Use .sign')
  int get signum => _value.sign;

  /// Returns the greatest [Decimal] value no greater than this [Decimal].
  ///
  /// An optional [scale] value can be provided as parameter to indicate the
  /// digit used as reference for the operation.
  ///
  /// ```
  /// var x = Decimal.parse('123.4567');
  /// x.floor(); // 123
  /// x.floor(scale: 1); // 123.4
  /// x.floor(scale: 2); // 123.45
  /// x.floor(scale: -1); // 120
  /// ```
  Decimal floor({int scale = 0}) => _roundToScale(scale, _Rounding.floor);

  /// Returns the least [Decimal] value that is no smaller than this [Decimal].
  ///
  /// An optional [scale] value can be provided as parameter to indicate the
  /// digit used as reference for the operation.
  ///
  /// ```
  /// var x = Decimal.parse('123.4567');
  /// x.ceil(); // 124
  /// x.ceil(scale: 1); // 123.5
  /// x.ceil(scale: 2); // 123.46
  /// x.ceil(scale: -1); // 130
  /// ```
  Decimal ceil({int scale = 0}) => _roundToScale(scale, _Rounding.ceil);

  /// Returns the [Decimal] value closest to this number.
  ///
  /// Rounds away from zero when there is no closest integer:
  /// `(3.5).round() == 4` and `(-3.5).round() == -4`.
  ///
  /// An optional [scale] value can be provided as parameter to indicate the
  /// digit used as reference for the operation.
  ///
  /// ```
  /// var x = Decimal.parse('123.4567');
  /// x.round(); // 123
  /// x.round(scale: 1); // 123.5
  /// x.round(scale: 2); // 123.46
  /// x.round(scale: -1); // 120
  /// ```
  Decimal round({int scale = 0}) => _roundToScale(scale, _Rounding.halfUp);

  /// Returns the [Decimal] value closest to this number, breaking ties by
  /// rounding to the nearest even digit (half-to-even / banker's rounding).
  ///
  /// When equidistant from two neighbors, rounds to the one whose last retained
  /// digit is even: `(2.5).roundHalfEven() == 2`, `(3.5).roundHalfEven() == 4`,
  /// `(-2.5).roundHalfEven() == -2`, and `(-3.5).roundHalfEven() == -4`.
  ///
  /// An optional [scale] value can be provided as parameter to indicate the
  /// digit used as reference for the operation.
  ///
  /// ```
  /// Decimal.parse('2.5').roundHalfEven(); // 2 (vs round() == 3)
  /// Decimal.parse('3.5').roundHalfEven(); // 4
  ///
  /// var x = Decimal.parse('123.445');
  /// x.roundHalfEven(); // 123
  /// x.roundHalfEven(scale: 1); // 123.4
  /// x.roundHalfEven(scale: 2); // 123.44 (vs round(scale: 2) == 123.45)
  /// Decimal.parse('25').roundHalfEven(scale: -1); // 20 (vs round(scale: -1) == 30)
  /// ```
  Decimal roundHalfEven({int scale = 0}) =>
      _roundToScale(scale, _Rounding.halfEven);

  // A [Decimal] is `_value * 10^-_scale`. Rounding to [scale] fractional places
  // just drops the low `_scale - scale` digits of the significand under the
  // given rounding [mode], so there is no [Rational] and no gcd on this path.
  Decimal _roundToScale(int scale, _Rounding mode) {
    if (scale >= _scale) return this;
    if (scale < -_maxScale) {
      throw RangeError('The exponent of the result is out of range');
    }
    final divisor = _i10.pow(_scale - scale);
    var q = _value ~/ divisor;
    final r = _value.remainder(divisor);
    if (r != BigInt.zero) {
      final negative = _value.isNegative;

      switch (mode) {
        case _Rounding.floor:
          if (negative) q -= _i1;
        case _Rounding.ceil:
          if (!negative) q += _i1;
        case _Rounding.halfUp:
          if (r.abs() * _i2 >= divisor) q += negative ? -_i1 : _i1;
        case _Rounding.halfEven:
          final cmp = (r.abs() * _i2).compareTo(divisor);
          if (cmp > 0 || (cmp == 0 && q.isOdd)) q += negative ? -_i1 : _i1;
        case _Rounding.truncate:
          // q is already truncated toward zero.
          break;
      }
    }
    return Decimal._(q, scale);
  }

  /// The [BigInt] obtained by discarding any fractional digits from `this`.
  Decimal truncate({int scale = 0}) => _roundToScale(scale, _Rounding.truncate);

  /// Shift the decimal point on the right for positive [value] or on the left
  /// for negative one.
  ///
  /// ```dart
  /// var x = Decimal.parse('123.4567');
  /// x.shift(1); // 1234.567
  /// x.shift(-1); // 12.34567
  /// ```
  Decimal shift(int value) => Decimal._(_value, _subtractScale(_scale, value));

  /// Clamps `this` to be in the range [lowerLimit]-[upperLimit].
  Decimal clamp(Decimal lowerLimit, Decimal upperLimit) => this < lowerLimit
      ? lowerLimit
      : this > upperLimit
          ? upperLimit
          : this;

  /// The [BigInt] obtained by discarding any fractional digits from `this`.
  BigInt toBigInt() => switch (this) {
        var d when d._scale > 0 => d._value ~/ _i10.pow(d._scale),
        var d when d._scale < 0 => d._value * _i10.pow(-d._scale),
        var d => d._value,
      };

  /// Returns `this` as a [double].
  ///
  /// The result is the [double] nearest to `this`. If the number is not
  /// representable as a [double], an approximation is returned. For
  /// numerically large integers, the approximation may be infinite.
  double toDouble() {
    // Fast path: when |_value| <= 2^53 and |_scale| <= 22 both operands are
    // exact doubles, so a single IEEE division/multiplication is correctly
    // rounded.
    if (_value.bitLength <= 53) {
      if (_scale >= 0 && _scale <= 22) return _value.toDouble() / _p10[_scale];
      if (_scale < 0 && _scale >= -22) return _value.toDouble() * _p10[-_scale];
    }
    // Otherwise let the platform parser round the exact digits once. Using
    // exponent notation avoids the cost of toString() (rescaling, padding).
    // BigInt.toString() is much slower than int.toString() on the VM.
    final digits = _value.isValidInt ? _value.toInt().toString() : '$_value';
    return double.parse('${digits}e${-_scale}');
  }

  /// The precision of this [Decimal].
  ///
  /// The precision is the number of digits in the unscaled value.
  ///
  /// ```dart
  /// Decimal.parse('0').precision; // => 1
  /// Decimal.parse('1').precision; // => 1
  /// Decimal.parse('1.5').precision; // => 2
  /// Decimal.parse('0.5').precision; // => 2
  /// ```
  int get precision {
    final value = abs();
    return value.scale + value.toBigInt().toString().length;
  }

  /// The scale of this [Decimal].
  ///
  /// The scale is the number of digits after the decimal point.
  ///
  /// ```dart
  /// Decimal.parse('1.5').scale; // => 1
  /// Decimal.parse('1').scale; // => 0
  /// ```
  int get scale => _scale <= 0 ? 0 : max(_rescaled._scale, 0);

  /// A decimal-point string-representation of this number with [fractionDigits]
  /// digits after the decimal point.
  String toStringAsFixed(int fractionDigits) {
    assert(fractionDigits >= 0);
    if (fractionDigits == 0) return round().toBigInt().toString();
    final value = round(scale: fractionDigits);
    final intPart = value.toBigInt().abs();
    final decimalPart =
        (one + value.abs() - intPart.toDecimal()).shift(fractionDigits);
    return '${value < zero ? '-' : ''}$intPart.${decimalPart.toString().substring(1)}';
  }

  /// An exponential string-representation of this number with [fractionDigits]
  /// digits after the decimal point.
  String toStringAsExponential([int fractionDigits = 0]) {
    assert(fractionDigits >= 0);

    final negative = this < zero;
    var value = abs();
    var eValue = 0;
    while (value < one && value > zero) {
      value *= ten;
      eValue--;
    }
    while (value >= ten) {
      value = (value / ten).toDecimal();
      eValue++;
    }
    value = value.round(scale: fractionDigits);
    // If the rounded value is 10, then divide it once more to make it follow
    // the normalized scientific notation. See https://github.com/a14n/dart-decimal/issues/74
    if (value == ten) {
      value = (value / ten).toDecimal();
      eValue++;
    }

    return <String>[
      if (negative) '-',
      value.toStringAsFixed(fractionDigits),
      'e',
      if (eValue >= 0) '+',
      '$eValue',
    ].join();
  }

  /// A string representation with [precision] significant digits.
  String toStringAsPrecision(int precision) {
    assert(precision > 0);

    if (this == zero) {
      return <String>[
        '0',
        if (precision > 1) '.',
        for (var i = 1; i < precision; i++) '0',
      ].join();
    }

    final limit = ten.pow(precision).toDecimal();

    var shift = one;
    final absValue = abs();
    var pad = 0;
    while (absValue * shift < limit) {
      pad++;
      shift *= ten;
    }
    while (absValue * shift >= limit) {
      pad--;
      shift = (shift / ten).toDecimal();
    }
    final value = ((this * shift).round() / shift).toDecimal();
    // Rounding can carry into a new power of 10 (e.g. `9.99` with precision 2
    // rounds to `10`). That adds an integer digit, so one fewer fractional
    // digit is needed to keep exactly [precision] significant digits.
    if (value.abs() * shift >= limit) {
      pad--;
    }
    return pad <= 0 ? value.toString() : value.toStringAsFixed(pad);
  }

  /// Returns `this` to the power of [exponent].
  ///
  /// Returns [Rational.one] if the [exponent] equals `0`.
  Rational pow(int exponent) => _rational.pow(exponent);

  // Whether `a - b` stays within ±[_maxScale], checked without overflowing.
  static bool _isScaleDifferenceValid(int a, int b) =>
      b > 0 ? a >= b - _maxScale : a <= b + _maxScale;

  @pragma('vm:prefer-inline')
  static int _subtractScale(int a, int b) => _isScaleDifferenceValid(a, b)
      ? a - b
      : throw RangeError('The exponent of the result is out of range');

  static (Decimal, Decimal) _unifyScale(Decimal d1, Decimal d2) {
    var s1 = d1._scale;
    var s2 = d2._scale;
    return switch (null) {
      _ when s1 > s2 => (d1, Decimal._(d2._value * _i10.pow(s1 - s2), s1)),
      _ when s1 < s2 => (Decimal._(d1._value * _i10.pow(s2 - s1), s2), d2),
      _ => (d1, d2),
    };
  }

  late final Decimal _rescaled = () {
    if (_value == _i0) return Decimal.zero;
    var d = this;
    while (true) {
      if (d._value % _i10 == _i0 && d._scale > -_maxScale) {
        d = Decimal._(d._value ~/ _i10, d._scale - 1);
      } else {
        break;
      }
    }
    return d;
  }();
}

/// Extensions on [Rational].
extension RationalExt on Rational {
  /// Returns a [Decimal] corresponding to `this`.
  ///
  /// Some rational like `1/3` can not be converted to decimal because they need
  /// an infinite number of digits. For those cases (where [hasFinitePrecision]
  /// is `false`) a [scaleOnInfinitePrecision] and a [toBigInt] can be provided
  /// to convert `this` to a [Decimal] representation. By default [toBigInt]
  /// use [Rational.truncate] to limit the number of digit.
  ///
  /// Note that the returned decimal will not be exactly equal to `this`.
  Decimal toDecimal({
    int? scaleOnInfinitePrecision,
    BigInt Function(Rational)? toBigInt,
  }) {
    if (hasFinitePrecision) {
      var scale = _scale;
      return Decimal._((this * Rational(_i10.pow(scale))).toBigInt(), scale);
    }
    if (scaleOnInfinitePrecision == null) {
      throw AssertionError(
          'scaleOnInfinitePrecision is required for rationale without finite precision');
    }
    final scaleFactor = _r10.pow(scaleOnInfinitePrecision);
    toBigInt ??= (value) => value.truncate();
    return Decimal._(toBigInt(this * scaleFactor), scaleOnInfinitePrecision);
  }

  /// Returns `true` if this [Rational] has a finite precision.
  ///
  /// Having a finite precision means that the number can be exactly represented
  /// as decimal with a finite number of fractional digits.
  bool get hasFinitePrecision {
    // the denominator should only be a product of powers of 2 and 5
    var den = denominator;
    while (den % _i5 == _i0) {
      den = den ~/ _i5;
    }
    while (den % _i2 == _i0) {
      den = den ~/ _i2;
    }
    return den == _i1;
  }

  /// The scale of this [Rational].
  ///
  /// The scale is the number of digits after the decimal point.
  ///
  /// ```dart
  /// Decimal.parse('1.5').scale; // => 1
  /// Decimal.parse('1').scale; // => 0
  /// ```
  int get _scale {
    var i = 0;
    var x = this;
    while (!x.isInteger) {
      i++;
      x *= _r10;
    }
    return i;
  }
}

/// Extensions on [BigInt].
extension BigIntExt on BigInt {
  /// This [BigInt] as a [Decimal].
  Decimal toDecimal() => Decimal.fromBigInt(this);
}

/// Extensions on [int].
extension IntExt on int {
  /// This [int] as a [Decimal].
  Decimal toDecimal() => Decimal.fromInt(this);
}

/// Rounding rule applied when dropping significand digits.
enum _Rounding { truncate, floor, ceil, halfUp, halfEven }
