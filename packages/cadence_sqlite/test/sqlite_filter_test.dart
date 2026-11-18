import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The columns of the filters of the tests.
abstract final class SqliteFilterTest {
  /// The column of each filter, by the name of its field.
  static const columns = {
    'status': SqliteFilterColumn('status'),
    'price': SqliteFilterColumn('price_minor', param: _minor),
    'name': SqliteFilterColumn('name'),
    'note': SqliteFilterColumn('note'),
    'tag': SqliteFilterColumn.json('tags'),
    'active': SqliteFilterColumn('active'),
  };

  /// The minor units of a money text, for example `'1.50'` gives `150`.
  static int _minor(Object? value) => ((num.tryParse(value?.toString() ?? '') ?? 0) * 100).round();
}

enum Status { draft, published }

Filter<V> where<V>(FilterOp op, List<V> values, {bool? exists}) => .new([Condition(op, values, exists: exists)]);

SqliteFilter filter(Map<String, Filter<Object?>?> filters) =>
    SqliteFilter.of(filters, columns: SqliteFilterTest.columns).valueOrNull ?? .none;

void main() {
  group('the SQL condition', () {
    test('no filter is TRUE with no parameters', () {
      expect(filter({}).sql, 'TRUE');
      expect(filter({'status': null}).params, isEmpty);
      expect(SqliteFilter.none.sql, 'TRUE');
    });

    test('each condition of each filter is joined with AND, and the parameters go in the same order', () {
      final both = filter({
        'status': where(.in_, [Status.draft, Status.published]),
        'price': const Filter([
          Condition(.gte, ['1.50']),
          Condition(.lt, ['10']),
        ]),
      });
      expect(both.sql, 'status IN (?, ?) AND price_minor >= ? AND price_minor < ?');
      expect(both.params, ['draft', 'published', 150, 1000]);
    });

    test('a prefix compares the start of the text, with the text two times', () {
      final prefix = filter({
        'name': where(.prefix, ['50%']),
      });
      expect(prefix.sql, 'substr(name, 1, length(?)) = ?');
      expect(prefix.params, ['50%', '50%']);
    });

    test('a flag and a time become integers', () {
      final at = DateTime.utc(2026, 12, 10);
      final both = filter({
        'active': where(.eq, [true]),
        'note': where(.lt, [at]),
      });
      expect(both.params, [1, at.microsecondsSinceEpoch]);
    });

    test('a filter with no column, or an operator that a JSON array cannot use, is a Fail', () {
      expect(
        SqliteFilter.of({
          'missing': where(.eq, ['x']),
        }, columns: SqliteFilterTest.columns),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        SqliteFilter.of({
          'tag': where(.gt, ['x']),
        }, columns: SqliteFilterTest.columns),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
    });
  });

  group('on SQLite', () {
    late Directory dir;
    late SqliteDatabase db;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('cadence_sqlite_filter_');
      db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
      await db.writer.script('''
CREATE TABLE items (id TEXT PRIMARY KEY, status TEXT NOT NULL, price_minor INTEGER NOT NULL, name TEXT NOT NULL,
  note TEXT, tags TEXT NOT NULL, active INTEGER NOT NULL);
INSERT INTO items VALUES ('a', 'draft', 150, '50% off', NULL, '["red"]', 1),
  ('b', 'published', 999, '50 percent', 'n', '["red","blue"]', 0),
  ('c', 'published', 2000, 'Other', NULL, '[]', 1);''');
    });
    tearDownAll(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<List<String>> ids(Map<String, Filter<Object?>?> filters) async {
      final parts = filter(filters);
      final result = await db.read('SELECT id FROM items WHERE ${parts.sql} ORDER BY id', parts.params);
      return [for (final row in result.valueOrNull?.rows ?? const <Map<String, Object?>>[]) '${row['id'] ?? ''}'];
    }

    test('the conditions select the rows', () async {
      expect(await ids({}), ['a', 'b', 'c']);
      expect(
        await ids({
          'status': where(.eq, [Status.published]),
          'price': where(.lt, ['10']),
        }),
        ['b'],
      );
      expect(
        await ids({
          'name': where(.prefix, ['50%']),
        }),
        ['a'],
      );
      expect(await ids({'note': where<String>(.exists, [], exists: false)}), ['a', 'c']);
      expect(
        await ids({
          'active': where(.eq, [true]),
        }),
        ['a', 'c'],
      );
      expect(
        await ids({
          'status': where(.in_, [Status.draft, Status.published]),
        }),
        ['a', 'b', 'c'],
      );
    });

    test('a prefix keeps the case of the letters, and LIKE characters are text', () async {
      expect(
        await ids({
          'name': where(.prefix, ['other']),
        }),
        isEmpty,
      );
      expect(
        await ids({
          'name': where(.prefix, ['Oth']),
        }),
        ['c'],
      );
      expect(
        await ids({
          'name': where(.prefix, ['50_']),
        }),
        isEmpty,
      );
    });

    test('a JSON array column contains, does not contain, or contains one of the values', () async {
      expect(
        await ids({
          'tag': where(.eq, ['blue']),
        }),
        ['b'],
      );
      expect(
        await ids({
          'tag': where(.ne, ['blue']),
        }),
        ['a', 'c'],
      );
      expect(
        await ids({
          'tag': where(.in_, ['blue', 'green']),
        }),
        ['b'],
      );
    });

    test('ne on a JSON array column drops a row with a NULL column, as the plain ne does', () async {
      await db.writer.script(
        'CREATE TABLE notes (id TEXT PRIMARY KEY, tags TEXT);'
        ' INSERT INTO notes VALUES (\'x\', NULL), (\'y\', \'["red"]\');',
      );
      final parts = filter({
        'tag': where(.ne, ['blue']),
      });
      final result = await db.read('SELECT id FROM notes WHERE ${parts.sql} ORDER BY id', parts.params);
      expect([for (final row in result.valueOrNull!.rows) row['id']], ['y']);
    });
  });
}
