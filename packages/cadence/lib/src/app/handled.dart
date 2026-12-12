part of 'app.dart';

/// The response to a request, and the trace of the request.
final class Handled {
  /// Makes the result of [App.handle].
  const Handled(
    this.response,
    this.trace, {
    this.afterResponse,
    this.effects = const [],
    this.streamed = false,
    this.writeTimeout,
    this.socket,
  });

  /// The response.
  final RawResponse response;

  /// The path of the request through the decision diagram.
  final DecisionTrace trace;

  /// The work to do after the response, or `null` if there is no work. For example, the `afterCommit` effects.
  ///
  /// Send the response to the client first. Then call this function one time. It does not throw. If you do not
  /// call it, the work does not occur.
  final Future<void> Function()? afterResponse;

  /// The effects that the handler recorded, with their state, in the sequence of the records.
  ///
  /// The work in [afterResponse] changes the state of an eager effect and of an `afterCommit` effect.
  final List<SettledEffect> effects;

  /// Whether the body is the stream of a `StreamedPayload`, which the engine did not read yet.
  ///
  /// The engine keeps the work of the request open until the stream ends.
  final bool streamed;

  /// The longest time that one write of the body can wait for the client, or `null` for no limit.
  ///
  /// The value is `Timeouts.write` of the endpoint, or of the app if no route matched. An adapter of `dart:io`
  /// closes the connection if the client does not read for this time.
  final Duration? writeTimeout;

  /// The connection of an accepted open of a WebSocket, or `null`.
  ///
  /// If the value is not `null`, the response is `101`. The adapter upgrades the socket, and gives each message and
  /// the close to the engine with the id of the connection.
  final SocketConnection? socket;

  /// This result with the header [name] added to the response. If [replace] is `true`, the value replaces each
  /// value of the header.
  Handled withHeader(String name, String value, {bool replace = false}) => .new(
    RawResponse(
      status: response.status,
      headers: replace ? response.headers.set(name, value) : response.headers.add(name, value),
      body: response.body,
    ),
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: writeTimeout,
    socket: socket,
  );

  /// This result with the [effects].
  Handled withEffects(List<SettledEffect> effects) => .new(
    response,
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: writeTimeout,
    socket: socket,
  );

  /// This result with the connection [socket] of an open, or with no connection.
  Handled withSocket(SocketConnection? socket) => .new(
    response,
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: writeTimeout,
    socket: socket,
  );

  /// This result with the write timeout [limit].
  Handled withWriteTimeout(Duration? limit) => .new(
    response,
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: limit,
    socket: socket,
  );
}

/// The state of a recorded effect, in `Handled.effects`.
enum EffectStatus {
  /// The request did not commit, so the effect does not go out.
  discarded,

  /// The effect is in the outbox. The relay delivers it.
  stored,

  /// The effect waits for the work after the response.
  pending,

  /// The work after the response delivered the effect.
  delivered,

  /// The work after the response did not deliver the effect. An eager effect stays in the outbox for the relay. An
  /// `afterCommit` effect is dropped.
  failed,
}

/// A recorded effect, with its delivery and its state.
final class SettledEffect {
  SettledEffect._(this.record, this.delivery, {required this.eager, required EffectStatus status}) : _status = status;

  /// The record of the effect.
  final RecordedEffect record;

  /// The effect: the value that the handler recorded.
  Object get effect => record.effect;

  /// The delivery of the route of the effect, or `null` if no route accepts the effect.
  final EffectDelivery? delivery;

  /// Whether the effect is an eager outbox effect.
  final bool eager;

  /// The state of the effect. The work after the response can change it.
  EffectStatus get status => _status;
  EffectStatus _status;

  @override
  String toString() => 'SettledEffect(${effect.runtimeType}, ${delivery?.name ?? 'no delivery'}, ${_status.name})';
}
