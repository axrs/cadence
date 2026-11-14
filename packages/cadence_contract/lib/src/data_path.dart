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
    [final String _, ...] => _set(this, path, value)! as Map<String, Object?>,
    [final first, ...final rest] => _set(this, ['$first', ...rest], value)! as Map<String, Object?>,
  };

  /// Returns a copy of this map without the value at [path]. This map does not change.
  ///
  /// An [int] step removes the item from its list, and the items after it move down. If the path does not exist,
  /// the copy is equal to this map.
  Map<String, Object?> withoutPath(List<Object> path) =>
      path.isEmpty ? this : _remove(this, path)! as Map<String, Object?>;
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

Object? _remove(Object? node, List<Object> path) {
  final rest = path.sublist(1);
  switch ((node, path.first)) {
    case (final List<Object?> list, final int index) when index >= 0 && index < list.length:
      final copy = [...list];
      if (rest.isEmpty) {
        copy.removeAt(index);
      } else {
        // The check above keeps the index in the range of the list.
        // ignore: avoid-unsafe-collection-methods
        copy[index] = _remove(copy[index], rest);
      }
      return copy;
    case (final Map<String, Object?> map, final step) when (step is! int || step < 0) && map.containsKey('$step'):
      final copy = {...map};
      if (rest.isEmpty) {
        copy.remove('$step');
      } else {
        copy['$step'] = _remove(copy['$step'], rest);
      }
      return copy;
    default:
      return node;
  }
}
