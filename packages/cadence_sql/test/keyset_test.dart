@Timeout(Duration(minutes: 3))
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

enum ItemSort { createdAt, price }

typedef Item = ({String id, DateTime createdAt, int price});

final start = DateTime.utc(2026, 12, 8, 9);

final columns = <ItemSort, PgSortColumn<Item>>{
  ItemSort.createdAt: PgSortColumn('created_at', (i) => i.createdAt, param: (key) => DateTime.parse('$key')),
  ItemSort.price: PgSortColumn('price', (i) => i.price),
};
final tieBreaker = PgSortColumn<Item>('id', (i) => i.id);

/// The reference store of `cadence_test`, with the same sorts.
final reference = FakeKeyset<Item, ItemSort>(
  sorts: {ItemSort.createdAt: (i) => i.createdAt.toIso8601String(), ItemSort.price: (i) => i.price},
  tieBreaker: (i) => i.id,
);

PageRequest<ItemSort> request(List<SortKey<ItemSort>> sort, {Cursor? cursor, int limit = 2}) =>
    PageRequest(limit: limit, sort: sort, cursor: cursor);

Cursor cursor(PageDirection direction, List<Object?> keys) => Cursor(direction: direction, keys: keys, text: 'c');

PgKeyset<Item, ItemSort> keyset(PageRequest<ItemSort> request) =>
    PgKeyset.of(request, columns: columns, tieBreaker: tieBreaker).valueOrNull!;

Item item(int n, {int? price}) => (id: 'itm_$n', createdAt: start.add(Duration(minutes: n)), price: price ?? n);

void main() {
  const byNewest = [SortKey(ItemSort.createdAt, descending: true)];
  const byPrice = [SortKey(ItemSort.price), SortKey(ItemSort.createdAt, descending: true)];

  group('the SQL parts', () {
    test('with no cursor, the boundary is TRUE and the order has the tie-breaker last', () {
      final first = keyset(request(byNewest));
      expect(first.boundary, 'TRUE');
      expect(first.params, isEmpty);
      expect(first.orderBy, 'created_at DESC, id DESC');
      expect(first.fetch, 3);
    });

    test('one direction gives a row-value comparison', () {
      final next = keyset(request(byNewest, cursor: cursor(.forward, ['2026-12-08T09:05:00.000Z', 'i'])));
      expect(next.boundary, '(created_at, id) < (?, ?)');
      expect(next.params, [DateTime.utc(2026, 12, 8, 9, 5), 'i']);
    });

    test('a backward page reverses each direction and the comparison', () {
      final prev = keyset(request(byNewest, cursor: cursor(.backward, ['2026-12-08T09:05:00.000Z', 'i'])));
      expect(prev.boundary, '(created_at, id) > (?, ?)');
      expect(prev.orderBy, 'created_at ASC, id ASC');
    });

    test('mixed directions give the expanded form, with the parameters again for each term', () {
      final at = DateTime.utc(2026, 12, 8, 9, 5);
      final next = keyset(request(byPrice, cursor: cursor(.forward, [5, at.toIso8601String(), 'i'])));
      expect(next.orderBy, 'price ASC, created_at DESC, id DESC');
      expect(
        next.boundary,
        '(price > ? OR (price = ? AND created_at < ?) OR (price = ? AND created_at = ? AND id < ?))',
      );
      expect(next.params, [5, 5, at, 5, at, 'i']);
    });

    test('offset paging, a sort with no column, or a cursor with the wrong keys is a Fail', () {
      expect(
        PgKeyset.of(
          const PageRequest(limit: 2, sort: byNewest, offset: 0),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        PgKeyset.of(request(byNewest), columns: const <ItemSort, PgSortColumn<Item>>{}, tieBreaker: tieBreaker),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        PgKeyset.of(
          request(byNewest, cursor: cursor(.forward, [1])),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')),
      );
      // The path is the same as the path of `DynamoPage`: it starts at the query.
      expect(
        PgKeyset.of(
          request(byNewest, cursor: cursor(.forward, [1])),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(predicate<Issues>((issues) => issues.single.at == IssuePath.query / 'cursor')),
      );
    });
  });

  group('page', () {
    test('the first page trims the extra row, and has a next page and no previous page', () {
      final page = keyset(request(byNewest)).page([item(9), item(8), item(7)]);
      expect([for (final i in page.items) i.id], ['itm_9', 'itm_8']);
      expect(page.next, [item(8).createdAt.toIso8601String(), 'itm_8']);
      expect(page.prev, isNull);
    });

    test('the last page after a cursor has a previous page and no next page', () {
      final page = keyset(request(byNewest, cursor: cursor(.forward, ['x', 'y']))).page([item(2)]);
      expect(page.next, isNull);
      expect(page.prev, [item(2).createdAt.toIso8601String(), 'itm_2']);
    });

    test('a backward page reverses the rows, and has a next page', () {
      final page = keyset(
        request(byNewest, cursor: cursor(.backward, ['x', 'y'])),
      ).page([item(5), item(6), item(7)]);
      expect([for (final i in page.items) i.id], ['itm_6', 'itm_5']);
      expect(page.prev, [item(6).createdAt.toIso8601String(), 'itm_6']);
      expect(page.next, [item(5).createdAt.toIso8601String(), 'itm_5']);
    });
  });

  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;
    // The prices repeat, so the tie-breaker decides the order in each group of a price.
    final items = [for (var n = 1; n <= 11; n++) item(n, price: n % 3)];

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 2, sslMode: .disable);
      await pool.pool.execute('CREATE TABLE items (id text PRIMARY KEY, created_at timestamptz NOT NULL, price int)');
      for (final i in items) {
        await pool.pool.execute(
          Sql.indexed('INSERT INTO items VALUES (?, ?, ?)', substitution: '?'),
          parameters: [i.id, i.createdAt, i.price],
        );
      }
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    Future<Page<Item>> read(PageRequest<ItemSort> request) async {
      final parts = keyset(request);
      final rows = await pool.pool.execute(
        Sql.indexed(
          'SELECT id, created_at, price FROM items WHERE ${parts.boundary} '
          'ORDER BY ${parts.orderBy} LIMIT ${parts.fetch}',
          substitution: '?',
        ),
        parameters: parts.params,
      );
      return parts.page([
        for (final row in rows)
          (id: row[0]! as String, createdAt: (row[1]! as DateTime).toUtc(), price: row[2]! as int),
      ]);
    }

    for (final (name, sort) in [('one direction', byNewest), ('mixed directions', byPrice)]) {
      test('$name: each page forward and backward is the page of the reference store', () async {
        var asked = request(sort, limit: 3);
        final seen = <String>[];
        while (true) {
          final page = await read(asked);
          final expected = reference.page(items, asked);
          expect(page.items, expected.items, reason: 'forward');
          expect(page.next, expected.next);
          seen.addAll([for (final i in page.items) i.id]);
          final prev = page.prev;
          if (prev != null) {
            final back = request(sort, limit: 3, cursor: cursor(.backward, prev));
            expect((await read(back)).items, reference.page(items, back).items, reason: 'backward');
          }
          final next = page.next;
          if (next == null) break;
          asked = request(sort, limit: 3, cursor: cursor(.forward, next));
        }
        expect(seen, hasLength(items.length));
        expect(seen.toSet(), hasLength(items.length));
      });
    }
  });
}
