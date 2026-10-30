/// The time limits of a request.
library;

/// The time limits of a request, for a service or for one endpoint.
///
/// `RequestLimits.timeouts` gives the values of the service. `Endpoint.timeouts` gives the values of one endpoint.
/// A `null` field of an endpoint uses the value of the service:
///
/// ```dart
/// const upload = Endpoint<Upload>.post(
///   '/uploads',
///   // A slow network can send a large file with long gaps. The other limits stay.
///   timeouts: Timeouts(request: Duration(minutes: 5), bodyIdle: Duration(minutes: 1)),
///   // ...
/// );
/// ```
final class Timeouts {
  /// Makes the limits. A `null` field uses the value of the service.
  const Timeouts({this.request, this.bodyIdle, this.write});

  /// No value of its own. Each field uses the value of the service. This is the default of an endpoint.
  static const none = Timeouts();

  /// The standard limits of a service: 30 seconds for each.
  static const standard = Timeouts(
    request: Duration(seconds: 30),
    bodyIdle: Duration(seconds: 30),
    write: Duration(seconds: 30),
  );

  /// The maximum time to answer a request.
  ///
  /// The time starts when the engine finds the route. If the time passes, the response is `504` with
  /// `DeadlineExceeded`, and the unit of work rolls back. If the deadline of the runtime comes first, that deadline
  /// applies.
  final Duration? request;

  /// The maximum time between two chunks of the request body.
  ///
  /// If the client stops in the body for a longer time, the response is `408`.
  final Duration? bodyIdle;

  /// The maximum time that one chunk of the response waits for the client to read it.
  ///
  /// If the time passes, the server closes the connection, because the status is already sent. Lambda does not use
  /// this limit.
  final Duration? write;

  /// Gives these limits, with the value of [base] for each `null` field.
  Timeouts over(Timeouts base) => .new(
    request: request ?? base.request,
    bodyIdle: bodyIdle ?? base.bodyIdle,
    write: write ?? base.write,
  );

  /// Gives `true` if no field has a value.
  bool get isNone => request == null && bodyIdle == null && write == null;

  /// Gives the limits as Data, with the times in milliseconds. A `null` field is not in the Data.
  Map<String, Object?> toData() => {
    'requestMs': ?request?.inMilliseconds,
    'bodyIdleMs': ?bodyIdle?.inMilliseconds,
    'writeMs': ?write?.inMilliseconds,
  };

  @override
  bool operator ==(Object other) =>
      other is Timeouts && other.request == request && other.bodyIdle == bodyIdle && other.write == write;

  @override
  int get hashCode => Object.hash(request, bodyIdle, write);

  @override
  String toString() => 'Timeouts(request: ${request ?? '-'}, bodyIdle: ${bodyIdle ?? '-'}, write: ${write ?? '-'})';
}
