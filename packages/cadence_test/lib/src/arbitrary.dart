/// Generators of correct values for property tests.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart'
    show Generator, GeneratorUtils, Shrinkable, any, AnyUtils, IntAnys, DoubleAnys, BoolAny, ListAnys;
import 'package:matcher/expect.dart' show fail;

/// The number of tries to make a value that the schema accepts.
const _tries = 100;

/// Gives `schema.arbitrary`, a `glados` generator of correct values for a schema.
///
/// ```dart
/// Glados(OutgoingProduct.schema.arbitrary).test('a product survives JSON', (product) { ... });
/// ```
extension ArbitrarySchema<T> on Schema<T> {
  /// A generator of values that this schema accepts.
  ///
  /// The generator makes Data from the description of the schema, and then parses the Data with the schema. Thus a
  /// rule with a test, for example `Refine`, gives only values that pass the test. If the generator cannot make a
  /// correct value in 100 tries, the test fails.
  ///
  /// A text with a `pattern` takes its values from the examples of the rule. If the rule has no examples, the
  /// test fails. Give examples to the rule.
  ///
  /// A shrunk value is also a value that the schema accepts.
  Generator<T> get arbitrary => arbitraryOf(this);
}

/// A generator of values that [schema] accepts. Parse with [context]. The default is a JSON body.
///
/// This function is the same as `schema.arbitrary`, but you can give the [context].
Generator<T> arbitraryOf<T>(Schema<T> schema, {ParseContext context = const ParseContext()}) {
  final description = schema.describe();
  final data = arbitraryData(description);
  return (random, size) {
    for (var i = 0; i < _tries; i++) {
      final sample = data(random, size);
      if (schema.parse(sample.value, context: context) case Pass(:final value)) {
        return _Parsed(sample, value, schema, context);
      }
    }
    return fail(
      'arbitrary: the schema "${description.name ?? description.type}" did not accept a value in $_tries tries. '
      'If the schema has a test, give it examples, or make the test less strict.',
    );
  };
}

/// A generator of Data that agrees with [description].
///
/// The Data is the wire form, for example a text for a timestamp. The Data agrees with the constraints of the
/// description, but not with a test that the description does not show. Use `schema.arbitrary` for typed values.
Generator<Object?> arbitraryData(SchemaDescription description) {
  final constraints = description.constraints;
  final generator = switch (description.type) {
    'string' => _text(constraints, description.examples),
    'integer' => _integer(constraints),
    'number' => _number(constraints),
    'decimal' => _decimal(constraints),
    'boolean' => any.bool,
    'bytes' => _bytes(constraints),
    final type => _unknown(type),
  };
  return constraints['nullable'] == true ? _sometimesNull(generator) : generator;
}

Generator<Object?> _text(Map<String, Object?> constraints, List<Object?> examples) {
  if (constraints['enum'] case final List<Object?> names) return any.choose(names);
  if (constraints['pattern'] case final String pattern) return _fromExamples(examples, 'the pattern $pattern');
  return switch (constraints['format']) {
    'uuid' => _uuid,
    'email' => _email,
    'timestamp' => _timestamp,
    'date' => _date,
    'uri' => _uri(constraints),
    _ => _plainText(constraints),
  };
}

const _letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
const _lowerLetters = 'abcdefghijklmnopqrstuvwxyz';

Generator<String> _letterText(int? min, int? max, {String chars = _letters}) => any
    .listWithLengthInRange(min ?? 0, max == null ? null : max + 1, any.choose(chars.split('')))
    .map((letters) => letters.join());

Generator<Object?> _plainText(Map<String, Object?> constraints) =>
    _letterText(constraints['minLength'] as int?, constraints['maxLength'] as int?);

Generator<Object?> _fromExamples(List<Object?> examples, String what) {
  if (examples.isNotEmpty) return any.choose(examples);
  return (_, _) => fail('arbitrary: no generator for $what. Give examples to the rule.');
}

/// A generator with no shrink.
Generator<T> _simple<T>(T Function(Random random, int size) make) =>
    (random, size) => Shrinkable(make(random, size), () => const []);

String _hex(Random random, int length) =>
    [for (var i = 0; i < length; i++) random.nextInt(16).toRadixString(16)].join();

final Generator<Object?> _uuid = _simple(
  (random, _) =>
      '${_hex(random, 8)}-${_hex(random, 4)}-4${_hex(random, 3)}-${'89ab'[random.nextInt(4)]}${_hex(random, 3)}-${_hex(random, 12)}',
);

final Generator<Object?> _email = _simple((random, size) {
  String word() =>
      [for (var i = 0; i <= random.nextInt(max(size, 1) % 12 + 1); i++) _lowerLetters[random.nextInt(26)]].join();
  return '${word()}@${word()}.example';
});

/// A time between the years 1970 and 2100, in UTC, with milliseconds.
DateTime _time(Random random) =>
    DateTime.fromMillisecondsSinceEpoch(random.nextInt(1 << 32) * 1000 + random.nextInt(1000), isUtc: true);

final Generator<Object?> _timestamp = _simple((random, _) => _time(random).toIso8601String());

final Generator<Object?> _date = _simple((random, _) => _time(random).toIso8601String().substring(0, 10));

Generator<Object?> _uri(Map<String, Object?> constraints) {
  final schemes = (constraints['schemes'] as List<Object?>?)?.cast<String>() ?? const ['https'];
  final maxLength = constraints['maxLength'] as int?;
  return _simple((random, size) {
    final scheme = schemes[random.nextInt(schemes.length)];
    final path = [for (var i = 0; i < random.nextInt(size + 1); i++) _lowerLetters[random.nextInt(26)]].join();
    final uri = '$scheme://host.example/$path';
    return maxLength == null || uri.length <= maxLength
        ? uri
        : uri.substring(0, max(maxLength, '$scheme://h.e'.length));
  });
}

Generator<Object?> _integer(Map<String, Object?> constraints) {
  final min = constraints['minimum'] as int?;
  final max = constraints['maximum'] as int?;
  final step = constraints['multipleOf'] as int? ?? 1;
  final low = min == null ? null : (min / step).ceil();
  final high = max == null ? null : (max / step).floor();
  if (low != null && high != null && low > high) return _never('no integer from $min to $max is a multiple of $step');
  return any.intInRange(low, high == null ? null : high + 1).map((value) => value * step);
}

Generator<Object?> _number(Map<String, Object?> constraints) {
  final min = (constraints['minimum'] as num?)?.toDouble();
  final max = (constraints['maximum'] as num?)?.toDouble();
  if (min != null && max != null && min == max) return any.always(min);
  return any.doubleInRange(min, max);
}

Generator<Object?> _decimal(Map<String, Object?> constraints) {
  final scale = min(constraints['maxScale'] as int? ?? 2, 6);
  final factor = pow(10, scale);
  final minimum = constraints['minimum'] as String?;
  final maximum = constraints['maximum'] as String?;
  final low = minimum == null ? null : (num.parse(minimum) * factor).ceil();
  final high = maximum == null ? null : (num.parse(maximum) * factor).floor();
  if (low != null && high != null && low > high) {
    return _never('no decimal from $minimum to $maximum has the scale $scale');
  }
  return any.intInRange(low, high == null ? null : high + 1).map((units) => _decimalText(units, scale));
}

/// The decimal text of [units] divided by 10 to the power of [scale], for example `-1995` and `2` give `-19.95`.
String _decimalText(int units, int scale) {
  if (scale == 0) return '$units';
  final digits = units.abs().toString().padLeft(scale + 1, '0');
  final point = digits.length - scale;
  return '${units < 0 ? '-' : ''}${digits.substring(0, point)}.${digits.substring(point)}';
}

Generator<Object?> _bytes(Map<String, Object?> constraints) {
  final min = constraints['minLength'] as int?;
  final max = constraints['maxLength'] as int?;
  return any
      .listWithLengthInRange(min ?? 0, max == null ? null : max + 1, any.intInRange(0, 256))
      .map((bytes) => base64Url.encode(bytes));
}

Generator<Object?> _sometimesNull(Generator<Object?> generator) => (random, size) {
  if (random.nextInt(10) == 0) return Shrinkable<Object?>(null, () => const []);
  return generator.nullable(random, size);
};

Generator<Object?> _never(String reason) =>
    (_, _) => fail('arbitrary: $reason.');

Generator<Object?> _unknown(String type) => _never('no generator for the type $type');

/// A value that a schema accepts, with the Data that gave it. A shrink is also a value that the schema accepts.
///
/// If the schema does not accept a shrink of the Data, this value tries the shrinks of that shrink.
final class _Parsed<T> implements Shrinkable<T> {
  _Parsed(this.data, this.value, this.schema, this.context);

  final Shrinkable<Object?> data;
  final Schema<T> schema;
  final ParseContext context;

  @override
  final T value;

  @override
  Iterable<Shrinkable<T>> shrink() sync* {
    // If the schema does not accept a shrink, look at the shrinks of that shrink. Stop after a limit of tries.
    final waiting = [...data.shrink()];
    for (var tries = 0; waiting.isNotEmpty && tries < _tries; tries++) {
      final smaller = waiting.removeAt(0);
      if (schema.parse(smaller.value, context: context) case Pass(:final value)) {
        yield _Parsed(smaller, value, schema, context);
      } else {
        waiting.addAll(smaller.shrink().take(2));
      }
    }
  }
}
