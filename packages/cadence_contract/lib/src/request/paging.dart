/// The paging and the sort of a list endpoint.
library;

import '../checked.dart';
import '../rules/number_rules.dart';
import '../rules/text_rule.dart';
import '../schema.dart';
import 'filters.dart';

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
