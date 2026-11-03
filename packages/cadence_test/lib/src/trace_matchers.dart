/// The matchers for a `DecisionTrace`: the nodes, the node that ended the request, and the notes.
library;

import 'package:cadence/cadence.dart';
import 'package:matcher/matcher.dart';

import 'mk_response.dart';

/// Matches a trace that visited each node of [nodesInOrder], in this order.
///
/// Other nodes can come before, between and after them. The matcher accepts a `DecisionTrace` or an `MkResponse`.
///
/// ```dart
/// expect(res.trace, visited([Node.fromContent, Node.handle]));
/// ```
Matcher visited(List<Node> nodesInOrder) => _OnTrace(
  'a trace that visited ${_show(nodesInOrder)} in this order',
  (trace) {
    var next = 0;
    for (final node in _nodes(trace)) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (next < nodesInOrder.length && node == nodesInOrder[next]) next++;
    }
    if (next == nodesInOrder.length) return null;
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return 'did not visit ${nodesInOrder[next].wireName} after the nodes before it, in ${_show(_nodes(trace))}';
  },
);

/// Matches a trace whose terminal node is [node]: the node that decided the status.
///
/// The matcher accepts a `DecisionTrace` or an `MkResponse`.
///
/// ```dart
/// expect(res.trace, haltedAt(Node.fromContent));
/// ```
Matcher haltedAt(Node node) => _OnTrace(
  'a trace that halted at ${node.wireName}',
  (trace) => trace.terminalNode == node
      ? null
      : 'halted at ${trace.terminalNode.wireName} with status ${trace.status}, after ${_show(_nodes(trace))}',
);

/// Matches a trace with a note [key]: the code called `ctx.note(key, value)`.
///
/// If you give a [value], one note with the [key] must also have a value that matches it. A value that is not a
/// matcher must be equal. To match a note with the value `null`, give `isNull`. The matcher accepts a
/// `DecisionTrace` or an `MkResponse`.
///
/// ```dart
/// expect(res.trace, hasNote('auth.reason', 'expired'));
/// ```
Matcher hasNote(String key, [Object? value = _any]) {
  final matcher = identical(value, _any) ? anything : wrapMatcher(value);
  final described = StringDescription()..addDescriptionOf(matcher);
  return _OnTrace(
    identical(value, _any) ? 'a trace with the note $key' : 'a trace with the note $key with a value $described',
    (trace) {
      final values = [
        for (final step in trace.steps)
          if (step case NoteRecorded(key: final found, :final value) when found == key) value,
      ];
      if (values.any((value) => matcher.matches(value, {}))) return null;
      if (values.isNotEmpty) return 'has the note $key with the values $values';
      final keys = {
        for (final step in trace.steps)
          if (step case NoteRecorded(:final key)) key,
      };
      return keys.isEmpty ? 'has no notes' : 'has no note $key, only the notes $keys';
    },
  );
}

/// A value that shows that the test did not give the value of a note.
const _any = Object();

/// The nodes of the [trace], in the order of the visits.
List<Node> _nodes(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(:final node)) node,
];

String _show(List<Node> nodes) => [for (final node in nodes) node.wireName].toString();

/// A matcher for a trace. The function [_check] gives the reason of a mismatch, or `null` if the trace matches.
final class _OnTrace extends Matcher {
  const _OnTrace(this._description, this._check);

  final String _description;
  final String? Function(DecisionTrace trace) _check;

  static DecisionTrace? _trace(Object? item) => switch (item) {
    final DecisionTrace trace => trace,
    MkResponse(:final trace) => trace,
    _ => null,
  };

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final trace = _trace(item);
    return trace != null && _check(trace) == null;
  }

  @override
  Description describe(Description description) => description.add(_description);

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => switch (_trace(item)) {
    null => mismatchDescription.add('is not a DecisionTrace or an MkResponse'),
    final trace => mismatchDescription.add(_check(trace) ?? ''),
  };
}
