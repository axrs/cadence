/// The collection of the issues of a failed operation.
library;

import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';

/// The issues of a failed operation. There is always one issue or more.
///
/// The order of the issues does not change. Each operation returns a new collection.
final class Issues extends Iterable<Issue> {
  /// Makes a collection with [first] and the issues in [rest].
  Issues.of(Issue first, [Iterable<Issue> rest = const []]) : _items = List.unmodifiable([first, ...rest]);

  /// Makes a collection with one issue of the kind [kind].
  ///
  /// The arguments have the same meaning as in [Issue.new].
  factory Issues.single(IssueKind kind, {IssueSource? source, IssuePath at = IssuePath.root, Hint? hint}) =>
      Issues.of(Issue(kind, source: source, at: at, hint: hint));

  Issues._(this._items);

  final List<Issue> _items;

  @override
  Iterator<Issue> get iterator => _items.iterator;

  @override
  int get length => _items.length;

  @override
  Issue get first => _items.first;

  /// Returns a new collection with these issues and then the issues in [other].
  Issues operator +(Issues other) => Issues._(List.unmodifiable([..._items, ...other]));

  /// Returns a new collection in which each issue has the source [source]. See [Issue.under].
  Issues under(IssueSource source) => _map((issue) => issue.under(source));

  /// Returns a new collection in which each path starts with [segment]. See [Issue.prefixed].
  Issues prefixed(PathSegment segment) => _map((issue) => issue.prefixed(segment));

  /// Returns a new collection in which each issue is at the path [at]. See [Issue.rehome].
  Issues rehome(IssuePath at) => _map((issue) => issue.rehome(at));

  /// The issues with the severity [Severity.error].
  Iterable<Issue> get errors => _items.where((issue) => issue.severity == Severity.error);

  /// The issues with the severity [Severity.deprecation].
  Iterable<Issue> get deprecations => _items.where((issue) => issue.severity == Severity.deprecation);

  /// The issues for each source, in the order of the first issue of each source.
  ///
  /// The map and its lists cannot be changed.
  Map<IssueSource, List<Issue>> get bySource {
    final groups = <IssueSource, List<Issue>>{};
    for (final issue in _items) {
      (groups[issue.source] ??= []).add(issue);
    }
    return Map.unmodifiable({
      for (final MapEntry(:key, :value) in groups.entries) key: List<Issue>.unmodifiable(value),
    });
  }

  /// The issues with the JSON Pointer [pointer], for example `/body/sku`.
  Iterable<Issue> at(String pointer) => _items.where((issue) => issue.pointer == pointer);

  Issues _map(Issue Function(Issue issue) f) => Issues._(List.unmodifiable(_items.map(f)));

  @override
  String toString() => 'Issues(${_items.map((i) => i.code).join(', ')})';
}
