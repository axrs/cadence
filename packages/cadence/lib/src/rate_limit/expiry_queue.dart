/// A priority queue of the expiry times of keys, for the stores in memory.
library;

// Each index of the heap is a parent or a child in the range of the lists, or the code checks it first.
// ignore_for_file: avoid-unsafe-collection-methods

/// Keeps one expiry time for each key, and gives the keys that ended before a time.
///
/// The queue is a binary heap with the earliest time at the top. It also keeps the position of each key in the heap.
/// Thus [put] and the removal of one key cost `O(log K)` for `K` keys.
final class ExpiryQueue {
  /// Makes an empty queue.
  ExpiryQueue();

  /// The keys in the sequence of the heap.
  final List<String> _keys = [];

  /// The expiry time of each key of [_keys], in microseconds since the epoch, at the same index.
  final List<int> _times = [];

  /// The index of each key in [_keys].
  final Map<String, int> _index = {};

  /// The count of keys in the queue.
  int get length => _keys.length;

  /// Sets the expiry time of the [key] to [expiresAt]. If the queue has the key, the new time replaces the old time.
  void put(String key, DateTime expiresAt) {
    final time = expiresAt.microsecondsSinceEpoch;
    final at = _index[key];
    if (at == null) return _add(key, time);
    _times[at] = time;
    // Only one of the two steps moves the entry. The other step does nothing.
    _down(_up(at));
  }

  /// Removes each key that ended before [now] from the queue, and gives these keys.
  List<String> takeBefore(DateTime now) {
    final limit = now.microsecondsSinceEpoch;
    final taken = <String>[];
    while (_keys.isNotEmpty && _times.first < limit) {
      taken.add(_takeFirst());
    }
    return taken;
  }

  /// Removes all keys.
  void clear() {
    _keys.clear();
    _times.clear();
    _index.clear();
  }

  void _add(String key, int time) {
    _keys.add(key);
    _times.add(time);
    _index[key] = _keys.length - 1;
    _up(_keys.length - 1);
  }

  String _takeFirst() {
    final key = _keys.first;
    _swap(0, _keys.length - 1);
    _keys.removeLast();
    _times.removeLast();
    _index.remove(key);
    if (_keys.isNotEmpty) _down(0);
    return key;
  }

  /// Moves the entry at [at] up until its parent is not later, and gives its new index.
  int _up(int at) {
    var child = at;
    while (child > 0 && _times[(child - 1) ~/ 2] > _times[child]) {
      _swap((child - 1) ~/ 2, child);
      child = (child - 1) ~/ 2;
    }
    return child;
  }

  /// Moves the entry at [at] down until no child is earlier.
  void _down(int at) {
    for (var parent = at; ;) {
      final first = _earliest(parent, parent * 2 + 1);
      final earliest = _earliest(first, parent * 2 + 2);
      if (earliest == parent) return;
      _swap(parent, earliest);
      parent = earliest;
    }
  }

  /// Gives [child] if it is in the heap and earlier than the entry at [at]. Else gives [at].
  int _earliest(int at, int child) => child < _keys.length && _times[child] < _times[at] ? child : at;

  void _swap(int a, int b) {
    final (key, time) = (_keys[a], _times[a]);
    _keys[a] = _keys[b];
    _times[a] = _times[b];
    _keys[b] = key;
    _times[b] = time;
    _index[_keys[a]] = a;
    _index[key] = b;
  }
}
