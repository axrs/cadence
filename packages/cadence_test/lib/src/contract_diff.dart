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
  factory ContractDiff.of(Object? before, Object? after) {
    final changes = <ContractChange>[];
    _walk(before, after, const [], changes);
    return ContractDiff._(List.unmodifiable(changes));
  }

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

void _walk(Object? before, Object? after, List<String> at, List<ContractChange> changes, {bool variants = false}) {
  if (before is Map<String, Object?> && after is Map<String, Object?>) {
    for (final key in {...before.keys, ...after.keys}) {
      final path = [...at, key];
      switch ((before.containsKey(key), after.containsKey(key))) {
        // Compare each constraint, also if all constraints are new or all constraints are gone.
        case _ when key == 'constraints':
          _walk(before[key] ?? const <String, Object?>{}, after[key] ?? const <String, Object?>{}, path, changes);
        // The children of a union are its variants, not its fields.
        case (true, true) when key == 'children' && after['type'] == 'union':
          _walk(before[key], after[key], path, changes, variants: true);
        case (true, true):
          _walk(before[key], after[key], path, changes);
        case (true, false):
          changes.add(_change(.removed, path, before[key], null));
        case (false, _) when variants:
          changes.add(_newVariant(path, after[key]));
        case (false, _):
          changes.add(_change(.added, path, null, after[key]));
      }
    }
  } else if (jsonEncode(before) != jsonEncode(after)) {
    changes.add(_change(.changed, at, before, after));
  }
}

ContractChange _change(ContractChangeKind kind, List<String> at, Object? before, Object? after) {
  final (breaking, reason) = _classify(kind, at, before, after);
  final pointer = at.map((key) => '/${FieldKey(key).escaped}').join();
  return ContractChange(kind, pointer, before: before, after: after, breaking: breaking, reason: reason);
}

/// Gives the change for a new variant of a union at [at].
///
/// A client that reads a response or an event does not know the new discriminator value, as for a new value of an
/// enum. Thus a new outgoing variant is breaking. A new incoming variant is not breaking.
ContractChange _newVariant(List<String> at, Object? after) {
  final incoming = at.firstOrNull != eventsKey && at.elementAtOrNull(1) == 'incoming';
  final pointer = at.map((key) => '/${FieldKey(key).escaped}').join();
  return ContractChange(
    .added,
    pointer,
    after: after,
    breaking: !incoming,
    reason: incoming ? 'a new incoming variant' : 'a new outgoing variant (a client does not know its value)',
  );
}

const _unknown = (true, 'the diff cannot tell if this change is safe');

/// Sorts a change of the media types that an endpoint accepts. With no `consumes`, the endpoint accepts each codec.
(bool, String) _classifyConsumes(ContractChangeKind kind, Object? before, Object? after) {
  if (kind == .added) return (true, 'the endpoint accepts only some media types');
  if (kind == .removed) return (false, 'the endpoint accepts each media type of the app');
  final (_, lost) = _sets(before, after);
  return lost.isEmpty
      ? (false, 'the endpoint accepts more media types')
      : (true, 'the endpoint does not accept a media type');
}

/// Sorts a change of the paths that a client can select with `?fields=`. A client that selects a lost path gets `400`.
(bool, String) _classifyFields(ContractChangeKind kind, Object? before, Object? after) {
  if (kind == .added) return (false, 'a client can select fields');
  if (kind == .removed) return (true, 'a client cannot select fields');
  final (_, lost) = _sets(before, after);
  return lost.isEmpty ? (false, 'a client can select more fields') : (true, 'a client cannot select a field');
}

/// Sorts a change of an event contract at [at], which starts with `@events`.
///
/// The relay parses the stored Data again, and consumers read the event. Thus the change is breaking if it is
/// breaking for a request or for a response.
(bool, String) _classifyEvent(ContractChangeKind kind, List<String> at, Object? before, Object? after) {
  if (at.length == 1) return kind == .added ? (false, 'new events') : (true, 'the events are gone');
  if (at.length == 2) {
    return kind == .added ? (false, 'a new event') : (true, 'the event is gone');
  }
  final rest = at.skip(2);
  final asIncoming = _classify(kind, ['event', 'incoming', ...rest], before, after);
  final asOutgoing = _classify(kind, ['event', 'responses', '200', 'body', ...rest], before, after);
  if (asIncoming.$1) return (true, '${asIncoming.$2}; stored events do not parse');
  if (asOutgoing.$1) return (true, '${asOutgoing.$2}; consumers of the event see it');
  return asOutgoing;
}

/// The upper bounds and the lower bounds of the rules. A bound that is new or closer makes the rule tighter.
const _upper = {'maximum', 'maxLength', 'maxItems', 'maxKeys', 'maxScale', 'maxDepth'};
const _lower = {'minimum', 'minLength', 'minItems'};

/// The constraints that only give information for people.
const _information = {'deprecated', 'deprecatedSince', 'sunset', 'sensitive'};

(bool, String) _classify(ContractChangeKind kind, List<String> at, Object? before, Object? after) {
  final added = kind == .added;
  // This value stays next to `added`, which has the same form.
  // ignore: move-variable-closer-to-its-usage
  final removed = kind == .removed;
  if (at.firstOrNull == eventsKey) return _classifyEvent(kind, at, before, after);
  if (at.length == 1) return added ? (false, 'a new endpoint') : (true, 'the endpoint is gone');
  switch (at.elementAtOrNull(1)) {
    case 'method' || 'path':
      return (true, 'the route changed');
    case 'consumes':
      return _classifyConsumes(kind, before, after);
    case 'fields':
      return _classifyFields(kind, before, after);
  }
  final incoming = at.elementAtOrNull(1) == 'incoming';
  if (!incoming && at.length == 3) return added ? (false, 'a new response') : (true, 'the response is gone');
  if (!incoming && at.length == 4) {
    final (gained, lost) = _sets(before, after);
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return switch (at[3]) {
      'problem' when gained.isEmpty => (false, 'the response gives fewer issue codes'),
      'problem' => (true, 'the response can give a new issue code'),
      'headers' when lost.isEmpty => (false, 'the response has more headers'),
      'headers' => (true, 'a header of the response is gone'),
      _ => (true, 'the body of the response changed'),
    };
  }
  final (last, parent) = (at.lastOrNull, at.elementAtOrNull(at.length - 2));
  if (parent == 'children') {
    if (added) return (false, incoming ? 'a new incoming part, not required' : 'a new outgoing field');
    if (removed) return (true, incoming ? 'a client that sends this part gets an issue' : 'an outgoing field is gone');
  }
  if (parent != 'constraints') {
    return switch (last) {
      'description' || 'examples' || 'name' => (false, 'a change of the documentation'),
      _ => _unknown,
    };
  }
  final (gained, lost) = _sets(before, after);
  if (_upper.contains(last) || _lower.contains(last)) {
    final tighter = switch ((before, after)) {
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
  return switch (last) {
    'required' when incoming && gained.isNotEmpty => (true, 'a new required incoming field'),
    'required' when !incoming && lost.isNotEmpty => (true, 'an outgoing field is not always there'),
    'required' => (false, incoming ? 'an incoming field is not required' : 'a new outgoing field'),
    'nullable' when incoming == (after == true) => (
      false,
      incoming ? 'an incoming field accepts null' : 'an outgoing field is never null',
    ),
    'nullable' => (true, incoming ? 'an incoming field does not accept null' : 'an outgoing field can be null'),
    'enum' when incoming && lost.isNotEmpty => (true, 'an incoming value is not accepted'),
    'enum' when !incoming && gained.isNotEmpty => (true, 'a new outgoing value'),
    'enum' => (false, incoming ? 'a new incoming value' : 'an outgoing value is gone'),
    'body' when after == 'none' || (after == 'required' && before != 'required') => (true, 'the body rule is tighter'),
    'body' => (false, 'the body rule is wider'),
    'strict' when incoming && after != false => (true, 'unknown incoming values give an issue'),
    'strict' => (false, 'the rule for unknown values is wider'),
    'default' when !incoming => (false, 'a change of the documentation'),
    _ when _information.contains(last) => (false, 'a change of the documentation'),
    _ => _unknown,
  };
}

/// The items that [after] has and [before] does not have, and the items that [before] has and [after] does not have.
(Set<Object?>, Set<Object?>) _sets(Object? before, Object? after) {
  Set<Object?> items(Object? value) => {
    if (value is List<Object?>) ...value.map(jsonEncode) else if (value != null) jsonEncode(value),
  };
  final b = items(before);
  final a = items(after);
  return (a.difference(b), b.difference(a));
}
