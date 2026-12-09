@Timeout(Duration(minutes: 3))
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

enum Status { draft, published }

const columns = {
  'status': PgFilterColumn('status'),
  'price': PgFilterColumn('price_minor', param: _minor),
  'name': PgFilterColumn('name'),
  'note': PgFilterColumn('note'),
  'tag': PgFilterColumn.array('tags'),
  'size': PgFilterColumn.array('sizes', elementType: 'integer'),
};

/// The minor units of a money text, for example `'1.50'` gives `150`.
Object? _minor(Object? value) => (double.parse('$value') * 100).round();

Filter<V> where<V>(FilterOp op, List<V> values, {bool? exists}) => Filter([Condition(op, values, exists: exists)]);

PgFilter filter(Map<String, Filter<Object?>?> filters) => PgFilter.of(filters, columns: columns).valueOrNull!;

void main() {
  group('the SQL condition', () {
    test('no filter is TRUE with no parameters', () {
      expect(filter({}).sql, 'TRUE');
      expect(filter({'status': null}).params, isEmpty);
      expect(PgFilter.none.sql, 'TRUE');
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

    for (final (op, sql) in [
      (FilterOp.eq, 'name = ?'),
      (FilterOp.ne, 'name <> ?'),
      (FilterOp.gt, 'name > ?'),
      (FilterOp.lte, 'name <= ?'),
      (FilterOp.prefix, r"name LIKE ? ESCAPE '\'"),
    ]) {
      test('the operator ${op.name} on a column is $sql', () {
        expect(
          filter({
            'name': where(op, ['a']),
          }).sql,
          sql,
        );
      });
    }

    for (final (exists, sql) in [(true, 'note IS NOT NULL'), (false, 'note IS NULL')]) {
      test('exists $exists on a column is $sql', () {
        expect(filter({'note': where<String>(.exists, [], exists: exists)}).sql, sql);
      });
    }

    test('a prefix escapes %, _ and \\, and ends with %', () {
      expect(
        filter({
          'name': where(.prefix, [r'50%_a\b']),
        }).params,
        [r'50\%\_a\\b%'],
      );
    });

    for (final (name, filters, sql) in <(String, Map<String, Filter<Object?>>, String)>[
      (
        'eq',
        {
          'tag': where(.eq, ['red']),
        },
        '? = ANY(tags)',
      ),
      (
        'ne',
        {
          'tag': where(.ne, ['red']),
        },
        'NOT (? = ANY(array_remove(tags, NULL)))',
      ),
      (
        'in of texts',
        {
          'tag': where(.in_, ['red', 'blue']),
        },
        'tags && ARRAY[?, ?]::text[]',
      ),
      (
        'in of integers',
        {
          'size': where(.in_, [1, 2]),
        },
        'sizes && ARRAY[?, ?]::integer[]',
      ),
    ]) {
      test('$name on an array column is $sql', () {
        expect(filter(filters).sql, sql);
      });
    }

    for (final (name, filters, filterColumns) in <(String, Map<String, Filter<Object?>>, Map<String, PgFilterColumn>)>[
      (
        'a filter with no column',
        {
          'other': where(.eq, ['s']),
        },
        columns,
      ),
      (
        'an operator that an array cannot use',
        {
          'tag': where(.prefix, ['re']),
        },
        columns,
      ),
      (
        'an element type that is not a type name',
        {
          'tag': where(.in_, ['re']),
        },
        {'tag': const PgFilterColumn.array('tags', elementType: 'text[]; DROP TABLE items')},
      ),
    ]) {
      test('$name is a Fail', () {
        expect(PgFilter.of(filters, columns: filterColumns), isFail(hasIssue(code: 'cadence.unexpected')));
      });
    }
  });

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

    runFilterConformance('PgFilter', () => PgFilterUnderTest.of(pool));

    test('in on an integer[] column selects the rows with one of the values', () async {
      await pool.pool.execute('CREATE TABLE sized (id text PRIMARY KEY, sizes integer[] NOT NULL)');
      await pool.pool.execute("INSERT INTO sized VALUES ('a', '{1}'), ('b', '{2,3}'), ('c', '{}')");
      final parts = filter({
        'size': where(.in_, [3, 9]),
      });

      final rows = await pool.pool.execute(
        Sql.indexed('SELECT id FROM sized WHERE ${parts.sql} ORDER BY id', substitution: '?'),
        parameters: parts.params,
      );

      expect(rows.map((row) => row[0]), ['b']);
    });
  });
}

/// The rows of the filter suite in a table of Postgres.
final class PgFilterUnderTest implements FilterUnderTest {
  PgFilterUnderTest._(this._pool);

  final PgPool _pool;

  /// Makes the table `items` with [filterRows] in it.
  static Future<PgFilterUnderTest> of(PgPool pool) async {
    await pool.pool.execute(
      'CREATE TABLE items (id text PRIMARY KEY, status text NOT NULL, price_minor int NOT NULL, name text NOT NULL, '
      'note text, tags text[] NOT NULL)',
    );
    for (final row in filterRows) {
      await pool.pool.execute(
        Sql.indexed('INSERT INTO items VALUES (?, ?, ?, ?, ?, ?)', substitution: '?'),
        parameters: [row.id, row.status, row.priceMinor, row.name, row.note, TypedValue(Type.textArray, row.tags)],
      );
    }
    return PgFilterUnderTest._(pool);
  }

  @override
  Future<Checked<List<String>>> idsOf(Map<String, Filter<Object?>?> filters) async {
    final parts = filter(filters);
    final rows = await _pool.pool.execute(
      Sql.indexed('SELECT id FROM items WHERE ${parts.sql} ORDER BY id', substitution: '?'),
      parameters: parts.params,
    );
    return Pass([for (final row in rows) row[0]! as String]);
  }

  @override
  Future<void> close() async => _pool.pool.execute('DROP TABLE items');
}
