part of 'contract_diff.dart';

const _unknown = (true, 'the diff cannot tell if this change is safe');

/// Sorts a change of the media types that an endpoint accepts. With no `consumes`, the endpoint accepts each codec.
(bool, String) _classifyConsumes(ContractChangeKind kind, _Pair pair) {
  if (kind == .added) return (true, 'the endpoint accepts only some media types');
  if (kind == .removed) return (false, 'the endpoint accepts each media type of the app');
  final (_, lost) = _sets(pair);
  return lost.isEmpty
      ? (false, 'the endpoint accepts more media types')
      : (true, 'the endpoint does not accept a media type');
}

/// Sorts a change of the paths that a client can select with `?fields=`. A client that selects a lost path gets `400`.
(bool, String) _classifyFields(ContractChangeKind kind, _Pair pair) {
  if (kind == .added) return (false, 'a client can select fields');
  if (kind == .removed) return (true, 'a client cannot select fields');
  final (_, lost) = _sets(pair);
  return lost.isEmpty ? (false, 'a client can select more fields') : (true, 'a client cannot select a field');
}

/// Sorts a change of an event contract at [at], which starts with `@events`.
///
/// The relay parses the stored Data again, and consumers read the event. Thus the change is breaking if it is
/// breaking for a request or for a response.
(bool, String) _classifyEvent(ContractChangeKind kind, List<String> at, _Pair pair) {
  if (at.length == 1) return kind == .added ? (false, 'new events') : (true, 'the events are gone');
  if (at.length == 2) {
    return kind == .added ? (false, 'a new event') : (true, 'the event is gone');
  }
  final rest = at.skip(2);
  final asIncoming = _classify(kind, ['event', 'incoming', ...rest], pair);
  final asOutgoing = _classify(kind, ['event', 'responses', '200', 'body', ...rest], pair);
  if (asIncoming.$1) return (true, '${asIncoming.$2}; stored events do not parse');
  if (asOutgoing.$1) return (true, '${asOutgoing.$2}; consumers of the event see it');
  return asOutgoing;
}

/// The upper bounds and the lower bounds of the rules. A bound that is new or closer makes the rule tighter.
const _upper = {'maximum', 'maxLength', 'maxItems', 'maxKeys', 'maxScale', 'maxDepth'};
const _lower = {'minimum', 'minLength', 'minItems'};

/// The constraints that only give information for people.
const _information = {'deprecated', 'deprecatedSince', 'sunset', 'sensitive'};

/// Sorts the change of the [kind] at [at]: whether it is breaking, and the reason.
(bool, String) _classify(ContractChangeKind kind, List<String> at, _Pair pair) {
  if (at.firstOrNull == eventsKey) return _classifyEvent(kind, at, pair);
  if (at.length == 1) return kind == .added ? (false, 'a new endpoint') : (true, 'the endpoint is gone');
  final incoming = at.elementAtOrNull(1) == 'incoming';
  return switch (at.elementAtOrNull(1)) {
    'method' || 'path' => (true, 'the route changed'),
    'consumes' => _classifyConsumes(kind, pair),
    'fields' => _classifyFields(kind, pair),
    _ when !incoming && at.length == 3 => kind == .added ? (false, 'a new response') : (true, 'the response is gone'),
    _ when !incoming && at.length == 4 => _classifyResponse(at.elementAtOrNull(3), pair),
    _ => _classifyRule(kind, at, pair),
  };
}

/// Sorts a change of the [part] of a response: its issue codes, its headers or its body.
(bool, String) _classifyResponse(String? part, _Pair pair) {
  final (gained, lost) = _sets(pair);
  return switch (part) {
    'problem' when gained.isEmpty => (false, 'the response gives fewer issue codes'),
    'problem' => (true, 'the response can give a new issue code'),
    'headers' when lost.isEmpty => (false, 'the response has more headers'),
    'headers' => (true, 'a header of the response is gone'),
    _ => (true, 'the body of the response changed'),
  };
}

/// Sorts a change in the schema of a request or a response at [at]: a field, the documentation or a constraint.
(bool, String) _classifyRule(ContractChangeKind kind, List<String> at, _Pair pair) {
  final incoming = at.elementAtOrNull(1) == 'incoming';
  final (last, parent) = (at.lastOrNull, at.elementAtOrNull(at.length - 2));
  if (parent == 'children' && kind == .added) {
    return (false, incoming ? 'a new incoming part, not required' : 'a new outgoing field');
  }
  if (parent == 'children' && kind == .removed) {
    return (true, incoming ? 'a client that sends this part gets an issue' : 'an outgoing field is gone');
  }
  if (parent != 'constraints') {
    return switch (last) {
      'description' || 'examples' || 'name' => (false, 'a change of the documentation'),
      _ => _unknown,
    };
  }
  if (_upper.contains(last) || _lower.contains(last)) return _classifyBound(last, pair, incoming: incoming);
  return _classifyConstraint(last, pair, incoming: incoming);
}

/// Sorts a change of the bound [last]. A tighter incoming bound and a wider outgoing bound are breaking.
(bool, String) _classifyBound(String? last, _Pair pair, {required bool incoming}) {
  final tighter = switch ((pair.before, pair.after)) {
    (null, _) => true,
    (_, null) => false,
    (final num b, final num a) => _upper.contains(last) ? a < b : a > b,
    _ => null,
  };
  if (tighter == null) return _unknown;
  return incoming == tighter
      ? (true, incoming ? 'an incoming bound is tighter' : 'an outgoing bound is wider')
      : (false, incoming ? 'an incoming bound is wider' : 'an outgoing bound is tighter');
}

/// Sorts a change of the constraint [last] that is not a bound.
(bool, String) _classifyConstraint(String? last, _Pair pair, {required bool incoming}) {
  final (:before, :after) = pair;
  return switch (last) {
    final String rule when rule == 'required' || rule == 'enum' => _classifyValues(rule, pair, incoming: incoming),
    'nullable' when incoming == (after == true) => (
      false,
      incoming ? 'an incoming field accepts null' : 'an outgoing field is never null',
    ),
    'nullable' => (true, incoming ? 'an incoming field does not accept null' : 'an outgoing field can be null'),
    'body' when after == 'none' || (after == 'required' && before != 'required') => (true, 'the body rule is tighter'),
    'body' => (false, 'the body rule is wider'),
    'strict' when incoming && after != false => (true, 'unknown incoming values give an issue'),
    'strict' => (false, 'the rule for unknown values is wider'),
    'default' when !incoming => (false, 'a change of the documentation'),
    _ when _information.contains(last) => (false, 'a change of the documentation'),
    _ => _unknown,
  };
}

/// Sorts a change of the set of values of the [rule] `required` or `enum`.
(bool, String) _classifyValues(String rule, _Pair pair, {required bool incoming}) {
  final (gained, lost) = _sets(pair);
  return switch (rule) {
    'required' when incoming && gained.isNotEmpty => (true, 'a new required incoming field'),
    'required' when !incoming && lost.isNotEmpty => (true, 'an outgoing field is not always there'),
    'required' => (false, incoming ? 'an incoming field is not required' : 'a new outgoing field'),
    'enum' when incoming && lost.isNotEmpty => (true, 'an incoming value is not accepted'),
    'enum' when !incoming && gained.isNotEmpty => (true, 'a new outgoing value'),
    _ => (false, incoming ? 'a new incoming value' : 'an outgoing value is gone'),
  };
}

/// Gives the items that are new in the value after the change, and the items that the value after the change
/// does not have.
(Set<Object?>, Set<Object?>) _sets(_Pair pair) {
  final b = _items(pair.before);
  final a = _items(pair.after);
  return (a.difference(b), b.difference(a));
}

/// Gives the items of the [value] as JSON: each item of a list, or the value.
Set<Object?> _items(Object? value) => {
  if (value is List<Object?>) ...value.map(jsonEncode) else if (value != null) jsonEncode(value),
};
