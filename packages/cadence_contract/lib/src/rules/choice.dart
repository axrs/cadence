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
    final lookup = _lookup;
    if (data is E && context.coercion == .store && lookup.values.contains(data)) return Pass(data);
    if (data is! String) return mismatch(.string, data);
    if (lookup.byName[data] case final value?) return Pass(value);
    return Fail(Issues.of(Issue(NotOneOf(lookup.names), received: Recorded(data))));
  }

  /// The lookup of this rule. The rule makes it at the first parse, and then keeps it.
  _Lookup<E> get _lookup => (_lookups[this] ??= _Lookup<E>.of(this)) as _Lookup<E>;

  /// Returns a `string` description with the constraint `enum`, which lists the wire names.
  @override
  SchemaDescription describe() => .new('string', constraints: {'enum': names}, description: description);
}

/// The lookup of each `Choice`. A `Choice` is `const`, so it cannot keep its lookup in a field.
final _lookups = Expando<Object>('choice lookups');

/// The values of a `Choice` in a map and a set, so that a parse does not search a list.
final class _Lookup<E extends Enum> {
  _Lookup.of(Choice<E> choice)
    : byName = _byName(choice),
      names = List.unmodifiable(choice.names),
      values = choice.values.toSet();

  /// The first value for each wire name.
  final Map<String, E> byName;

  /// The wire names of the values, in the same sequence. The list cannot change, so each issue can share it.
  final List<String> names;

  /// The values that the rule accepts.
  final Set<E> values;

  /// Puts the values in the map in the reverse sequence. Thus the first value with a wire name stays in the map.
  static Map<String, E> _byName<E extends Enum>(Choice<E> choice) => {
    for (final value in choice.values.reversed) choice.nameOf(value): value,
  };
}
