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

  /// Reads the [query], the text of `?fields=`. Gives the selected paths, in the sequence of the query.
  ///
  /// If [query] is `null` or has no path, gives an empty list: the response is whole. If a path is not in [paths],
  /// gives a `Fail` with `FieldNotSelectable` at `/query/fields` for each such path. This method does not throw.
  Checked<List<String>> select(String? query) {
    final selected = <String>[];
    final issues = <Issue>[];
    for (final part in query?.split(',') ?? const <String>[]) {
      final path = part.trim();
      if (path.isEmpty || selected.contains(path)) continue;
      if (paths.contains(path)) {
        selected.add(path);
      } else {
        issues.add(Issue(FieldNotSelectable(path, [...paths]..sort()), at: IssuePath.query / parameter));
      }
    }
    return switch (issues) {
      [final first, ...final rest] => Fail(Issues.of(first, rest)),
      _ => Pass(selected),
    };
  }

  @override
  String toString() => isAllowed ? 'FieldSelection.allow(${paths.join(', ')})' : 'FieldSelection.none';
}
