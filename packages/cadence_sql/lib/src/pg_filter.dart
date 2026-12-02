/// The SQL condition of the filters of a list endpoint.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The column of a filter.
///
/// The [name] is the SQL text of the column, for example `supplier_id`. The function `param` changes a value of
/// the filter into a parameter of the query, for example a money text into minor units. The default gives the name
/// of an `Enum`, and each other value with no change. Make sure that `param` does not throw. The contract of the
/// filter parsed the value before.
final class PgFilterColumn {
  /// Makes the column [name] of a single value.
  const PgFilterColumn(this.name, {Object? Function(Object? value)? param})
    : array = false,
      elementType = null,
      _paramBuilder = param;

  /// Makes the column [name] of an SQL array, for example `tags text[]`.
  ///
  /// On an array column, `eq` is true if the array contains the value, and `ne` is true if it does not. `in` is
  /// true if the array contains one of the values (`&&`).
  ///
  /// The [elementType] is the SQL type of an item of the array, for example `integer` for `sizes integer[]`. The
  /// default is `text`. Postgres needs it for `in`. A parameter with no type gives a `text[]`, and `integer[] &&
  /// text[]` is not a valid operator.
  const PgFilterColumn.array(this.name, {Object? Function(Object? value)? param, String this.elementType = 'text'})
    : array = true,
      _paramBuilder = param;

  /// The SQL text of the column.
  final String name;

  /// Whether the column is an SQL array.
  final bool array;

  /// The SQL type of an item of an array column, or `null` for a column of a single value.
  final String? elementType;

  final Object? Function(Object? value)? _paramBuilder;

  /// Changes the [value] of a filter into a parameter of the query.
  Object? paramOf(Object? value) => switch (_paramBuilder) {
    final param? => param(value),
    null => value is Enum ? value.name : value,
  };
}

/// The SQL condition of the filters of a request, with `?` placeholders.
///
/// Put [sql] in the `WHERE` clause, and give [params] in the same order. Use the placeholders with
/// `Sql.indexed(sql, substitution: '?')`. If there is also a `PgKeyset`, put the filter before its boundary:
///
/// ```dart
/// final where = PgFilter.of({'status': filter.status, 'tag': filter.tag}, columns: {
///   'status': const PgFilterColumn('status'),
///   'tag': const PgFilterColumn.array('tags'),
/// });
/// // 'select … where ${where.sql} and ${keyset.boundary} …', [...where.params, ...keyset.params]
/// ```
///
/// Each condition of each filter must be true. A filter that is `null` adds no condition. The operators become:
///
/// | Operator | SQL | On an array column |
/// |---|---|---|
/// | `eq`, `ne` | `a = ?`, `a <> ?` | `? = ANY(a)`, `NOT (? = ANY(array_remove(a, NULL)))` |
/// | `gt`, `gte`, `lt`, `lte` | `a > ?`, `a >= ?`, `a < ?`, `a <= ?` | not available |
/// | `in` | `a IN (?, ?)` | `a && ARRAY[?, ?]::text[]` |
/// | `prefix` | `a LIKE ? ESCAPE '\'` | not available |
/// | `exists` | `a IS NOT NULL`, or `a IS NULL` for `false` | the same |
final class PgFilter {
  const PgFilter._(this.sql, this.params);

  /// Makes the condition of the [filters], by the name of the field, with the [columns] of the fields.
  ///
  /// The result is `Fail` with `Unexpected` in these conditions:
  ///
  /// - a filter has no column;
  /// - an array column has an operator that it cannot use;
  /// - the element type of an array column is not an SQL type name.
  ///
  /// The result is `Pass` in each other case. This function does not throw.
  static Checked<PgFilter> of(Map<String, Filter<Object?>?> filters, {required Map<String, PgFilterColumn> columns}) {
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
  static const none = PgFilter._('TRUE', []);

  /// The condition, for example `status IN (?, ?) AND price_minor >= ?`. With no condition, it is `TRUE`.
  final String sql;

  /// The parameters of [sql], in the order of its `?` placeholders.
  final List<Object?> params;

  static String? _term(String column, Condition<Object?> condition, List<Object?> values) => switch (condition.op) {
    .eq => '$column = ?',
    .ne => '$column <> ?',
    .gt => '$column > ?',
    .gte => '$column >= ?',
    .lt => '$column < ?',
    .lte => '$column <= ?',
    .in_ => '$column IN (${_marks(values.length)})',
    .prefix => "$column LIKE ? ESCAPE '\\'",
    .exists => _exists(column, condition),
  };

  /// The SQL type name of an item of an array: words, with a schema in front if necessary, for example
  /// `double precision` or `public.mood`.
  static final _sqlType = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*( [A-Za-z_][A-Za-z0-9_]*)*(\.[A-Za-z_][A-Za-z0-9_]*)?$');

  static String? _arrayTerm(
    String column,
    Condition<Object?> condition,
    List<Object?> values, {
    required String elementType,
  }) => switch (condition.op) {
    .eq => '? = ANY($column)',
    // Remove the `NULL` items first. Else `? = ANY(a)` is `NULL` for a row with a `NULL` item, and the row is lost.
    .ne => 'NOT (? = ANY(array_remove($column, NULL)))',
    .in_ => '$column && ARRAY[${_marks(values.length)}]::$elementType[]',
    .exists => _exists(column, condition),
    .gt || .gte || .lt || .lte || .prefix => null,
  };

  static String _exists(String column, Condition<Object?> condition) =>
      (condition.exists ?? true) ? '$column IS NOT NULL' : '$column IS NULL';

  static String _marks(int count) => List.filled(count, '?').join(', ');

  /// Puts `\` before each `\`, `%` and `_`, so that `LIKE` compares them as text.
  static String _escape(String text) => text.replaceAllMapped(_wildcard, (match) => '\\${match[0] ?? ''}');

  /// The characters that `LIKE` reads as a wildcard or an escape.
  static final _wildcard = RegExp(r'[\\%_]');
}

/// The old name of [PgFilterColumn].
@Deprecated('Use PgFilterColumn. This name goes away in a later version.')
typedef FilterColumn = PgFilterColumn;

/// The old name of [PgFilter].
@Deprecated('Use PgFilter. This name goes away in a later version.')
typedef SqlFilter = PgFilter;

/// Collects the terms, the parameters and the problems of the filters of a [PgFilter].
final class _FilterBuilder {
  /// The SQL condition of each filter condition.
  final terms = <String>[];

  /// The parameters of the terms, in their sequence.
  final params = <Object?>[];

  /// The problems of the filters.
  final problems = <String>[];

  /// Adds a term for each condition of the [filter] of the [field] on the [column].
  void addAll(String field, PgFilterColumn column, Filter<Object?> filter) {
    for (final condition in filter.conditions) {
      final values = [for (final value in condition.values) column.paramOf(value)];
      if (column.elementType case final type? when !PgFilter._sqlType.hasMatch(type)) {
        problems.add('the element type of $field is not an SQL type name: $type');
        continue;
      }
      final term = column.array
          ? PgFilter._arrayTerm(column.name, condition, values, elementType: column.elementType ?? 'text')
          : PgFilter._term(column.name, condition, values);
      if (term == null) {
        problems.add('the array column of $field cannot use ${condition.op.wire}');
        continue;
      }
      terms.add(term);
      params.addAll(condition.op == .prefix ? ['${PgFilter._escape('${values.single ?? ''}')}%'] : values);
    }
  }

  /// Gives the filter of the terms, or a `Fail` with each problem.
  Checked<PgFilter> result() {
    if (problems.isNotEmpty) {
      return Fail(Issues.single(Unexpected(StateError('PgFilter: ${problems.join('; ')}.'))));
    }
    return Pass(PgFilter._(terms.isEmpty ? 'TRUE' : terms.join(' AND '), List.unmodifiable(params)));
  }
}
