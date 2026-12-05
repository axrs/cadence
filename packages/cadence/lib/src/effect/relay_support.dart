part of 'outbox_relay.dart';

/// The result of one batch of an [OutboxRelay].
final class RelayReport {
  /// Makes the report.
  const RelayReport({this.claimed = 0, this.delivered = 0, this.failures = const {}, this.dead = const {}});

  /// The number of entries that the relay claimed.
  final int claimed;

  /// The number of entries that the relay delivered.
  final int delivered;

  /// The issues of each entry that the relay did not deliver, by effect id.
  ///
  /// The relay records a failure with `OutboxStore.retryLater`, or with `OutboxStore.dead` for the ids in [dead]. If
  /// that call also fails, the lease of the entry ends later, and a relay claims the entry again.
  final Map<String, Issues> failures;

  /// The ids of the entries that the relay recorded as dead. The relay does not try them again.
  final Set<String> dead;

  /// The number of entries that the relay did not deliver.
  int get failed => failures.length;

  @override
  String toString() => 'RelayReport(claimed: $claimed, delivered: $delivered, failed: $failed, dead: ${dead.length})';
}

/// The results of the entries of one batch of an [OutboxRelay].
final class _Batch {
  /// The ids of the entries that the relay delivered.
  final List<String> delivered = [];

  /// The issues of each entry that the relay did not deliver, by effect id.
  final Map<String, Issues> failures = {};

  /// The ids of the entries that the relay recorded as dead.
  final Set<String> dead = {};

  /// The ordering keys of the entries that failed. The relay skips the next entries with these keys.
  final Set<String> stopped = {};

  /// Gives the report of the batch, for the number of [claimed] entries.
  RelayReport report(int claimed) =>
      RelayReport(claimed: claimed, delivered: delivered.length, failures: failures, dead: dead);
}

/// Ends the wait of [OutboxRelay.runForever] between two batches: at the stop, or at an event of the wake stream.
final class _Waker {
  _Waker(Future<void>? stop, Stream<void>? wake) {
    unawaited(stop?.whenComplete(_end));
    // A failure of the signal does not stop the relay. The relay then claims after each wait.
    _subscription = wake?.listen(_wake, onError: (Object _) {});
  }

  final Completer<void> _ended = Completer();

  /// The signal of the current wait, if the relay waits.
  final List<Completer<void>> _signals = [];

  /// Has an item for each event since the start of the batch.
  final List<bool> _events = [];

  late final StreamSubscription<void>? _subscription;

  /// Lets the stop signal arrive before each batch. Gives `false` if the relay must stop.
  Future<bool> next() async {
    await Future<void>.delayed(.zero);
    if (_ended.isCompleted) return false;
    _events.clear();
    return true;
  }

  /// Waits for [idle], for the stop, or for an event. An event during the batch makes the relay claim at once.
  Future<void> wait(Duration idle) async {
    if (_events.isNotEmpty) return;
    final signal = Completer<void>();
    _signals.add(signal);
    await Future.any([Future<void>.delayed(idle), _ended.future, signal.future]);
    _signals.clear();
  }

  /// Cancels the subscription to the wake stream.
  Future<void> close() async => _subscription?.cancel();

  void _end() {
    if (!_ended.isCompleted) _ended.complete();
  }

  void _wake(void _) {
    _events.add(true);
    for (final signal in _signals) {
      if (!signal.isCompleted) signal.complete();
    }
    _signals.clear();
  }
}

/// The outcome of one delivery of the relay.
sealed class _Delivery {
  const _Delivery();
}

/// The handler took the effect, and the store recorded it as delivered.
final class _Delivered extends _Delivery {
  const _Delivered();
}

/// The delivery failed with the [issues]. If [retryable] is `true`, a later attempt can pass.
final class _Failed extends _Delivery {
  const _Failed(this.issues, {required this.retryable});

  final Issues issues;
  final bool retryable;
}
