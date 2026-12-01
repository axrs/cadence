/// The changes between two contract snapshots, sorted into breaking changes and non-breaking changes.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart' show FieldKey;

import 'contract_snapshots.dart' show eventsKey;

/// The kind of a change at a pointer of a snapshot.
enum ContractChangeKind {
  /// The pointer is only in the new snapshot.
  added,

  /// The pointer is only in the old snapshot.
  removed,

  /// The pointer is in the two snapshots, with different values.
  changed,
}

/// One change between two contract snapshots.
final class ContractChange {
  /// Makes a change of the [kind] at the [pointer].
  const ContractChange(
    this.kind,
    this.pointer, {
    this.before,
    this.after,
    required this.breaking,
    required this.reason,
  });

  /// What occurred at the [pointer].
  final ContractChangeKind kind;

  /// The JSON pointer of the change in the snapshot, for example `/GetProduct/responses/200/body/children/sku`.
  final String pointer;

  /// The old value, or `null` if the change is [ContractChangeKind.added].
  final Object? before;

  /// The new value, or `null` if the change is [ContractChangeKind.removed].
  final Object? after;

  /// `true` if a client that works with the old contract can fail with the new contract.
  final bool breaking;

  /// Why the change is breaking or not breaking, for people.
  final String reason;

  @override
  String toString() => switch (kind) {
    .changed => 'changed $pointer: ${jsonEncode(before)} became ${jsonEncode(after)} ($reason)',
    .added || .removed => '${kind.name} $pointer ($reason)',
  };
}

/// The changes between two contract snapshots.
///
/// The values are the snapshots as JSON values, for example the result of `jsonDecode`. A list in a snapshot is one
/// value: the diff compares the items of the list as a set.
///
/// If the diff cannot tell that a change is safe, the change is breaking.
final class ContractDiff {
  ContractDiff._(this.changes);

  /// Compares the snapshot [before] with the snapshot [after].
  factory ContractDiff.of(Object? before, Object? after) =>
      ContractDiff._(List.unmodifiable(_walk(const [], (before: before, after: after))));

  /// All changes, in the sequence of the snapshot.
  final List<ContractChange> changes;

  /// The changes that can make a client fail.
  Iterable<ContractChange> get breaking => changes.where((change) => change.breaking);

  /// The changes that cannot make a client fail.
  Iterable<ContractChange> get nonBreaking => changes.where((change) => !change.breaking);

  /// `true` if one or more changes are breaking.
  bool get isBreaking => breaking.isNotEmpty;

  /// `true` if the snapshots are the same.
  bool get isEmpty => changes.isEmpty;
}

/// A value of a snapshot before the change, and the value after the change.
typedef _Pair = ({Object? before, Object? after});

/// Two objects of a snapshot: the object before the change, and the object after the change.
typedef _Objects = ({Map<String, Object?> before, Map<String, Object?> after});

/// Gives each change from the value of the [pair] before to its value after, at [at].
///
/// If [variants] is `true`, the keys of the objects are the variants of a union.
List<ContractChange> _walk(List<String> at, _Pair pair, {bool variants = false}) => switch (pair) {
  (before: final Map<String, Object?> before, after: final Map<String, Object?> after) => [
    for (final key in {...before.keys, ...after.keys})
      ..._keyChanges(at, (before: before, after: after), key, variants: variants),
  ],
  (:final before, :final after) when jsonEncode(before) != jsonEncode(after) => [_change(.changed, at, pair)],
  _ => const [],
};

/// Gives the changes of the value at the [key] of the [objects] at [at].
List<ContractChange> _keyChanges(List<String> at, _Objects objects, String key, {required bool variants}) {
  final path = [...at, key];
  final (:before, :after) = objects;
  return switch ((before.containsKey(key), after.containsKey(key))) {
    // Compare each constraint, also if all constraints are new or all constraints are gone.
    _ when key == 'constraints' => _walk(path, (
      before: before[key] ?? const <String, Object?>{},
      after: after[key] ?? const <String, Object?>{},
    )),
    // The children of a union are its variants, not its fields.
    (true, true) when key == 'children' && after['type'] == 'union' => _walk(path, (
      before: before[key],
      after: after[key],
    ), variants: true),
    (true, true) => _walk(path, (before: before[key], after: after[key])),
    (true, false) => [_change(.removed, path, (before: before[key], after: null))],
    (false, _) when variants => [_newVariant(path, after[key])],
    (false, _) => [_change(.added, path, (before: null, after: after[key]))],
  };
}

/// Gives the JSON Pointer of the path [at].
String _pointer(List<String> at) => at.map((key) => '/${FieldKey(key).escaped}').join();

/// Gives the change of the [kind] at [at] from the value of the [pair] before to its value after.
ContractChange _change(ContractChangeKind kind, List<String> at, _Pair pair) {
  final (breaking, reason) = _classify(kind, at, pair);
  return ContractChange(
    kind,
    _pointer(at),
    before: pair.before,
    after: pair.after,
    breaking: breaking,
    reason: reason,
  );
}

/// Gives the change for a new variant of a union at [at].
///
/// A client that reads a response or an event does not know the new discriminator value, as for a new value of an
/// enum. Thus a new outgoing variant is breaking. A new incoming variant is not breaking.
ContractChange _newVariant(List<String> at, Object? after) {
  final incoming = at.firstOrNull != eventsKey && at.elementAtOrNull(1) == 'incoming';
  return ContractChange(
    .added,
    _pointer(at),
    after: after,
    breaking: !incoming,
    reason: incoming ? 'a new incoming variant' : 'a new outgoing variant (a client does not know its value)',
  );
}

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
