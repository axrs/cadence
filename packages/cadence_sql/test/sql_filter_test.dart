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
  'status': FilterColumn('status'),
  'price': FilterColumn('price_minor', param: _minor),
  'name': FilterColumn('name'),
  'note': FilterColumn('note'),
  'tag': FilterColumn.array('tags'),
  'size': FilterColumn.array('sizes', elementType: 'integer'),
};

/// The minor units of a money text, for example `'1.50'` gives `150`.
Object? _minor(Object? value) => (double.parse('$value') * 100).round();

Filter<V> where<V>(FilterOp op, List<V> values, {bool? exists}) => Filter([Condition(op, values, exists: exists)]);

SqlFilter filter(Map<String, Filter<Object?>?> filters) => SqlFilter.of(filters, columns: columns).valueOrNull!;

void main() {
  group('the SQL condition', () {
    test('no filter is TRUE with no parameters', () {
      expect(filter({}).sql, 'TRUE');
      expect(filter({'status': null}).params, isEmpty);
      expect(SqlFilter.none.sql, 'TRUE');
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

    test('each operator on a column', () {
      for (final (op, sql) in [
        (FilterOp.eq, 'name = ?'),
        (FilterOp.ne, 'name <> ?'),
        (FilterOp.gt, 'name > ?'),
        (FilterOp.lte, 'name <= ?'),
        (FilterOp.prefix, r"name LIKE ? ESCAPE '\'"),
      ]) {
        expect(
          filter({
            'name': where(op, ['a']),
          }).sql,
          sql,
        );
      }
      expect(filter({'note': where<String>(.exists, [], exists: true)}).sql, 'note IS NOT NULL');
      expect(filter({'note': where<String>(.exists, [], exists: false)}).sql, 'note IS NULL');
    });

    test('a prefix escapes %, _ and \\, and ends with %', () {
      expect(
        filter({
          'name': where(.prefix, [r'50%_a\b']),
        }).params,
        [r'50\%\_a\\b%'],
      );
    });

    test('an array column uses ANY and &&', () {
      expect(
        filter({
          'tag': where(.eq, ['red']),
        }).sql,
        '? = ANY(tags)',
      );
      expect(
        filter({
          'tag': where(.ne, ['red']),
        }).sql,
        'NOT (? = ANY(array_remove(tags, NULL)))',
      );
      expect(
        filter({
          'tag': where(.in_, ['red', 'blue']),
        }).sql,
        'tags && ARRAY[?, ?]::text[]',
      );
      expect(
        filter({
          'size': where(.in_, [1, 2]),
        }).sql,
        'sizes && ARRAY[?, ?]::integer[]',
      );
    });

    test('a filter with no column, or an operator that an array cannot use, is a Fail', () {
      expect(
        SqlFilter.of({
          'other': where(.eq, ['s']),
        }, columns: columns),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        SqlFilter.of({
          'tag': where(.prefix, ['re']),
        }, columns: columns),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
      expect(
        SqlFilter.of(
          {
            'tag': where(.in_, ['re']),
          },
          columns: {'tag': const FilterColumn.array('tags', elementType: 'text[]; DROP TABLE items')},
        ),
        isFail(hasIssue(code: 'cadence.unexpected')),
      );
    });
  });

  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late PgPool pool;

    setUpAll(() async {
      container = await PostgresContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 2, sslMode: .disable);
      await pool.pool.execute(
        'CREATE TABLE items (id text PRIMARY KEY, status text NOT NULL, price_minor int NOT NULL, name text NOT NULL, '
        'note text, tags text[] NOT NULL, sizes integer[] NOT NULL)',
      );
      await pool.pool.execute(
        "INSERT INTO items VALUES ('a', 'draft', 150, '50% off', NULL, '{red}', '{1}'), "
        "('b', 'published', 999, '50 percent', 'n', '{red,blue}', '{2,3}'), "
        "('c', 'published', 2000, 'other', NULL, '{}', '{}')",
      );
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    Future<List<String>> ids(Map<String, Filter<Object?>?> filters) async {
      final parts = filter(filters);
      final rows = await pool.pool.execute(
        Sql.indexed('SELECT id FROM items WHERE ${parts.sql} ORDER BY id', substitution: '?'),
        parameters: parts.params,
      );
      return [for (final row in rows) row[0]! as String];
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
      expect(
        await ids({
          'status': where(.in_, [Status.draft, Status.published]),
        }),
        ['a', 'b', 'c'],
      );
      expect(
        await ids({
          'size': where(.in_, [3, 9]),
        }),
        ['b'],
        reason: 'in on an integer[] column',
      );
    });
  });
}
