import 'dart:convert';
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

  runFilterConformance('SqliteFilter', SqliteFilterUnderTest.open);

  group('on SQLite', () {
    late Directory dir;
    late SqliteDatabase db;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('cadence_sqlite_filter_');
      db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    });
    tearDownAll(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<List<Object?>> ids(String table, Map<String, Filter<Object?>?> filters) async {
      final parts = filter(filters);
      final result = await db.read('SELECT id FROM $table WHERE ${parts.sql} ORDER BY id', parameters: parts.params);
      return [for (final row in result.valueOrNull!.rows) row['id']];
    }

    test('eq true on a flag selects the rows with 1', () async {
      await db.writer.script(
        'CREATE TABLE flags (id TEXT PRIMARY KEY, active INTEGER NOT NULL);'
        " INSERT INTO flags VALUES ('a', 1), ('b', 0), ('c', 1);",
      );

      expect(
        await ids('flags', {
          'active': where(.eq, [true]),
        }),
        ['a', 'c'],
      );
    });

    test('ne on a JSON array column drops a row with a NULL column, as the plain ne does', () async {
      await db.writer.script(
        'CREATE TABLE notes (id TEXT PRIMARY KEY, tags TEXT);'
        ' INSERT INTO notes VALUES (\'x\', NULL), (\'y\', \'["red"]\');',
      );

      expect(
        await ids('notes', {
          'tag': where(.ne, ['blue']),
        }),
        ['y'],
      );
    });
  });
}

/// The rows of the filter suite in a table of a new SQLite file. The tags are a JSON array.
final class SqliteFilterUnderTest implements FilterUnderTest {
  SqliteFilterUnderTest._(this._dir, this._db);

  final Directory _dir;
  final SqliteDatabase _db;

  /// Makes the table `items` with [filterRows] in it, in a new file.
  static Future<SqliteFilterUnderTest> open() async {
    final dir = await Directory.systemTemp.createTemp('cadence_sqlite_filter_');
    final db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.execute(
      'CREATE TABLE items (id TEXT PRIMARY KEY, status TEXT NOT NULL, price_minor INTEGER NOT NULL, '
      'name TEXT NOT NULL, note TEXT, tags TEXT NOT NULL)',
    );
    for (final row in filterRows) {
      await db.writer.execute(
        'INSERT INTO items VALUES (?, ?, ?, ?, ?, ?)',
        parameters: [
          row.id,
          row.status,
          row.priceMinor,
          row.name,
          row.note,
          jsonEncode(row.tags),
        ],
      );
    }
    return SqliteFilterUnderTest._(dir, db);
  }

  @override
  Future<Checked<List<String>>> idsOf(Map<String, Filter<Object?>?> filters) async {
    final parts = filter(filters);
    final result = await _db.read('SELECT id FROM items WHERE ${parts.sql} ORDER BY id', parameters: parts.params);
    return result.map((rows) => [for (final row in rows.rows) '${row['id'] ?? ''}']);
  }

  @override
  Future<void> close() async {
    await _db.close();
    await _dir.delete(recursive: true);
  }
}
