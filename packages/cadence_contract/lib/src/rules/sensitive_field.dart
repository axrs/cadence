/// The marker for a sensitive value.
library;

import '../checked.dart';
import '../schema.dart';

/// A rule that parses with [schema], and does not keep the received value in an issue.
///
/// Use it for a value that must not be in a problem, a log or a trace. Examples are a password, a card token and a
/// phone number. An issue of the field keeps `Redacted`, with the length of the text if the value is a text. The
/// issue still has its code, its params and its pointer.
///
/// ```dart
/// static const cardToken = SensitiveField(TextRule(minLength: 16, maxLength: 64));
/// ```
final class SensitiveField<T> extends Schema<T> {
  /// Makes a sensitive rule from [schema].
  const SensitiveField(this.schema);

  /// The rule that parses the value.
  final Schema<T> schema;

  @override
  Checked<T> check(ParseContext context, Object? data) =>
      schema.parse(data, context: context).mapIssues((issues) => issues.redacted());

  /// Returns the description of [schema] with the constraint `sensitive: true`.
  ///
  /// The description has no examples, because an example of a sensitive value can be a real value.
  @override
  SchemaDescription describe() {
    final inner = schema.describe();
    return SchemaDescription(
      inner.type,
      constraints: {...inner.constraints, 'sensitive': true},
      children: inner.children,
      description: inner.description,
      name: inner.name,
    );
  }
}
