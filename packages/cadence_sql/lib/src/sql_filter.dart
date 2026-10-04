/// The SQL condition of the filters of a list endpoint.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The column of a filter.
///
/// The [name] is the SQL text of the column, for example `supplier_id`. The [param] function changes a value of
/// the filter into a parameter of the query, for example a money text into minor units. The default gives the name
/// of an `Enum`, and each other value with no change. Make sure that [param] does not throw. The contract of the
/// filter parsed the value before.
final class FilterColumn {
  /// Makes the column [name] of a single value.
  const FilterColumn(this.name, {this.param}) : array = false;

  /// Makes the column [name] of an SQL array, for example `tags text[]`.
  ///
  /// On an array column, `eq` is true if the array contains the value, `ne` is true if it does not, and `in` is
  /// true if the array contains one of the values (`&&`).
  const FilterColumn.array(this.name, {this.param}) : array = true;

  /// The SQL text of the column.
  final String name;

  /// Whether the column is an SQL array.
  final bool array;

  /// Changes a value of the filter into a parameter of the query, or `null` for the default.
  final Object? Function(Object? value)? param;
}

/// The SQL condition of the filters of a request, with `?` placeholders.
///
/// Put [sql] in the `WHERE` clause, and give [params] in the same order. Use the placeholders with
/// `Sql.indexed(sql, substitution: '?')`. If there is also a `Keyset`, put the filter before its boundary:
///
/// ```dart
/// final where = SqlFilter.of({'status': filter.status, 'tag': filter.tag}, columns: {
///   'status': const FilterColumn('status'),
///   'tag': const FilterColumn.array('tags'),
/// });
/// // 'select … where ${where.sql} and ${keyset.boundary} …', [...where.params, ...keyset.params]
/// ```
///
/// Each condition of each filter must be true. A filter that is `null` adds no condition. The operators become:
///
/// | Operator | SQL | On an array column |
/// |---|---|---|
/// | `eq`, `ne` | `a = ?`, `a <> ?` | `? = ANY(a)`, `NOT (? = ANY(a))` |
/// | `gt`, `gte`, `lt`, `lte` | `a > ?`, `a >= ?`, `a < ?`, `a <= ?` | not available |
/// | `in` | `a IN (?, ?)` | `a && ARRAY[?, ?]` |
/// | `prefix` | `a LIKE ? ESCAPE '\'` | not available |
/// | `exists` | `a IS NOT NULL`, or `a IS NULL` for `false` | the same |
final class SqlFilter {
  const SqlFilter._(this.sql, this.params);

  /// Makes the condition of the [filters], by the name of the field, with the [columns] of the fields.
  ///
  /// The result is `Fail` with `Unexpected` if a filter has no column, or if an array column has an operator that
  /// it cannot use. The result is `Pass` in each other case. This function does not throw.
  static Checked<SqlFilter> of(Map<String, Filter<Object?>?> filters, {required Map<String, FilterColumn> columns}) {
    final terms = <String>[];
    final params = <Object?>[];
    final problems = <String>[];
    for (final MapEntry(key: field, value: filter) in filters.entries) {
      if (filter == null) continue;
      final column = columns[field];
      if (column == null) {
        problems.add('the filter $field has no column');
        continue;
      }
      for (final condition in filter.conditions) {
        final values = [for (final value in condition.values) (column.param ?? _default)(value)];
        final term = column.array ? _arrayTerm(column.name, condition, values) : _term(column.name, condition, values);
        if (term == null) {
          problems.add('the array column of $field cannot use ${condition.op.wire}');
          continue;
        }
        terms.add(term);
        params.addAll(condition.op == FilterOp.prefix ? ['${_escape('${values.single}')}%'] : values);
      }
    }
    if (problems.isNotEmpty) {
      return Fail(Issues.single(Unexpected(StateError('SqlFilter: ${problems.join('; ')}.'))));
    }
    return Pass(SqlFilter._(terms.isEmpty ? 'TRUE' : terms.join(' AND '), List.unmodifiable(params)));
  }

  /// No filter: the condition is `TRUE`, with no parameters.
  static const none = SqlFilter._('TRUE', []);

  /// The condition, for example `status IN (?, ?) AND price_minor >= ?`. With no condition, it is `TRUE`.
  final String sql;

  /// The parameters of [sql], in the order of its `?` placeholders.
  final List<Object?> params;

  static String? _term(String column, Condition<Object?> condition, List<Object?> values) => switch (condition.op) {
    FilterOp.eq => '$column = ?',
    FilterOp.ne => '$column <> ?',
    FilterOp.gt => '$column > ?',
    FilterOp.gte => '$column >= ?',
    FilterOp.lt => '$column < ?',
    FilterOp.lte => '$column <= ?',
    FilterOp.in_ => '$column IN (${_marks(values.length)})',
    FilterOp.prefix => "$column LIKE ? ESCAPE '\\'",
    FilterOp.exists => _exists(column, condition),
  };

  static String? _arrayTerm(String column, Condition<Object?> condition, List<Object?> values) =>
      switch (condition.op) {
        FilterOp.eq => '? = ANY($column)',
        FilterOp.ne => 'NOT (? = ANY($column))',
        FilterOp.in_ => '$column && ARRAY[${_marks(values.length)}]',
        FilterOp.exists => _exists(column, condition),
        FilterOp.gt || FilterOp.gte || FilterOp.lt || FilterOp.lte || FilterOp.prefix => null,
      };

  static String _exists(String column, Condition<Object?> condition) =>
      condition.exists ?? true ? '$column IS NOT NULL' : '$column IS NULL';

  static String _marks(int count) => List.filled(count, '?').join(', ');

  /// Puts `\` before each `\`, `%` and `_`, so that `LIKE` compares them as text.
  static String _escape(String text) => text.replaceAllMapped(RegExp(r'[\\%_]'), (match) => '\\${match[0]}');

  static Object? _default(Object? value) => value is Enum ? value.name : value;
}
