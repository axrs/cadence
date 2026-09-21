/// The marker for a deprecated field.
library;

import '../checked.dart';
import '../schema.dart';

/// A rule that parses with [schema], and marks the field as deprecated.
///
/// The parse does not change. A deprecated field still accepts its values, and gives the same issues. The
/// description of the rule has the constraint `deprecated: true`, and the [since] and [sunset] dates if you give
/// them. The exports and the contract snapshots read this description.
///
/// The dates are ISO 8601 texts, so the rule can be `const`:
///
/// ```dart
/// static const name = DeprecatedField(TextRule(maxLength: 200), since: '2026-12', sunset: '2027-06-01');
/// ```
final class DeprecatedField<T> extends Schema<T> {
  /// Makes a deprecated rule from [schema].
  const DeprecatedField(this.schema, {this.since, this.sunset});

  /// The rule that parses the value.
  final Schema<T> schema;

  /// The date when the field became deprecated, as an ISO 8601 text, for example `2026-12`. It can be `null`.
  final String? since;

  /// The date when a later version removes the field, as an ISO 8601 text, for example `2027-06-01`. It can be
  /// `null`.
  final String? sunset;

  @override
  Checked<T> check(Object? data, ParseContext context) => schema.parse(data, context: context);

  /// Returns the description of [schema] with the constraint `deprecated: true`, and the [since] and [sunset]
  /// dates that are not `null`.
  @override
  SchemaDescription describe() =>
      schema.describe().constrained({'deprecated': true, 'deprecatedSince': ?since, 'sunset': ?sunset});
}
