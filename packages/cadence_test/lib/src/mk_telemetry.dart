/// The telemetry of an app under test, and the check of the dimensions of its metrics.
library;

import 'package:cadence/cadence.dart';
import 'package:matcher/expect.dart' show fail;

import 'mk_logger.dart';

/// Keeps the log lines and the metrics of an app under test.
///
/// Give [observability] to the app. Then read [logs] and [metrics], or use [metric] and
/// [expectBoundedCardinality].
///
/// ```dart
/// final telemetry = MkTelemetry();
/// final app = MkApp<Shop>(routes: routes, dependencies: shop, observability: telemetry.observability);
/// await app.send(MkRequest.get('/products/prd_1'));
/// expect(telemetry.metric('cadence.version_used', {'endpoint': 'GetProduct'}), 1);
/// expectBoundedCardinality(telemetry);
/// ```
final class MkTelemetry {
  /// Makes the telemetry. The app applies the [redaction] before a sink gets a value.
  MkTelemetry({Redaction redaction = const Redaction.standard()}) : _redaction = redaction;

  final Redaction _redaction;

  /// The log lines of the app, at each level.
  final MkLogger logs = MkLogger();

  /// The measurements, in the sequence that the app recorded them.
  final List<Metric> metrics = [];

  /// The export that adds each measurement to [metrics]. Give it to a `MetricsInterceptor` or to the code of the
  /// app, so that [expectBoundedCardinality] checks those metrics also.
  late final MetricExport export = _KeepExport(metrics);

  /// The telemetry to give to the app: the [logs], the redaction and the [export].
  late final Observability observability = Observability(
    logs: LogPolicy(outputs: [logs.output]),
    redaction: _redaction,
    metrics: export,
  );

  /// Returns the sum of the values of the metric [name], for each measurement that has each of the [dimensions].
  ///
  /// A measurement can have more dimensions than [dimensions]. If no measurement agrees, the sum is 0.
  num metric(String name, {Map<String, String> dimensions = const {}}) => metrics
      .where(
        (metric) =>
            metric.name == name &&
            dimensions.entries.every((dimension) => metric.dimensions[dimension.key] == dimension.value),
      )
      .fold<num>(0, (sum, metric) => sum + metric.value);
}

/// Fails the test if a dimension of a metric in [telemetry] does not have a bounded set of values.
///
/// A dimension is not bounded if one of these conditions is true:
///
/// - A value is the raw path of a request, and is not a route template.
/// - A value is the id of a request or of a trace.
/// - The dimension has more than [maxValues] different values.
///
/// The paths and the ids come from the log lines in [MkTelemetry.logs]. The failure lists each problem.
void expectBoundedCardinality(MkTelemetry telemetry, {int maxValues = 50}) {
  final paths = <String>{};
  final templates = <String>{};
  final ids = <String>{};
  for (final record in telemetry.logs.records) {
    if (record['path'] case final String path) paths.add(path);
    if (record['routeTemplate'] case final String template) templates.add(template);
    if (record['requestId'] case final String id) ids.add(id);
    if (record['traceId'] case final String id) ids.add(id);
  }
  final problems = <String>{};
  final values = <(String, String), Set<String>>{};
  for (final metric in telemetry.metrics) {
    for (final MapEntry(:key, :value) in metric.dimensions.entries) {
      (values[(metric.name, key)] ??= {}).add(value);
      if (paths.contains(value) && !templates.contains(value)) {
        problems.add('${metric.name}: the dimension $key has the raw path $value. Use the route template.');
      }
      if (ids.contains(value)) problems.add('${metric.name}: the dimension $key has the id $value.');
    }
  }
  for (final MapEntry(key: (name, key), :value) in values.entries) {
    if (value.length > maxValues) {
      problems.add('$name: the dimension $key has ${value.length} values. The maximum is $maxValues.');
    }
  }
  if (problems.isNotEmpty) fail('expectBoundedCardinality:\n${problems.map((problem) => '- $problem').join('\n')}');
}

final class _KeepExport extends MetricExport {
  _KeepExport(this.metrics);

  final List<Metric> metrics;

  @override
  void record(Metric metric) => metrics.add(metric);
}
