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
  Checked<List<T>> check(ParseContext context, Object? data) {
    final elements = _elementsOf(context, data);
    if (elements == null) return mismatch(.array, data);
    final backstop = context.policy.maxItemsPerList;
    if (elements.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: backstop))));
    }
    final (values, issues) = _checkItems(context, _sizeIssues(elements.length), elements);
    return passOrFail(issues, () => List.unmodifiable(values));
  }

  /// Gives the items of the [data], or `null` if the [data] is not a list.
  ///
  /// Under `Coercion.fromText`, a text is a list. With [csv], each text item is a list with a comma between the items.
  List<Object?>? _elementsOf(ParseContext context, Object? data) => switch (data) {
    final List<Object?> list when csv && context.coercion == .fromText => [
      for (final item in list) ...(item is String ? _split(item) : [item]),
    ],
    final List<Object?> list => list,
    final String text when context.coercion == .fromText => csv || text.isEmpty ? _split(text) : [text],
    _ => null,
  };

  /// Gives the issues of [minItems] and [maxItems] for a list with the [length].
  List<Issue> _sizeIssues(int length) => [
    if (minItems case final min? when length < min) Issue(TooSmall(Bound(measure: .items, limit: min))),
    if (maxItems case final max? when length > max) Issue(TooLarge(Bound(measure: .items, limit: max))),
  ];

  /// Parses each item of the [elements], and gives the values and the [issues] with the issues of the items.
  ///
  /// If the issues are more than the limit of the [context], the step stops.
  (List<T>, List<Issue>) _checkItems(ParseContext context, List<Issue> issues, List<Object?> elements) {
    final values = <T>[];
    final all = [...issues];
    final firstOfValue = _indexMap();
    // Each check needs its own map.
    // ignore: avoid-duplicate-initializers
    final firstOfField = _indexMap();
    for (final entry in elements.indexed) {
      final parsed = item.parse(entry.$2, context: context);
      if (parsed case Pass(:final value)) values.add(value);
      all.addAll([..._itemIssues(firstOfValue, entry, parsed), ..._fieldIssues(firstOfField, entry)]);
      if (!capIssues(context, all)) break;
    }
    return (values, all);
  }

  /// Gives the issues of the item at the index of the [entry]: the issues of its rule, or a `DuplicateItem`.
  ///
  /// The [first] map gives the index of the first item with each value. The step adds the item to it.
  List<Issue> _itemIssues(Map<Object?, int> first, (int, Object?) entry, Checked<T> parsed) {
    final (index, element) = entry;
    return switch (parsed) {
      Pass(:final value) => [
        ?_duplicate(
          unique ? first.putIfAbsent(value, () => index) : index,
          index,
          at: IssuePath([ItemIndex(index)]),
          received: keptValue(item.describe(), element),
        ),
      ],
      Fail(:final issues) => [...issues.prefixed(ItemIndex(index))],
    };
  }

  /// Gives a `DuplicateItem` if the field [uniqueBy] of the item of the [entry] has the value of an earlier item.
  ///
  /// The [first] map gives the index of the first item with each value of the field. The step adds the item to it.
  List<Issue> _fieldIssues(Map<Object?, int> first, (int, Object?) entry) {
    final (index, element) = entry;
    // A `null` value is not a value, as in SQL, so two items with `null` are not duplicates.
    if (uniqueBy case final field? when element is Map<String, Object?> && element[field] != null) {
      final original = first.putIfAbsent(element[field], () => index);
      final at = IssuePath([ItemIndex(index), FieldKey(field)]);
      final kept = keptValue(item.describe().children[field] ?? const SchemaDescription('object'), element[field]);
      return [?_duplicate(original, index, at: at, received: kept, by: field)];
    }
    return const [];
  }

  /// Gives a `DuplicateItem` if the item at [index] is not the [original] item with its key, else `null`.
  ///
  /// If the rule compares one field, [by] is the name of the field.
  static Issue? _duplicate(int original, int index, {required IssuePath at, required Received received, String? by}) =>
      original == index
      ? null
      : Issue(
          DuplicateItem(original, by: by),
          at: at,
          received: received,
        );

  // A list header of HTTP puts a space after each comma (RFC 9110 `#element`). Thus trim each item, as the sort does.
  static List<Object?> _split(String text) =>
      text.isEmpty ? const [] : [for (final item in text.split(',')) item.trim()];

  // A client controls the items, so the index uses a hash with a seed.
  static Map<Object?, int> _indexMap() => SeededHash.dataMap();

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
