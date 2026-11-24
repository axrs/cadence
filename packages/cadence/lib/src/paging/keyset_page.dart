/// The parts of keyset paging that do not depend on the SQL of a store.
///
/// They check a request, make the page of the rows and give the keys of an item.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A column of a keyset, with the direction that the sort of the request gives.
///
/// If `descending` is `true`, the sort puts the large values first.
typedef KeysetColumn<C> = ({C column, bool descending});

/// Gives the columns of a keyset for [request], in the order of the sort, with the [tieBreaker] last.
///
/// The [keyset] is the name of the keyset in the text of an issue, for example `PgKeyset`. The tie-breaker goes in
/// the direction of the last key of the sort. The result is:
///
/// - `Fail` with `Unexpected` if [request] uses offset paging, or if a key of the sort has no column in [columns].
/// - `Fail` with `InvalidCursor` at `/query/cursor` if the cursor does not have one key for each column.
/// - `Pass` with the columns in each other case.
///
/// This function does not throw.
Checked<List<KeysetColumn<C>>> keysetColumnsOf<C, S extends Enum>(
  PageRequest<S> request, {
  required String keyset,
  required Map<S, C> columns,
  required C tieBreaker,
}) {
  if (request.offset != null) return _unexpected('$keyset does not page with an offset. Use Page.offset.');
  final missing = [
    for (final key in request.sort)
      if (!columns.containsKey(key.field)) key.field.name,
  ];
  if (missing.isNotEmpty) return _unexpected('$keyset has no column for the sort ${missing.join(', ')}.');
  final ordered = _ordered(request, columns, tieBreaker);
  if (request.cursor case final cursor? when cursor.keys.length != ordered.length) {
    return Fail(Issues.single(const InvalidCursor(), at: IssuePath.query / 'cursor'));
  }
  return Pass(List.unmodifiable(ordered));
}

/// Makes the page of keyset paging from the [rows] that the query of [request] read, in the order of the query.
///
/// The query reads one row more than the limit. The extra row tells if there is a page after the last item. The
/// page has at most `limit` items, in the order of the sort. A backward page reverses the rows. The `next` and the
/// `prev` keys are the [keysOf] the last and the first item, if there is a page in that direction.
Page<T> keysetPageOf<T>(PageRequest<Enum> request, List<T> rows, {required List<Object?> Function(T item) keysOf}) {
  final backward = request.cursor?.direction == .backward;
  final more = rows.length > request.limit;
  final found = more ? rows.take(request.limit).toList() : rows;
  final items = backward ? found.reversed.toList() : found;
  final first = switch (items) {
    [final item, ...] => keysOf(item),
    _ => null,
  };
  final last = switch (items) {
    [..., final item] => keysOf(item),
    _ => null,
  };
  return Page(
    items: List.unmodifiable(items),
    request: request,
    next: backward || more ? last : null,
    prev: (backward && more) || (!backward && request.cursor != null) ? first : null,
  );
}

/// Gives the key of a cursor for the sort [value] of an item. A `DateTime` becomes an ISO 8601 text in UTC.
///
/// The other values do not change. The engine writes the key in a cursor as JSON.
Object? cursorKeyOf(Object? value) => switch (value) {
  final DateTime at => at.toUtc().toIso8601String(),
  _ => value,
};

/// The columns of the sort of [request], with the [tieBreaker] last. Each key of the sort has a column.
List<KeysetColumn<C>> _ordered<C, S extends Enum>(PageRequest<S> request, Map<S, C> columns, C tieBreaker) => [
  for (final key in request.sort)
    if (columns[key.field] case final column?) (column: column, descending: key.descending),
  (column: tieBreaker, descending: request.sort.lastOrNull?.descending ?? false),
];

Checked<Never> _unexpected(String text) => Fail(Issues.single(Unexpected(StateError(text))));
