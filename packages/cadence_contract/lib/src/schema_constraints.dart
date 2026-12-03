/// The typed view of the constraints of a schema description.
library;

/// The rules of a schema description as Data, with a typed getter for each rule.
///
/// The type is a view of the map, so each read of the map also works. A getter gives `null`, `false` or an empty
/// list if the rule is not there. It gives the same value if the rule has a different type.
extension type const SchemaConstraints(Map<String, Object?> _rules) implements Map<String, Object?> {
  /// The smallest length of a text, or `null`.
  int? get minLength => _int('minLength');

  /// The largest length of a text, or `null`.
  int? get maxLength => _int('maxLength');

  /// The smallest number of items of a list, or `null`.
  int? get minItems => _int('minItems');

  /// The largest number of items of a list, or `null`.
  int? get maxItems => _int('maxItems');

  /// The largest number of keys of a map, or `null`.
  int? get maxKeys => _int('maxKeys');

  /// The largest number of digits after the decimal point of a decimal, or `null`.
  int? get maxScale => _int('maxScale');

  /// The number that an integer must be a multiple of, or `null`.
  int? get multipleOf => _int('multipleOf');

  /// The largest depth of a recursive reference, or `null`.
  int? get maxDepth => _int('maxDepth');

  /// The smallest value of an integer or a double, or `null`.
  num? get minimum => _num('minimum');

  /// The largest value of an integer or a double, or `null`.
  num? get maximum => _num('maximum');

  /// The smallest value of a decimal, as text, or `null`.
  String? get decimalMinimum => _text('minimum');

  /// The largest value of a decimal, as text, or `null`.
  String? get decimalMaximum => _text('maximum');

  /// The regular expression that a text must match, or `null`.
  String? get pattern => _text('pattern');

  /// The format of a text, for example `email` or `uuid`, or `null`.
  String? get format => _text('format');

  /// The name of the field that tells the variant of a union, or `null`.
  String? get discriminator => _text('discriminator');

  /// The name of the field that makes the items of a list unique, or `null`.
  String? get uniqueBy => _text('uniqueBy');

  /// The name of the shape of a recursive reference, or `null`.
  String? get refName => _text('name');

  /// The date when a field became deprecated, as ISO 8601 text, or `null`.
  String? get deprecatedSince => _text('deprecatedSince');

  /// The date when a deprecated field goes away, as ISO 8601 text, or `null`.
  String? get sunset => _text('sunset');

  /// The name of the `BodyRule` of a request, for example `required`, or `null`.
  String? get body => _text('body');

  /// Whether the value can be `null`.
  bool get nullable => _flag('nullable');

  /// Whether the items of a list must be unique.
  bool get unique => _flag('unique');

  /// Whether the value is a secret that the logs must not show.
  bool get sensitive => _flag('sensitive');

  /// Whether the value is personal data.
  bool get personal => _flag('personal');

  /// Whether the field is deprecated.
  bool get deprecated => _flag('deprecated');

  /// Whether a query parameter is a list of values with commas between them.
  bool get csv => _flag('csv');

  /// Whether a text has only lower case letters.
  bool get lowerCase => _flag('lowerCase');

  /// Whether a union tries each variant in sequence.
  bool get tryEach => _flag('tryEach');

  /// Whether a union keeps the issues of each variant that failed.
  bool get keepsFailures => _flag('keepsFailures');

  /// Whether an object accepts the fields that it does not know.
  bool get acceptsUnknown => _flag('acceptsUnknown');

  /// Whether an object refuses the fields that it does not know, or `null` if the rule is not there.
  bool? get strict => switch (this['strict']) {
    final bool value => value,
    _ => null,
  };

  /// Whether the description has a default value. A default value can be `null`.
  bool get hasDefault => containsKey('default');

  /// The default value, as Data, or `null`.
  Object? get defaultValue => this['default'];

  /// The values of an enum, or `null` if the value is not an enum.
  List<Object?>? get choices => switch (this['enum']) {
    final List<Object?> values => values,
    _ => null,
  };

  /// The names of the fields that an object must have.
  List<String> get required => _texts(this['required']);

  /// The schemes that a URI can have, for example `https`.
  List<String> get schemes => _texts(this['schemes']);

  /// The groups of fields that must be present together.
  List<List<String>> get together => switch (this['together']) {
    final List<Object?> groups => [for (final group in groups) _texts(group)],
    _ => const [],
  };

  int? _int(String key) => switch (this[key]) {
    final int value => value,
    _ => null,
  };

  num? _num(String key) => switch (this[key]) {
    final num value => value,
    _ => null,
  };

  String? _text(String key) => switch (this[key]) {
    final String value => value,
    _ => null,
  };

  bool _flag(String key) => this[key] == true;

  static List<String> _texts(Object? value) => switch (value) {
    final List<Object?> list => [...list.whereType<String>()],
    _ => const [],
  };
}
