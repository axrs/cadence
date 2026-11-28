/// The summary line of a request, and the log policy of the app.
library;

import '../trace/decision_trace.dart';
import '../trace/node.dart';
import '../trace/trace_sampling.dart';
import 'logger.dart';
import 'metrics.dart';
import 'redaction.dart';
import 'spans.dart';

/// The facts about one request that the app logs for each request, with or without a kept trace.
///
/// The summary says what happened. The [trace] says why.
final class RequestSummary {
  /// Makes the summary of the [trace].
  RequestSummary.of(this.trace);

  /// The trace of the request.
  final DecisionTrace trace;

  /// The status of the response.
  int get status => trace.status;

  /// The last node of the decision diagram that ran.
  Node get terminalNode => trace.terminalNode;

  /// The text of the summary line, for example `403 at is_forbidden`.
  String get message => '$status at ${terminalNode.wireName}';

  /// The level of the summary line.
  ///
  /// A `5xx` status gives [LogLevel.error]. A usual `4xx` status gives [LogLevel.info]: these are `401`, `403` and
  /// `409`, and `400` and `422` if [logBadRequests] is `false`. Another `4xx` status gives [LogLevel.warn]. All other
  /// statuses give [LogLevel.info].
  LogLevel level({bool logBadRequests = false}) => switch (status) {
    >= 500 => .error,
    401 || 403 || 409 => .info,
    400 || 422 when !logBadRequests => .info,
    >= 400 => .warn,
    // The guards above need their order, so the cases stay apart.
    // ignore: no-equal-switch-expression-cases
    _ => .info,
  };

  /// The fields of the summary line. A field without a value is not in the map.
  ///
  /// The `durationMs` field is the duration of the request in milliseconds, with a fraction.
  Map<String, Object?> toData() => {
    'requestId': trace.requestId,
    'traceId': ?trace.traceId,
    'endpoint': ?trace.endpoint,
    'routeTemplate': ?trace.routeTemplate,
    'status': status,
    'terminalNode': terminalNode.wireName,
    'durationMs': trace.duration.inMicroseconds / 1000,
  };

  /// Writes the summary line to [logger].
  ///
  /// If the level is [LogLevel.error], the line also has the full trace in the field `trace`. The redaction of the
  /// logger applies to the trace. If the context of the [logger] has a key of [toData], for example `requestId`,
  /// the line has the value of the context only.
  void writeTo(Logger logger, {bool logBadRequests = false}) {
    final level = this.level(logBadRequests: logBadRequests);
    logger.log(
      level,
      message,
      fields: {
        for (final MapEntry(:key, :value) in toData().entries)
          if (!logger.context.containsKey(key)) key: value,
        if (level == .error) 'trace': trace,
      },
    );
  }
}

/// How the app writes its logs.
final class LogPolicy {
  /// Writes the logs to the [outputs], each output with its format and its minimum level.
  ///
  /// The default is one JSONL output at the level `info`, with `print`. If [summary] is `true`, the app writes one
  /// summary line for each request. If [logBadRequests] is `true`, the summary line of a `400` or a `422` has the level
  /// `warn`, not `info`.
  const LogPolicy({List<LogOutput> outputs = const [LogOutput()], this.summary = true, this.logBadRequests = false})
    : _outputs = outputs,
      _write = null;

  /// Writes JSON logs, one object on each line, with [write], at the level `info` and higher. The default writer is
  /// `print`. The other parameters have the same meaning as in [LogPolicy.new].
  const LogPolicy.json({LineWriter write = print, this.summary = true, this.logBadRequests = false})
    : _outputs = const [],
      _write = write;

  final List<LogOutput> _outputs;
  final LineWriter? _write;

  /// The places that get the lines of the log.
  List<LogOutput> get outputs => switch (_write) {
    final write? => [LogOutput(write: write)],
    null => _outputs,
  };

  /// Whether the app writes one summary line for each request. The default is `true`.
  final bool summary;

  /// Whether the summary line of a `400` or a `422` has the level `warn`. The default is `false`, so the level is `info`.
  final bool logBadRequests;

  /// Returns a logger that writes with this policy. Each record has the [context], and the [redaction] applies to
  /// each record.
  Logger logger({
    Map<String, Object?> context = const {},
    DateTime Function()? clock,
    Redaction redaction = const Redaction.standard(),
  }) => .to(outputs, context: context, clock: clock, redaction: redaction);
}

/// The telemetry of the app: the [logs], the [redaction], the [metrics], the [spans] and the [traces].
final class Observability {
  /// Makes the telemetry of the app with the [logs], the [redaction], the [metrics], the [spans] and the [traces].
  const Observability({
    this.logs = const LogPolicy.json(),
    this.redaction = const Redaction.standard(),
    this.metrics = const MetricExport.none(),
    this.spans = const SpanExport.none(),
    this.traces = const TracePolicy.none(),
  });

  /// The default: JSON logs and summary lines on the standard output, the standard redaction, and no exporters.
  const Observability.stdout()
    : logs = const LogPolicy.json(),
      redaction = const Redaction.standard(),
      metrics = const MetricExport.none(),
      spans = const SpanExport.none(),
      traces = const TracePolicy.none();

  /// How the app writes its logs.
  final LogPolicy logs;

  /// The rule that removes secrets from values before any sink gets them.
  final Redaction redaction;

  /// The export that gets the standard metrics of each request. The default drops each measurement.
  ///
  /// For the names and the dimensions, see `StandardMetrics`.
  final MetricExport metrics;

  /// The export that gets the spans of each request: the server span and one span for each phase. The default drops
  /// each span.
  final SpanExport spans;

  /// Where the app keeps the traces of its requests, and which traces it keeps. The default keeps no trace.
  ///
  /// The app gives each kept trace to the store after the response, with the [redaction].
  final TracePolicy traces;

  /// Returns a copy of the telemetry whose [redaction] gives the issue codes in the [namespace].
  ///
  /// `App.build` calls this method with the namespace of the app.
  Observability withNamespace(String namespace) => .new(
    logs: logs,
    redaction: redaction.withNamespace(namespace),
    metrics: metrics,
    spans: spans,
    traces: traces,
  );

  /// Returns a logger that writes with [logs] and applies [redaction]. Each record has the [context].
  Logger logger({Map<String, Object?> context = const {}, DateTime Function()? clock}) =>
      logs.logger(context: context, clock: clock, redaction: redaction);
}
