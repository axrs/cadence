/// Edits of a nested Data map at a path.
library;

/// Edits of a nested Data map, for example a test fixture.
///
/// A path is a list of steps. A [String] step is a key of a map, and an [int] step is an index of a list.
///
/// ```dart
/// final order = validOrder.withPath(['shipping', 'address', 'postcode'], '99999');
/// ```
extension DataPath on Map<String, Object?> {
  /// Returns a copy of this map with [value] at [path]. This map does not change.
  ///
  /// If a step does not exist, this method makes it:
  ///
  /// * A [String] step into a value that is not a map makes a new map.
  /// * An [int] step into a value that is not a list makes a new list.
  /// * An [int] step after the end of a list adds `null` items up to the index.
  ///
  /// A step that is not a [String] or an [int] of 0 or more is a key with the text of the step. The first step is
  /// a step into this map, so an [int] first step is also a key with its text. This method does not throw.
  Map<String, Object?> withPath(List<Object> path, Object? value) => switch (path) {
    [] => this,
    [String _, ...] => _set(this, path, value)! as Map<String, Object?>,
    [final first, ...final rest] => _set(this, ['$first', ...rest], value)! as Map<String, Object?>,
  };

  /// Returns a copy of this map without the value at [path]. This map does not change.
  ///
  /// An [int] step removes the item from its list, and the items after it move down. If the path does not exist,
  /// the copy is equal to this map.
  Map<String, Object?> withoutPath(List<Object> path) =>
      path.isEmpty ? this : _remove(path, this)! as Map<String, Object?>;
}

Object? _set(Object? node, List<Object> path, Object? value) {
  if (path.isEmpty) return value;
  final rest = path.sublist(1);
  switch (path.first) {
    case final int index when index >= 0:
      final list = node is List<Object?> ? [...node] : <Object?>[];
      while (list.length <= index) {
        list.add(null);
      }
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      list[index] = _set(list[index], rest, value);
      return list;
    case final step:
      final key = '$step';
      final map = node is Map<String, Object?> ? {...node} : <String, Object?>{};
      map[key] = _set(map[key], rest, value);
      return map;
  }
}

Object? _remove(List<Object> path, Object? node) {
  final rest = path.sublist(1);
  return switch ((node, path.first)) {
    (final List<Object?> list, final int index) when index >= 0 && index < list.length => _removeItem(
      rest,
      index,
      list,
    ),
    (final Map<String, Object?> map, final step) when (step is! int || step < 0) && map.containsKey('$step') =>
      _removeKey(rest, '$step', map),
    _ => node,
  };
}

/// Gives a copy of the [list] without the item at [index], or with the [rest] of the path removed in that item.
List<Object?> _removeItem(List<Object> rest, int index, List<Object?> list) {
  final copy = [...list];
  if (rest.isEmpty) return copy..removeAt(index);
  // The caller keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  copy[index] = _remove(rest, copy[index]);
  return copy;
}

/// Gives a copy of the [map] without the [key], or with the [rest] of the path removed in the value of the key.
Map<String, Object?> _removeKey(List<Object> rest, String key, Map<String, Object?> map) {
  final copy = {...map};
  if (rest.isEmpty) return copy..remove(key);
  copy[key] = _remove(rest, copy[key]);
  return copy;
}
