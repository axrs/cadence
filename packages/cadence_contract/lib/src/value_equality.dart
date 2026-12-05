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
    (final List<Object?> left, final List<Object?> right) =>
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      left.length == right.length && Iterable<int>.generate(left.length).every((i) => equals(left[i], right[i])),
    (final Set<Object?> left, final Set<Object?> right) => left.length == right.length && _sameItems(left, right),
    (final Map<Object?, Object?> left, final Map<Object?, Object?> right) =>
      left.length == right.length && left.keys.every((key) => right.containsKey(key) && equals(left[key], right[key])),
    _ => a == b,
  };

  /// Whether each item of [left] is equal to a different item of [right]. The sets have the same length.
  ///
  /// Each item of [right] matches one item of [left] only. Thus `{[1], [1]}` is not equal to `{[1], [2]}`, in the two
  /// directions.
  static bool _sameItems(Set<Object?> left, Set<Object?> right) {
    final open = [...right];
    for (final item in left) {
      final index = open.indexWhere((other) => equals(item, other));
      if (index < 0) return false;
      open.removeAt(index);
    }
    return true;
  }

  /// A hash code for [value] that agrees with [equals].
  static int hash(Object? value) => switch (value) {
    List<Object?>() => Object.hashAll(value.map(hash)),
    Set<Object?>() => Object.hashAllUnordered(value.map(hash)),
    Map<Object?, Object?>() => Object.hashAllUnordered(value.entries.map((e) => Object.hash(e.key, hash(e.value)))),
    _ => value.hashCode,
  };
}
