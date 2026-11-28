/// The rules for numbers: `Integer`, `Number` and `DecimalRule`.
library;

import '../checked.dart';
import '../data_values.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// The largest integer that all platforms and all JSON clients keep exactly: 2^53 - 1.
const maxSafeInteger = 9007199254740991;

final _integerText = RegExp(r'^[+-]?\d+$');
final _numberText = RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$');

/// A rule for an `int`.
///
/// The rule accepts a whole number from -[maxSafeInteger] to [maxSafeInteger]. A larger number is a `TooLarge` or
/// a `TooSmall` issue, because a JSON client can change it. Under `Coercion.fromText`, the rule also reads a text of
/// digits, for example `"42"` or `"-7"`.
final class Integer extends Schema<int> {
  /// Makes a rule for an integer from [min] to [max]. Both limits are inclusive.
  ///
  /// If [multipleOf] is not `null`, the value must be a multiple of it.
  const Integer({this.min, this.max, this.multipleOf, this.description, this.examples = const []})
    : assert(multipleOf == null || multipleOf > 0, 'multipleOf must be larger than 0.');

  /// The minimum value, or `null` for -[maxSafeInteger].
  final int? min;

  /// The maximum value, or `null` for [maxSafeInteger].
  final int? max;

  /// The step of the correct values, or `null` for no step.
  final int? multipleOf;

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values.
  final List<int> examples;

  @override
  Checked<int> check(ParseContext context, Object? data) {
    // The parse of a long number takes a time that grows with the square of its length, so refuse a long text first.
    if (data is String && context.coercion == .fromText && data.length > DataDecimal.maxTextLength) {
      return Fail(Issues.of(_tooLong(data)));
    }
    final value = _integerOf(context, data);
    if (value == null) return mismatch(.integer, data);
    return passOrFail(_limitIssues(value, received: data), value.toInt);
  }

  /// Gives the issue of a text that is longer than `DataDecimal.maxTextLength`.
  static Issue _tooLong(String data) => Issue(
    const TooLarge(Bound(measure: .length, limit: DataDecimal.maxTextLength)),
    received: Recorded(data),
  );

  /// Gives the integer of the [data], or `null` if the [data] is not an integer under the coercion of the [context].
  static BigInt? _integerOf(ParseContext context, Object? data) => switch ((data, context.coercion)) {
    (final int i, _) => BigInt.from(i),
    (final BigInt i, _) => i,
    (final double d, _) when d.isFinite && d == d.truncateToDouble() => BigInt.from(d),
    (final String s, Coercion.fromText) when _integerText.hasMatch(s) => BigInt.parse(s),
    _ => null,
  };

  /// Gives the issues of [min], [max] and [multipleOf] for the [value]. The issues record the [received] data.
  List<Issue> _limitIssues(BigInt value, {required Object? received}) {
    final issues = <Issue>[];
    // Compare a number out of the safe range as a double. The double is not exact, but it is out of the range too.
    final safe = value.abs() <= BigInt.from(maxSafeInteger);
    final number = safe ? value.toInt() : value.toDouble();
    checkRange(issues, number, min: min ?? -maxSafeInteger, max: max ?? maxSafeInteger, received: received);
    if (multipleOf case final step? when safe && value.toInt() % step != 0) {
      issues.add(Issue(NotMultipleOf(step), received: Recorded(received)));
    }
    return issues;
  }

  @override
  SchemaDescription describe() => .new(
    'integer',
    constraints: withoutNulls({'minimum': min, 'maximum': max, 'multipleOf': multipleOf}),
    description: description,
    examples: examples,
  );
}

/// A rule for a `double`.
///
/// The rule accepts an integer or a number with a fraction, and gives a `double`. The value must be finite: `NaN` and
/// the infinities are a `TypeMismatch` issue. Under `Coercion.fromText`, the rule also reads a text in the JSON form
/// of a number, for example `"2.5"` or `"1e3"`.
final class Number extends Schema<double> {
  /// Makes a rule for a number from [min] to [max]. Both limits are inclusive.
  const Number({this.min, this.max, this.description, this.examples = const []});

  /// The minimum value, or `null` for no minimum.
  final double? min;

  /// The maximum value, or `null` for no maximum.
  final double? max;

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values.
  final List<double> examples;

  @override
  Checked<double> check(ParseContext context, Object? data) {
    final value = switch ((data, context.coercion)) {
      (final num n, _) => n.toDouble(),
      (final BigInt i, _) => i.toDouble(),
      (final String s, Coercion.fromText) when _numberText.hasMatch(s) => double.parse(s),
      _ => null,
    };
    if (value == null || !value.isFinite) return mismatch(.number, data);
    final issues = <Issue>[];
    checkRange(issues, value, min: min, max: max, received: data);
    return passOrFail(issues, () => value);
  }

  @override
  SchemaDescription describe() => .new(
    'number',
    constraints: withoutNulls({'minimum': min, 'maximum': max}),
    description: description,
    examples: examples,
  );
}

/// A rule for an exact decimal number, for example an amount of money.
///
/// The rule accepts a decimal text, for example `"19.95"`, an integer, or a [DataDecimal]. A number with a fraction
/// is a `TypeMismatch` issue, because a binary fraction is not exact. The rule keeps the scale: `"19.90"` gives a
/// value with the scale 2.
final class DecimalRule extends Schema<DataDecimal> {
  /// Makes a rule for a decimal.
  ///
  /// Write [min] and [max] as decimal texts, for example `'0.01'`. Both limits are inclusive. If [maxScale] is not
  /// `null`, the value must have a maximum of [maxScale] digits after the decimal point.
  const DecimalRule({this.maxScale, this.min, this.max, this.description, this.examples = const []});

  /// The maximum number of digits after the decimal point, or `null` for no maximum.
  final int? maxScale;

  /// The minimum value as a decimal text, or `null` for no minimum.
  final String? min;

  /// The maximum value as a decimal text, or `null` for no maximum.
  final String? max;

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values, as decimal texts.
  final List<String> examples;

  @override
  Checked<DataDecimal> check(ParseContext context, Object? data) => switch (_decimalOf(data)) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => passOrFail(_limitIssues(value, received: data), () => value),
  };

  /// Gives the decimal of the [data], or a `Fail` if the [data] is not a decimal.
  static Checked<DataDecimal> _decimalOf(Object? data) => switch (data) {
    DataDecimal() => Pass(data),
    String() => DataDecimal.parse(data),
    int() => Pass(DataDecimal(BigInt.from(data), 0)),
    BigInt() => Pass(DataDecimal(data, 0)),
    _ => mismatch<DataDecimal>(.string, data),
  };

  /// Gives the issues of [maxScale], [min] and [max] for the [value]. The issues record the [received] data.
  List<Issue> _limitIssues(DataDecimal value, {required Object? received}) => [
    if (maxScale case final limit? when value.scale > limit)
      Issue(
        TooLarge(Bound(measure: .scale, limit: limit)),
        received: Recorded(received),
      ),
    if (min case final limit? when _compare(value, _limit(limit)) < 0)
      Issue(
        TooSmall(Bound(measure: .value, limit: num.parse(limit))),
        received: Recorded(received),
      ),
    if (max case final limit? when _compare(value, _limit(limit)) > 0)
      Issue(
        TooLarge(Bound(measure: .value, limit: num.parse(limit))),
        received: Recorded(received),
      ),
  ];

  /// Parses a limit of the rule. If the limit is not a decimal text, this method throws, and `parse` gives an
  /// `Unexpected` issue. A bad limit is an error in the rule, not in the request.
  static DataDecimal _limit(String text) => switch (DataDecimal.parse(text)) {
    Pass(:final value) => value,
    Fail() => throw ArgumentError.value(text, 'limit', 'is not a decimal text'),
  };

  /// Compares [a] and [b] by value. The scale does not change the result.
  static int _compare(DataDecimal a, DataDecimal b) {
    final scale = a.scale > b.scale ? a.scale : b.scale;
    BigInt scaled(DataDecimal d) => d.unscaled * BigInt.from(10).pow(scale - d.scale);
    return scaled(a).compareTo(scaled(b));
  }

  @override
  SchemaDescription describe() => .new(
    'decimal',
    constraints: withoutNulls({'maxScale': maxScale, 'minimum': min, 'maximum': max}),
    description: description,
    examples: examples,
  );
}
