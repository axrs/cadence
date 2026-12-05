/// Metrics for CloudWatch in the Embedded Metric Format (EMF).
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';

/// Writes each measurement as one log line in the CloudWatch Embedded Metric Format.
///
/// CloudWatch Logs reads the line and makes the metric. Thus a Lambda function needs no agent and no call to
/// CloudWatch, and a metric adds no time to the response. The runtime of Lambda sends each line of the standard
/// output to CloudWatch Logs.
///
/// ```dart
/// final metrics = EmfMetricExport(namespace: 'Shop');
/// App.build(interceptors: [MetricsInterceptor(metrics)], …);
/// ```
///
/// Each dimension of the measurement and each of the [dimensions] of the export becomes one dimension of the
/// metric. CloudWatch allows a maximum of 30 dimensions. If a measurement has more, or its value is not finite,
/// the export drops it. This export does not throw.
final class EmfMetricExport implements MetricExport {
  /// Makes the export for the CloudWatch [namespace], for example `Shop`.
  ///
  /// The [dimensions] go on each metric, for example `{'service': 'shop'}`. The default [write] is `print`, and the
  /// default [clock] is the clock of the system.
  const EmfMetricExport({
    required this.namespace,
    this.dimensions = const {},
    this.write = print,
    DateTime Function()? clock,
  }) : _clock = clock;

  /// The largest number of dimensions in one metric.
  static const maxDimensions = 30;

  /// The namespace of the metrics in CloudWatch.
  final String namespace;

  /// The dimensions that go on each metric.
  final Map<String, String> dimensions;

  /// The writer of each line.
  final LineWriter write;

  final DateTime Function()? _clock;

  @override
  void record(Metric metric) {
    try {
      if (line(metric) case final text?) write(text);
    } on Object {
      // Drop the measurement. A metric must not stop the request.
    }
  }

  /// Gives the EMF line of the [metric], or `null` if CloudWatch cannot take it.
  String? line(Metric metric) {
    final all = {...dimensions, ...metric.dimensions};
    if (!metric.value.isFinite || all.length > maxDimensions || all.containsKey(metric.name)) return null;
    final now = (_clock ?? DateTime.now)();
    return jsonEncode({
      '_aws': {
        'Timestamp': now.millisecondsSinceEpoch,
        'CloudWatchMetrics': [
          {
            'Namespace': namespace,
            'Dimensions': [all.keys.toList()],
            'Metrics': [
              {'Name': metric.name, 'Unit': unitOf(metric)},
            ],
          },
        ],
      },
      ...all,
      metric.name: metric.value,
    });
  }

  /// Gives the CloudWatch unit of the [metric].
  ///
  /// The unit of the measurement gives `Milliseconds`, `Seconds`, `Bytes` or `Percent`. A counter with no unit gives
  /// `Count`. Each other metric gives `None`.
  static String unitOf(Metric metric) => switch (metric.unit) {
    'ms' => 'Milliseconds',
    's' => 'Seconds',
    'us' || 'µs' => 'Microseconds',
    'By' || 'bytes' => 'Bytes',
    '%' => 'Percent',
    null when metric.kind == .counter => 'Count',
    '1' || '{count}' => 'Count',
    _ => 'None',
  };
}
