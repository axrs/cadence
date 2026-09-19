/// The rule for a Dart `enum`.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// A rule for one value of the `enum` [E]. The Data is the wire name of the value, as a text.
///
/// The wire name is the `name` of the value. If [wire] is not `null`, the wire name is the result of [wire]. The
/// rule compares the text exactly, so `Images` is not `images`.
///
/// ```dart
/// static const include = Choice(ProductInclude.values);
/// ```
///
/// A text that is not a wire name is a `NotOneOf` issue with the allowed names. A value that is not a text is a
/// `TypeMismatch`. Under `Coercion.store`, the rule also accepts a value of [E].
final class Choice<E extends Enum> extends Schema<E> {
  /// Makes a rule for the [values], for example `ProductInclude.values`.
  ///
  /// Give [wire] only if the wire names are not the names of the values. Use a static function, so the rule
  /// stays `const`.
  const Choice(this.values, {this.wire, this.description});

  /// The values that the rule accepts, in the sequence of the issues and the description.
  final List<E> values;

  /// Gives the wire name of a value, or `null` to use its `name`.
  final String Function(E value)? wire;

  /// A description for people, or `null`.
  final String? description;

  /// Returns the wire name of [value].
  String nameOf(E value) => wire == null ? value.name : wire!(value);

  /// The wire names of the [values], in the same sequence.
  List<String> get names => [for (final value in values) nameOf(value)];

  @override
  Checked<E> check(Object? data, ParseContext context) {
    if (data is E && context.coercion == Coercion.store && values.contains(data)) return Pass(data);
    if (data is! String) return mismatch(DataType.string, data);
    for (final value in values) {
      if (nameOf(value) == data) return Pass(value);
    }
    return Fail(Issues.of(Issue(NotOneOf(names), received: Recorded(data))));
  }

  /// Returns a `string` description with the constraint `enum`, which lists the wire names.
  @override
  SchemaDescription describe() => SchemaDescription('string', constraints: {'enum': names}, description: description);
}
