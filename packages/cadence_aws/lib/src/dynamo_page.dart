/// Cursor paging on a DynamoDB `Query`, with the signed cursors of cadence.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_attributes.dart';

/// The index of DynamoDB that gives one sort order.
final class DynamoSort {
  /// Makes the sort of the [index], or of the table if [index] is `null`.
  ///
  /// The [keys] are the names of the key attributes of an item in that index. The key of the table comes first,
  /// then the key of the index. `LastEvaluatedKey` has these attributes, so the cursor of a page has them too.
  const DynamoSort({required this.keys, this.index});

  /// The name of the global or local secondary index, or `null` for the table.
  final String? index;

  /// The names of the key attributes, for example `['pk', 'sk']`.
  final List<String> keys;
}

/// The parts of a DynamoDB `Query` for one page of a [PageRequest], and the [Page] from its output.
///
/// ```dart
/// Future<Checked<Page<Product>>> listProducts(PageRequest<ProductSort> page) =>
///     DynamoPage.of(page, sorts: {
///       ProductSort.createdAt: DynamoSort(index: 'byCreatedAt', keys: ['pk', 'shop', 'createdAt']),
///     }, defaultSort: DynamoSort(keys: ['pk', 'sk'])).flatMap(
///       (paging) => client.call('Query', paging.query({'TableName': 'products', 'KeyConditionExpression': …})).map(
///         (output) => paging.page(output, [for (final item in output['Items'] as List<Object?>? ?? const []) productOf(item)]),
///       ),
///     );
/// ```
///
/// The cursor of a page holds the key of DynamoDB, and the engine signs it, so the wire shape is the same as for
/// SQL. A filter of DynamoDB applies after the read. Thus a page can have fewer items than the limit while it has a
/// next page. DynamoDB sorts by one key only, and cannot count the items: do not give `total` in the `Paging`.
final class DynamoPage<S extends Enum> {
  DynamoPage._(this.request, this.sort, this._descending);

  /// Makes the parts for [request].
  ///
  /// The sort of the request picks its index in [sorts]. A request with no sort uses [defaultSort]. The result is:
  ///
  /// - `Fail` with `Unexpected` if [request] uses offset paging, or if the sort has no index.
  /// - `Fail` with `TooLarge` at `/query/sort` if the request has more than one sort key.
  /// - `Fail` with `InvalidCursor` at `/query/cursor` if the cursor does not hold a key of the index.
  ///
  /// This function does not throw.
  static Checked<DynamoPage<S>> of<S extends Enum>(
    PageRequest<S> request, {
    required Map<S, DynamoSort> sorts,
    DynamoSort? defaultSort,
  }) {
    if (request.offset != null) return _unexpected('DynamoPage does not page with an offset.');
    if (request.sort.length > 1) return _tooManySorts();
    final key = request.sort.firstOrNull;
    final sort = key == null ? defaultSort : sorts[key.field];
    if (sort == null) return _unexpected('DynamoPage has no index for the sort ${key?.field.name ?? 'default'}.');
    if (request.cursor case final cursor? when !_fits(cursor.keys, sort)) {
      return Fail(Issues.single(const InvalidCursor(), at: IssuePath.query / 'cursor'));
    }
    return Pass(DynamoPage._(request, sort, key?.descending ?? false));
  }

  /// Gives a `Fail` with `Unexpected`, for a request that the paging of the app cannot read.
  static Fail<Never> _unexpected(String message) => Fail(Issues.single(Unexpected(StateError(message))));

  /// Gives a `Fail` with `TooLarge` at `/query/sort`. DynamoDB sorts by one key only.
  static Fail<Never> _tooManySorts() => Fail(
    Issues.single(
      const TooLarge(Bound(measure: .items, limit: 1)),
      at: IssuePath.query / 'sort',
    ),
  );

  /// Checks at startup that each sort of [paging] has an index in [sorts], and that [paging] has no `total`.
  ///
  /// Each problem is one `Unexpected` issue, so the app can give all of them to `App.build`. This function does not
  /// throw.
  ///
  /// If a sort has no index, or [paging] has a `total`, gives a `Fail`.
  static Checked<void> covers<S extends Enum>(Paging<S> paging, {required Map<S, DynamoSort> sorts}) {
    final issues = [
      for (final sort in paging.sorts)
        if (!sorts.containsKey(sort))
          Issue(Unexpected(StateError('DynamoPage has no index for the sort ${sort.name}.'))),
      if (paging.total) Issue(Unexpected(StateError('DynamoPage cannot count the items. Give Paging(total: false).'))),
    ];
    return switch (Issues.tryOf(issues)) {
      final found? => Fail(found),
      null => Checked.ok,
    };
  }

  /// The request of the page.
  final PageRequest<S> request;

  /// The index of the sort.
  final DynamoSort sort;

  final bool _descending;

  bool get _backward => request.cursor?.direction == .backward;

  /// Adds the paging to the [input] of a `Query`: `IndexName`, `ScanIndexForward`, `Limit` and
  /// `ExclusiveStartKey`.
  ///
  /// The limit is one more than the page size. The extra item tells if there is a next page. A backward page reads
  /// in the reverse order, and [page] puts the items back in the order of the sort.
  Map<String, Object?> query(Map<String, Object?> input) => {
    ...input,
    'IndexName': ?sort.index,
    'ScanIndexForward': _descending == _backward,
    'Limit': request.limit + 1,
    if (request.cursor case final cursor?) 'ExclusiveStartKey': cursor.keys.single,
  };

  /// Makes the page from the [output] of the `Query`, and the [items] that the store made from its `Items`, in
  /// the same order.
  ///
  /// The `next` and the `prev` keys hold the key of DynamoDB of the last and the first item. If a filter dropped
  /// items, the page can have a next page with fewer items than the limit.
  Page<T> page<T>(Map<String, Object?> output, List<T> items) {
    final raw = itemsOf(output);
    final more = raw.length > request.limit;
    final count = more ? request.limit : raw.length;
    // DynamoDB stops early when the size of the read is at its limit. Then `LastEvaluatedKey` tells that there is more.
    final later = more || output['LastEvaluatedKey'] != null;
    final read = [for (var i = 0; i < count; i++) (raw[i], items[i])];
    final ordered = _backward ? read.reversed.toList() : read;
    final first = ordered.isEmpty ? null : [_keyOf(ordered.first.$1)];
    final last = switch (ordered) {
      [] when later && !_backward => [output['LastEvaluatedKey']],
      [] => null,
      _ => [_keyOf(ordered.last.$1)],
    };
    return Page(
      items: List.unmodifiable([for (final (_, item) in ordered) item]),
      request: request,
      next: _backward ? last : (later ? last : null),
      prev: _backward ? (later ? first : null) : (request.cursor == null ? null : first),
    );
  }

  Map<String, Object?> _keyOf(Map<String, Object?> item) => {for (final name in sort.keys) name: item[name]};

  static bool _fits(List<Object?> keys, DynamoSort sort) =>
      keys.length == 1 &&
      keys.single is Map<String, Object?> &&
      (keys.single! as Map<String, Object?>).keys.toSet().containsAll(sort.keys) &&
      (keys.single! as Map<String, Object?>).length == sort.keys.length;
}
