/// One check of the paging contract of a list endpoint.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

import 'issue_matchers.dart';
import 'mk_app.dart';
import 'mk_request.dart';
import 'mk_response.dart';
import 'response_matchers.dart';

/// Checks that the paged [endpoint] of the [app] keeps the paging contract (22). Each endpoint with paging must pass.
///
/// The [seed] function replaces the items of the store with the given number of new items. Give some items the same
/// sort values, so that the tie-breaker must order them. The steps are:
///
/// 1. With no items, the endpoint gives `200` with `items: []` and no next page.
/// 2. With [count] items, for each sort in each direction, the `next` cursors give each item one time. Then the
///    `prev` cursors from the last page give each item one time again.
/// 3. If you give [insert], the function adds items after the first page. Each item from before the insert must
///    occur one time in all the pages. This step is only for cursor paging, because an insert moves an offset.
/// 4. A changed cursor gives `422` with `InvalidCursor` at `/query/cursor`.
/// 5. A cursor with a different sort gives `422` with `CursorMismatch`.
/// 6. A `limit` over the maximum gives `422` with `TooLarge` at `/query/limit`.
///
/// The check does not examine `CursorExpired`, because the engine uses the time of the system. Each page has
/// [limit] items. Give the [request] if the endpoint needs more than a `GET` of its path.
///
/// If you give [sortValue], step 2 also checks the order of the items. For each sort, the values that [sortValue]
/// reads from the items must not go down (or up, for `-sort`). A `null` value comes first. Without [sortValue], the
/// check does not see a store that ignores the sort.
///
/// ```dart
/// test('ListProducts pages', () => expectPagination(app, listProducts, seed: (n) => store.reset(products(n))));
/// ```
Future<void> expectPagination<D>(
  MkApp<D> app,
  Endpoint<Object?> endpoint, {
  required FutureOr<void> Function(int count) seed,
  int count = 25,
  int limit = 4,
  MkRequest? request,
  FutureOr<void> Function()? insert,
  Object? Function(Map<String, Object?> item, String sort)? sortValue,
}) async {
  final paging = endpoint.paging;
  if (paging == null || !endpoint.respondsWithPage) {
    fail('${endpoint.name} has no paging. Read the page with RequestReader.page, and give ResponseSpec.page.');
  }
  final query = endpoint.incoming.describe().children['query']!.children;
  final run = _PageRun(app, paging, (base: request ?? MkRequest.get(endpoint.path), limit: limit, count: count));
  await seed(0);
  await run.empty();
  await seed(count);
  final firstNext = await run.allSorts(sortValue);
  if (insert != null && !query.containsKey('offset')) {
    await seed(count);
    await run.inserted(insert);
  }
  if (firstNext != null) await run.badCursors(firstNext);
  if (query['limit']?.constraints['maximum'] case final int maxLimit) await run.tooLarge(maxLimit);
}

/// Reads the sort values of an item for a sort.
typedef _SortValue = Object? Function(Map<String, Object?> item, String sort);

/// The steps of one `expectPagination`.
final class _PageRun<D> {
  _PageRun(this.app, this.paging, this.options);

  /// The app under test.
  final MkApp<D> app;

  /// The paging of the endpoint.
  final PagingDeclaration paging;

  /// The request with no paging, the number of items of each page, and the number of items of the store.
  final ({MkRequest base, int limit, int count}) options;

  /// Gives the request of the page of the [sort], from the [cursor], with [size] items or the default limit.
  MkRequest ask(String sort, {String? cursor, Object? size}) {
    final asked = options.base.query('sort', sort).query('limit', size ?? options.limit);
    return cursor == null ? asked : asked.query('cursor', cursor);
  }

  /// Gives the pager of the [sort].
  _Pager pager(String sort) => (app: app, ask: (cursor) => ask(sort, cursor: cursor), tieBreaker: paging.tieBreaker);

  /// Step 1: with no items, the endpoint gives `200` with no items and no next page.
  Future<void> empty() async {
    final empty = await app.send(ask(paging.defaultSort));
    expect(empty, hasStatus(200), reason: 'step 1: an empty list gives 200');
    expect(_pageOf(empty).items, isEmpty, reason: 'step 1: an empty list has no items');
    expect(_pageOf(empty).next, isNull, reason: 'step 1: an empty list has no next page');
  }

  /// Step 2: walks each sort in each direction, forward and back. Gives the first `next` cursor.
  Future<String?> allSorts(_SortValue? sortValue) async {
    String? firstNext;
    for (final field in paging.sorts) {
      for (final sort in [field, '-$field']) {
        final next = await _oneSort(field, sort, sortValue);
        firstNext ??= next;
      }
    }
    return firstNext;
  }

  /// Walks the [sort] of the [field] forward and back, and gives the first `next` cursor.
  Future<String?> _oneSort(String field, String sort, _SortValue? sortValue) async {
    final count = options.count;
    final forward = await _walk(pager(sort), most: count);
    expect(forward.ids, hasLength(count), reason: 'step 2: the next cursors of $sort give each item one time');
    expect(forward.ids.toSet(), hasLength(count), reason: 'step 2: the next cursors of $sort repeat no item');
    if (sortValue != null) _checkOrder(sort, [for (final item in forward.items) sortValue(item, field)]);
    final back = await _walk(pager(sort), link: 'prev', start: forward.lastPrev, most: count);
    final all = [...back.ids, ...forward.lastIds];
    expect(all.toSet(), forward.ids.toSet(), reason: 'step 2: the prev cursors of $sort give each item again');
    expect(all, hasLength(count), reason: 'step 2: the prev cursors of $sort repeat no item');
    return forward.firstNext;
  }

  /// Step 3: adds items after the first page with [insert]. Each item from before the insert occurs one time.
  Future<void> inserted(FutureOr<void> Function() insert) async {
    final sort = paging.defaultSort;
    final first = await app.send(ask(sort));
    final before = (await _walk(pager(sort), most: options.count)).ids;
    await insert();
    final rest = await _walk(pager(sort), start: _pageOf(first).next, most: options.count * 2);
    final seen = [..._idsOf(first, paging.tieBreaker), ...rest.ids];
    expect(seen.toSet(), hasLength(seen.length), reason: 'step 3: after an insert, no item occurs two times');
    expect(seen.toSet().containsAll(before), isTrue, reason: 'step 3: after an insert, no item is skipped');
  }

  /// Steps 4 and 5: a change of the [firstNext] cursor, and the cursor with a different sort.
  Future<void> badCursors(String firstNext) async {
    final at = firstNext.length - 5;
    final changed = '${firstNext.substring(0, at)}${firstNext[at] == 'A' ? 'B' : 'A'}${firstNext.substring(at + 1)}';
    expect(
      await app.send(ask(paging.sorts.first, cursor: changed)),
      hasIssue(code: _code(app, 'cadence.invalid_cursor'), pointer: '/query/cursor'),
      reason: 'step 4: a changed cursor is InvalidCursor',
    );
    expect(
      await app.send(ask('-${paging.sorts.first}', cursor: firstNext)),
      hasIssue(code: _code(app, 'cadence.cursor_mismatch')),
      reason: 'step 5: a cursor with a different sort is CursorMismatch',
    );
  }

  /// Step 6: a `limit` over the [maxLimit] gives `TooLarge`.
  Future<void> tooLarge(int maxLimit) async => expect(
    await app.send(ask(paging.defaultSort, size: maxLimit + 1)),
    hasIssue(code: _code(app, 'cadence.too_large'), pointer: '/query/limit'),
    reason: 'step 6: a limit over $maxLimit is TooLarge',
  );
}

/// Fails if the sort [values] of the [sort] are not in order. For `-sort`, the values must not go up.
void _checkOrder(String sort, List<Object?> values) {
  for (var i = 1; i < values.length; i++) {
    final (before, after) = (values.elementAtOrNull(i - 1), values[i]);
    if (_compare(before, after) * (sort.startsWith('-') ? -1 : 1) > 0) {
      fail('step 2: $sort is not in order: ${before ?? 'null'} comes before ${after ?? 'null'}');
    }
  }
}

/// The items and the next cursor of the page in [response].
({List<Object?> items, String? next}) _pageOf(MkResponse response) {
  final data = response.data;
  if (data case {'items': final List<Object?> items, 'page': {'next': final String? next}}) {
    return (items: items, next: next);
  }
  fail('The response ${response.status} is not a page: ${data ?? 'no Data'}');
}

/// The tie-breaker values of the items of [response], as texts.
List<String> _idsOf(MkResponse response, String tieBreaker) => [
  for (final item in _pageOf(response).items) '${(item! as Map<String, Object?>)[tieBreaker] ?? 'null'}',
];

/// Compares two sort values. A `null` value comes first, and a value that is not `Comparable` compares as text.
int _compare(Object? a, Object? b) => switch ((a, b)) {
  (null, null) => 0,
  (null, _) => -1,
  (_, null) => 1,
  (final Comparable<Object?> x, final Object y) when x.runtimeType == y.runtimeType => x.compareTo(y),
  (final x?, final y?) => '$x'.compareTo('$y'),
};

/// The result of a walk through the pages.
typedef _Walk = ({
  List<String> ids,
  List<Map<String, Object?>> items,
  String? firstNext,
  String? lastPrev,
  List<String> lastIds,
});

/// Follows the [link] cursors (`next` or `prev`) of the [pager] from [start], and collects the tie-breaker values.
/// The walk fails after more pages than [most] items can fill.
Future<_Walk> _walk(_Pager pager, {String link = 'next', String? start, required int most}) async {
  final pages = <MkResponse>[];
  String? cursor = start;
  while (link != 'prev' || cursor != null) {
    if (pages.length > most + 1) fail('The $link cursors did not stop after ${pages.length} pages.');
    final response = await pager.app.send(pager.ask(cursor));
    expect(response, hasStatus(200), reason: 'a page from a $link cursor gives 200');
    pages.add(response);
    cursor = _linkOf(response, link);
    if (cursor == null) break;
  }
  return _walkOf(pages, link, pager.tieBreaker);
}

/// Gives the result of a walk from its [pages], in the sequence that the walk read them.
///
/// For the [link] `prev`, the items of the result are in the sequence of the `next` cursors.
_Walk _walkOf(List<MkResponse> pages, String link, String tieBreaker) {
  final ordered = link == 'prev' ? pages.reversed : pages;
  return (
    ids: [for (final page in ordered) ..._idsOf(page, tieBreaker)],
    items: [
      for (final page in ordered)
        for (final item in _pageOf(page).items) item! as Map<String, Object?>,
    ],
    firstNext: pages.map((page) => _linkOf(page, 'next')).nonNulls.firstOrNull,
    lastPrev: pages.isEmpty ? null : _linkOf(pages.last, 'prev'),
    lastIds: pages.isEmpty ? <String>[] : _idsOf(pages.last, tieBreaker),
  );
}

/// Gives the cursor of the [link] (`next` or `prev`) of the page in the [response], or `null`.
String? _linkOf(MkResponse response, String link) =>
    ((response.data! as Map<String, Object?>)['page']! as Map<String, Object?>)[link] as String?;

/// Gives the [code] of the framework as the response of [app] has it: in the namespace of the app.
String _code(MkApp<Object?> app, String code) => Problem.publicCode(code, namespace: app.app.namespace);

/// The requests of one sort that a walk sends.
///
/// - `app`: the app that answers the requests.
/// - `ask`: makes the request for a cursor, or for the first page if the cursor is `null`.
/// - `tieBreaker`: the field that names each item.
typedef _Pager = ({MkApp<Object?> app, MkRequest Function(String? cursor) ask, String tieBreaker});
