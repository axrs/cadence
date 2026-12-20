/// The context of a message or a close of a socket.
library;

import '../auth/identity.dart';
import '../effect/effects.dart';
import '../support/clock.dart';
import '../telemetry/logger.dart';
import '../trace/outbound_context.dart';
import '../trace/span_context.dart';
import 'connection.dart';

/// The context of one call of `SocketHandler.onMessage`, `SocketHandler.access` or `SocketHandler.onClose`.
///
/// The `SocketRunner` makes it from the stored [connection]. A test can make it with `MkSocket`.
final class SocketContext {
  /// Makes the context of a call for the [connection].
  ///
  /// If you do not give [effects], the context makes an empty set. If you do not give [trace], the context has a new
  /// span in a new trace.
  SocketContext({
    required this.connection,
    Effects? effects,
    this.clock = const Clock.system(),
    SpanContext? trace,
    this.deadline,
    Logger? logger,
  }) : effects = effects ?? Effects(clock: clock.now),
       trace = trace ?? SpanContext.of(null),
       logger = (logger ?? Logger.none()).child({'connectionId': connection.id, 'endpoint': connection.endpoint});

  /// The stored state of the connection.
  final SocketConnection connection;

  /// The effects of the call. They go out after the commit.
  final Effects effects;

  /// The clock of the app.
  final Clock clock;

  /// The span of the call.
  final SpanContext trace;

  /// The time at which the engine stops to wait for the call, in UTC, or `null` in a test with no deadline.
  ///
  /// After this time, the work rolls back and the client gets `DeadlineExceeded`.
  final DateTime? deadline;

  /// Gives the time to the [deadline], less the [margin], for the timeout of a call to another system.
  ///
  /// If the time is less than the margin, gives `Duration.zero`. If the context has no deadline, gives `null`.
  Duration? timeLeft({Duration margin = const Duration(milliseconds: 250), Clock clock = const Clock.system()}) =>
      timeLeftOf(clock, margin, deadline);

  /// The logger of the call, with the id of the connection.
  final Logger logger;

  /// The id of the connection. Give it to `effects.send` to answer the client.
  ConnectionId get connectionId => connection.id;

  /// The identity of the open, or `null` for an anonymous connection. It has no claims and no resolved user.
  ///
  /// The engine does not check it again. A session or a token that ended after the open does not close the socket. If
  /// that is important, check it in `SocketHandler.access`.
  Identity? get identity => connection.identity;

  /// The Data that `onOpen` gave.
  Map<String, Object?> get data => connection.data;

  @override
  String toString() => 'SocketContext(${connection.id})';
}
