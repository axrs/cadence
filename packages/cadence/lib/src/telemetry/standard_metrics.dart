/// The standard metrics that the app records for each request, with no code of the app.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/system_policy.dart';
import '../trace/decision_trace.dart';
import '../trace/trace_facts.dart';
import 'metrics.dart';

/// The names and the measurements of the standard metrics.
///
/// The app gives each measurement to `Observability.metrics` after each request. Each dimension has a bounded set
/// of values: a route template, an endpoint name, an issue code, a version or an outcome.
abstract final class StandardMetrics {
  /// The duration of each request, a histogram in milliseconds. An unknown method is [otherMethod].
  static const duration = 'http.server.request.duration';

  /// The duration of each call to another system with `ctx.outbound`, a histogram in milliseconds.
  ///
  /// The dimensions are `service`, `method` and `status`. The `status` is the class of the status, for example
  /// `2xx`. A call with no status is `timeout` or `error` if it failed, and `none` if it passed.
  static const clientDuration = 'http.client.request.duration';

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

  /// The requests in flight for a `concurrent` rate limit, a gauge.
  ///
  /// The dimensions are `endpoint` and `policy`. A limit by subject or by tenant gives the sum of all its keys on the
  /// endpoint, so the dimensions stay bounded. The app records the gauge each time the count changes.
  static const inFlight = 'cadence.rate_limit.in_flight';

  /// The requests in flight in the process that `RequestLimits.inFlight` counts, a gauge.
  ///
  /// The gauge has no dimensions. The app records it each time the count changes, and only if the limit is on.
  static const serverInFlight = 'cadence.server.in_flight';

  /// The API version of each request with a route, a counter.
  static const versionUsed = 'cadence.version_used';

  /// The uses of a deprecated field or version, a counter. The `field` dimension has `*` for each index and key.
  static const deprecatedUsed = 'cadence.deprecated_used';

  /// The issues that an endpoint gives and does not declare, a counter.
  static const undeclaredIssues = 'cadence.issues.undeclared';

  /// The key of the trace note for an issue that the endpoint does not declare. The value is the code.
  static const undeclaredNote = 'issues.undeclared';

  /// The responses that do not agree with their contract, a counter.
  static const contractViolations = 'cadence.contract_violations';

  /// The value of the `method` dimension for a method that is not in `SystemPolicy.knownMethods`.
  ///
  /// The name comes from the semantic conventions of OpenTelemetry. A client chooses the method, so the app does not
  /// put an unknown method in a dimension.
  static const otherMethod = '_OTHER';

  /// The value of the `route` dimension for a request with no route.
  static const unmatched = 'unmatched';

  /// Returns the standard measurements of one request, from its [trace]. The [method] is the method of the request.
  /// The `code` dimension gives the code that a client sees, in the [namespace].
  ///
  /// The effects are not in the result. Use [effect] for each effect.
  static List<Metric> ofRequest(DecisionTrace trace, String method, {String namespace = Problem.defaultNamespace}) {
    final status = '${trace.status}';
    return [
      Metric(
        duration,
        .histogram,
        trace.duration.inMicroseconds / 1000,
        unit: 'ms',
        dimensions: {
          'method': method,
          'route': trace.routeTemplate ?? unmatched,
          'status': status,
          'version': trace.apiVersion,
        },
      ),
      for (final issue in trace.terminalIssues)
        _count(issues, {
          'code': Problem.publicCode(issue.code, namespace: namespace),
          'source': issue.source.name,
          'status': status,
        }),
      if (trace.endpoint case final endpoint?) ..._ofEndpoint(trace, endpoint),
      ..._ofNotes(trace),
      for (final step in trace.steps)
        if (step is OutboundCall) outbound(step),
    ];
  }

  /// Gives the counts of a request that matched the [endpoint]. These counts are:
  ///
  /// - the version and the settle step.
  /// - the retries, the idempotency and the rate limits.
  /// - the issues that the endpoint did not declare.
  static List<Metric> _ofEndpoint(DecisionTrace trace, String endpoint) {
    Iterable<Object?> valuesOf(String key) => trace.notesOf(key);
    return [
      _count(versionUsed, {'endpoint': endpoint, 'version': trace.apiVersion}),
      _count(settle, {
        'outcome': trace.settleOutcome,
        'policy': '${valuesOf('settle.policy').lastOrNull ?? 'none'}',
      }),
      if (valuesOf('work.retry').length case final retried when retried > 0)
        _count(retries, {'endpoint': endpoint}, value: retried),
      for (final outcome in valuesOf('idempotency'))
        _count(idempotency, {'endpoint': endpoint, 'outcome': '${outcome ?? 'null'}'}),
      for (final policy in valuesOf('rate_limit.policy'))
        _count(rateLimited, {'endpoint': endpoint, 'policy': '${policy ?? 'null'}'}),
      for (final code in valuesOf(undeclaredNote))
        _count(undeclaredIssues, {'endpoint': endpoint, 'code': '${code ?? 'null'}'}),
    ];
  }

  /// Gives the counts of the notes of the [trace] for the deprecated fields and the contracts that the engine
  /// logged.
  static List<Metric> _ofNotes(DecisionTrace trace) => [
    for (final use in trace.notesOf('deprecated_used'))
      if (use case {'endpoint': final Object name})
        _count(deprecatedUsed, {
          'endpoint': '$name',
          if (use['fieldPattern'] ?? use['field'] case final Object field) 'field': '$field',
          if (use['version'] case final Object version) 'version': '$version',
        }),
    for (final contract in trace.notesOf('contract.logged'))
      _count(contractViolations, {'contract': '${contract ?? 'null'}', 'direction': 'outgoing'}),
  ];

  /// Returns the measurement of the [call] to another system: [clientDuration].
  ///
  /// A method that is not in `SystemPolicy.standardMethods` is [otherMethod]. The route of the call is not a
  /// dimension: the span of the call has it.
  static Metric outbound(OutboundCall call) => .new(
    clientDuration,
    .histogram,
    call.took.inMicroseconds / 1000,
    unit: 'ms',
    dimensions: {'method': methodOf(call.method), 'service': call.service, 'status': statusClassOf(call)},
  );

  /// Returns the value of [method] for a dimension: the method, or [otherMethod] if it is not standard.
  static String methodOf(HttpMethod method) =>
      SystemPolicy.standardMethods.contains(method) ? method.value : otherMethod;

  /// Returns the class of the status of the [call], for example `2xx`.
  ///
  /// A call with no status gives `timeout` for `UpstreamTimedOut`, `error` for another issue, and `none` if it
  /// passed. A status out of the range 100 to 599 gives `other`.
  static String statusClassOf(OutboundCall call) => switch (call.status) {
    final status? when status >= 100 && status < 600 => '${status ~/ 100}xx',
    _? => 'other',
    null when call.issues?.any((issue) => issue.kind is UpstreamTimedOut) ?? false => 'timeout',
    null when call.issues != null => 'error',
    null => 'none',
  };

  /// Returns the measurement of one effect of the [type], with the [mode] of its delivery and the [outcome].
  ///
  /// The [outcome] is `recorded`, `dropped`, `delivered` or `failed`.
  static Metric effect({required String type, required String mode, required String outcome}) =>
      _count(effects, {'type': type, 'mode': mode, 'outcome': outcome});

  /// Returns the measurement of the requests in flight for the `concurrent` limit [policy] on the [endpoint]:
  /// [inFlight], with the [count].
  static Metric inFlightOf({required String endpoint, required String policy, required int count}) =>
      .new(inFlight, .gauge, count, dimensions: {'endpoint': endpoint, 'policy': policy});

  /// Returns the measurement of the requests in flight of the process: [serverInFlight], with the [count].
  static Metric serverInFlightOf(int count) => .new(serverInFlight, .gauge, count, dimensions: const {});

  static Metric _count(String name, Map<String, String> dimensions, {int value = 1}) =>
      .new(name, .counter, value, dimensions: dimensions);
}
