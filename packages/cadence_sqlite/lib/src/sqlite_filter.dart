/// The SQL condition of the filters of a list endpoint, in the SQL of SQLite.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The SQL condition of the filters of a request, with `?` placeholders.
///
/// Put [sql] in the `WHERE` clause, and give [params] in the same order, the same as `SqliteTx.execute`. If there
/// is also a `SqliteKeyset`, put the filter before its boundary:
///
/// ```dart
/// final where = SqliteFilter.of({'status': filter.status, 'tag': filter.tag}, columns: {
///   'status': const SqliteFilterColumn('status'),
///   'tag': const SqliteFilterColumn.json('tags'),
/// });
/// // 'SELECT … WHERE ${where.sql} AND ${keyset.boundary} …', [...where.params, ...keyset.params]
/// ```
///
/// Each condition of each filter must be true. A filter that is `null` adds no condition. The operators become:
///
/// | Operator | SQL | On a JSON array column |
/// |---|---|---|
/// | `eq`, `ne` | `a = ?`, `a <> ?` | `EXISTS` and `NOT EXISTS` of the value in `json_each(a)` |
/// | `gt`, `gte`, `lt`, `lte` | `a > ?`, `a >= ?`, `a < ?`, `a <= ?` | not available |
/// | `in` | `a IN (?, ?)` | `EXISTS` of one of the values in `json_each(a)` |
/// | `prefix` | `substr(a, 1, length(?)) = ?` | not available |
/// | `exists` | `a IS NOT NULL`, or `a IS NULL` for `false` | the same |
///
/// A `prefix` does not use `LIKE`, because `LIKE` of SQLite ignores the case of ASCII letters. Thus the comparison
/// is the same as "starts with" in Dart. An index on the column does not make a `prefix` faster.
final class SqliteFilter {
  const SqliteFilter._(this.sql, this.params);

  /// Makes the condition of the [filters], by the name of the field, with the [columns] of the fields.
  ///
  /// The result is `Fail` with `Unexpected` if a filter has no column, or if a JSON array column has an operator
  /// that it cannot use. The result is `Pass` in each other case. This function does not throw.
  static Checked<SqliteFilter> of(
    Map<String, Filter<Object?>?> filters, {
    required Map<String, SqliteFilterColumn> columns,
  }) {
    final builder = _FilterBuilder();
    for (final MapEntry(key: field, value: filter) in filters.entries) {
      if (filter == null) continue;
      if (columns[field] case final column?) {
        builder.addAll(field, column, filter);
      } else {
        builder.problems.add('the filter $field has no column');
      }
    }
    return builder.result();
  }

  /// No filter: the condition is `TRUE`, with no parameters.
  static const none = SqliteFilter._('TRUE', []);

  /// The condition, for example `status IN (?, ?) AND price_minor >= ?`. With no condition, it is `TRUE`.
  final String sql;

  /// The parameters of [sql], in the order of its `?` placeholders.
  final List<Object?> params;

  static String _term(String column, Condition<Object?> condition, List<Object?> values) => switch (condition.op) {
    .eq => '$column = ?',
    .ne => '$column <> ?',
    .gt => '$column > ?',
    .gte => '$column >= ?',
    .lt => '$column < ?',
    .lte => '$column <= ?',
    .in_ => '$column IN (${_marks(values.length)})',
    .prefix => 'substr($column, 1, length(?)) = ?',
    .exists => _exists(column, condition),
  };

  static String? _jsonTerm(String column, Condition<Object?> condition, List<Object?> values) => switch (condition.op) {
    .eq => 'EXISTS (SELECT 1 FROM json_each($column) WHERE value = ?)',
    // A `NULL` column drops the row, as the plain `ne` and the `ne` of Postgres do.
    .ne => '$column IS NOT NULL AND NOT EXISTS (SELECT 1 FROM json_each($column) WHERE value = ?)',
    .in_ => 'EXISTS (SELECT 1 FROM json_each($column) WHERE value IN (${_marks(values.length)}))',
    .exists => _exists(column, condition),
    .gt || .gte || .lt || .lte || .prefix => null,
  };

  static String _exists(String column, Condition<Object?> condition) =>
      (condition.exists ?? true) ? '$column IS NOT NULL' : '$column IS NULL';

  static String _marks(int count) => List.filled(count, '?').join(', ');

  @override
  String toString() => 'SqliteFilter($sql)';
}

/// The column of a filter.
///
/// The [name] is the SQL text of the column, for example `supplier_id`. The function `param` changes a value of the
/// filter into a parameter of the query, for example a money text into minor units. The contract of the filter
/// parsed the value before. Make sure that `param` does not throw.
///
/// The default gives:
///
/// - the name of an `Enum`;
/// - `1` or `0` for a flag, because SQLite keeps a flag as an integer;
/// - the microseconds since 1970 in UTC for a `DateTime`, the same as the tables of this package;
/// - each other value with no change.
final class SqliteFilterColumn {
  /// Makes the column [name] of a single value.
  const SqliteFilterColumn(this.name, {Object? Function(Object? value)? param}) : json = false, _paramBuilder = param;

  /// Makes the column [name] that keeps a JSON array as text, for example `tags TEXT` with `["red","blue"]`.
  ///
  /// On a JSON array column, `eq` is true if the array contains the value, and `ne` is true if it does not. `in` is
  /// true if the array contains one of the values.
  const SqliteFilterColumn.json(this.name, {Object? Function(Object? value)? param})
    : json = true,
      _paramBuilder = param;

  /// The SQL text of the column.
  final String name;

  /// Whether the column keeps a JSON array.
  final bool json;

  final Object? Function(Object? value)? _paramBuilder;

  /// Changes the [value] of a filter into a parameter of the query.
  Object? paramOf(Object? value) => switch (_paramBuilder) {
    final param? => param(value),
    null => switch (value) {
      final Enum named => named.name,
      final bool flag => flag ? 1 : 0,
      final DateTime at => at.toUtc().microsecondsSinceEpoch,
      _ => value,
    },
  };

  @override
  String toString() => 'SqliteFilterColumn($name)';
}

/// Collects the terms, the parameters and the problems of the filters of a [SqliteFilter].
final class _FilterBuilder {
  /// The SQL condition of each filter condition.
  final terms = <String>[];

  /// The parameters of the terms, in their sequence.
  final params = <Object?>[];

  /// The problems of the filters.
  final problems = <String>[];

  /// Adds a term for each condition of the [filter] of the [field] on the [column].
  void addAll(String field, SqliteFilterColumn column, Filter<Object?> filter) {
    for (final condition in filter.conditions) {
      final values = [for (final value in condition.values) column.paramOf(value)];
      final term = column.json
          ? SqliteFilter._jsonTerm(column.name, condition, values)
          : SqliteFilter._term(column.name, condition, values);
      if (term == null) {
        problems.add('the JSON array column of $field cannot use ${condition.op.wire}');
        continue;
      }
      terms.add(term);
      params.addAll(condition.op == .prefix ? _prefixParams(values) : values);
    }
  }

  /// Gives the two parameters of a prefix condition: the text of the first value, two times.
  static List<Object?> _prefixParams(List<Object?> values) {
    final text = values.firstOrNull?.toString() ?? '';
    return [text, text];
  }

  /// Gives the filter of the terms, or a `Fail` with each problem.
  Checked<SqliteFilter> result() {
    if (problems.isNotEmpty) {
      return Fail(Issues.single(Unexpected(StateError('SqliteFilter: ${problems.join('; ')}.'))));
    }
    return Pass(SqliteFilter._(terms.isEmpty ? 'TRUE' : terms.join(' AND '), List.unmodifiable(params)));
  }
}
