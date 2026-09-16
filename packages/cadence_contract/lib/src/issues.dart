/// A minimal form of the collection of issues. A later change adds the status and the other operations.
library;

import 'issue.dart';

/// The issues of a failed operation. There is always one issue or more.
final class Issues extends Iterable<Issue> {
  /// Makes a collection with [first] and the issues in [rest].
  Issues.of(Issue first, [Iterable<Issue> rest = const []]) : _items = List.unmodifiable([first, ...rest]);

  final List<Issue> _items;

  @override
  Iterator<Issue> get iterator => _items.iterator;

  /// Returns a new collection with these issues and then the issues in [other].
  Issues operator +(Issues other) => Issues.of(_items.first, [..._items.skip(1), ...other]);

  @override
  String toString() => 'Issues(${_items.map((i) => i.code).join(', ')})';
}
