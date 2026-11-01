/// Keyset paging in the SQL of SQLite: the order, the boundary and the page of a `PageRequest`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The SQL parts of one page of keyset paging, for the [request] of a list endpoint.
///
/// Put the parts in the query. The parts use `?` placeholders, the same as `SqliteTx.execute`:
///
/// ```dart
/// final keyset = SqliteKeyset.of(request, columns: {
///   ProductSort.createdAt: SqliteSortColumn(
///     'created_at',
///     (p) => p.createdAt,
///     param: (k) => DateTime.parse('$k').microsecondsSinceEpoch,
///   ),
///   ProductSort.name: SqliteSortColumn('name', (p) => p.name),
/// }, tieBreaker: SqliteSortColumn('product_id', (p) => p.id));
/// // 'SELECT … WHERE ${keyset.boundary} ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}', keyset.params
/// // Then: keyset.page(products)
/// ```
///
/// The tie-breaker goes last in the order, in the direction of the last key of the sort. It must be unique for
/// each row. The columns must not contain `NULL`, because SQL does not compare `NULL` with `<` or `>`.
final class SqliteKeyset<T, S extends Enum> {
  const SqliteKeyset._(this.request, this._columns);

  /// Makes the parts for [request], with the [columns] of the sorts and the [tieBreaker] column.
  ///
  /// The result is:
  ///
  /// - `Fail` with `Unexpected` if [request] uses offset paging, or if a key of the sort has no column.
  /// - `Fail` with `InvalidCursor` at `/query/cursor` if the cursor does not have one key for each column.
  /// - `Pass` with the parts in each other case.
  ///
  /// This function does not throw.
  static Checked<SqliteKeyset<T, S>> of<T, S extends Enum>(
    PageRequest<S> request, {
    required Map<S, SqliteSortColumn<T>> columns,
    required SqliteSortColumn<T> tieBreaker,
  }) {
    if (request.offset != null) {
      return Fail(Issues.single(Unexpected(StateError('SqliteKeyset does not page with an offset. Use Page.offset.'))));
    }
    final ordered = <(SqliteSortColumn<T>, bool)>[];
    final missing = <String>[];
    for (final key in request.sort) {
      switch (columns[key.field]) {
        case final column?:
          ordered.add((column, key.descending));
        case null:
          missing.add(key.field.name);
      }
    }
    if (missing.isNotEmpty) {
      final text = 'SqliteKeyset has no column for the sort ${missing.join(', ')}.';
      return Fail(Issues.single(Unexpected(StateError(text))));
    }
    ordered.add((tieBreaker, request.sort.lastOrNull?.descending ?? false));
    if (request.cursor case final cursor? when cursor.keys.length != ordered.length) {
      return Fail(Issues.single(const InvalidCursor(), at: const IssuePath([FieldKey('cursor')])));
    }
    return Pass(SqliteKeyset._(request, List.unmodifiable(ordered)));
  }

  /// The request of the page.
  final PageRequest<S> request;

  /// The columns in the order of the sort, with the tie-breaker last, and the direction that the request gives.
  final List<(SqliteSortColumn<T>, bool)> _columns;

  /// Whether the query reads the rows in the reverse order of the sort.
  bool get _backward => request.cursor?.direction == .backward;

  /// The columns with their direction in the query. A backward page reverses each direction.
  List<(SqliteSortColumn<T>, bool)> get _query => [
    for (final (column, descending) in _columns) (column, descending != _backward),
  ];

  /// Whether each column of the query goes in the same direction.
  bool get _oneDirection => {for (final (_, descending) in _columns) descending}.length == 1;

  /// The `ORDER BY` text, for example `created_at DESC, product_id DESC`.
  ///
  /// For a backward page, each direction is reversed. [page] puts the items back in the order of the sort.
  String get orderBy => [
    for (final (column, descending) in _query) '${column.name} ${descending ? 'DESC' : 'ASC'}',
  ].join(', ');

  /// The condition that keeps the rows after the cursor, in the order of the query. With no cursor, it is `TRUE`.
  ///
  /// If each column goes in the same direction, the condition is a row-value comparison, for example
  /// `(created_at, product_id) < (?, ?)`. Else, it is the expanded form, for example
  /// `(price > ? OR (price = ? AND product_id < ?))`.
  String get boundary {
    if (request.cursor == null) return 'TRUE';
    final query = _query;
    if (_oneDirection) {
      final after = _after(query.firstOrNull?.$2 ?? false);
      if (query case [(final column, _)]) return '${column.name} $after ?';
      final names = [for (final (column, _) in query) column.name].join(', ');
      final marks = List.filled(query.length, '?').join(', ');
      return '($names) $after ($marks)';
    }
    final terms = [
      for (final (index, (column, descending)) in query.indexed)
        [
          for (final (earlier, _) in query.take(index)) '${earlier.name} = ?',
          '${column.name} ${_after(descending)} ?',
        ].join(' AND '),
    ];
    return '(${terms.map((term) => term.contains(' AND ') ? '($term)' : term).join(' OR ')})';
  }

  /// The parameters of [boundary], in the order of its `?` placeholders. With no cursor, the list is empty.
  List<Object?> get params {
    final cursor = request.cursor;
    if (cursor == null) return const [];
    final values = [
      for (final (index, (column, _)) in _columns.indexed) column.paramOf(cursor.keys.elementAtOrNull(index)),
    ];
    if (_oneDirection) return values;
    return [
      for (var count = 1; count <= values.length; count++) ...values.take(count),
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
    final found = more ? rows.take(request.limit).toList() : rows;
    final items = _backward ? found.reversed.toList() : found;
    final cursor = request.cursor;
    final first = switch (items) {
      [final one, ...] => _keys(one),
      _ => null,
    };
    final last = switch (items) {
      [..., final one] => _keys(one),
      _ => null,
    };
    return Page(
      items: List.unmodifiable(items),
      request: request,
      next: _backward ? last : (more ? last : null),
      prev: _backward ? (more ? first : null) : (cursor == null ? null : first),
    );
  }

  /// The sort values of [item], with the tie-breaker last. A `DateTime` becomes an ISO 8601 text in UTC.
  List<Object?> _keys(T item) => [
    for (final (column, _) in _columns)
      switch (column.valueOf(item)) {
        final DateTime at => at.toUtc().toIso8601String(),
        final value => value,
      },
  ];

  static String _after(bool descending) => descending ? '<' : '>';

  @override
  String toString() => 'SqliteKeyset($orderBy)';
}

/// A column that a keyset sorts on, for items of type [T].
///
/// The [name] is the SQL text of the column, for example `created_at`. The function `value` gives the sort value of
/// an item. The engine writes this value in a cursor as JSON. Thus the value must be a text, a number, a flag or a
/// `DateTime`. The keyset writes a `DateTime` as an ISO 8601 text in UTC.
///
/// The function `param` changes a key of a cursor back into a parameter of the query. Use it if the JSON value is
/// not the value of the column. For example, if the column keeps a time as microseconds, use
/// `(key) => DateTime.parse('$key').microsecondsSinceEpoch`. The default gives the key with no change.
/// Make sure that `param` does not throw. The cursor has a signature, so its keys are the keys that the keyset wrote.
final class SqliteSortColumn<T> {
  /// Makes the column [name] with the [value] function and the optional [param] function.
  const SqliteSortColumn(this.name, Object? Function(T item) value, {Object? Function(Object? key)? param})
    : _valueBuilder = value,
      _paramBuilder = param;

  /// The SQL text of the column.
  final String name;

  final Object? Function(T item) _valueBuilder;
  final Object? Function(Object? key)? _paramBuilder;

  /// Gives the sort value of the [item].
  Object? valueOf(T item) => _valueBuilder(item);

  /// Changes the [key] of a cursor into a parameter of the query.
  Object? paramOf(Object? key) => switch (_paramBuilder) {
    final param? => param(key),
    null => key,
  };
}
