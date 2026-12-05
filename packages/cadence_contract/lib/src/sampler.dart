/// Correct samples of a schema, made from the description of its rules.
///
/// The sampler has no dependency. A test, a mock server or a client can use it with no test framework.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'checked.dart';
import 'contract.dart';
import 'data.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'issues.dart';
import 'schema.dart';
import 'schema_constraints.dart';

/// A sampler makes Data that agrees with the description of a schema.
///
/// The Data is the wire form, for example a text for a timestamp. Each value obeys the constraints of the
/// description. A test that the description does not show, for example a `Refine` rule, can refuse it. Thus
/// [value] parses each sample and tries again.
final class Sampler {
  /// Makes a sampler that takes its choices from [random].
  ///
  /// For a recursive rule, use [shapes]. Give the rule of each `Lazy` name that is not in the description.
  Sampler(this.random, {Map<String, Schema<Object?>> shapes = const {}})
    : _shapes = {for (final MapEntry(:key, :value) in shapes.entries) key: value.describe()};

  /// The number of tries to make a value that the schema accepts.
  static const tries = 100;

  /// The maximum number of items in a list or of keys in a map, if the rule has no maximum.
  static const maxItems = 8;

  /// The default limit of the length of lists, maps and texts.
  static const _defaultSize = 10;

  /// The source of the choices of this sampler.
  final Random random;

  final Map<String, SchemaDescription> _shapes;

  /// Gives a value that [schema] accepts, from its [description]. Parse with [context].
  ///
  /// The [size] limits the length of lists, maps and texts. If no sample passes the parse in [tries] tries, the
  /// result is a `Fail` with `NoSample`. This method does not throw.
  Checked<T> value<T>(
    Schema<T> schema,
    SchemaDescription description, {
    ParseContext context = const ParseContext(),
    int size = _defaultSize,
  }) {
    for (var i = 0; i < tries; i++) {
      switch (data(description, size: size)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final sample):
          if (schema.parse(sample, context: context) case Pass(:final value)) return Pass(value);
      }
    }
    return Fail(
      Issues.single(
        NoSample(description.name ?? description.type, 'no sample passed the rules in $tries tries'),
        hint: const Because('Give examples to a rule with a test, or make the test less strict.'),
      ),
    );
  }

  /// Gives Data that agrees with [description]. The [size] limits the length of lists, maps and texts.
  ///
  /// If the sampler does not know a rule, the result is a `Fail` with one `NoSample` at the path of each such rule.
  /// This method does not throw.
  Checked<Object?> data(SchemaDescription description, {int size = _defaultSize}) {
    final run = _Run(this, size, named: _shapes, problems: []);
    final sample = run.data(0, .root, description);
    return switch (run.problems) {
      [final first, ...final rest] => Fail(Issues.of(first, rest: rest)),
      _ => Pass(sample),
    };
  }
}

/// The default number of values that `samples` gives.
const _defaultCount = 10;

/// Gives `schema.samples`, a list of values that the schema accepts.
extension SampleSchema<T> on Schema<T> {
  /// Gives [count] values that this schema accepts, from the description of its rules.
  ///
  /// The same [seed] gives the same values. Parse with [context]; the default is a JSON body. For a recursive rule,
  /// use [shapes]. Give the rule of each `Lazy` name that is not in the description.
  ///
  /// If the sampler does not know a rule, the result is a `Fail` with `NoSample` at the path of the rule. The
  /// sampler never gives a value that the schema refuses. This method does not throw.
  Checked<List<T>> samples({
    int count = _defaultCount,
    int seed = 0,
    ParseContext context = const ParseContext(),
    Map<String, Schema<Object?>> shapes = const {},
  }) => _samples(
    Sampler(Random(seed), shapes: shapes),
    context,
    this,
    count: count,
    description: describe(),
  );
}

/// Gives `contract.samples`, a list of values that the schema of a contract accepts.
extension SampleContract<T> on Contract<T> {
  /// Gives [count] values that the schema of this contract accepts. See `SampleSchema.samples`.
  ///
  /// The description has the name of the contract, so a `Lazy` reference to that name needs no `shapes`.
  Checked<List<T>> samples({int count = _defaultCount, int seed = 0, ParseContext context = const ParseContext()}) =>
      _samples(Sampler(Random(seed)), context, schema, count: count, description: describe());
}

Checked<List<T>> _samples<T>(
  Sampler sampler,
  ParseContext context,
  Schema<T> schema, {
  required int count,
  required SchemaDescription description,
}) {
  final values = <T>[];
  for (var i = 0; i < count; i++) {
    switch (sampler.value(schema, description, context: context)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        values.add(value);
    }
  }
  return Pass(values);
}

/// One sample. It collects a `NoSample` issue for each rule that it does not know.
final class _Run {
  _Run(this.sampler, this.size, {required this.named, required this.problems});

  final Sampler sampler;
  final int size;

  /// The shapes that a `ref` can name in this scope: the shapes of the sampler and each named rule around it.
  final Map<String, SchemaDescription> named;

  /// The problems of the sample. Each scope of the sample adds to the same list.
  final List<Issue> problems;

  Random get random => sampler.random;

  Object? data(int depth, IssuePath at, SchemaDescription description) {
    if (description.rules.nullable && random.nextInt(_nullOneIn) == 0) return null;
    final examples = description.examples;
    if (examples.isNotEmpty && random.nextInt(4) == 0) return examples[random.nextInt(examples.length)];
    return switch (description.type) {
      'list' || 'map' || 'object' || 'union' || 'ref' => _within({?description.name: description})._nested(
        depth,
        at,
        description,
      ),
      _ => _scalar(at, description),
    };
  }

  /// Gives a sample of the list, the map, the object, the union or the reference of the [description].
  Object? _nested(int depth, IssuePath at, SchemaDescription description) {
    final constraints = description.rules;
    return switch (description.type) {
      'list' => _list(depth, at, description),
      'map' => _map(depth, at, description),
      'object' => _object(depth, at, description),
      'union' => _union(depth, at, description),
      // The first reference has the shape. A reference inside the shape finds it by the name.
      _ => _within({
        constraints.refName!: ?description.children['shape'],
      })._ref(depth, at, constraints.refName!),
    };
  }

  /// Gives a sample of the value of the [description] that has no items or fields.
  Object? _scalar(IssuePath at, SchemaDescription description) {
    final SchemaDescription(rules: constraints, :examples) = description;
    return switch (description.type) {
      'string' => _text(constraints, examples, at),
      'integer' => _integer(constraints, at),
      'number' => _number(constraints),
      'decimal' => _decimal(constraints, at),
      'boolean' => random.nextBool(),
      'bytes' => base64Url.encode(_bytes(constraints)),
      // A sample of the filters of a query has no filter. Each filter is optional.
      'filters' => const <String, Object?>{},
      final type => _none(type, 'the sampler does not know the type $type', at),
    };
  }

  /// Gives the scope of this sample with the [shapes] added. If [shapes] is empty, gives this scope.
  _Run _within(Map<String, SchemaDescription> shapes) =>
      shapes.isEmpty ? this : _Run(sampler, size, named: {...named, ...shapes}, problems: problems);

  /// The length of a list, a map or a text, from [min] to [max]. A larger depth gives a shorter length.
  /// Gives the largest length of a text or bytes: [maxLength], but not more than [size] after [minLength].
  int _upTo(int minLength, int? maxLength) => min(maxLength ?? (minLength + size), minLength + size);

  int _length(int min, int? max, int depth) {
    final limit = max ?? (min + Sampler.maxItems);
    final room = (size >> depth).clamp(0, limit - min);
    return min + random.nextInt(room + 1);
  }

  List<Object?> _list(int depth, IssuePath at, SchemaDescription description) {
    final constraints = description.rules;
    final item = description.children['item']!;
    final length = _length(constraints.minItems ?? 0, constraints.maxItems, depth);
    final uniqueBy = constraints.uniqueBy;
    final unique = constraints.unique || uniqueBy != null;
    Object? keyOf(Object? value) => uniqueBy != null && value is Map<String, Object?> ? value[uniqueBy] : value;
    final items = <Object?>[];
    // The index of the item for each key. Thus a check for a duplicate does not search the list. The keys do not
    // come from a client, so the map does not need a seeded hash.
    final keys = LinkedHashMap<Object?, int>(equals: Data.equals, hashCode: Data.hash);
    for (var tries = 0; items.length < length && tries < length * _triesForEachEntry; tries++) {
      final next = data(depth + 1, at / items.length, item);
      if (unique && keys.putIfAbsent(keyOf(next), () => items.length) != items.length) continue;
      items.add(next);
    }
    return items;
  }

  Map<String, Object?> _map(int depth, IssuePath at, SchemaDescription description) {
    final key = description.children['key'];
    final value = description.children['value']!;
    final length = _length(0, description.rules.maxKeys, depth);
    final entries = <String, Object?>{};
    for (var tries = 0; entries.length < length && tries < length * _triesForEachEntry; tries++) {
      final name = key == null ? _letters(1, 12, _alphabet) : data(depth + 1, at, key);
      if (name is String && !entries.containsKey(name)) {
        entries[name] = data(depth + 1, at / name, value);
      }
    }
    return entries;
  }

  Map<String, Object?> _object(int depth, IssuePath at, SchemaDescription description) {
    final required = {...description.rules.required};
    return {
      for (final MapEntry(:key, :value) in description.children.entries)
        if (required.contains(key) || random.nextBool()) key: data(depth + 1, at / key, value),
    };
  }

  Object _union(int depth, IssuePath at, SchemaDescription description) {
    final discriminator = description.rules.discriminator!;
    final variants = description.children.entries.toList();
    if (variants.isEmpty) return _none(description.type, 'the union has no variant', at);
    final MapEntry(key: name, value: variant) = variants[random.nextInt(variants.length)];
    return {
      ..._object(depth, at, variant),
      discriminator: name,
    };
  }

  /// The shape [name] that contains this reference. Each level of the recursion halves the size, so the recursion
  /// stops.
  Object? _ref(int depth, IssuePath at, String name) => switch (named[name]) {
    final shape? => data(depth + 1, at, shape),
    null => _none(name, 'no shape has the name $name. Give the rule in shapes', at),
  };

  Object? _text(SchemaConstraints constraints, List<Object?> examples, IssuePath at) {
    if (constraints.choices case final names?) return names[random.nextInt(names.length)];
    if (constraints.pattern case final pattern?) {
      return examples.isEmpty
          ? _none('string', 'the sampler cannot make a text for the pattern $pattern. Give examples to the rule', at)
          : examples[random.nextInt(examples.length)];
    }
    final minLength = constraints.minLength ?? 0;
    final maxLength = constraints.maxLength;
    return switch (constraints.format) {
      'uuid' => '${_hex(8)}-${_hex(4)}-4${_hex(3)}-${'89ab'[random.nextInt(4)]}${_hex(3)}-${_hex(12)}',
      'email' => '${_letters(1, 12, _lower)}@${_letters(1, 12, _lower)}.example',
      'timestamp' => _time().toIso8601String(),
      'date' => _time().toIso8601String().substring(0, _dateLength),
      'uri' => _uri(constraints, maxLength),
      _ => _letters(minLength, _upTo(minLength, maxLength), constraints.lowerCase ? _lower : _alphabet),
    };
  }

  String _uri(SchemaConstraints constraints, int? maxLength) {
    final schemes = constraints.schemes.isEmpty ? const ['https'] : constraints.schemes;
    final uri = '${schemes[random.nextInt(schemes.length)]}://host.example/${_letters(0, size, _lower)}';
    return maxLength == null || uri.length <= maxLength ? uri : uri.substring(0, maxLength);
  }

  Object _integer(SchemaConstraints constraints, IssuePath at) {
    final step = constraints.multipleOf ?? 1;
    final minimum = constraints.minimum?.toInt();
    final maximum = constraints.maximum?.toInt();
    final low = minimum == null ? null : (minimum / step).ceil();
    final high = maximum == null ? null : (maximum / step).floor();
    if (minimum != null && maximum != null && (minimum / step).ceil() > (maximum / step).floor()) {
      return _none('integer', 'no integer from $minimum to $maximum is a multiple of $step', at);
    }
    return _between(low, high) * step;
  }

  /// An integer from [low] to [high]. A missing limit is 1000 from the other limit, or from 0.
  int _between(int? low, int? high) {
    final from = low ?? (high == null ? -_spread : high - _spread);
    final to = high ?? (from + 2 * _spread);
    return from + random.nextInt(min(to - from, _maxRandom) + 1);
  }

  double _number(SchemaConstraints constraints) {
    final minimum = constraints.minimum?.toDouble();
    final maximum = constraints.maximum?.toDouble();
    final from = minimum ?? (maximum == null ? -_spread.toDouble() : maximum - _spread);
    final to = maximum ?? (from + 2 * _spread);
    return from + random.nextDouble() * (to - from);
  }

  String _decimal(SchemaConstraints constraints, IssuePath at) {
    final scale = min(constraints.maxScale ?? 2, 6);
    final factor = pow(10, scale);
    final minimum = constraints.decimalMinimum;
    final maximum = constraints.decimalMaximum;
    final low = minimum == null ? null : (num.parse(minimum) * factor).ceil();
    final high = maximum == null ? null : (num.parse(maximum) * factor).floor();
    if (minimum != null &&
        maximum != null &&
        (num.parse(minimum) * factor).ceil() > (num.parse(maximum) * factor).floor()) {
      return _none('decimal', 'no decimal from $minimum to $maximum has the scale $scale', at);
    }
    final units = _between(low, high);
    if (scale == 0) return '$units';
    final digits = units.abs().toString().padLeft(scale + 1, '0');
    final point = digits.length - scale;
    return '${units < 0 ? '-' : ''}${digits.substring(0, point)}.${digits.substring(point)}';
  }

  List<int> _bytes(SchemaConstraints constraints) {
    final minLength = constraints.minLength ?? 0;
    final length = minLength + random.nextInt(_upTo(minLength, constraints.maxLength) - minLength + 1);
    return [for (var i = 0; i < length; i++) random.nextInt(_byteValues)];
  }

  /// A nullable value is `null` one time in this number of values.
  static const _nullOneIn = 10;

  /// The tries for each entry of a list or a map. A duplicate key or item needs a new try.
  static const _triesForEachEntry = 10;

  /// The length of a date in the form `yyyy-mm-dd`.
  static const _dateLength = 10;

  /// A missing limit of a number is this distance from the other limit, or from 0.
  static const _spread = 1000;

  /// The largest range of `Random.nextInt`, which is 2^31.
  static const _maxRandom = 1 << 31;

  /// The number of values of a byte.
  static const _byteValues = 256;

  /// The number of hexadecimal digits, and the radix of the hexadecimal form.
  static const _hexDigits = 16;

  static const _alphabet = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  static const _lower = 'abcdefghijklmnopqrstuvwxyz';

  String _letters(int minLength, int maxLength, String chars) {
    final length = minLength + random.nextInt(max(maxLength - minLength, 0) + 1);
    return [for (var i = 0; i < length; i++) chars[random.nextInt(chars.length)]].join();
  }

  String _hex(int length) =>
      [for (var i = 0; i < length; i++) random.nextInt(_hexDigits).toRadixString(_hexDigits)].join();

  /// A time between the years 1970 and 2100, in UTC, with milliseconds.
  DateTime _time() => .fromMillisecondsSinceEpoch(random.nextInt(1 << 32) * 1000 + random.nextInt(1000), isUtc: true);

  /// Records that the sampler cannot make a value for the [rule] at [at].
  ///
  /// Gives the name of the [rule] in place of a value. The sample fails, so no parse sees this name.
  String _none(String rule, String reason, IssuePath at) {
    problems.add(Issue(NoSample(rule, reason), at: at));
    return rule;
  }
}
