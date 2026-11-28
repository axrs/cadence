import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final Map<KeysetSort, SqliteSortColumn<KeysetItem>> columns = {
  KeysetSort.createdAt: SqliteSortColumn(
    'created_at',
    (i) => i.createdAt,
    param: (key) => DateTime.parse('${key ?? ''}').microsecondsSinceEpoch,
  ),
  KeysetSort.price: SqliteSortColumn('price', (i) => i.price),
};
final tieBreaker = SqliteSortColumn<KeysetItem>('id', (i) => i.id);

PageRequest<KeysetSort> request(List<SortKey<KeysetSort>> sort, {Cursor? cursor, int limit = 2}) =>
    .new(limit: limit, sort: sort, cursor: cursor);

Cursor cursor(PageDirection direction, List<Object?> keys) => .new(direction: direction, keys: keys, text: 'c');

SqliteKeyset<KeysetItem, KeysetSort> keyset(PageRequest<KeysetSort> request) =>
    SqliteKeyset.of(request, columns: columns, tieBreaker: tieBreaker).valueOrNull!;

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
      expect(next.params, [DateTime.utc(2026, 12, 8, 9, 5).microsecondsSinceEpoch, 'i']);
    });

    test('a backward page reverses each direction and the comparison', () {
      final prev = keyset(request(byNewest, cursor: cursor(.backward, ['2026-12-08T09:05:00.000Z', 'i'])));
      expect(prev.boundary, '(created_at, id) > (?, ?)');
      expect(prev.orderBy, 'created_at ASC, id ASC');
    });

    test('mixed directions give the expanded form, with the parameters again for each term', () {
      final at = DateTime.utc(2026, 12, 8, 9, 5);
      final us = at.microsecondsSinceEpoch;
      final next = keyset(request(byPrice, cursor: cursor(.forward, [5, at.toIso8601String(), 'i'])));
      expect(next.orderBy, 'price ASC, created_at DESC, id DESC');
      expect(
        next.boundary,
        '(price > ? OR (price = ? AND created_at < ?) OR (price = ? AND created_at = ? AND id < ?))',
      );
      expect(next.params, [5, 5, us, 5, us, 'i']);
    });

    test('offset paging, a sort with no column, or a cursor with the wrong keys is a Fail', () {
      expect(
        SqliteKeyset.of(
          const PageRequest(limit: 2, sort: byNewest, offset: 0),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        SqliteKeyset.of(
          request(byNewest),
          columns: const <KeysetSort, SqliteSortColumn<KeysetItem>>{},
          tieBreaker: tieBreaker,
        ),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        SqliteKeyset.of(
          request(byNewest, cursor: cursor(.forward, [1])),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')),
      );
      // The path is the same as the path of `DynamoPage`: it starts at the query.
      expect(
        SqliteKeyset.of(
          request(byNewest, cursor: cursor(.forward, [1])),
          columns: columns,
          tieBreaker: tieBreaker,
        ),
        isFail(predicate<Issues>((issues) => issues.single.at == IssuePath.query / 'cursor')),
      );
    });
  });

  runKeysetConformance('SqliteKeyset', SqliteKeysetUnderTest.open);
}

/// The items of the keyset suite in a table of a new SQLite file.
final class SqliteKeysetUnderTest implements KeysetUnderTest {
  SqliteKeysetUnderTest._(this._dir, this._db);

  final Directory _dir;
  final SqliteDatabase _db;

  /// Makes the table `items` with [keysetItems] in it, in a new file.
  static Future<SqliteKeysetUnderTest> open() async {
    final dir = await Directory.systemTemp.createTemp('cadence_sqlite_keyset_');
    final db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.execute('CREATE TABLE items (id TEXT PRIMARY KEY, created_at INTEGER NOT NULL, price INTEGER)');
    for (final i in keysetItems) {
      await db.writer.execute(
        'INSERT INTO items VALUES (?, ?, ?)',
        parameters: [
          i.id,
          i.createdAt.microsecondsSinceEpoch,
          i.price,
        ],
      );
    }
    return SqliteKeysetUnderTest._(dir, db);
  }

  @override
  Future<Checked<Page<KeysetItem>>> read(PageRequest<KeysetSort> request) async {
    final parts = keyset(request);
    final result = await _db.read(
      'SELECT id, created_at, price FROM items WHERE ${parts.boundary} '
      'ORDER BY ${parts.orderBy} LIMIT ${parts.fetch}',
      parameters: parts.params,
    );
    return result.map(
      (rows) => parts.page([
        for (final row in rows.rows)
          (
            id: row['id'] as String? ?? '',
            createdAt: DateTime.fromMicrosecondsSinceEpoch(row['created_at'] as int? ?? 0, isUtc: true),
            price: row['price'] as int? ?? 0,
          ),
      ]),
    );
  }

  @override
  Future<void> close() async {
    await _db.close();
    await _dir.delete(recursive: true);
  }
}
