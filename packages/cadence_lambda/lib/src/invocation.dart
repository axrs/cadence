/// One invocation that the Runtime API gives.
library;

import 'package:cadence/cadence.dart';

/// One invocation of the function: the event and the headers of `GET /runtime/invocation/next`.
final class Invocation {
  /// Makes the invocation.
  const Invocation({
    required this.requestId,
    required this.deadline,
    required this.functionArn,
    required this.payload,
    this.traceId,
  });

  /// The id of the invocation, from `Lambda-Runtime-Aws-Request-Id`. The response and the error use it.
  final String requestId;

  /// The time at which Lambda stops the invocation, in UTC, from `Lambda-Runtime-Deadline-Ms`.
  final DateTime deadline;

  /// The ARN of the function, from `Lambda-Runtime-Invoked-Function-Arn`.
  final String functionArn;

  /// The X-Ray trace header, from `Lambda-Runtime-Trace-Id`, or `null`.
  final String? traceId;

  /// The decoded JSON of the event. It is `null` if the body is not JSON.
  final Object? payload;

  /// The event as a JSON object, or `null` if the payload is not an object.
  Map<String, Object?>? get event => switch (payload) {
    final Map<String, Object?> map => map,
    _ => null,
  };

  /// Gives the facts of the request for the core: the [requestId], the [deadline] and the [traceId].
  ///
  /// The engine stops the request at the [deadline], or earlier if the endpoint has a shorter timeout. The trace of
  /// the request uses the X-Ray trace id of [traceId]. The [source] names the event format, for example
  /// `lambda:apigw-v2`.
  RequestMeta meta({
    required String source,
    String? clientIp,
    Object? raw,
    String mountPath = '',
    String? connectionId,
  }) => .new(
    requestId: RequestId(requestId),
    source: source,
    deadline: deadline,
    traceId: traceId,
    clientIp: clientIp,
    raw: raw ?? payload,
    mountPath: mountPath,
    connectionId: connectionId,
  );

  @override
  String toString() => 'Invocation($requestId, deadline ${deadline.toIso8601String()})';
}
