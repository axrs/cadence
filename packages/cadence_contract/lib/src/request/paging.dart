/// The paging, the sort and the filters of a list endpoint.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../rules/number_rules.dart';
import '../rules/object_rule.dart';
import '../rules/rule_support.dart';
import '../rules/text_rule.dart';
import '../rules/value_rules.dart';
import '../schema.dart';

/// An operator of a filter, for example `gte` in `filter[price][gte]=10`.
enum FilterOp {
  /// Equal to the value. `filter[status]=published` is the same as `filter[status][eq]=published`.
  eq('eq'),

  /// Not equal to the value.
  ne('ne'),

  /// Greater than the value.
  gt('gt'),

  /// Greater than or equal to the value.
  gte('gte'),

  /// Less than the value.
  lt('lt'),

  /// Less than or equal to the value.
  lte('lte'),

  /// Equal to one of the values. The query gives the values as a comma-separated list.
  in_('in'),

  /// Starts with the value.
  prefix('prefix'),

  /// The field has a value (`true`) or has no value (`false`).
  exists('exists');

  const FilterOp(this.wire);

  /// The name in the query, for example `in`.
  final String wire;

  /// The operator with the name [wire], or `null`.
  static FilterOp? byWire(String wire) => values.where((op) => op.wire == wire).firstOrNull;
}

/// One key of a sort: a field and a direction. In the query, `-createdAt` is [descending].
final class SortKey<S extends Enum> {
  /// Makes a key for [field].
  const SortKey(this.field, {this.descending = false});

  /// The field of the key.
  final S field;

  /// Whether the sort is from the largest value to the smallest value.
  final bool descending;

  /// The text in the query, for example `-createdAt`.
  String get wire => '${descending ? '-' : ''}${field.name}';

  @override
  bool operator ==(Object other) => other is SortKey<S> && other.field == field && other.descending == descending;

  @override
  int get hashCode => Object.hash(field, descending);

  @override
  String toString() => wire;
}

/// The direction of a cursor: to the next page or to the previous page.
enum PageDirection {
  /// To the next page.
  forward,

  /// To the previous page.
  backward,
}

/// A cursor that the engine verified: the position of a page boundary.
///
/// The engine signs each cursor and binds it to the endpoint, the API version and the query. Thus the [keys] are
/// values that the service wrote. They are not values of the client.
final class Cursor {
  /// Makes a verified cursor.
  const Cursor({required this.direction, required this.keys, required this.text});

  /// The direction from the boundary.
  final PageDirection direction;

  /// The sort values of the boundary row, in the sequence of the sort, with the tie-breaker last.
  final List<Object?> keys;

  /// The text of the cursor in the query.
  final String text;

  @override
  String toString() => 'Cursor(${direction.name}, $keys)';
}

/// Verifies the text of a cursor. The engine makes one verifier for each request.
abstract interface class CursorVerifier {
  /// Verifies [text] for the [query] of the request.
  ///
  /// The [query] is the normal form of the sort and the filters, the same for each sequence of the parameters. If
  /// the cursor is not valid, the result is a `Fail` with `InvalidCursor`, `CursorMismatch` or `CursorExpired`.
  /// This method does not throw.
  Checked<Cursor> verify(String text, {required String query});
}

/// The normal form of the sort and the filters of [query], with the [sort] that the page uses.
///
/// The filter parameters are in the sequence of their names, so the same filters in a different sequence give the
/// same text.
String normalQuery(List<SortKey<Enum>> sort, Map<String, List<String>> query) {
  final filters = [
    for (final entry in query.entries)
      if (isFilterKey(entry.key)) entry,
  ]..sort((a, b) => a.key.compareTo(b.key));
  return [
    'sort=${sort.map((key) => key.wire).join(',')}',
    for (final MapEntry(:key, :value) in filters) '$key=${value.join(',')}',
  ].join('&');
}

/// The page that a request asks for: the [limit], the [sort] and the [cursor] of a previous page.
///
/// With offset paging, the [offset] is the number of items before the page, and [maxOffset] is its maximum.
final class PageRequest<S extends Enum> {
  /// Makes a page request.
  const PageRequest({required this.limit, required this.sort, this.cursor, this.offset, this.maxOffset});

  /// The maximum number of items in the page.
  final int limit;

  /// The keys of the sort, in order. If the query has no `sort`, the keys of `Paging.defaultSort`.
  final List<SortKey<S>> sort;

  /// The verified cursor from a previous page, or `null` for the first page.
  final Cursor? cursor;

  /// The number of items before the page, or `null` for cursor paging. It comes from `offset` or from the cursor.
  final int? offset;

  /// The largest offset, or `null` for cursor paging.
  final int? maxOffset;

  @override
  bool operator ==(Object other) =>
      other is PageRequest<S> &&
      other.limit == limit &&
      other.offset == offset &&
      other.maxOffset == maxOffset &&
      other.cursor?.text == cursor?.text &&
      other.sort.length == sort.length &&
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      [for (var i = 0; i < sort.length; i++) other.sort[i] == sort[i]].every((same) => same);

  @override
  int get hashCode => Object.hash(limit, cursor?.text, offset, Object.hashAll(sort));

  @override
  String toString() =>
      'PageRequest(limit: $limit, sort: ${sort.join(',')}${offset == null ? '' : ', offset: $offset'}'
      '${cursor == null ? '' : ', cursor'})';
}

/// The paging rules of a list endpoint. Give them to `RequestReader.page`.
///
/// ```dart
/// final page = r.page(const Paging.cursor(sorts: ProductSort.values, defaultSort: '-createdAt', tieBreaker: 'id'));
/// ```
final class Paging<S extends Enum> {
  /// Makes the rules for cursor paging.
  ///
  /// The [sorts] are the fields that a client can sort by. The [defaultSort] is the sort if the query has no `sort`,
  /// for example `-createdAt,name`. The [tieBreaker] is a unique field of the item that the engine adds to each
  /// sort. If [total] is `true`, a client can ask for the total. If [prev] is `false`, a page has no previous page.
  const Paging.cursor({
    required this.sorts,
    required this.defaultSort,
    required this.tieBreaker,
    this.limit = 20,
    this.maxLimit = 100,
    this.total = false,
    this.prev = true,
  }) : maxOffset = null;

  /// Makes the rules for offset paging, with `?offset=` and the largest offset [maxOffset].
  ///
  /// Use it only for small tables where a client must go to a page by its number. A large offset is slow, and an
  /// insert moves the items of each page after it. The `next` and `prev` cursors of a page hold the offset.
  const Paging.offset({
    required this.sorts,
    required this.defaultSort,
    required this.tieBreaker,
    required int this.maxOffset,
    this.limit = 20,
    this.maxLimit = 100,
    this.total = false,
  }) : prev = true;

  /// The fields that a client can sort by.
  final List<S> sorts;

  /// The sort if the query has no `sort`, as the text of a query.
  final String defaultSort;

  /// The unique field of the item that the engine adds at the end of each sort.
  final String tieBreaker;

  /// The limit if the query has no `limit`.
  final int limit;

  /// The largest limit that a client can ask for.
  final int maxLimit;

  /// Whether a client can ask for the total number of items.
  final bool total;

  /// Whether a page has a link to the previous page.
  final bool prev;

  /// The largest offset for offset paging, or `null` for cursor paging.
  final int? maxOffset;

  /// The descriptions of the query parameters `limit`, `sort` and `cursor`.
  Map<String, SchemaDescription> describe() => {
    'limit': Integer(min: 1, max: maxLimit).describe().constrained({'default': limit}),
    'sort': SchemaDescription(
      'string',
      constraints: {
        'sorts': [for (final field in sorts) field.name],
        'default': defaultSort,
        'tieBreaker': tieBreaker,
        if (total) 'total': true,
        if (!prev) 'prev': false,
        'maxOffset': ?maxOffset,
      },
    ),
    'cursor': const TextRule().describe(),
    if (maxOffset case final maxOffset?)
      'offset': Integer(min: 0, max: maxOffset).describe().constrained({'default': 0}),
  };
}

/// The conditions of one filter field. `filter[price][gte]=10&filter[price][lte]=50` is one filter with two
/// conditions.
final class Filter<V> {
  /// Makes a filter with the [conditions].
  const Filter(this.conditions);

  /// The conditions, in the sequence of the query.
  final List<Condition<V>> conditions;

  @override
  String toString() => 'Filter(${conditions.join(', ')})';
}

/// One condition of a filter: an operator and its values.
final class Condition<V> {
  /// Makes a condition. The [values] are one value, or the values of `in`. For `exists`, give [exists].
  const Condition(this.op, this.values, {this.exists});

  /// The operator.
  final FilterOp op;

  /// The values. For `in`, each value of the list. For `exists`, no value.
  final List<V> values;

  /// For `exists`, whether the field must have a value. For other operators, `null`.
  final bool? exists;

  /// The one value of the condition. Do not use it for `in` or `exists`.
  V get value => values.single;

  @override
  String toString() => '${op.wire} ${exists ?? values.join(',')}';
}

/// Reads the filter fields of a [FilterSet].
abstract interface class FilterReader {
  /// Reads the filter [name] with [schema], for the operators [ops]. If the query has no filter [name], the field
  /// is `null`.
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops});

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  Checked<T> build<T>(T Function() construct);
}

/// The filters that a list endpoint accepts. Give them to `RequestReader.filters`.
///
/// A filter that the set does not read is an `UnknownField`. An operator that the field does not accept is a
/// `NotOneOf`.
final class FilterSet<T> {
  /// Makes a set with the [name] and the function that reads the filters.
  const FilterSet(this.name, this.read);

  /// The name of the set, for example `ProductFilter`.
  final String name;

  /// Reads the filters with a [FilterReader], and makes the value.
  final Checked<T> Function(FilterReader f) read;

  /// The description of the set: a child for each field, with the constraint `ops`.
  SchemaDescription describe() {
    final describer = _FilterDescriber();
    read(describer);
    return SchemaDescription('filters', children: describer.fields, name: name);
  }
}

/// The name of a query parameter of a filter: `filter[name]` or `filter[name][op]`.
final _filterKey = RegExp(r'^filter\[([^\[\]]+)\](?:\[([^\[\]]+)\])?$');

/// Whether the query parameter [name] belongs to the filters.
bool isFilterKey(String name) => name == 'filter' || name.startsWith('filter[');

/// Reads `limit`, `sort` and `cursor` from [query] with [paging]. Each issue has a path relative to the query.
///
/// The verifier of the policy in [context] verifies the cursor. With no verifier, the cursor is `InvalidCursor`.
Checked<PageRequest<S>> readPage<S extends Enum>(
  Paging<S> paging,
  ParseContext context,
  Map<String, List<String>> query,
) {
  final (limit, limitIssues) = _readLimit(paging, context, query['limit']?.firstOrNull);
  final issues = [...limitIssues];
  final sort = _readSort(paging, query['sort']?.join(','), issues, context: context);
  final (cursor, cursorIssues) = _readCursor(context, query, sort: sort);
  issues.addAll(cursorIssues);
  final maxOffset = paging.maxOffset;
  if (maxOffset == null) return passOrFail(issues, () => PageRequest(limit: limit, sort: sort, cursor: cursor));
  final (offset, offsetIssues) = _readOffset(maxOffset, context, query, cursor: cursor);
  return passOrFail(
    [...issues, ...offsetIssues],
    () => PageRequest(limit: limit, sort: sort, cursor: cursor, offset: offset, maxOffset: maxOffset),
  );
}

/// Reads the limit of the page from the [text] of `?limit=`. If the text is `null`, gives the limit of the [paging].
(int, List<Issue>) _readLimit(Paging<Enum> paging, ParseContext context, String? text) {
  if (text == null) return (paging.limit, const []);
  return switch (const Integer(min: 1).parse(text, context: context)) {
    Pass(:final value) when value > paging.maxLimit => (
      paging.limit,
      [
        Issue(
          TooLarge(Bound(measure: .value, limit: paging.maxLimit)),
          at: const IssuePath([FieldKey('limit')]),
          received: Recorded(text),
        ),
      ],
    ),
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (paging.limit, [...issues.prefixed(const FieldKey('limit'))]),
  };
}

/// Reads the cursor of `?cursor=` in the [query]. The cursor must agree with the [sort] and the other parameters.
(Cursor?, List<Issue>) _readCursor(
  ParseContext context,
  Map<String, List<String>> query, {
  required List<SortKey<Enum>> sort,
}) {
  final text = query['cursor']?.firstOrNull;
  if (text == null) return (null, const []);
  const at = FieldKey('cursor');
  return switch (context.policy.cursors?.verify(text, query: normalQuery(sort, query))) {
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (null, [...issues.prefixed(at)]),
    null => (
      null,
      [
        Issue(const InvalidCursor(), at: const IssuePath([at])),
      ],
    ),
  };
}

/// Reads the offset of offset paging from `offset` or from the [cursor]. Gives the offset and its issues.
///
/// A query with a cursor and `offset` is `Inconsistent`. The cursor of offset paging has one key: the offset. If
/// the result has issues, the offset is 0.
(int, List<Issue>) _readOffset(
  int maxOffset,
  ParseContext context,
  Map<String, List<String>> query, {
  required Cursor? cursor,
}) {
  final text = query['offset']?.firstOrNull;
  if (cursor != null) return _offsetOfCursor(maxOffset, cursor, withOffset: text != null);
  if (text == null) return (0, const []);
  return switch (Integer(min: 0, max: maxOffset).parse(text, context: context)) {
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (0, [...issues.prefixed(const FieldKey('offset'))]),
  };
}

/// Reads the offset from the one key of the [cursor] of offset paging. A query [withOffset] is `Inconsistent`.
(int, List<Issue>) _offsetOfCursor(int maxOffset, Cursor cursor, {required bool withOffset}) {
  final issues = [
    if (withOffset)
      Issue(const Inconsistent(['cursor', 'offset'], 'cursor_with_offset'), at: const IssuePath([FieldKey('offset')])),
  ];
  if (cursor.keys case [final int offset] when offset >= 0 && offset <= maxOffset) return (offset, issues);
  return (
    0,
    [
      ...issues,
      Issue(const InvalidCursor(), at: const IssuePath([FieldKey('cursor')])),
    ],
  );
}

/// Reads the keys of the sort of [paging] from [text], the text of `sort=`. Adds each problem to [issues].
///
/// If [text] is `null`, the function reads the default sort and drops the keys that are not valid. The function
/// stops at the cap of issues of [context].
List<SortKey<S>> _readSort<S extends Enum>(
  Paging<S> paging,
  String? text,
  List<Issue> issues, {
  required ParseContext context,
}) {
  final sink = text == null ? null : issues;
  final byName = {for (final field in paging.sorts.reversed) field.name: field};
  final allowed = List<Object?>.unmodifiable([for (final field in paging.sorts) field.name]);
  final keys = <SortKey<S>>[];
  final firstOf = <S, int>{};
  for (final (index, item) in (text ?? paging.defaultSort).split(',').map((item) => item.trim()).indexed) {
    final at = IssuePath([const FieldKey('sort'), ItemIndex(index)]);
    final descending = item.startsWith('-');
    final field = byName[descending ? item.substring(1) : item];
    if (field == null) {
      sink?.add(Issue(NotOneOf(allowed), at: at, received: Recorded(item)));
    } else if (firstOf[field] case final first?) {
      sink?.add(Issue(DuplicateItem(first), at: at, received: Recorded(item)));
    } else {
      firstOf[field] = index;
      keys.add(SortKey(field, descending: descending));
    }
    if (sink != null && !capIssues(context, sink)) break;
  }
  return List.unmodifiable(keys);
}

/// The wire names of the [ops], in the sequence of `FilterOp.values`.
List<String> _wires(Set<FilterOp> ops) => [
  for (final op in FilterOp.values)
    if (ops.contains(op)) op.wire,
];

/// Reads the filters of [set] from [query]. Each issue has a path relative to the query.
Checked<T> readFilters<T>(FilterSet<T> set, ParseContext context, Map<String, List<String>> query) {
  final issues = <Issue>[];
  final groups = <String, List<(String, String)>>{};
  for (final MapEntry(:key, value: texts) in query.entries) {
    if (!isFilterKey(key)) continue;
    final match = _filterKey.firstMatch(key);
    if (match == null) {
      issues.add(Issue(UnknownField(key), at: IssuePath([FieldKey(key)])));
      continue;
    }
    final op = match.group(2) ?? FilterOp.eq.wire;
    groups.putIfAbsent(match.group(1)!, () => []).addAll([for (final text in texts) (op, text)]);
  }
  final reader = _FilterReader(groups, context, issues);
  final result = set.read(reader);
  return switch (Issues.tryOf(issues)) {
    final found? => Fail(found),
    null => result,
  };
}

final class _FilterReader implements FilterReader {
  _FilterReader(this._groups, this._context, this._issues);

  final Map<String, List<(String, String)>> _groups;
  final ParseContext _context;
  final List<Issue> _issues;
  final Set<String> _known = {};

  @override
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops}) {
    _known.add(name);
    final entries = _groups[name];
    if (entries == null) return _FilterField.passed(null);
    if (isCapped(_issues, _context)) return _FilterField.failed(name);
    final before = _issues.length;
    final conditions = <Condition<V>>[];
    for (final (wire, text) in entries) {
      if (_conditionOf(schema, ops, (name, wire, text)) case final condition?) conditions.add(condition);
      if (!capIssues(_context, _issues)) return _FilterField.failed(name);
    }
    return _issues.length == before
        ? _FilterField.passed(Filter(List.unmodifiable(conditions)))
        : _FilterField.failed(name);
  }

  /// Parses the condition of one [entry]: the name of the field, the operator on the wire and the text.
  ///
  /// If the operator is not in [ops], adds a `NotOneOf` issue and gives `null`.
  Condition<V>? _conditionOf<V>(Schema<V> schema, Set<FilterOp> ops, (String, String, String) entry) {
    final (name, wire, text) = entry;
    final at = IssuePath([const FieldKey('filter'), FieldKey(name), FieldKey(wire)]);
    final op = FilterOp.byWire(wire);
    if (op != null && ops.contains(op)) return _condition(schema, op, text, at: at);
    _issues.add(Issue(NotOneOf(_wires(ops)), at: at, received: Recorded(wire)));
    return null;
  }

  Condition<V>? _condition<V>(Schema<V> schema, FilterOp op, String text, {required IssuePath at}) {
    if (op == .exists) {
      return switch (const Flag().parse(text, context: _context)) {
        Pass(:final value) => Condition(op, const [], exists: value),
        Fail(:final issues) => _failed(issues, at),
      };
    }
    // Trim each item of `in`, as `Many(csv: true)` and the sort do: `a, b` gives `a` and `b`.
    final texts = op == .in_ ? [for (final item in text.split(',')) item.trim()] : [text];
    final values = <V>[];
    for (final (index, item) in texts.indexed) {
      switch (schema.parse(item, context: _context)) {
        case Pass(:final value):
          values.add(value);
        case Fail(:final issues):
          _failed<V>(issues, op == .in_ ? at.append(ItemIndex(index)) : at);
      }
      if (!capIssues(_context, _issues)) return null;
    }
    return values.length == texts.length ? Condition(op, List.unmodifiable(values)) : null;
  }

  // A case of a switch expression gives the value of this method.
  // ignore: function-always-returns-null
  Condition<V>? _failed<V>(Issues issues, IssuePath at) {
    _issues.addAll([
      for (final issue in issues) at.segments.reversed.fold(issue, (issue, segment) => issue.prefixed(segment)),
    ]);
    return null;
  }

  @override
  Checked<T> build<T>(T Function() construct) {
    for (final name in _groups.keys.where((name) => !_known.contains(name))) {
      final near = nearestKey(_known, name);
      _issues.add(
        Issue(
          UnknownField(name),
          at: IssuePath([const FieldKey('filter'), FieldKey(name)]),
          hint: near == null ? null : DidYouMean(near),
        ),
      );
    }
    capIssues(_context, _issues);
    return switch (Issues.tryOf(_issues)) {
      final found? => Fail(found),
      null => Pass(construct()),
    };
  }
}

/// A reader that records the filter fields for [FilterSet.describe]. It parses nothing.
final class _FilterDescriber implements FilterReader {
  final Map<String, SchemaDescription> fields = {};

  @override
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops}) {
    fields[name] = schema.describe().constrained({'ops': _wires(ops)});
    return _FilterField.failed(name);
  }

  @override
  Checked<T> build<T>(T Function() construct) => Fail(Issues.single(const Internal()));
}

final class _FilterField<T> implements Field<T> {
  _FilterField.passed(T value) : _value = value, _passed = true, _name = null;

  _FilterField.failed(String name) : _value = null, _passed = false, _name = name;

  final T? _value;
  final bool _passed;
  final String? _name;

  @override
  T get value {
    if (!_passed) throw StateError('The filter "${_name ?? ''}" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
