/// The record of the path of one request through the decision diagram.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';
import '../telemetry/redaction.dart';
import '../work/unit_of_work.dart' show WorkId;
import 'node.dart';
import 'span_context.dart';

part 'trace_steps.dart';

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
