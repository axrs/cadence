/// The description of a field for people.
library;

import '../checked.dart';
import '../schema.dart';

/// A rule that parses with [schema], and gives the field a [description] for people.
///
/// The parse does not change. The OpenAPI document, the JSON Schema and the contract snapshots read the
/// description. The generator of `cadence_contract_gen` gives each field the text of its dartdoc comment with this
/// rule. A hand-written contract uses it to give the same snapshot:
///
/// ```dart
/// static const title = Described(TextRule(maxLength: 200), 'The title of the task.');
/// ```
final class Described<T> extends Schema<T> {
  /// Makes the rule from [schema], with the [description] and the [examples].
  const Described(this.schema, this.description, {this.examples = const []});

  /// The rule that parses the value.
  final Schema<T> schema;

  /// The description for people.
  final String description;

  /// Examples of correct values, as Data. If the list is empty, the examples of [schema] stay.
  final List<Object?> examples;

  @override
  Checked<T> check(ParseContext context, Object? data) => schema.parse(data, context: context);

  /// Returns the description of [schema] with the [description], and the [examples] if they are not empty.
  @override
  SchemaDescription describe() {
    final inner = schema.describe();
    return SchemaDescription(
      inner.type,
      constraints: inner.constraints,
      children: inner.children,
      description: description,
      examples: examples.isEmpty ? inner.examples : examples,
      name: inner.name,
    );
  }
}
