/// The configuration of an app, read with a contract.
library;

import '../checked.dart';
import '../issue_path.dart';
import '../rules/object_rule.dart';
import '../rules/sensitive_field.dart';
import '../schema.dart';

/// The contract of the configuration of an app: the variables that it reads, and their rules.
///
/// The contract reads a map of texts, for example the environment of the process. A text becomes the type of its
/// rule, as for a value of the query. For example, `"8080"` for an `Integer` gives `8080`. `"true"` for a `Flag`
/// gives `true`. A `Many` rule with `csv: true` reads a list with a comma between the items.
///
/// The [parse] method gives every issue at once. Each issue has the source `internal` and is at `/config/<NAME>`,
/// for example `/config/PORT`.
/// The map can have more variables than the contract reads. The contract does not examine them.
///
/// ```dart
/// static const contract = ConfigContract<ShopConfig>(name: 'ShopConfig', read: _read);
///
/// static Checked<ShopConfig> _read(ObjectReader r) {
///   final port = r.withDefault('PORT', const Integer(min: 1, max: 65535), 8080);
///   final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 1)));
///   return r.build(() => ShopConfig(port: port.value, password: password.value));
/// }
/// ```
final class ConfigContract<T> {
  /// Makes the contract with the [name] and the function [read] that reads the variables.
  const ConfigContract({required this.name, required this.read});

  /// The name of the configuration, for example `ShopConfig`.
  final String name;

  /// Reads the variables. Use `required`, `optional` and `withDefault` of the [ObjectReader].
  final Checked<T> Function(ObjectReader r) read;

  /// The first segment of the path of each issue.
  static const segment = FieldKey('config');

  /// Reads the configuration from the [values].
  ///
  /// If a variable is missing or bad, gives a `Fail` with an issue for each problem, at `/config/<NAME>`. An issue
  /// of a [SecretField] does not keep the received value. This method does not throw.
  Checked<T> parse(Map<String, String> values) => switch (_rule.parse(
    values,
    context: const ParseContext(coercion: .fromText),
  )) {
    final Pass<T> pass => pass,
    // The configuration is not a part of the request. The source `internal` keeps the pointer at `/config/<NAME>`.
    Fail(:final issues) => Fail(issues.prefixed(segment).under(.internal)),
  };

  /// Gives the description of the variables, with the [name].
  SchemaDescription describe() => _rule.describe().named(name);

  // The map is the whole environment, so a variable that the contract does not read is not an issue.
  ObjectRule<T> get _rule => ObjectRule(read, strict: false);
}

/// A value that must not be in a log, a trace or a problem, for example a password or a token.
///
/// The `toString` method gives `***`. Thus a string interpolation of the configuration does not show the value. Read
/// [value] only where you must use the value, for example to open a connection.
final class Secret<T> {
  /// Makes the secret that holds [value].
  const Secret(this.value);

  /// The value. Do not write it to a log.
  final T value;

  @override
  bool operator ==(Object other) => other is Secret<T> && other.value == value;

  @override
  int get hashCode => value.hashCode;

  /// Gives `***`, and not the value.
  @override
  String toString() => '***';
}

/// A rule that parses with [schema], and gives the value in a [Secret].
///
/// An issue of the field does not keep the received value, as with [SensitiveField]. The description has the
/// constraint `sensitive: true`.
///
/// ```dart
/// final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 1)));
/// ```
final class SecretField<T> extends Schema<Secret<T>> {
  /// Makes a secret rule from [schema].
  const SecretField(this.schema);

  /// The rule that parses the value.
  final Schema<T> schema;

  @override
  Checked<Secret<T>> check(Object? data, ParseContext context) =>
      SensitiveField(schema).parse(data, context: context).map(Secret.new);

  @override
  SchemaDescription describe() => SensitiveField(schema).describe();
}
