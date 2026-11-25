/// The rule for a list.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../schema.dart';
import '../seeded_hash.dart';
import 'rule_support.dart';

/// A rule for a list, whose items each obey [item].
///
/// The rule parses each item, also after an item with an issue. It stops after the `maxIssues` of the policy. Each issue of an item has the index of the item at
/// the start of its path, for example `/3/quantity`.
///
/// ```dart
/// static const tags = Many(TextRule(maxLength: 20), maxItems: 10, unique: true, csv: true);
/// ```
final class Many<T> extends Schema<List<T>> {
  /// Makes a rule for a list of items that obey [item].
  ///
  /// * [minItems] and [maxItems] are the limits of the number of items. If the list has more items than the
  ///   `maxItemsPerList` of the policy, the rule gives `TooLarge` and does not parse the items.
  /// * If [unique] is `true`, two items must not have the same parsed value.
  /// * If [uniqueBy] has a value, two items must not have the same value in the field [uniqueBy]. Items with no value
  ///   or with `null` in the field are not duplicates.
  /// * Under `Coercion.fromText`, one text is a list with one item. A query parameter that occurs one time is one
  ///   text. An empty text is an empty list, for example an empty element of an XML body.
  /// * If [csv] is `true`, a text from the path, the query, a header or a cookie is a list with a comma between the
  ///   items. If the parameter occurs more than one time, the rule splits each text.
  const Many(
    this.item, {
    this.minItems,
    this.maxItems,
    this.unique = false,
    this.uniqueBy,
    this.csv = false,
    this.description,
  });

  /// The rule of each item.
  final Schema<T> item;

  /// The minimum number of items, or `null` for no minimum.
  final int? minItems;

  /// The maximum number of items, or `null` for no maximum.
  final int? maxItems;

  /// Whether two items must not have the same parsed value. The rule compares the values as Data.
  final bool unique;

  /// The name of the field that two items must not have the same value in, or `null`.
  ///
  /// The rule compares the received values of the field. An item that is not an object, or that does not have the
  /// field, is not compared.
  final String? uniqueBy;

  /// Whether a text under `Coercion.fromText` is a list with a comma between the items.
  ///
  /// The rule trims each item, so `a, b` gives `a` and `b`. An empty text is an empty list. Under the other coercions, a text is a `TypeMismatch`. Without [csv], a text
  /// under `Coercion.fromText` is a list with one item, and an empty text is an empty list.
  final bool csv;

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<List<T>> check(Object? data, ParseContext context) {
    final List<Object?> elements;
    switch (data) {
      case final List<Object?> list when csv && context.coercion == .fromText:
        elements = [
          for (final item in list) ...(item is String ? _split(item) : [item]),
        ];
      case final List<Object?> list:
        elements = list;
      case final String text when context.coercion == .fromText:
        elements = csv || text.isEmpty ? _split(text) : [text];
      default:
        return mismatch(.array, data);
    }

    final backstop = context.policy.maxItemsPerList;
    if (elements.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: backstop))));
    }

    final issues = <Issue>[];
    if (minItems case final min? when elements.length < min) {
      issues.add(Issue(TooSmall(Bound(measure: .items, limit: min))));
    }
    if (maxItems case final max? when elements.length > max) {
      issues.add(Issue(TooLarge(Bound(measure: .items, limit: max))));
    }

    final values = <T>[];
    final firstOfValue = _indexMap();
    // Each check needs its own map.
    // ignore: avoid-duplicate-initializers
    final firstOfField = _indexMap();
    for (final (index, element) in elements.indexed) {
      final at = ItemIndex(index);
      switch (item.parse(element, context: context)) {
        case Pass(:final value):
          values.add(value);
          if (unique) _checkDuplicate(issues, firstOfValue, value, index, IssuePath([at]), element);
        case Fail(issues: final itemIssues):
          issues.addAll(itemIssues.prefixed(at));
      }
      // A `null` value is not a value, as in SQL, so two items with `null` are not duplicates.
      if (uniqueBy case final field? when element is Map<String, Object?> && element[field] != null) {
        _checkDuplicate(
          issues,
          firstOfField,
          element[field],
          index,
          IssuePath([at, FieldKey(field)]),
          element[field],
          by: field,
        );
      }
      if (!capIssues(issues, context)) break;
    }
    return passOrFail(issues, () => List.unmodifiable(values));
  }

  /// Adds a `DuplicateItem` to [issues] if [key] is in [first]. Otherwise, puts [key] in [first] with [index].
  ///
  /// If the rule compares one field, [by] is the name of the field.
  void _checkDuplicate(
    List<Issue> issues,
    Map<Object?, int> first,
    Object? key,
    int index,
    IssuePath at,
    Object? received, {
    String? by,
  }) {
    if (first[key] case final original?) {
      issues.add(
        Issue(
          DuplicateItem(original, by: by),
          at: at,
          received: Recorded(received),
        ),
      );
    } else {
      first[key] = index;
    }
  }

  // A list header of HTTP puts a space after each comma (RFC 9110 `#element`). Thus trim each item, as the sort does.
  static List<Object?> _split(String text) =>
      text.isEmpty ? const [] : [for (final item in text.split(',')) item.trim()];

  // A client controls the items, so the index uses a hash with a seed.
  static Map<Object?, int> _indexMap() => SeededHash.dataMap<int>();

  @override
  SchemaDescription describe() => .new(
    'list',
    constraints: withoutNulls({
      'minItems': minItems,
      'maxItems': maxItems,
      'unique': unique,
      'uniqueBy': uniqueBy,
      'csv': csv,
    }),
    children: {'item': item.describe()},
    description: description,
  );
}
