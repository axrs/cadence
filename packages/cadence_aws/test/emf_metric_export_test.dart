import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:test/test.dart';

final at = DateTime.utc(2026, 12, 9, 10);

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
        MetricKind.histogram,
        12.5,
        unit: 'ms',
        dimensions: {'method': 'GET', 'route': '/products/:productId', 'status': '200', 'version': '1'},
      ),
    );
    expect(lines, hasLength(1));
    expect(jsonDecode(lines.single), {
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
    });
  });

  test('a counter with no unit counts, and the units map to CloudWatch units', () {
    Metric of(MetricKind kind, String? unit) => Metric('m', kind, 1, unit: unit);
    expect(EmfMetricExport.unitOf(of(MetricKind.counter, null)), 'Count');
    expect(EmfMetricExport.unitOf(of(MetricKind.gauge, null)), 'None');
    expect(EmfMetricExport.unitOf(of(MetricKind.histogram, 's')), 'Seconds');
    expect(EmfMetricExport.unitOf(of(MetricKind.gauge, 'By')), 'Bytes');
    expect(EmfMetricExport.unitOf(of(MetricKind.gauge, 'furlongs')), 'None');
  });

  test('a value that is not finite, too many dimensions and a name that is a dimension are dropped', () {
    export
      ..record(const Metric('m', MetricKind.gauge, double.nan))
      ..record(Metric('m', MetricKind.gauge, 1, dimensions: {for (var i = 0; i < 30; i++) 'd$i': 'v'}))
      ..record(const Metric('service', MetricKind.gauge, 1));
    expect(lines, isEmpty);
  });

  test('a writer that throws does not stop the request', () {
    final failing = EmfMetricExport(namespace: 'Shop', write: (_) => throw StateError('closed'));
    expect(() => failing.record(const Metric('m', MetricKind.counter, 1)), returnsNormally);
  });
}
