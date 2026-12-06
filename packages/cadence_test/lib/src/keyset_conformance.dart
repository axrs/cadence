/// The conformance suite of the keyset paging of a store.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, setUpAll, tearDownAll, test;

import 'fake_keyset.dart';

/// An item that the keyset suite pages: an id, a time and a price.
typedef KeysetItem = ({String id, DateTime createdAt, int price});

/// The sorts of the keyset suite.
enum KeysetSort {
  /// The sort by the time of the item.
  createdAt,

  /// The sort by the price of the item.
  price,
}

/// The items that a store holds in the keyset suite.
///
/// The prices repeat, so the tie-breaker (the id) decides the order in each group of a price. Item `n` has the id
/// `itm_n`, the time `n` minutes after the start, and the price `n % 3`.
final List<KeysetItem> keysetItems = [
  for (var n = 1; n <= 11; n++)
    (id: 'itm_$n', createdAt: DateTime.utc(2026, 12, 8, 9).add(Duration(minutes: n)), price: n % 3),
];

/// A store with keyset paging in a conformance test. The store holds [keysetItems].
abstract interface class KeysetUnderTest {
  /// Reads the page of the items that [request] asks for.
  ///
  /// A cursor key of a time is its RFC 3339 text in UTC, and the tie-breaker is the id.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<Page<KeysetItem>>> read(PageRequest<KeysetSort> request);

  /// Removes the items of the store after the suite.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time, before its first
/// test, because the tests only read.
///
/// Each store must give the page of `FakeKeyset` for each request. The suite checks these points:
///
/// - The first page has the limit of items, a next page and no previous page.
/// - The last page has a previous page and no next page.
/// - A backward page has the items before the cursor, in the sequence of the sort.
/// - Each page forward and backward is the page of `FakeKeyset`, for one direction and for mixed directions.
///
/// ```dart
/// runKeysetConformance('PgKeyset', () async => PgKeysetUnderTest(pool));
/// ```
void runKeysetConformance(String name, Future<KeysetUnderTest> Function() build) {
  group('$name keyset conformance', () {
    late KeysetUnderTest underTest;

    setUpAll(() async => underTest = await build());
    tearDownAll(() => underTest.close());

    Future<Page<KeysetItem>> read(PageRequest<KeysetSort> request) async => switch (await underTest.read(request)) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('read failed: $issues'),
    };

    _pageTests(read);
    _walkTests(read);
  });
}

/// Reads the page that a request asks for, or fails the test.
typedef _Read = Future<Page<KeysetItem>> Function(PageRequest<KeysetSort> request);

/// Checks the items and the cursors of one page for each case of [_pageCases].
void _pageTests(_Read read) {
  for (final (behaviour, cursor, ids, prev, next) in _pageCases) {
    test(behaviour, () async {
      final page = await read(_request(_byNewest, cursor: cursor));

      expect(_ids(page), ids);
      expect(page.prev, prev);
      expect(page.next, next);
    });
  }
}

/// The behaviour, the cursor, the ids of the page, and the keys of its previous and its next page, for each test.
final _pageCases = <(String, Cursor?, List<String>, List<Object?>?, List<Object?>?)>[
  (
    'the first page has the limit of items, a next page and no previous page',
    null,
    ['itm_11', 'itm_10'],
    null,
    _keys(10),
  ),
  (
    'the last page after a cursor has a previous page and no next page',
    _cursor(.forward, _keys(2)),
    ['itm_1'],
    _keys(1),
    null,
  ),
  (
    'a backward page has the items before the cursor in the sequence of the sort, and a next page',
    _cursor(.backward, _keys(5)),
    ['itm_7', 'itm_6'],
    _keys(7),
    _keys(6),
  ),
];

/// Compares each page forward and backward to the reference, for one direction and for mixed directions.
void _walkTests(_Read read) {
  test('one direction: each page forward and backward is the page of FakeKeyset', () async {
    expect(await _walk(read, _byNewest), hasLength(keysetItems.length));
  });

  test('mixed directions: each page forward and backward is the page of FakeKeyset', () async {
    expect(await _walk(read, _byPrice), hasLength(keysetItems.length));
  });
}

const _byNewest = [SortKey(KeysetSort.createdAt, descending: true)];
const _byPrice = [SortKey(KeysetSort.price), SortKey(KeysetSort.createdAt, descending: true)];

/// The reference pages.
final _reference = FakeKeyset<KeysetItem, KeysetSort>(
  sorts: {KeysetSort.createdAt: (i) => i.createdAt.toIso8601String(), KeysetSort.price: (i) => i.price},
  tieBreaker: (i) => i.id,
);

PageRequest<KeysetSort> _request(List<SortKey<KeysetSort>> sort, {Cursor? cursor, int limit = 2}) =>
    .new(limit: limit, sort: sort, cursor: cursor);

Cursor _cursor(PageDirection direction, List<Object?> keys) => .new(direction: direction, keys: keys, text: 'c');

/// The keys of the cursor of item [n] for the sort by the newest item.
// Each test gives `n` from 1 to the count of `keysetItems`.
// ignore: avoid-unsafe-collection-methods
List<Object?> _keys(int n) => [keysetItems[n - 1].createdAt.toIso8601String(), 'itm_$n'];

List<String> _ids(Page<KeysetItem> page) => [for (final item in page.items) item.id];

/// Reads each page forward with [sort], and each page backward from it, and compares each to the reference.
///
/// Returns the unique ids of the forward pages.
Future<Set<String>> _walk(_Read read, List<SortKey<KeysetSort>> sort) async {
  final seen = <String>[];
  PageRequest<KeysetSort>? asked = _request(sort, limit: 3);
  while (asked != null) {
    final page = await read(asked);
    final expected = _reference.page(keysetItems, asked);
    expect(page.items, expected.items, reason: 'forward');
    expect(page.next, expected.next);
    seen.addAll(_ids(page));
    if (page.prev case final prev?) {
      await _expectBackward(read, _request(sort, limit: 3, cursor: _cursor(.backward, prev)));
    }
    asked = switch (page.next) {
      final next? => _request(sort, limit: 3, cursor: _cursor(.forward, next)),
      null => null,
    };
  }
  expect(seen, hasLength(keysetItems.length));
  return seen.toSet();
}

Future<void> _expectBackward(_Read read, PageRequest<KeysetSort> back) async =>
    expect((await read(back)).items, _reference.page(keysetItems, back).items, reason: 'backward');
