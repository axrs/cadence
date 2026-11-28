/// The fields of a response that a client can select with `?fields=` (sparse fieldsets).
library;

import 'checked.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'issues.dart';

/// The paths of the Data of a response that a client can select. The default of an endpoint is [FieldSelection.none].
///
/// ```dart
/// Endpoint.get(…, fields: FieldSelection.allow({'name', 'price.amount'}));
/// ```
///
/// A client sends `?fields=name,price.amount`. The engine then keeps only these paths of the Data of the response.
/// In a page, the engine keeps them in each item. A path is the keys of the objects, with a dot between them. A list
/// in the path applies the rest of the path to each item.
///
/// A `-` before a path excludes it: `?fields=-description` gives the whole response with no `description`. With
/// included paths in the same query, the engine keeps the included paths, then removes the excluded paths.
final class FieldSelection {
  /// Lets a client select the [paths], for example `name` and `price.amount`.
  const FieldSelection.allow(this.paths);

  /// The client cannot select fields. The engine does not read `?fields=`. This is the default of an endpoint.
  static const none = FieldSelection.allow({});

  /// The name of the query parameter.
  static const parameter = 'fields';

  /// The paths that a client can select.
  final Set<String> paths;

  /// Whether a client can select fields.
  bool get isAllowed => paths.isNotEmpty;

  /// The prefix of a path that a client excludes, for example `-description`.
  static const excludePrefix = '-';

  /// Reads the [query], the text of `?fields=`. Gives the included and the excluded paths, in the sequence of the
  /// query.
  ///
  /// A path with a `-` before it is excluded. If [query] is `null` or has no path, gives [ChosenFields.whole]. If a
  /// path is not in [paths], gives a `Fail` with `FieldNotSelectable` at `/query/fields` for each such path. A `-`
  /// with no path is such a path too. A repeated path gives one issue. If there are more than [maxIssues] issues, the
  /// method keeps the first [maxIssues] issues and adds one `TooManyIssues`. Thus a long query cannot make a very
  /// large problem. This method does not throw.
  Checked<ChosenFields> select(String? query, {int maxIssues = 100}) {
    final included = _Chosen();
    final excluded = _Chosen();
    final unknown = <String>{};
    for (final text in _partsOf(query)) {
      final exclude = text.startsWith(excludePrefix);
      final path = exclude ? text.substring(excludePrefix.length).trim() : text;
      if (paths.contains(path)) {
        (exclude ? excluded : included).add(path);
      } else {
        unknown.add(text);
      }
    }
    return switch (_unknownIssues(unknown, maxIssues: maxIssues)) {
      [final first, ...final rest] => Fail(Issues.of(first, rest: rest)),
      _ => Pass(ChosenFields(included: included.list, excluded: excluded.list)),
    };
  }

  /// Gives the trimmed paths of the [query], without the empty ones.
  static List<String> _partsOf(String? query) => [
    for (final part in query?.split(',') ?? const <String>[])
      if (part.trim() case final text when text.isNotEmpty) text,
  ];

  /// Gives a `FieldNotSelectable` issue for each of the first [maxIssues] [unknown] paths.
  ///
  /// If there are more, the step adds one `TooManyIssues`.
  List<Issue> _unknownIssues(Set<String> unknown, {required int maxIssues}) {
    if (unknown.isEmpty) return const [];
    final allowed = List<String>.unmodifiable([...paths]..sort());
    final at = IssuePath.query / parameter;
    return [
      for (final text in unknown.take(maxIssues)) Issue(FieldNotSelectable(text, allowed), at: at),
      if (unknown.length > maxIssues) Issue(TooManyIssues(maxIssues), at: at),
    ];
  }

  @override
  String toString() => isAllowed ? 'FieldSelection.allow(${paths.join(', ')})' : 'FieldSelection.none';
}

/// The paths that a client chose with `?fields=`: the paths to keep, and the paths to remove.
final class ChosenFields {
  /// Makes the choice of the [included] and the [excluded] paths.
  const ChosenFields({this.included = const [], this.excluded = const []});

  /// No choice: the response is whole.
  static const whole = ChosenFields();

  /// The paths to keep, in the sequence of the query. If it is empty, the engine keeps each path.
  final List<String> included;

  /// The paths to remove, in the sequence of the query. The engine removes them after it keeps the [included] paths.
  final List<String> excluded;

  /// Whether the response is whole: no included path and no excluded path.
  bool get isWhole => included.isEmpty && excluded.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is ChosenFields && _same(other.included, included) && _same(other.excluded, excluded);

  @override
  int get hashCode => Object.hash(Object.hashAll(included), Object.hashAll(excluded));

  @override
  String toString() => 'ChosenFields(included: ${included.join(', ')}, excluded: ${excluded.join(', ')})';

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a.elementAtOrNull(i) != b.elementAtOrNull(i)) return false;
    }
    return true;
  }
}

/// The paths of one kind that a client chose: a list in the sequence of the query, and a set to find a path quickly.
final class _Chosen {
  final List<String> list = [];
  final Set<String> _set = {};

  /// Adds [path] to [list] if [path] is not in it.
  void add(String path) {
    if (_set.add(path)) list.add(path);
  }
}
