part of 'arbitrary.dart';

Generator<Object?> _text(SchemaConstraints constraints, List<Object?> examples) {
  if (constraints.choices case final List<Object?> names) return _pick(names);
  if (constraints.pattern case final String pattern) return _fromExamples(examples, 'the pattern $pattern');
  return switch (constraints.format) {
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
    .listWithLengthInRange(min ?? 0, max == null ? null : max + 1, _pick(chars.split('')))
    .map((letters) => letters.join());

Generator<Object?> _plainText(SchemaConstraints constraints) =>
    _letterText(constraints.minLength, constraints.maxLength);

Generator<Object?> _fromExamples(List<Object?> examples, String what) {
  if (examples.isNotEmpty) return _pick(examples);
  return (_, _) => fail('arbitrary: no generator for $what. Give examples to the rule.');
}

/// A generator that picks one of the [values]. Each value has the same chance. A shrink is a value nearer to the
/// start of the list.
///
/// The `choose` of `glados` picks only from the first values when the size is small, and refuses a repeated value.
Generator<T> _pick<T>(List<T> values) =>
    (random, _) => _picked(values, random.nextInt(values.length));

Shrinkable<T> _picked<T>(List<T> values, int index) =>
    // The index comes from this list, so it is always in the range.
    // ignore: avoid-unsafe-collection-methods
    .new(values[index], () => [if (index > 0) _picked(values, index - 1)]);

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
    .fromMillisecondsSinceEpoch(random.nextInt(1 << 32) * 1000 + random.nextInt(1000), isUtc: true);

final Generator<Object?> _timestamp = _simple((random, _) => _time(random).toIso8601String());

final Generator<Object?> _date = _simple((random, _) => _time(random).toIso8601String().substring(0, 10));

Generator<Object?> _uri(SchemaConstraints constraints) {
  final schemes = constraints.schemes.isEmpty ? const ['https'] : constraints.schemes;
  final maxLength = constraints.maxLength;
  return _simple((random, size) {
    final scheme = schemes[random.nextInt(schemes.length)];
    final path = [for (var i = 0; i < random.nextInt(size + 1); i++) _lowerLetters[random.nextInt(26)]].join();
    final uri = '$scheme://host.example/$path';
    return maxLength == null || uri.length <= maxLength
        ? uri
        : uri.substring(0, max(maxLength, '$scheme://h.e'.length));
  });
}

Generator<Object?> _integer(SchemaConstraints constraints) {
  final min = constraints.minimum?.toInt();
  final max = constraints.maximum?.toInt();
  final step = constraints.multipleOf ?? 1;
  final low = min == null ? null : (min / step).ceil();
  final high = max == null ? null : (max / step).floor();
  if (low != null && high != null && low > high) {
    return _never('no integer from ${min ?? 'any'} to ${max ?? 'any'} is a multiple of $step');
  }
  return any.intInRange(low, high == null ? null : high + 1).map((value) => value * step);
}

Generator<Object?> _number(SchemaConstraints constraints) {
  final min = (constraints.minimum)?.toDouble();
  final max = (constraints.maximum)?.toDouble();
  if (min != null && max != null && min == max) return any.always(min);
  return any.doubleInRange(min, max);
}

Generator<Object?> _decimal(SchemaConstraints constraints) {
  final scale = min(constraints.maxScale ?? 2, 6);
  final factor = pow(10, scale);
  final minimum = constraints.decimalMinimum;
  final maximum = constraints.decimalMaximum;
  final low = minimum == null ? null : _units(minimum, scale, factor, up: true);
  final high = maximum == null ? null : _units(maximum, scale, factor, up: false);
  if (low != null && high != null && low > high) {
    return _never('no decimal from ${minimum ?? 'any'} to ${maximum ?? 'any'} has the scale $scale');
  }
  return any.intInRange(low, high == null ? null : high + 1).map((units) => _decimalText(units, scale));
}

/// Gives the decimal [text] in units of 10 to the power of -[scale], with no rounding error.
///
/// If [up] is `true`, a value between two units gives the higher unit. Else it gives the lower unit. The calculation
/// uses `BigInt`, because `1.1 * 100` with a `double` is `110.00000000000001`. A text in another form, for example
/// `1e3`, uses the [factor] with a `double`.
int _units(String text, int scale, num factor, {required bool up}) {
  final match = _plainDecimal.firstMatch(text.trim());
  if (match == null) {
    final scaled = num.parse(text) * factor;
    return up ? scaled.ceil() : scaled.floor();
  }
  final negative = match[1] == '-';
  final fraction = match[3] ?? '';
  final kept = fraction.padRight(scale, '0').substring(0, scale);
  final rest = fraction.length > scale && fraction.substring(scale).contains(RegExp('[1-9]'));
  var units = BigInt.parse('${match[2] ?? ''}$kept');
  // Without the rest, the value moves to zero. Thus a rest moves a positive value up, or a negative value down.
  if (rest && up != negative) units += .one;
  return (negative ? -units : units).toInt();
}

/// A decimal text with no exponent, for example `-19.95`.
final _plainDecimal = RegExp(r'^([+-]?)([0-9]+)(?:\.([0-9]*))?$');

/// The decimal text of [units] divided by 10 to the power of [scale], for example `-1995` and `2` give `-19.95`.
String _decimalText(int units, int scale) {
  if (scale == 0) return '$units';
  final digits = units.abs().toString().padLeft(scale + 1, '0');
  final point = digits.length - scale;
  return '${units < 0 ? '-' : ''}${digits.substring(0, point)}.${digits.substring(point)}';
}

Generator<Object?> _bytes(SchemaConstraints constraints) {
  final min = constraints.minLength;
  final max = constraints.maxLength;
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
/// An object or a map. A shrink removes one of the [optional] keys, or shrinks one value.
final class _ShrinkableObject implements Shrinkable<Object?> {
  _ShrinkableObject(this.entries, this.optional);

  final Map<String, Shrinkable<Object?>> entries;
  final Set<String> optional;

  @override
  Map<String, Object?> get value => {for (final MapEntry(:key, value: item) in entries.entries) key: item.value};

  @override
  Iterable<Shrinkable<Object?>> shrink() sync* {
    for (final key in entries.keys) {
      if (optional.contains(key)) yield _ShrinkableObject({...entries}..remove(key), optional);
    }
    for (final MapEntry(:key, value: item) in entries.entries) {
      for (final smaller in item.shrink()) {
        yield _ShrinkableObject({...entries, key: smaller}, optional);
      }
    }
  }
}

final class _Parsed<T> implements Shrinkable<T> {
  _Parsed(this.data, this.value, {required this.schema, required this.context});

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
        yield _Parsed(smaller, value, schema: schema, context: context);
      } else {
        waiting.addAll(smaller.shrink().take(2));
      }
    }
  }
}
