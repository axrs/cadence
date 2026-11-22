/// Keyset paging in SQL: the order, the boundary and the page of a `PageRequest`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A column that a keyset sorts on, for items of type [T].
///
/// The [name] is the SQL text of the column, for example `created_at`. The [value] function gives the sort value of
/// an item. The engine writes this value in a cursor as JSON. Thus the value must be a text, a number, a flag or a
/// `DateTime`. The keyset writes a `DateTime` as an ISO 8601 text in UTC.
///
/// The [param] function changes a key of a cursor back into a parameter of the query. Use it if the JSON value is
/// not the value of the column, for example `DateTime.parse` for a timestamp. The default gives the key with no
/// change. Make sure that [param] does not throw. The cursor has a signature, so its keys are the keys that the
/// keyset wrote.
final class PgSortColumn<T> {
  /// Makes the column [name] with the [value] function and the optional [param] function.
  const PgSortColumn(this.name, this.value, {this.param});

  /// The SQL text of the column.
  final String name;

  /// Gives the sort value of an item.
  final Object? Function(T item) value;

  /// Changes a key of a cursor into a parameter of the query, or `null` to use the key with no change.
  final Object? Function(Object? key)? param;
}

/// The SQL parts of one page of keyset paging, for the [request] of a list endpoint.
///
/// Put the parts in the query, and use `?` placeholders with `Sql.indexed(sql, substitution: '?')`:
///
/// ```dart
/// final keyset = PgKeyset.of(request, columns: {
///   ProductSort.createdAt: PgSortColumn('created_at', (p) => p.createdAt, param: (k) => DateTime.parse('$k')),
///   ProductSort.name: PgSortColumn('name', (p) => p.name),
/// }, tieBreaker: PgSortColumn('product_id', (p) => p.id));
/// // 'select … where ${keyset.boundary} order by ${keyset.orderBy} limit ${keyset.fetch}', keyset.params
/// // Then: keyset.page(products)
/// ```
///
/// The tie-breaker goes last in the order, in the direction of the last key of the sort. It must be unique for
/// each row. The columns must not contain `NULL`, because SQL does not compare `NULL` with `<` or `>`.
final class PgKeyset<T, S extends Enum> {
  PgKeyset._(this.request, this._columns, this._descending);

  /// Makes the parts for [request], with the [columns] of the sorts and the [tieBreaker] column.
  ///
  /// The result is:
  ///
  /// - `Fail` with `Unexpected` if [request] uses offset paging, or if a key of the sort has no column.
  /// - `Fail` with `InvalidCursor` at `/query/cursor` if the cursor does not have one key for each column.
  /// - `Pass` with the parts in each other case.
  ///
  /// This function does not throw.
  static Checked<PgKeyset<T, S>> of<T, S extends Enum>(
    PageRequest<S> request, {
    required Map<S, PgSortColumn<T>> columns,
    required PgSortColumn<T> tieBreaker,
  }) {
    if (request.offset != null) {
      return Fail(Issues.single(Unexpected(StateError('PgKeyset does not page with an offset. Use Page.offset.'))));
    }
    final missing = [
      for (final key in request.sort)
        if (!columns.containsKey(key.field)) key.field.name,
    ];
    if (missing.isNotEmpty) {
      return Fail(Issues.single(Unexpected(StateError('PgKeyset has no column for the sort ${missing.join(', ')}.'))));
    }
    final ordered = [for (final key in request.sort) columns[key.field]!, tieBreaker];
    final last = request.sort.lastOrNull?.descending ?? false;
    final descending = [for (final key in request.sort) key.descending, last];
    if (request.cursor case final cursor? when cursor.keys.length != ordered.length) {
      return Fail(Issues.single(const InvalidCursor(), at: const IssuePath([FieldKey('cursor')])));
    }
    return Pass(PgKeyset._(request, ordered, descending));
  }

  /// The request of the page.
  final PageRequest<S> request;

  /// The columns in the order of the sort, with the tie-breaker last.
  final List<PgSortColumn<T>> _columns;

  /// The direction of each column in [_columns], as the request gives it.
  final List<bool> _descending;

  /// Whether the query reads the rows in the reverse order of the sort.
  bool get _backward => request.cursor?.direction == .backward;

  /// The direction of each column in the query. A backward page reverses each direction.
  List<bool> get _query => [for (final descending in _descending) descending != _backward];

  /// The `ORDER BY` text, for example `created_at DESC, product_id DESC`.
  ///
  /// For a backward page, each direction is reversed. [page] puts the items back in the order of the sort.
  String get orderBy => [
    for (final (index, column) in _columns.indexed) '${column.name} ${_query[index] ? 'DESC' : 'ASC'}',
  ].join(', ');

  /// The condition that keeps the rows after the cursor, in the order of the query. With no cursor, it is `TRUE`.
  ///
  /// If each column goes in the same direction, the condition is a row-value comparison, for example
  /// `(created_at, product_id) < (?, ?)`. Else, it is the expanded form, for example
  /// `(price > ? OR (price = ? AND product_id < ?))`.
  String get boundary {
    if (request.cursor == null) return 'TRUE';
    final query = _query;
    String after(int index) => query[index] ? '<' : '>';
    if (query.every((descending) => descending == query.first)) {
      if (_columns.length == 1) return '${_columns.single.name} ${after(0)} ?';
      final names = [for (final column in _columns) column.name].join(', ');
      final marks = List.filled(_columns.length, '?').join(', ');
      return '($names) ${after(0)} ($marks)';
    }
    final terms = [
      for (var i = 0; i < _columns.length; i++)
        [for (var j = 0; j < i; j++) '${_columns[j].name} = ?', '${_columns[i].name} ${after(i)} ?'].join(' AND '),
    ];
    return '(${terms.map((term) => term.contains(' AND ') ? '($term)' : term).join(' OR ')})';
  }

  /// The parameters of [boundary], in the order of its `?` placeholders. With no cursor, the list is empty.
  List<Object?> get params {
    final cursor = request.cursor;
    if (cursor == null) return const [];
    final values = [
      for (final (index, column) in _columns.indexed) (column.param ?? _same)(cursor.keys[index]),
    ];
    final query = _query;
    if (query.every((descending) => descending == query.first)) return values;
    return [
      for (var i = 0; i < values.length; i++) ...values.take(i + 1),
    ];
  }

  /// The number of rows to read: the limit and one more row. The extra row tells if there is a next page.
  int get fetch => request.limit + 1;

  /// Makes the page from the [rows] that the query read, in the order of [orderBy].
  ///
  /// The page has at most `limit` items, in the order of the sort. A backward page reverses the rows. The `next`
  /// and the `prev` keys are the sort values of the last and the first item, if there is a page in that direction.
  Page<T> page(List<T> rows) {
    final more = rows.length > request.limit;
    final found = more ? rows.sublist(0, request.limit) : rows;
    final items = _backward ? found.reversed.toList() : found;
    final cursor = request.cursor;
    final first = items.isEmpty ? null : _keys(items.first);
    final last = items.isEmpty ? null : _keys(items.last);
    return Page(
      items: List.unmodifiable(items),
      request: request,
      next: _backward ? last : (more ? last : null),
      prev: _backward ? (more ? first : null) : (cursor == null ? null : first),
    );
  }

  /// The sort values of [item], with the tie-breaker last. A `DateTime` becomes an ISO 8601 text in UTC.
  List<Object?> _keys(T item) => [
    for (final column in _columns)
      switch (column.value(item)) {
        final DateTime at => at.toUtc().toIso8601String(),
        final value => value,
      },
  ];

  static Object? _same(Object? key) => key;
}

/// The old name of [PgSortColumn].
@Deprecated('Use PgSortColumn. This name goes away in a later version.')
typedef SortColumn<T> = PgSortColumn<T>;

/// The old name of [PgKeyset].
@Deprecated('Use PgKeyset. This name goes away in a later version.')
typedef Keyset<T, S extends Enum> = PgKeyset<T, S>;
