/// The changes between two contract snapshots, sorted into breaking changes and non-breaking changes.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart' show FieldKey;

import 'contract_snapshots.dart' show eventsKey;

part 'contract_change_rules.dart';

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
