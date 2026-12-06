/// The filters of a list endpoint: `filter[name][op]=value` in the query.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../rules/object_rule.dart';
import '../rules/rule_support.dart';
import '../rules/value_rules.dart';
import '../schema.dart';

/// An operator of a filter, for example `gte` in `filter[price][gte]=10`.
enum FilterOp {
  /// Equal to the value. `filter[status]=published` is the same as `filter[status][eq]=published`.
  eq('eq'),

  /// Not equal to the value.
  ne('ne'),

  /// Greater than the value.
  gt('gt'),

  /// Greater than or equal to the value.
  gte('gte'),

  /// Less than the value.
  lt('lt'),

  /// Less than or equal to the value.
  lte('lte'),

  /// Equal to one of the values. The query gives the values as a comma-separated list.
  in_('in'),

  /// Starts with the value.
  prefix('prefix'),

  /// The field has a value (`true`) or has no value (`false`).
  exists('exists');

  const FilterOp(this.wire);

  /// The name in the query, for example `in`.
  final String wire;

  /// The operator with the name [wire], or `null`.
  static FilterOp? byWire(String wire) => values.where((op) => op.wire == wire).firstOrNull;
}

/// The conditions of one filter field. `filter[price][gte]=10&filter[price][lte]=50` is one filter with two
/// conditions.
final class Filter<V> {
  /// Makes a filter with the [conditions].
  const Filter(this.conditions);

  /// The conditions, in the sequence of the query.
  final List<Condition<V>> conditions;

  @override
  String toString() => 'Filter(${conditions.join(', ')})';
}

/// One condition of a filter: an operator and its values.
final class Condition<V> {
  /// Makes a condition. The [values] are one value, or the values of `in`. For `exists`, give [exists].
  const Condition(this.op, this.values, {this.exists});

  /// The operator.
  final FilterOp op;

  /// The values. For `in`, each value of the list. For `exists`, no value.
  final List<V> values;

  /// For `exists`, whether the field must have a value. For other operators, `null`.
  final bool? exists;

  /// The one value of the condition. Do not use it for `in` or `exists`.
  V get value => values.single;

  @override
  String toString() => '${op.wire} ${exists ?? values.join(',')}';
}

/// Reads the filter fields of a [FilterSet].
abstract interface class FilterReader {
  /// Reads the filter [name] with [schema], for the operators [ops]. If the query has no filter [name], the field
  /// is `null`.
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops});

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  Checked<T> build<T>(T Function() construct);
}

/// The filters that a list endpoint accepts. Give them to `RequestReader.filters`.
///
/// A filter that the set does not read is an `UnknownField`. An operator that the field does not accept is a
/// `NotOneOf`.
final class FilterSet<T> {
  /// Makes a set with the [name] and the function that reads the filters.
  const FilterSet(this.name, this.read);

  /// The name of the set, for example `ProductFilter`.
  final String name;

  /// Reads the filters with a [FilterReader], and makes the value.
  final Checked<T> Function(FilterReader f) read;

  /// The description of the set: a child for each field, with the constraint `ops`.
  SchemaDescription describe() {
    final describer = _FilterDescriber();
    read(describer);
    return SchemaDescription('filters', children: describer.fields, name: name);
  }
}

/// The name of a query parameter of a filter: `filter[name]` or `filter[name][op]`.
final _filterKey = RegExp(r'^filter\[([^\[\]]+)\](?:\[([^\[\]]+)\])?$');

/// Whether the query parameter [name] belongs to the filters.
bool isFilterKey(String name) => name == 'filter' || name.startsWith('filter[');

/// The wire names of the [ops], in the sequence of `FilterOp.values`.
List<String> _wires(Set<FilterOp> ops) => [
  for (final op in FilterOp.values)
    if (ops.contains(op)) op.wire,
];

/// Reads the filters of [set] from [query]. Each issue has a path relative to the query.
///
/// If a filter is not correct, gives a `Fail` with every issue.
Checked<T> readFilters<T>(FilterSet<T> set, ParseContext context, Map<String, List<String>> query) {
  final issues = <Issue>[];
  final groups = <String, List<(String, String)>>{};
  for (final MapEntry(:key, value: texts) in query.entries) {
    if (!isFilterKey(key)) continue;
    final match = _filterKey.firstMatch(key);
    if (match == null) {
      issues.add(Issue(UnknownField(key), at: IssuePath([FieldKey(key)])));
      continue;
    }
    final op = match.group(2) ?? FilterOp.eq.wire;
    groups.putIfAbsent(match.group(1)!, () => []).addAll([for (final text in texts) (op, text)]);
  }
  final reader = _FilterReader(groups, context, issues);
  final result = set.read(reader);
  return switch (Issues.tryOf(issues)) {
    final found? => Fail(found),
    null => result,
  };
}

final class _FilterReader implements FilterReader {
  _FilterReader(this._groups, this._context, this._issues);

  final Map<String, List<(String, String)>> _groups;
  final ParseContext _context;
  final List<Issue> _issues;
  final Set<String> _known = {};

  @override
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops}) {
    _known.add(name);
    final entries = _groups[name];
    if (entries == null) return _FilterField.passed(null);
    if (isCapped(_issues, _context)) return _FilterField.failed(name);
    final before = _issues.length;
    final conditions = <Condition<V>>[];
    for (final (wire, text) in entries) {
      if (_conditionOf(schema, ops, (name, wire, text)) case final condition?) conditions.add(condition);
      if (!capIssues(_context, _issues)) return _FilterField.failed(name);
    }
    return _issues.length == before
        ? _FilterField.passed(Filter(List.unmodifiable(conditions)))
        : _FilterField.failed(name);
  }

  /// Parses the condition of one [entry]: the name of the field, the operator on the wire and the text.
  ///
  /// If the operator is not in [ops], adds a `NotOneOf` issue and gives `null`.
  Condition<V>? _conditionOf<V>(Schema<V> schema, Set<FilterOp> ops, (String, String, String) entry) {
    final (name, wire, text) = entry;
    final at = IssuePath([const FieldKey('filter'), FieldKey(name), FieldKey(wire)]);
    final op = FilterOp.byWire(wire);
    if (op != null && ops.contains(op)) return _condition(schema, op, text, at: at);
    _issues.add(Issue(NotOneOf(_wires(ops)), at: at, received: Recorded(wire)));
    return null;
  }

  Condition<V>? _condition<V>(Schema<V> schema, FilterOp op, String text, {required IssuePath at}) {
    if (op == .exists) {
      return switch (const Flag().parse(text, context: _context)) {
        Pass(:final value) => Condition(op, const [], exists: value),
        Fail(:final issues) => _failed(issues, at),
      };
    }
    // Trim each item of `in`, as `Many(csv: true)` and the sort do: `a, b` gives `a` and `b`.
    final texts = op == .in_ ? [for (final item in text.split(',')) item.trim()] : [text];
    final values = <V>[];
    for (final (index, item) in texts.indexed) {
      switch (schema.parse(item, context: _context)) {
        case Pass(:final value):
          values.add(value);
        case Fail(:final issues):
          _failed<V>(issues, op == .in_ ? at.append(ItemIndex(index)) : at);
      }
      if (!capIssues(_context, _issues)) return null;
    }
    return values.length == texts.length ? Condition(op, List.unmodifiable(values)) : null;
  }

  // A case of a switch expression gives the value of this method.
  // ignore: function-always-returns-null
  Condition<V>? _failed<V>(Issues issues, IssuePath at) {
    _issues.addAll([
      for (final issue in issues) at.segments.reversed.fold(issue, (issue, segment) => issue.prefixed(segment)),
    ]);
    return null;
  }

  @override
  Checked<T> build<T>(T Function() construct) {
    for (final name in _groups.keys.where((name) => !_known.contains(name))) {
      final near = nearestKey(_known, name);
      _issues.add(
        Issue(
          UnknownField(name),
          at: IssuePath([const FieldKey('filter'), FieldKey(name)]),
          hint: near == null ? null : DidYouMean(near),
        ),
      );
    }
    capIssues(_context, _issues);
    return switch (Issues.tryOf(_issues)) {
      final found? => Fail(found),
      null => Pass(construct()),
    };
  }
}

/// A reader that records the filter fields for [FilterSet.describe]. It parses nothing.
final class _FilterDescriber implements FilterReader {
  final Map<String, SchemaDescription> fields = {};

  @override
  Field<Filter<V>?> field<V>(String name, Schema<V> schema, {required Set<FilterOp> ops}) {
    fields[name] = schema.describe().constrained({'ops': _wires(ops)});
    return _FilterField.failed(name);
  }

  @override
  Checked<T> build<T>(T Function() construct) => Fail(Issues.single(const Internal()));
}

final class _FilterField<T> implements Field<T> {
  _FilterField.passed(T value) : _value = value, _passed = true, _name = null;

  _FilterField.failed(String name) : _value = null, _passed = false, _name = name;

  final T? _value;
  final bool _passed;
  final String? _name;

  @override
  T get value {
    if (!_passed) throw StateError('The filter "${_name ?? ''}" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
