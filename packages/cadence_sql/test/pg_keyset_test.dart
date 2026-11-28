@Timeout(Duration(minutes: 3))
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

final columns = <KeysetSort, PgSortColumn<KeysetItem>>{
  KeysetSort.createdAt: PgSortColumn('created_at', (i) => i.createdAt, param: (key) => DateTime.parse('$key')),
  KeysetSort.price: PgSortColumn('price', (i) => i.price),
};
final tieBreaker = PgSortColumn<KeysetItem>('id', (i) => i.id);

PageRequest<KeysetSort> request(List<SortKey<KeysetSort>> sort, {Cursor? cursor, int limit = 2}) =>
    PageRequest(limit: limit, sort: sort, cursor: cursor);

Cursor cursor(PageDirection direction, List<Object?> keys) => Cursor(direction: direction, keys: keys, text: 'c');

PgKeyset<KeysetItem, KeysetSort> keyset(PageRequest<KeysetSort> request) =>
    PgKeyset.of(request, columns: columns, tieBreaker: tieBreaker).valueOrNull!;

void main() {
  const byNewest = [SortKey(KeysetSort.createdAt, descending: true)];
  const byPrice = [SortKey(KeysetSort.price), SortKey(KeysetSort.createdAt, descending: true)];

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
        PgKeyset.of(request(byNewest), columns: const <KeysetSort, PgSortColumn<KeysetItem>>{}, tieBreaker: tieBreaker),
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

  // The function `runKeysetConformance` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 2, sslMode: .disable);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    runKeysetConformance('PgKeyset', () => PgKeysetUnderTest.of(pool));
  });
}

/// The items of the keyset suite in a table of Postgres.
final class PgKeysetUnderTest implements KeysetUnderTest {
  PgKeysetUnderTest._(this._pool);

  final PgPool _pool;

  /// Makes the table `items` with [keysetItems] in it.
  static Future<PgKeysetUnderTest> of(PgPool pool) async {
    await pool.pool.execute('CREATE TABLE items (id text PRIMARY KEY, created_at timestamptz NOT NULL, price int)');
    for (final i in keysetItems) {
      await pool.pool.execute(
        Sql.indexed('INSERT INTO items VALUES (?, ?, ?)', substitution: '?'),
        parameters: [i.id, i.createdAt, i.price],
      );
    }
    return PgKeysetUnderTest._(pool);
  }

  @override
  Future<Checked<Page<KeysetItem>>> read(PageRequest<KeysetSort> request) async {
    final parts = keyset(request);
    final rows = await _pool.pool.execute(
      Sql.indexed(
        'SELECT id, created_at, price FROM items WHERE ${parts.boundary} '
        'ORDER BY ${parts.orderBy} LIMIT ${parts.fetch}',
        substitution: '?',
      ),
      parameters: parts.params,
    );
    return Pass(
      parts.page([
        for (final row in rows)
          (id: row[0]! as String, createdAt: (row[1]! as DateTime).toUtc(), price: row[2]! as int),
      ]),
    );
  }

  @override
  Future<void> close() async => _pool.pool.execute('DROP TABLE items');
}
