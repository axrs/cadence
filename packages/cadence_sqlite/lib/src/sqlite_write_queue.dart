/// The queue of the transactions that write.
library;

import 'dart:async';
import 'dart:collection';

/// The queue of the transactions that wait for the write connection.
///
/// Only one transaction holds the write connection at a time. The other transactions wait in the order of their
/// calls to [take]. A transaction that waits more than its time limit leaves the queue.
final class SqliteWriteQueue {
  /// Makes an empty queue.
  SqliteWriteQueue();

  final _waiting = Queue<Completer<bool>>();
  bool _held = false;

  /// Whether a transaction holds the write connection.
  bool get held => _held;

  /// The number of transactions that wait.
  int get waiting => _waiting.length;

  /// Waits until the write connection is free, and takes it.
  ///
  /// Gives `true` when the caller holds the write connection. Then the caller must call [release]. Gives `false`
  /// if [timeout] passes first. Then the caller does not hold it.
  Future<bool> take(Duration timeout) {
    if (!_held) {
      _held = true;
      return Future.value(true);
    }
    if (timeout <= .zero) return Future.value(false);
    final turn = Completer<bool>();
    _waiting.add(turn);
    final timer = Timer(timeout, () {
      if (turn.isCompleted) return;
      _waiting.remove(turn);
      turn.complete(false);
    });
    return turn.future.whenComplete(timer.cancel);
  }

  /// Gives the write connection to the next transaction in the queue, or makes it free.
  void release() {
    if (_waiting.isEmpty) {
      _held = false;
      return;
    }
    _waiting.removeFirst().complete(true);
  }

  @override
  String toString() => 'SqliteWriteQueue(${_held ? 'held' : 'free'}, $waiting waiting)';
}
