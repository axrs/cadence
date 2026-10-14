/// One invocation that the Runtime API gives.
library;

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

  @override
  String toString() => 'Invocation($requestId, deadline ${deadline.toIso8601String()})';
}
