/// The after-response work of the requests that a server adapter answered.
library;

import 'dart:async';

/// Runs the after-response work of each request, after the adapter returned the response.
///
/// The work runs in the same isolate, and nothing waits for it. Give the same queue to the adapter, for example `toShelf`, and to the code
/// that stops the server. Then the server can call [drain] before the process stops.
final class AfterResponseQueue {
  final Set<Future<void>> _running = {};

  /// The number of works that started and did not stop.
  int get pending => _running.length;

  /// Starts [work] in a later event. The caller gets control again before the work starts.
  ///
  /// The [work] must not throw. If it throws, the error goes to the zone of the call as an uncaught error.
  void schedule(Future<void> Function() work) {
    final zone = Zone.current;
    // The closure reads the variable, so it must be `late`.
    // ignore: avoid-unnecessary-local-late
    late final Future<void> running;
    running = Future(work)
        .catchError((Object error, StackTrace stackTrace) => zone.handleUncaughtError(error, stackTrace))
        .whenComplete(() => _running.remove(running));
    _running.add(running);
  }

  /// Waits until all works stop, also the works that start during the wait.
  ///
  /// To limit the wait, use `drain().timeout(limit)`. This method does not throw for the errors of a work.
  Future<void> drain() async {
    while (_running.isNotEmpty) {
      await Future.wait([..._running]);
    }
  }

  @override
  String toString() => 'AfterResponseQueue($pending pending)';
}
