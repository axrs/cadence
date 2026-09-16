/// A minimal form of the issue model. A later change adds the kind, the source, the path and the hint.
library;

/// A problem that an operation found.
///
/// This is a minimal form: an issue has a [code], and an issue from an exception also has the [cause].
final class Issue {
  /// Makes an issue with the code [code].
  const Issue(this.code, {this.cause, this.stackTrace});

  /// The code of the issue, for example `cadence.required`.
  final String code;

  /// The exception or error that caused the issue, or `null` if there is no exception.
  final Object? cause;

  /// The stack trace of the [cause], or `null` if there is no exception.
  final StackTrace? stackTrace;

  @override
  String toString() => 'Issue($code)';
}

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
