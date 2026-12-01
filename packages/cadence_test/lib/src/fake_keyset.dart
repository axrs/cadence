/// A reference store for keyset paging: it pages a list of items in memory.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Pages a list of items in memory, with the rules of a keyset store. Use it in a fake store and as the reference
/// for a real store.
///
/// Each function of [sorts] gives the sort value of an item for one sort. The [tieBreaker] gives a unique value of
/// each item. The engine writes the values in a cursor as JSON. Thus each value must be a text, a number, a flag
/// or `null`. A `null` value comes before each other value.
///
/// ```dart
/// final keyset = FakeKeyset<Product, ProductSort>(
///   sorts: {ProductSort.name: (p) => p.name, ProductSort.price: (p) => p.priceMinor},
///   tieBreaker: (p) => p.id,
/// );
/// Page<Product> list(PageRequest<ProductSort> page) => keyset.page(_products.values.toList(), page);
/// ```
final class FakeKeyset<T, S extends Enum> {
  /// Makes the keyset with the sort value functions [sorts] and the [tieBreaker].
  const FakeKeyset({required this.sorts, required this.tieBreaker});

  /// The function that gives the sort value of an item, for each sort.
  final Map<S, Object? Function(T item)> sorts;

  /// The function that gives the unique value of an item. The tie-breaker goes in the direction of the last key of
  /// the sort.
  final Object? Function(T item) tieBreaker;

  /// Returns the page of [items] that [request] asks for.
  ///
  /// With offset paging, the page starts at `PageRequest.offset`. With cursor paging, the page starts after the
  /// keys of a forward cursor, or stops before the keys of a backward cursor.
  Page<T> page(List<T> items, PageRequest<S> request) {
    final sorted = [...items]..sort((a, b) => _compare(_keys(a, request), _keys(b, request), request));
    final limit = request.limit;
    if (request.offset case final offset?) {
      final end = (offset + limit).clamp(0, sorted.length);
      final start = offset.clamp(0, end);
      return Page.offset(items: sorted.sublist(start, end), request: request, hasMore: end < sorted.length);
    }
    final (start, end) = _bounds(sorted, request);
    final found = sorted.sublist(start, end);
    return Page(
      items: found,
      request: request,
      next: end < sorted.length ? _keysOrNull(found.lastOrNull, request) : null,
      prev: start > 0 ? _keysOrNull(found.firstOrNull, request) : null,
    );
  }

  /// Gives the start and the end of the cursor page of [request] in the [sorted] items.
  ///
  /// A forward cursor starts after its keys. A backward cursor stops before its keys. With no cursor, the page
  /// starts at the first item.
  (int, int) _bounds(List<T> sorted, PageRequest<S> request) {
    final limit = request.limit;
    switch (request.cursor) {
      case Cursor(direction: PageDirection.forward, :final keys):
        final after = sorted.indexWhere((item) => _compare(_keys(item, request), keys, request) > 0);
        final start = after < 0 ? sorted.length : after;
        return (start, (start + limit).clamp(0, sorted.length));
      case Cursor(direction: PageDirection.backward, :final keys):
        final at = sorted.indexWhere((item) => _compare(_keys(item, request), keys, request) >= 0);
        final end = at < 0 ? sorted.length : at;
        return ((end - limit).clamp(0, end), end);
      case null:
        return (0, limit.clamp(0, sorted.length));
    }
    // A different cursor keeps all the items, as before.
    return (0, sorted.length);
  }

  /// The sort values of [item] for the sort of [request], with the tie-breaker last.
  List<Object?>? _keysOrNull(T? item, PageRequest<S> request) => item == null ? null : _keys(item, request);

  List<Object?> _keys(T item, PageRequest<S> request) => [
    for (final key in request.sort) sorts[key.field]!(item),
    tieBreaker(item),
  ];

  /// Compares two lists of sort values in the directions of the sort of [request].
  static int _compare(List<Object?> a, List<Object?> b, PageRequest<Enum> request) {
    final sort = request.sort;
    for (var i = 0; i < a.length && i < b.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final descending = sort.isEmpty ? false : sort[i < sort.length ? i : sort.length - 1].descending;
      // ignore: avoid-unsafe-collection-methods
      final order = _compareValues(a[i], b[i]);
      if (order != 0) return descending ? -order : order;
    }
    return 0;
  }

  /// Compares two values. A `null` comes first. Numbers compare as numbers, and other values compare as texts.
  static int _compareValues(Object? a, Object? b) => switch ((a, b)) {
    (null, null) => 0,
    (null, _) => -1,
    (_, null) => 1,
    (final num x, final num y) => x.compareTo(y),
    (final bool x, final bool y) => x == y ? 0 : (x ? 1 : -1),
    _ => '${a ?? 'null'}'.compareTo('${b ?? 'null'}'),
  };
}
