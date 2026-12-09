import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:test/test.dart';

final at = DateTime.utc(2026, 12, 9, 10);

/// The EMF line of a duration of 12.5 ms of GET /products/:productId at [at].
Map<String, Object?> _durationLine(DateTime at) => {
  '_aws': {
    'Timestamp': at.millisecondsSinceEpoch,
    'CloudWatchMetrics': [
      {
        'Namespace': 'Shop',
        'Dimensions': [
          ['service', 'method', 'route', 'status', 'version'],
        ],
        'Metrics': [
          {'Name': 'http.server.request.duration', 'Unit': 'Milliseconds'},
        ],
      },
    ],
  },
  'service': 'shop',
  'method': 'GET',
  'route': '/products/:productId',
  'status': '200',
  'version': '1',
  'http.server.request.duration': 12.5,
};

void main() {
  late List<String> lines;
  late EmfMetricExport export;

  setUp(() {
    lines = [];
    export = EmfMetricExport(
      namespace: 'Shop',
      dimensions: const {'service': 'shop'},
      write: lines.add,
      clock: () => at,
    );
  });

  test('a measurement becomes one EMF line with its dimensions, its value and its unit', () {
    export.record(
      const Metric(
        MetricsInterceptor.duration,
        .histogram,
        12.5,
        unit: 'ms',
        dimensions: {'method': 'GET', 'route': '/products/:productId', 'status': '200', 'version': '1'},
      ),
    );
    expect(jsonDecode(lines.single), _durationLine(at));
  });

  for (final (kind, unit, cloudWatch) in [
    (MetricKind.counter, null, 'Count'),
    (MetricKind.gauge, null, 'None'),
    (MetricKind.histogram, 's', 'Seconds'),
    (MetricKind.gauge, 'By', 'Bytes'),
    (MetricKind.gauge, 'furlongs', 'None'),
  ]) {
    test('a ${kind.name} with the unit $unit has the CloudWatch unit $cloudWatch', () {
      expect(EmfMetricExport.unitOf(Metric('m', kind, 1, unit: unit)), cloudWatch);
    });
  }

  for (final (name, metric) in [
    ('a value that is not finite', const Metric('m', .gauge, double.nan)),
    (
      'too many dimensions',
      Metric('m', .gauge, 1, dimensions: Map.fromIterables(List.generate(30, (i) => 'd$i'), List.filled(30, 'v'))),
    ),
    ('a name that is a dimension', const Metric('service', .gauge, 1)),
  ]) {
    test('a measurement with $name is dropped', () {
      export.record(metric);
      expect(lines, isEmpty);
    });
  }

  test('a writer that throws does not stop the request', () {
    final failing = EmfMetricExport(namespace: 'Shop', write: (_) => throw StateError('closed'));
    expect(() => failing.record(const Metric('m', .counter, 1)), returnsNormally);
  });
}
