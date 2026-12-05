/// The record of the path of one request through the decision diagram.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';
import '../telemetry/redaction.dart';
import '../work/unit_of_work.dart' show WorkId;
import 'node.dart';
import 'span_context.dart';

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

/// The record of the path of one request through the decision diagram.
///
/// The trace explains the status: [terminalNode] is the node that decided it, and [steps] are all steps in order.
final class DecisionTrace {
  /// Makes a trace. Use a [TraceRecorder] to make one during a request.
  DecisionTrace({
    required this.requestId,
    required this.startedAt,
    required this.duration,
    required this.status,
    required this.terminalNode,
    required List<TraceStep> steps,
    this.traceId,
    this.endpoint,
    this.routeTemplate,
    this.workId,
    this.droppedSteps = 0,
    this.parentSpanId,
    SpanContext? span,
  }) : steps = List.unmodifiable(steps),
       span = span ?? SpanContext.of(traceId);

  /// The id of the request.
  final RequestId requestId;

  /// The W3C or X-Ray trace id, or `null`.
  final String? traceId;

  /// The ids of the server span of the request. The outbox and the job store keep them as `traceparent`.
  final SpanContext span;

  /// The span id of the caller from the `traceparent` header of the request, or `null`. The server span is its
  /// child.
  final String? parentSpanId;

  /// The time when the request started.
  final DateTime startedAt;

  /// The time that the request used.
  final Duration duration;

  /// The name of the endpoint, or `null` if no route matched.
  final String? endpoint;

  /// The template of the route, for example `/products/{productId}`. It is never the path of the request.
  final String? routeTemplate;

  /// The id of the unit of work of the request, or `null` if the request had no work.
  final WorkId? workId;

  /// The status of the response.
  final int status;

  /// The node that decided the status.
  final Node terminalNode;

  /// The steps, in order. This list cannot be changed.
  final List<TraceStep> steps;

  /// The number of steps that the trace did not keep, because of the limit of steps.
  final int droppedSteps;

  /// Whether the trace did not keep all steps.
  bool get truncated => droppedSteps > 0;

  /// The number of attempts of the request: one for each `begin` of a unit of work, and 1 at least.
  ///
  /// The engine runs a request again if its work fails as a concurrent update. The steps of each attempt start at
  /// its `begin`.
  int get attempts {
    final begins = steps.whereType<WorkEvent>().where((step) => step.kind == .begin).length;
    return begins < 1 ? 1 : begins;
  }

  /// The trace as Data, for the explorer, the CLI and the logs. Durations are in microseconds.
  ///
  /// The [redaction] applies to the issues and the notes of the steps, so that a sink does not get a secret.
  Map<String, Object?> toData({Redaction redaction = const Redaction.standard()}) => {
    'requestId': requestId,
    'traceId': ?traceId,
    'startedAt': DataTimestamp(startedAt),
    'duration': duration.inMicroseconds,
    'endpoint': ?endpoint,
    'routeTemplate': ?routeTemplate,
    'workId': ?workId,
    'status': status,
    'terminalNode': terminalNode.wireName,
    'steps': [for (final step in steps) step.toData(redaction: redaction)],
    if (truncated) 'droppedSteps': droppedSteps,
  };
}

/// Records the steps of one request, and then makes the [DecisionTrace].
///
/// Recording only adds a step to a list. It does no I/O and no formatting. The recorder keeps a maximum of
/// [maxSteps] steps and counts the other steps.
final class TraceRecorder {
  /// Makes a recorder for the request [requestId].
  ///
  /// [clock] gives the time since the start of the request. The default is a new [Stopwatch]. Give a different
  /// clock in tests.
  TraceRecorder({
    required this.requestId,
    this.traceId,
    this.parentSpanId,
    this.tracestate,
    this.maxSteps = 500,
    DateTime? startedAt,
    Duration Function()? clock,
  }) : startedAt = startedAt ?? DateTime.now().toUtc(),
       _clock = clock ?? (Stopwatch()..start()).elapsedFunction;

  /// The id of the request.
  final RequestId requestId;

  /// The trace id, or `null`.
  final String? traceId;

  /// The span id of the caller, or `null`.
  final String? parentSpanId;

  /// The W3C `tracestate` of the caller, or `null`. The [span] keeps it.
  final String? tracestate;

  /// The ids of the server span of the request, made when the request starts.
  late final SpanContext span = SpanContext.of(traceId, tracestate: tracestate);

  /// The maximum number of steps to keep.
  final int maxSteps;

  /// The time when the request started.
  final DateTime startedAt;

  /// The name of the endpoint of the request, or `null` if the engine did not find a route.
  String? get endpoint => _endpoint;
  String? _endpoint;

  /// The path template of the route, or `null` if the engine did not find a route.
  String? get routeTemplate => _routeTemplate;
  String? _routeTemplate;

  /// The id of the last unit of work of the request, or `null` before the work begins.
  WorkId? get workId => _workId;
  WorkId? _workId;

  final Duration Function() _clock;
  final List<TraceStep> _steps = [];
  var _dropped = 0;

  /// The time since the start of the request.
  Duration get elapsed => _clock();

  /// Records that the engine visited [node], and the [answer] of the node.
  void visit(Node node, Answer answer, {Duration took = .zero, Issues? issues}) =>
      _add(NodeVisited(_clock(), node, answer, took: took, issues: issues));

  /// Records a note with the name [key] and the [value].
  void note(String key, Object? value) => _add(NoteRecorded(_clock(), key, value));

  /// Records that the interceptor [name] ran from [startedAt] until now.
  void interceptor(String name, Duration startedAt, {required bool swappedRoot, required bool calledNext}) =>
      _add(InterceptorRan(startedAt, name, _clock() - startedAt, swappedRoot: swappedRoot, calledNext: calledNext));

  /// Records that the unit of work did the step [kind].
  void work(WorkEventKind kind, {WorkId? workId, Issues? issues}) =>
      _add(WorkEvent(_clock(), kind, workId: workId, issues: issues));

  /// Records the route of the request: the name of the [endpoint] and the path [template].
  ///
  /// The engine calls this method one time, when it finds the route.
  void recordRoute({required String endpoint, required String template}) {
    assert(_endpoint == null, 'The trace has a route already.');
    _endpoint = endpoint;
    _routeTemplate = template;
  }

  /// Records the [id] of the unit of work of the request, when the work begins.
  ///
  /// A retry begins a new unit of work. Then the trace keeps the id of the last work.
  void recordWork(WorkId id) => _workId = id;

  /// Records that the safety net caught the [error] with its [stackTrace].
  void safetyNet(Object error, StackTrace stackTrace) => _add(SafetyNet.of(_clock(), error, stackTrace));

  /// Records the [call] to another system.
  void outbound(OutboundCall call) => _add(call);

  void _add(TraceStep step) {
    if (_steps.length < maxSteps) {
      _steps.add(step);
    } else {
      _dropped++;
    }
  }

  /// Makes the trace of the request, which ended with the [status] that [terminalNode] decided.
  DecisionTrace finish({
    required int status,
    required Node terminalNode,
    String? endpoint,
    String? routeTemplate,
  }) => .new(
    requestId: requestId,
    traceId: traceId,
    startedAt: startedAt,
    duration: _clock(),
    endpoint: endpoint ?? this.endpoint,
    routeTemplate: routeTemplate ?? this.routeTemplate,
    workId: workId,
    status: status,
    terminalNode: terminalNode,
    steps: _steps,
    droppedSteps: _dropped,
    parentSpanId: parentSpanId,
    span: span,
  );
}

extension on Stopwatch {
  Duration Function() get elapsedFunction =>
      () => elapsed;
}
