/// The equality of the values of contract classes, with the items of a collection.
library;

/// Compares the values of the fields of a contract class.
///
/// The `==` of a [List], a [Set] or a [Map] compares the identity only. These functions compare the items:
///
/// - Two lists are equal if they have equal items in the same sequence.
/// - Two sets are equal if they have equal items in any sequence.
/// - Two maps are equal if they have the same keys, with equal values.
///
/// Each other value uses its `==`. The generated `==` and `hashCode` of a contract class use these functions for a
/// field of a collection type. A hand-written class can use them too.
abstract final class ValueEquality {
  /// Whether [a] and [b] are equal values. A collection is equal to a collection of the same kind with equal items.
  static bool equals(Object? a, Object? b) => switch ((a, b)) {
    (final List<Object?> l, final List<Object?> r) =>
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      l.length == r.length && Iterable<int>.generate(l.length).every((i) => equals(l[i], r[i])),
    (final Set<Object?> l, final Set<Object?> r) =>
      l.length == r.length && l.every((item) => r.any((other) => equals(item, other))),
    (final Map<Object?, Object?> l, final Map<Object?, Object?> r) =>
      l.length == r.length && l.keys.every((key) => r.containsKey(key) && equals(l[key], r[key])),
    _ => a == b,
  };

  /// A hash code for [value] that agrees with [equals].
  static int hash(Object? value) => switch (value) {
    List<Object?>() => Object.hashAll(value.map(hash)),
    Set<Object?>() => Object.hashAllUnordered(value.map(hash)),
    Map<Object?, Object?>() => Object.hashAllUnordered(value.entries.map((e) => Object.hash(e.key, hash(e.value)))),
    _ => value.hashCode,
  };
}
