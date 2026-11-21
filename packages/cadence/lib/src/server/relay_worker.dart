/// The outbox relay in the process of the server.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/outbox_relay.dart';
import '../support/retry_policy.dart';

/// The options of the outbox relay that a server, for example `startShelf`, runs in its process.
final class RelayOptions {
  /// Makes the options.
  ///
  /// - [idle]: how long the relay waits after a batch with no entries, or after a failed claim.
  /// - [batch], [lease], [eagerGrace] and [retry]: the options of the `OutboxRelay`.
  /// - [wake]: a signal that an entry committed, for example `PgOutboxWake` of `cadence_sql`. Each event ends the
  ///   wait of [idle].
  const RelayOptions({
    this.wake,
    this.idle = const Duration(seconds: 2),
    this.batch = 50,
    this.lease = const Duration(minutes: 2),
    this.eagerGrace = const Duration(seconds: 30),
    this.retry = OutboxRelay.defaultRetry,
  });

  /// How long the relay waits after a batch with no entries, or after a failed claim.
  final Duration idle;

  /// The maximum number of entries in one claim.
  final int batch;

  /// How long a claim holds an entry. If the process stops, a relay claims the entry again after the lease.
  final Duration lease;

  /// How long the relay waits before it claims an eager entry.
  final Duration eagerGrace;

  /// The attempts and the backoff for an effect route that has no `retry` of its own.
  final RetryPolicy retry;

  /// The signal that an entry committed, or `null`. Then the relay claims only after each wait of [idle].
  final Stream<void>? wake;

  @override
  String toString() => 'RelayOptions(idle: $idle, batch: $batch, lease: $lease)';
}

/// Runs an [OutboxRelay] with `OutboxRelay.runForever`, until [stop].
///
/// ```dart
/// final worker = RelayWorker(OutboxRelay.of(app).valueOrNull!)..start();
/// // …
/// await worker.stop();
/// ```
final class RelayWorker<R, D> {
  /// Makes the worker.
  ///
  /// After a batch with no entries, the relay waits for [idle], or for an event of [wake]. The relay gives the result
  /// of each batch to [onBatch], for example to write it to the log.
  RelayWorker(
    this.relay, {
    this.idle = const Duration(seconds: 2),
    this.wake,
    void Function(Checked<RelayReport> result)? onBatch,
  }) : _onBatch = onBatch;

  /// The relay that delivers the entries.
  final OutboxRelay<R, D> relay;

  /// How long the relay waits after a batch with no entries.
  final Duration idle;

  /// The signal that an entry committed, or `null`.
  final Stream<void>? wake;

  final void Function(Checked<RelayReport> result)? _onBatch;
  final Completer<void> _stopping = Completer<void>();
  Future<void>? _loop;

  /// Whether the relay runs: it started, and [stop] was not called.
  bool get running => _loop != null && !_stopping.isCompleted;

  /// Starts the relay.
  ///
  /// If the relay started before, or if [stop] was called, does nothing and gives `false`. This method does not
  /// throw.
  bool start() {
    if (_loop != null || _stopping.isCompleted) return false;
    _loop = relay.runForever(idle: idle, stop: _stopping.future, onBatch: _onBatch, wake: wake);
    return true;
  }

  /// Stops the relay, and lets the batch that started finish in [timeout] at most.
  ///
  /// Gives `true` if the batch finished in the time. If an entry did not finish, its lease stays, and a relay
  /// claims it again after the lease. This method does not throw.
  Future<bool> stop({Duration timeout = const Duration(seconds: 10)}) async {
    if (!_stopping.isCompleted) _stopping.complete();
    try {
      await (_loop ?? Future<void>.value()).timeout(timeout);
      return true;
    } on Object {
      return false;
    }
  }

  @override
  String toString() => 'RelayWorker(batch: ${relay.batch}, lease: ${relay.lease})';
}
