part of 'arbitrary_invalid.dart';

/// Gives the change to a value of a different type, if the [type] expects a type of Data.
_Change? _typeChange(List<Object> path, String type) {
  final expected = _expected(type);
  if (expected == null) return null;
  final Object wrong = type == 'boolean' ? 7 : true;
  final received = type == 'boolean' ? DataType.integer : DataType.boolean;
  return _Change(
    path,
    change: (_) => wrong,
    kind: TypeMismatch(expected: expected, received: received),
    what: 'a value of a different type',
  );
}

/// Gives the changes of the [value] that the type of the [shape] allows, and the changes of the values in it.
List<_Change> _valueChanges(_Place place, SchemaDescription shape, Object value) {
  final (:path, named: _) = place;
  final constraints = shape.rules;
  return switch ((shape.type, value)) {
    ('string', String()) => _text(path, constraints),
    ('integer', final int number) => _integer(path, constraints, number),
    ('number', num()) => _range(path, constraints.minimum, constraints.maximum),
    ('decimal', final String text) => _decimal(path, constraints, text),
    ('bytes', _) => _bytes(path, constraints),
    ('list', final List<Object?> items) => _list(place, shape, items),
    ('object', final Map<String, Object?> object) => _ObjectChanges(place, shape, object).all(),
    ('map', final Map<String, Object?> map) => [
      for (final MapEntry(:key, value: item) in map.entries)
        ..._collect(_inside(place, key), shape.children['value']!, item),
    ],
    ('union', final Map<String, Object?> object) => _union(place, shape, object),
    _ => const [],
  };
}

/// Gives the changes of a text: a text that is not a choice, a text with no format, or a text out of its length.
///
/// A text with a pattern has no change.
List<_Change> _text(List<Object> path, SchemaConstraints constraints) => switch (constraints) {
  {'enum': final List<Object?> names} => [
    _Change(
      path,
      change: (_) => 'not_a_choice',
      kind: NotOneOf([...names.cast<String>()]),
      what: 'a text that is not a choice',
    ),
  ],
  {'format': final String format} => [?_formatChange(path, format)],
  _ when constraints.containsKey('pattern') => const [],
  _ => _textLength(path, constraints),
};

/// Gives the change to a text with no [format], if the generator knows the format.
_Change? _formatChange(List<Object> path, String format) => switch (_knownFormat(format)) {
  final known? => _Change(
    path,
    change: (_) => 'not valid',
    kind: InvalidFormat(known),
    what: 'a text with no $format format',
  ),
  null => null,
};

/// Gives the [Format] of the name [format], or `null` if the generator does not know it.
Format? _knownFormat(String format) => switch (format) {
  'uuid' => Format.uuid,
  'email' => Format.email,
  'timestamp' => Format.timestamp,
  'date' => Format.date,
  'uri' => Format.uri,
  _ => null,
};

/// Gives the changes to a text one longer than `maxLength`, and one shorter than `minLength`.
List<_Change> _textLength(List<Object> path, SchemaConstraints constraints) => [
  if (constraints.maxLength case final int max)
    _Change(
      path,
      change: (_) => 'a' * (max + 1),
      kind: TooLarge(Bound(measure: .length, limit: max)),
      what: 'a text one longer than maxLength',
    ),
  if (constraints.minLength case final int min when min > 0)
    _Change(
      path,
      change: (_) => 'a' * (min - 1),
      kind: TooSmall(Bound(measure: .length, limit: min)),
      what: 'a text one shorter than minLength',
    ),
];

/// Gives the changes of the integer [number]: out of its range, or not a multiple of its step.
List<_Change> _integer(List<Object> path, SchemaConstraints constraints, int number) {
  final min = constraints.minimum?.toInt();
  final max = constraints.maximum?.toInt();
  final step = constraints.multipleOf;
  if (step == null) return _range(path, min, max);
  final other = number + 1 <= (max ?? (number + 1)) ? number + 1 : number - 1;
  if (step <= 1 || other < (min ?? other)) return const [];
  return [
    _Change(path, change: (_) => other, kind: NotMultipleOf(step), what: 'an integer that is not a multiple of $step'),
  ];
}

/// Gives the changes to a number below the [min], and above the [max].
List<_Change> _range(List<Object> path, num? min, num? max) => [
  if (min != null)
    _Change(
      path,
      change: (_) => min - 1,
      kind: TooSmall(Bound(measure: .value, limit: min)),
      what: 'a number below the minimum',
    ),
  if (max != null)
    _Change(
      path,
      change: (_) => max + 1,
      kind: TooLarge(Bound(measure: .value, limit: max)),
      what: 'a number above the maximum',
    ),
];

/// Gives the changes of the decimal [text]: below the minimum, above the maximum, or with too many digits.
List<_Change> _decimal(List<Object> path, SchemaConstraints constraints, String text) => [
  if (constraints.decimalMinimum case final minimum?) _decimalBelow(path, num.parse(minimum)),
  if (constraints.decimalMaximum case final maximum?) _decimalAbove(path, num.parse(maximum)),
  ?_scaleChange(path, constraints, text),
];

/// Gives the change to a decimal below the [limit].
_Change _decimalBelow(List<Object> path, num limit) => _Change(
  path,
  change: (_) => '${limit.floor() - 1}',
  kind: TooSmall(Bound(measure: .value, limit: limit)),
  what: 'a decimal below the minimum',
);

/// Gives the change to a decimal above the [limit].
_Change _decimalAbove(List<Object> path, num limit) => _Change(
  path,
  change: (_) => '${limit.ceil() + 1}',
  kind: TooLarge(Bound(measure: .value, limit: limit)),
  what: 'a decimal above the maximum',
);

/// Gives the change to the decimal [text] with one more digit than `maxScale`.
///
/// If the decimal with the digit is out of the range, gives `null`. Thus the schema gives only one issue.
_Change? _scaleChange(List<Object> path, SchemaConstraints constraints, String text) {
  final scale = constraints.maxScale;
  if (scale is! int) return null;
  final digits = text.contains('.') ? text.length - text.indexOf('.') - 1 : 0;
  final longer = '$text${text.contains('.') ? '' : '.'}${'0' * (scale - digits)}1';
  final value = num.parse(longer);
  final minimum = constraints.decimalMinimum;
  final maximum = constraints.decimalMaximum;
  final inside = value >= num.parse(minimum ?? '$value') && value <= num.parse(maximum ?? '$value');
  if (!inside) return null;
  return _Change(
    path,
    change: (_) => longer,
    kind: TooLarge(Bound(measure: .scale, limit: scale)),
    what: 'a decimal with one more digit than maxScale',
  );
}

/// Gives the changes to bytes one longer than `maxLength`, and one shorter than `minLength`.
List<_Change> _bytes(List<Object> path, SchemaConstraints constraints) => [
  if (constraints.maxLength case final int max)
    _Change(
      path,
      change: (_) => base64Url.encode(List.filled(max + 1, 0)),
      kind: TooLarge(Bound(measure: .bytes, limit: max)),
      what: 'bytes one longer than maxLength',
    ),
  if (constraints.minLength case final int min when min > 0)
    _Change(
      path,
      change: (_) => base64Url.encode(List.filled(min - 1, 0)),
      kind: TooSmall(Bound(measure: .bytes, limit: min)),
      what: 'bytes one shorter than minLength',
    ),
];
