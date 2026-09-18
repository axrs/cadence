/// The summary line of a request, and the log policy of the app.
library;

import '../trace/decision_trace.dart';
import '../trace/node.dart';
import 'json_logger.dart';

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
  /// A `5xx` status gives [LogLevel.error]. A usual `4xx` status gives [LogLevel.info]: these are `401`, `403`,
  /// `409` and `422`, and `400` if [logBadRequests] is `false`. Another `4xx` status gives [LogLevel.warn]. All other
  /// statuses give [LogLevel.info].
  LogLevel level({bool logBadRequests = false}) => switch (status) {
    >= 500 => LogLevel.error,
    401 || 403 || 409 || 422 => LogLevel.info,
    400 when !logBadRequests => LogLevel.info,
    >= 400 => LogLevel.warn,
    _ => LogLevel.info,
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
  /// If the level is [LogLevel.error], the line also has the full trace in the field `trace`.
  void writeTo(JsonLogger logger, {bool logBadRequests = false}) {
    final level = this.level(logBadRequests: logBadRequests);
    logger.log(level, message, {...toData(), if (level == LogLevel.error) 'trace': trace.toData()});
  }
}

/// How the app writes its logs.
final class LogPolicy {
  /// Writes JSON logs, one object on each line, with [write]. The default writer is `print`.
  const LogPolicy.json({this.write = print});

  /// Writes one line of the log.
  final LineWriter write;

  /// Returns a logger that writes with this policy. Each record has the [context].
  JsonLogger logger({Map<String, Object?> context = const {}, DateTime Function()? clock}) =>
      JsonLogger(write: write, context: context, clock: clock);
}

/// The telemetry of the app. For now, this is only the [logs]. Spans, metrics and trace stores come later.
final class Observability {
  /// Makes the telemetry of the app with the [logs].
  const Observability({this.logs = const LogPolicy.json()});

  /// The default: JSON logs and summary lines on the standard output, and no exporters.
  const Observability.stdout() : logs = const LogPolicy.json();

  /// How the app writes its logs.
  final LogPolicy logs;
}
