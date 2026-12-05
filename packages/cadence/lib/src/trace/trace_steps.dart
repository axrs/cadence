part of 'decision_trace.dart';

/// One step of a [DecisionTrace].
sealed class TraceStep {
  const TraceStep(this.at);

  /// The time since the start of the request.
  final Duration at;

  /// The step as Data. Every step has `type` and `at` (in microseconds).
  ///
  /// The [redaction] applies to the values that came from the request or from the code.
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()});
}

/// The engine visited a [node], and the node gave an [answer].
final class NodeVisited extends TraceStep {
  /// Makes the step.
  const NodeVisited(super.at, this.node, this.answer, {this.took = Duration.zero, this.issues});

  /// The node.
  final Node node;

  /// The answer of the node.
  final Answer answer;

  /// The time that the node used.
  final Duration took;

  /// The issues of the node, or `null` if it has none.
  final Issues? issues;

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'node',
    'at': at.inMicroseconds,
    'node': node.wireName,
    'phase': node.phase.name,
    'answer': answer.name,
    'took': took.inMicroseconds,
    if (issues case final issues?) 'issues': redaction.apply(issues),
  };
}

/// The code recorded a note, for example with `ctx.note`.
final class NoteRecorded extends TraceStep {
  /// Makes the step.
  const NoteRecorded(super.at, this.key, this.value);

  /// The name of the note.
  final String key;

  /// The value of the note.
  final Object? value;

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'note',
    'at': at.inMicroseconds,
    'key': key,
    'value': redaction.apply(value),
  };
}

/// An interceptor ran. The [took] time includes the rest of the request, because the interceptor runs around it.
final class InterceptorRan extends TraceStep {
  /// Makes the step.
  const InterceptorRan(super.at, this.name, this.took, {required this.swappedRoot, required this.calledNext});

  /// The name of the interceptor: the name of its type.
  final String name;

  /// The time that the interceptor used, with the rest of the request.
  final Duration took;

  /// Whether the interceptor gave a different root to the rest of the request.
  final bool swappedRoot;

  /// Whether the interceptor called `next`. If not, its response is the answer.
  final bool calledNext;

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'interceptor',
    'at': at.inMicroseconds,
    'name': name,
    'took': took.inMicroseconds,
    'swappedRoot': swappedRoot,
    'calledNext': calledNext,
  };
}

/// What a unit of work did.
enum WorkEventKind {
  /// The work began.
  begin,

  /// The work committed.
  commit,

  /// The work rolled back.
  rollback,
}

/// The unit of work of the request did a step: it began, committed or rolled back.
final class WorkEvent extends TraceStep {
  /// Makes the step.
  const WorkEvent(super.at, this.kind, {this.workId, this.issues});

  /// What the work did.
  final WorkEventKind kind;

  /// The id of the work, or `null` if the work did not begin.
  final WorkId? workId;

  /// The issues of the step, or `null` if the step passed.
  final Issues? issues;

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'work',
    'at': at.inMicroseconds,
    'kind': kind.name,
    'workId': ?workId,
    if (issues case final issues?) 'issues': redaction.apply(issues),
  };
}

/// Something threw an exception, and the safety net caught it.
///
/// The step does not keep the message of the exception, because the message can contain a secret. The log of the
/// safety net has the message, after the redaction pass.
final class SafetyNet extends TraceStep {
  /// Makes the step.
  const SafetyNet(super.at, this.errorType, this.stackHash);

  /// Makes the step for the [error] and its [stackTrace].
  SafetyNet.of(Duration at, Object error, StackTrace stackTrace)
    : this(at, error.runtimeType.toString(), hashOf(stackTrace));

  /// The type of the exception, for example `StateError`.
  final String errorType;

  /// The hash of the stack trace, as 8 hexadecimal digits. The same stack gives the same hash on each run.
  ///
  /// Use it to find the exceptions that have the same cause.
  final String stackHash;

  /// Returns the hash of [stackTrace]. The hash is the 32-bit FNV-1a hash of the text of the stack trace.
  ///
  /// If `toString` of [stackTrace] throws, the hash is the hash of an empty text. This method does not throw.
  static String hashOf(StackTrace stackTrace) {
    String text;
    try {
      text = stackTrace.toString();
    } on Object {
      text = '';
    }
    var hash = 0x811c9dc5;
    for (final unit in text.codeUnits) {
      hash ^= unit;
      // Multiply by the prime 0x01000193 in two parts. Each part stays below 2^53, so the result is the same on the
      // web.
      hash = (hash * 0x193 + ((hash & 0xff) << 24)) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'safety_net',
    'at': at.inMicroseconds,
    'errorType': errorType,
    'stackHash': stackHash,
  };
}

/// The code called another system with `ctx.outbound`.
///
/// The span export makes a client span from this step, and the metrics get `http.client.request.duration`.
final class OutboundCall extends TraceStep {
  /// Makes the step of a call to the [service] with the [method] and the [route] template.
  const OutboundCall(
    super.at,
    this.service, {
    required this.method,
    required this.route,
    required this.spanId,
    this.took = Duration.zero,
    this.status,
    this.issues,
  });

  /// The name of the other system, for example `rates`.
  final String service;

  /// The method of the call.
  final HttpMethod method;

  /// The template of the route of the call, for example `/rates/{currency}`. It is never the path of the call.
  final String route;

  /// The span id of the client span of the call. The `traceparent` header of the call has it.
  final String spanId;

  /// The time that the call used.
  final Duration took;

  /// The status of the answer, or `null` if the call did not give a status.
  final int? status;

  /// The issues of the call, or `null` if the call passed.
  final Issues? issues;

  /// Whether the call failed: it has issues, or its status is 400 or more.
  bool get failed => issues != null || (status ?? 0) >= 400;

  @override
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'type': 'outbound',
    'at': at.inMicroseconds,
    'service': service,
    'method': method.value,
    'route': route,
    'spanId': spanId,
    'took': took.inMicroseconds,
    'status': ?status,
    if (issues case final issues?) 'issues': redaction.apply(issues),
  };
}
