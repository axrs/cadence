/// The spans of a request, in the model of OpenTelemetry, and the exports that get them.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../trace/decision_trace.dart';
import '../trace/node.dart';
import '../trace/span_context.dart';
import '../trace/trace_facts.dart';
import 'logger.dart';
import 'standard_metrics.dart';

/// The kind of a span, as in OpenTelemetry.
enum SpanKind {
  /// The work of the server for one request.
  server,

  /// A part of the work in the process.
  internal,

  /// A call to another system.
  client,

  /// A message that the app sends, for example an effect.
  producer,

  /// A message that the app gets, for example a job.
  consumer,
}

/// A thing that occurred in a span, at a time. A node visit is an event on its phase span.
final class SpanEvent {
  /// Makes the event [name] at the time [at].
  const SpanEvent(this.name, this.at, {this.attributes = const {}});

  /// The name, for example `is_forbidden`.
  final String name;

  /// The time of the event.
  final DateTime at;

  /// The attributes, for example `{'cadence.answer': 'no'}`.
  final Map<String, Object> attributes;

  /// The event as Data. The time is in UTC, in RFC 3339.
  Map<String, Object?> toData() => {
    'name': name,
    'time': at.toUtc().toIso8601String(),
    if (attributes.isNotEmpty) 'attributes': attributes,
  };
}

/// A link from a span to a span of another trace, for example from the delivery of an effect to its request.
final class SpanLink {
  /// Makes a link to the span [spanId] of the trace [traceId].
  const SpanLink(this.traceId, this.spanId);

  /// The trace id: 32 hexadecimal digits.
  final String traceId;

  /// The span id: 16 hexadecimal digits.
  final String spanId;

  /// The link as Data.
  Map<String, Object?> toData() => {'traceId': traceId, 'spanId': spanId};
}

/// One span: a unit of work with a start, an end, attributes and events.
///
/// The attributes follow the HTTP semantic conventions of OpenTelemetry, with the cadence attributes.
/// They never have a message, a value of the request or a secret: only codes, names and outcomes.
final class Span {
  /// Makes the span [name] of the trace [traceId].
  const Span({
    required this.name,
    required this.kind,
    required this.traceId,
    required this.spanId,
    required this.start,
    required this.end,
    this.parentSpanId,
    this.attributes = const {},
    this.events = const [],
    this.links = const [],
    this.error = false,
  });

  /// The name, for example `GET /products/:productId`.
  final String name;

  /// The kind.
  final SpanKind kind;

  /// The trace id: 32 hexadecimal digits.
  final String traceId;

  /// The span id: 16 hexadecimal digits.
  final String spanId;

  /// The span id of the parent, or `null` for a root span.
  final String? parentSpanId;

  /// The time when the span started.
  final DateTime start;

  /// The time when the span ended.
  final DateTime end;

  /// The attributes, for example `{'http.response.status_code': 200}`.
  final Map<String, Object> attributes;

  /// The events, in sequence.
  final List<SpanEvent> events;

  /// The links to the spans of other traces.
  final List<SpanLink> links;

  /// Whether the span has the status `error`. A server span has it for a `5xx` status.
  final bool error;

  /// The span as Data. The times are in UTC, in RFC 3339.
  Map<String, Object?> toData() => {
    'name': name,
    'kind': kind.name,
    'traceId': traceId,
    'spanId': spanId,
    'parentSpanId': ?parentSpanId,
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
    if (attributes.isNotEmpty) 'attributes': attributes,
    if (events.isNotEmpty) 'events': [for (final event in events) event.toData()],
    if (links.isNotEmpty) 'links': [for (final link in links) link.toData()],
    if (error) 'status': 'error',
  };

  @override
  String toString() => 'Span($name ${kind.name} $spanId)';

  /// Returns a new random span id: 16 hexadecimal digits.
  static String newSpanId() => SpanContext.newSpanId();

  /// Returns a new random trace id: 32 hexadecimal digits.
  static String newTraceId() => SpanContext.newTraceId();

  /// Returns the W3C trace id of [traceId]. See `SpanContext.traceIdOf`.
  static String traceIdOf(String? traceId) => SpanContext.traceIdOf(traceId);
}

/// A place that gets the spans of an app.
///
/// Implement this class to send the spans to a system of your choice, for example an OTLP collector. [record] must
/// not throw.
///
/// - [SpanExport.none] drops each span. This is the default of `Observability.spans`.
/// - [SpanExport.stdout] writes each span as one JSON object on one line.
/// - [SpanExport.composite] gives each span to each of its exports.
abstract class SpanExport {
  /// Lets a subclass have a `const` constructor.
  const SpanExport();

  /// Drops each span.
  const factory SpanExport.none() = _NoSpans;

  /// Writes each span as one JSON object on one line, with [write]. The default writer is `print`.
  const factory SpanExport.stdout({LineWriter write}) = _LineSpans;

  /// Gives each span to each export in [exports], in sequence. An export that throws does not stop the next export.
  const factory SpanExport.composite(List<SpanExport> exports) = _CompositeSpans;

  /// Records the [span]. This method must not throw.
  void record(Span span);
}

final class _NoSpans extends SpanExport {
  const _NoSpans();

  @override
  void record(Span span) {}
}

final class _LineSpans extends SpanExport {
  const _LineSpans({this.write = print});

  final LineWriter write;

  @override
  void record(Span span) {
    try {
      write(jsonEncode(span.toData()));
    } on Object {
      // Drop the span. A span must not stop the request.
    }
  }
}

final class _CompositeSpans extends SpanExport {
  const _CompositeSpans(this.exports);

  final List<SpanExport> exports;

  @override
  void record(Span span) {
    for (final export in exports) {
      try {
        export.record(span);
      } on Object {
        // Drop the span for this export only.
      }
    }
  }
}

/// Returns the spans of one request, from its finished [trace]: the server span, then one span for each phase.
/// The issue codes of the server span are the codes that a client sees, in the [namespace].
///
/// The [method] is the method of the request. The server span has the name `<method> <route template>`, or only
/// the method if no route matched. Each phase span is a child of the server span, and has a node visit of its
/// phase as an event.
List<Span> requestSpans(DecisionTrace trace, String method, {String namespace = Problem.defaultNamespace}) {
  final (traceId, serverId, start) = (trace.span.traceId, trace.span.spanId, trace.startedAt);
  final visits = <Phase, List<NodeVisited>>{};
  for (final step in trace.steps) {
    if (step case NodeVisited(:final node)) (visits[node.phase] ??= []).add(step);
  }
  return [
    _serverSpan(trace, method, namespace: namespace),
    for (final MapEntry(key: phase, value: steps) in visits.entries) _phaseSpan(trace, phase, steps),
    for (final step in trace.steps)
      if (step is OutboundCall)
        clientSpan(step, traceId: traceId, parentSpanId: serverId, start: start, namespace: namespace),
  ];
}

/// Gives the server span of the request of the [trace], with the attributes of the request and its answer.
Span _serverSpan(DecisionTrace trace, String method, {required String namespace}) {
  final start = trace.startedAt;
  return Span(
    name: trace.routeTemplate == null ? method : '$method ${trace.routeTemplate}',
    kind: .server,
    traceId: trace.span.traceId,
    spanId: trace.span.spanId,
    parentSpanId: trace.parentSpanId,
    start: start,
    end: start.add(trace.duration),
    error: trace.status >= 500,
    attributes: _serverAttributes(trace, method, namespace: namespace),
  );
}

/// Gives the attributes of the server span of the [trace].
Map<String, Object> _serverAttributes(DecisionTrace trace, String method, {required String namespace}) {
  final issues = [for (final issue in trace.terminalIssues) Problem.publicCode(issue.code, namespace: namespace)];
  final idempotency = trace.notesOf('idempotency').lastOrNull;
  return {
    'http.request.method': method,
    'http.route': ?trace.routeTemplate,
    'http.response.status_code': trace.status,
    'cadence.request_id': trace.requestId,
    'cadence.endpoint': ?trace.endpoint,
    // The condition tests the endpoint, not the value.
    // ignore: prefer-null-aware-elements
    if (trace.endpoint != null) 'cadence.api_version': trace.apiVersion,
    'cadence.version_source': ?trace.versionSource,
    'cadence.terminal_node': trace.terminalNode.wireName,
    if (issues.isNotEmpty) 'cadence.issue_codes': issues,
    // The condition tests the endpoint, not the value.
    // ignore: prefer-null-aware-elements
    if (trace.endpoint != null) 'cadence.settle': trace.settleOutcome,
    if (idempotency != null) 'cadence.idempotency': '$idempotency',
  };
}

/// Gives the span of the [phase] of the [trace], with an event for each of its [steps]. The span is a child of the
/// server span.
Span _phaseSpan(DecisionTrace trace, Phase phase, List<NodeVisited> steps) {
  final start = trace.startedAt;
  return Span(
    name: 'cadence.phase ${phase.name.toUpperCase()}',
    kind: .internal,
    traceId: trace.span.traceId,
    spanId: Span.newSpanId(),
    parentSpanId: trace.span.spanId,
    start: start.add(steps.first.at),
    end: start.add(steps.map((step) => step.at + step.took).reduce((a, b) => a > b ? a : b)),
    events: [
      for (final step in steps)
        SpanEvent(step.node.wireName, start.add(step.at), attributes: {'cadence.answer': step.answer.name}),
    ],
  );
}

/// Returns the client span of the [call] to another system. The span is a child of [parentSpanId].
///
/// The [start] is the start of the request or the attempt. The name is `<method> <route template>`. The span has the
/// status `error` if the call failed, or if its status is 400 or more, as the conventions of OpenTelemetry say.
Span clientSpan(
  OutboundCall call, {
  required String traceId,
  required String parentSpanId,
  required DateTime start,
  String namespace = Problem.defaultNamespace,
}) {
  final method = StandardMetrics.methodOf(call.method);
  final issues = call.issues;
  return Span(
    name: '$method ${call.route}',
    kind: .client,
    traceId: traceId,
    spanId: call.spanId,
    parentSpanId: parentSpanId,
    start: start.add(call.at),
    end: start.add(call.at + call.took),
    error: call.failed,
    attributes: {
      'http.request.method': method,
      'url.template': call.route,
      'peer.service': call.service,
      'http.response.status_code': ?call.status,
      if (issues != null)
        'cadence.issue_codes': [for (final issue in issues) Problem.publicCode(issue.code, namespace: namespace)],
    },
  );
}
