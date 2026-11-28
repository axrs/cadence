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
  final offset = query.containsKey('offset');
  final maxLimit = query['limit']?.constraints['maximum'];
  final base = request ?? MkRequest.get(endpoint.path);
  final tieBreaker = paging.tieBreaker;
  MkRequest ask(String sort, {String? cursor, Object? size}) {
    final asked = base.query('sort', sort).query('limit', size ?? limit);
    return cursor == null ? asked : asked.query('cursor', cursor);
  }

  _Pager pager(String sort) => (app: app, ask: (cursor) => ask(sort, cursor: cursor), tieBreaker: tieBreaker);

  // Step 1: no items.
  await seed(0);
  final empty = await app.send(ask(paging.defaultSort));
  expect(empty, hasStatus(200), reason: 'step 1: an empty list gives 200');
  expect(_pageOf(empty).items, isEmpty, reason: 'step 1: an empty list has no items');
  expect(_pageOf(empty).next, isNull, reason: 'step 1: an empty list has no next page');

  // Step 2: each sort in each direction, forward and back.
  await seed(count);
  String? firstNext;
  for (final field in paging.sorts) {
    for (final sort in [field, '-$field']) {
      final forward = await _walk(pager(sort), most: count);
      expect(forward.ids, hasLength(count), reason: 'step 2: the next cursors of $sort give each item one time');
      expect(forward.ids.toSet(), hasLength(count), reason: 'step 2: the next cursors of $sort repeat no item');
      firstNext ??= forward.firstNext;
      if (sortValue != null) {
        final values = [for (final item in forward.items) sortValue(item, field)];
        for (var i = 1; i < values.length; i++) {
          final (before, after) = (values.elementAtOrNull(i - 1), values[i]);
          if (_compare(before, after) * (sort.startsWith('-') ? -1 : 1) > 0) {
            fail('step 2: $sort is not in order: ${before ?? 'null'} comes before ${after ?? 'null'}');
          }
        }
      }
      final back = await _walk(pager(sort), link: 'prev', start: forward.lastPrev, most: count);
      final all = [...back.ids, ...forward.lastIds];
      expect(all.toSet(), forward.ids.toSet(), reason: 'step 2: the prev cursors of $sort give each item again');
      expect(all, hasLength(count), reason: 'step 2: the prev cursors of $sort repeat no item');
    }
  }

  // Step 3: an insert between two pages.
  if (insert != null && !offset) {
    await seed(count);
    final sort = paging.defaultSort;
    final first = await app.send(ask(sort));
    final before = (await _walk(pager(sort), most: count)).ids;
    await insert();
    final rest = await _walk(pager(sort), start: _pageOf(first).next, most: count * 2);
    final seen = [..._idsOf(first, tieBreaker), ...rest.ids];
    expect(seen.toSet(), hasLength(seen.length), reason: 'step 3: after an insert, no item occurs two times');
    expect(seen.toSet().containsAll(before), isTrue, reason: 'step 3: after an insert, no item is skipped');
  }

  // Steps 4 and 5: a changed cursor, and a cursor of a different sort.
  if (firstNext != null) {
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

  // Step 6: a limit over the maximum.
  if (maxLimit is int) {
    expect(
      await app.send(ask(paging.defaultSort, size: maxLimit + 1)),
      hasIssue(code: _code(app, 'cadence.too_large'), pointer: '/query/limit'),
      reason: 'step 6: a limit over $maxLimit is TooLarge',
    );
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
  final ids = <String>[];
  final items = <Map<String, Object?>>[];
  String? firstNext;
  String? lastPrev;
  var lastIds = <String>[];
  String? cursor = start;
  for (var pages = 0; ; pages++) {
    if (pages > most + 1) fail('The $link cursors did not stop after $pages pages.');
    if (link == 'prev' && cursor == null) break;
    final response = await pager.app.send(pager.ask(cursor));
    expect(response, hasStatus(200), reason: 'a page from a $link cursor gives 200');
    final page = (response.data! as Map<String, Object?>)['page']! as Map<String, Object?>;
    lastIds = _idsOf(response, pager.tieBreaker);
    ids.insertAll(link == 'prev' ? 0 : ids.length, lastIds);
    final pageItems = [for (final item in _pageOf(response).items) item! as Map<String, Object?>];
    items.insertAll(link == 'prev' ? 0 : items.length, pageItems);
    firstNext ??= page['next'] as String?;
    lastPrev = page['prev'] as String?;
    cursor = page[link] as String?;
    if (cursor == null) break;
  }
  return (ids: ids, items: items, firstNext: firstNext, lastPrev: lastPrev, lastIds: lastIds);
}

/// Gives the [code] of the framework as the response of [app] has it: in the namespace of the app.
String _code(MkApp<Object?> app, String code) => Problem.publicCode(code, namespace: app.app.namespace);

/// The requests of one sort that a walk sends.
///
/// - `app`: the app that answers the requests.
/// - `ask`: makes the request for a cursor, or for the first page if the cursor is `null`.
/// - `tieBreaker`: the field that names each item.
typedef _Pager = ({MkApp<Object?> app, MkRequest Function(String? cursor) ask, String tieBreaker});
