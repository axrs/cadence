/// The marker for a personal value.
library;

import '../checked.dart';
import '../schema.dart';

/// A rule that parses with [schema], and marks the field as personal data.
///
/// Use it for a value that identifies a person, for example a user id, an email address or a name. The value
/// parses as with [schema]. An analytics sink does not get the value: the analytics route drops it, or changes it
/// into a pseudonym.
///
/// ```dart
/// static const actor = PersonalField(TextRule(minLength: 1));
/// ```
final class PersonalField<T> extends Schema<T> {
  /// Makes a personal rule from [schema].
  const PersonalField(this.schema);

  /// The rule that parses the value.
  final Schema<T> schema;

  @override
  Checked<T> check(Object? data, ParseContext context) => schema.parse(data, context: context);

  /// Returns the description of [schema] with the constraint `personal: true`.
  @override
  SchemaDescription describe() {
    final inner = schema.describe();
    return SchemaDescription(
      inner.type,
      constraints: {...inner.constraints, 'personal': true},
      children: inner.children,
      description: inner.description,
      examples: inner.examples,
      name: inner.name,
    );
  }
}
