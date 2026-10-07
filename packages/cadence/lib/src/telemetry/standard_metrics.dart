/// The standard metrics that the app records for each request, with no code of the app.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../trace/decision_trace.dart';
import 'metrics.dart';

/// The names and the measurements of the standard metrics.
///
/// The app gives each measurement to `Observability.metrics` after each request. Each dimension has a bounded set
/// of values: a route template, an endpoint name, an issue code, a version or an outcome.
abstract final class StandardMetrics {
  /// The duration of each request, a histogram in milliseconds.
  static const duration = 'http.server.request.duration';

  /// The issues of the node that decided the status, a counter.
  static const issues = 'cadence.issues';

  /// The result of the unit of work of a request with a route, a counter.
  static const settle = 'cadence.settle';

  /// The number of times that the engine ran a request again, a counter.
  static const retries = 'cadence.work.retries';

  /// The recorded effects and their deliveries, a counter.
  static const effects = 'cadence.effects';

  /// The requests with an idempotency key, a counter.
  static const idempotency = 'cadence.idempotency';

  /// The requests that a rate limit or a quota refused, a counter.
  static const rateLimited = 'cadence.rate_limited';

  /// The API version of each request with a route, a counter.
  static const versionUsed = 'cadence.version_used';

  /// The uses of a deprecated field or version, a counter.
  static const deprecatedUsed = 'cadence.deprecated_used';

  /// The responses that do not agree with their contract, a counter.
  static const contractViolations = 'cadence.contract_violations';

  /// The value of the `route` dimension for a request with no route.
  static const unmatched = 'unmatched';

  /// Returns the standard measurements of one request, from its [trace]. The [method] is the method of the request.
  ///
  /// The effects are not in the result. Use [effect] for each effect.
  static List<Metric> ofRequest(DecisionTrace trace, String method) {
    final endpoint = trace.endpoint;
    final notes = trace.steps.whereType<NoteRecorded>().toList();
    Iterable<Object?> valuesOf(String key) => notes.where((note) => note.key == key).map((note) => note.value);
    final version = switch (valuesOf('version').lastOrNull) {
      {'version': final String version} => version,
      _ => '1',
    };
    final status = '${trace.status}';
    return [
      Metric(
        duration,
        MetricKind.histogram,
        trace.duration.inMicroseconds / 1000,
        unit: 'ms',
        dimensions: {'method': method, 'route': trace.routeTemplate ?? unmatched, 'status': status, 'version': version},
      ),
      for (final issue in _terminalIssues(trace))
        _count(issues, {'code': issue.code, 'source': issue.source.name, 'status': status}),
      if (endpoint != null) ...[
        _count(versionUsed, {'endpoint': endpoint, 'version': version}),
        _count(settle, {
          'outcome': _settleOutcome(trace),
          'policy': '${valuesOf('settle.policy').lastOrNull ?? 'none'}',
        }),
        if (valuesOf('work.retry').length case final retried when retried > 0)
          _count(retries, {'endpoint': endpoint}, retried),
        for (final outcome in valuesOf('idempotency'))
          _count(idempotency, {'endpoint': endpoint, 'outcome': '$outcome'}),
        for (final policy in valuesOf('rate_limit.policy'))
          _count(rateLimited, {'endpoint': endpoint, 'policy': '$policy'}),
      ],
      for (final use in valuesOf('deprecated_used'))
        if (use case {'endpoint': final Object name})
          _count(deprecatedUsed, {
            'endpoint': '$name',
            if (use['field'] case final Object field) 'field': '$field',
            if (use['version'] case final Object version) 'version': '$version',
          }),
      for (final contract in valuesOf('contract.logged'))
        _count(contractViolations, {'contract': '$contract', 'direction': 'outgoing'}),
    ];
  }

  /// Returns the measurement of one effect of the [type], with the [mode] of its delivery and the [outcome].
  ///
  /// The [outcome] is `recorded`, `dropped`, `delivered` or `failed`.
  static Metric effect({required String type, required String mode, required String outcome}) =>
      _count(effects, {'type': type, 'mode': mode, 'outcome': outcome});

  static Metric _count(String name, Map<String, String> dimensions, [int value = 1]) =>
      Metric(name, MetricKind.counter, value, dimensions: dimensions);

  /// The issues of the last visit to the node that decided the status.
  static Iterable<Issue> _terminalIssues(DecisionTrace trace) {
    for (final step in trace.steps.reversed) {
      if (step case NodeVisited(:final node, :final issues) when node == trace.terminalNode) return issues ?? const [];
    }
    return const [];
  }

  /// The result of the last unit of work: `commit`, `rollback`, or `none` if no work committed or rolled back.
  static String _settleOutcome(DecisionTrace trace) {
    final events = trace.steps.whereType<WorkEvent>().where((event) => event.kind != WorkEventKind.begin);
    return events.lastOrNull?.kind.name ?? 'none';
  }
}
