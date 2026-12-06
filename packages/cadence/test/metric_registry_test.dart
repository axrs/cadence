import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

final class _Clock implements Clock {
  DateTime time = DateTime.utc(2026, 12, 8, 12);

  void advance(Duration duration) => time = time.add(duration);

  @override
  DateTime now() => time;
}

/// The Data of a meter with a count of 2 and no tick.
const emptyMeter = {
  'count': 2,
  'm15_rate': 0.0,
  'm1_rate': 0.0,
  'm5_rate': 0.0,
  'mean_rate': 0,
  'units': 'events/second',
};

/// The fields of the Data of a timer, in sequence.
const timerFields = [
  'count', 'max', 'mean', 'min', 'p50', 'p75', 'p95', 'p98', 'p99', 'p999', 'stddev', //
  'm15_rate', 'm1_rate', 'm5_rate', 'mean_rate', 'duration_units', 'rate_units',
];

void main() {
  late _Clock clock;
  late MetricRegistry registry;

  setUp(() {
    clock = _Clock();
    registry = MetricRegistry(clock: clock, random: Random(1));
  });

  test('a counter goes up and down, and the registry gives the same counter for the same name', () {
    registry.counter('connections').increment(by: 3);
    registry.counter('connections').decrement();
    expect(registry.counter('connections').count, 2);
  });

  test('a gauge reads its function each time, and a function that throws gives null', () {
    var pending = 4;
    final gauge = registry.gauge('outbox.pending', () => pending);
    // The gauge reads the variable in its function.
    // ignore: avoid-unused-assignment
    pending = 7;
    expect(gauge.value, 7);
    expect(registry.gauge('outbox.pending', () => 0).value, 7, reason: 'the first function stays');
    registry.removeGauge('outbox.pending');
    expect(registry.gauge('outbox.pending', () => 0).value, 0);
    expect(registry.gauge('broken', () => throw StateError('down')).value, isNull);
  });

  group('a meter of 60 events', () {
    late Meter meter;
    setUp(() => meter = registry.meter('requests')..mark(by: 60));

    test('has no rate before the first tick', () {
      expect(meter.oneMinuteRate, 0);
    });

    test('gives the count, the moving averages and the mean rate after 5 seconds', () {
      clock.advance(const Duration(seconds: 5));
      expect(meter.count, 60);
      expect(meter.oneMinuteRate, closeTo(12, 1e-9));
      expect(meter.fifteenMinuteRate, closeTo(12, 1e-9));
      expect(meter.meanRate, closeTo(12, 1e-9));
    });

    test('decays the averages after one minute with no events, the short average first', () {
      clock.advance(const Duration(seconds: 5));
      clock.advance(const Duration(minutes: 1));
      expect(meter.oneMinuteRate, closeTo(12 * exp(-1), 1e-9));
      expect(meter.fifteenMinuteRate, greaterThan(meter.oneMinuteRate));
    });

    test('has almost no one-minute rate after 6 hours with no events', () {
      clock.advance(const Duration(seconds: 5));
      clock.advance(const Duration(hours: 6));
      expect(meter.oneMinuteRate, lessThan(1e-9));
    });
  });

  group('a histogram of the values 1 to 100', () {
    late Histogram histogram;
    setUp(() {
      histogram = registry.histogram('sizes');
      List.generate(100, (index) => index + 1).forEach(histogram.update);
    });

    test('gives the count, the extremes and the mean', () {
      final snapshot = histogram.snapshot();
      expect(histogram.count, 100);
      expect((snapshot.min, snapshot.max), (1, 100));
      expect(snapshot.mean, closeTo(50.5, 1e-9));
    });

    test('gives the percentiles and the standard deviation', () {
      final snapshot = histogram.snapshot();
      expect((snapshot.value(0.5), snapshot.value(0.99)), (50, 99));
      expect(snapshot.stdDev, closeTo(28.866, 1e-3));
    });
  });

  test('an empty histogram gives 0 for a percentile', () {
    expect(registry.histogram('empty').snapshot().value(0.99), 0);
  });

  group('the reservoir', () {
    late Histogram histogram;
    setUp(() {
      histogram = registry.histogram('durations');
      List.filled(2000, 1).forEach(histogram.update);
    });

    test('keeps a fixed number of samples', () {
      expect(histogram.snapshot().size, 1028);
    });

    test('prefers the recent values', () {
      clock.advance(const Duration(minutes: 10));
      List.filled(1028, 500).forEach(histogram.update);
      expect(histogram.count, 3028);
      expect(histogram.snapshot().value(0.5), 500);
    });

    test('keeps the samples when it rescales', () {
      clock.advance(const Duration(hours: 2));
      histogram.update(900);
      expect(histogram.snapshot().max, 900);
    });
  });

  test('after a long time with no samples, the reservoir drops the old samples', () {
    final histogram = registry.histogram('rare');
    histogram.update(5000);
    clock.advance(const Duration(days: 2));
    List.filled(100, 10).forEach(histogram.update);
    final snapshot = histogram.snapshot();
    expect((snapshot.max, snapshot.size), (10, 100));
  });

  test('a timer records durations in milliseconds and marks its meter', () {
    final timer = registry.timer('http.server.request.duration');
    timer.update(const Duration(milliseconds: 12));
    timer.updateMillis(3.5);
    expect(timer.count, 2);
    expect(timer.meter.count, 2);
    expect((timer.snapshot().min, timer.snapshot().max), (3.5, 12));
  });

  group('toData', () {
    setUp(() {
      registry.counter('b.count').increment();
      registry.meter('b.count').mark(by: 2);
      registry.counter('a.count').increment(by: 5);
      registry.gauge('a.gauge', () => 1.5);
      registry.timer('a.timer').updateMillis(4);
      registry.histogram('c.sizes').update(10);
    });

    test('gives the sections of the JSON shape of Dropwizard', () {
      final data = registry.toData();
      expect(data.keys, ['version', 'gauges', 'counters', 'histograms', 'meters', 'timers']);
      expect(data['version'], '4.0.0');
    });

    test('gives the counters, the gauges and the meters, sorted by name', () {
      final data = registry.toData();
      expect((data['counters']! as Map).keys, ['a.count', 'b.count']);
      expect(data['counters'], {
        'a.count': {'count': 5},
        'b.count': {'count': 1},
      });
      expect(data['gauges'], {
        'a.gauge': {'value': 1.5},
      });
      expect(data['meters'], {'b.count': emptyMeter});
    });

    test('gives the fields of a timer and of a histogram', () {
      final data = registry.toData();
      final timer = (data['timers']! as Map)['a.timer'] as Map;
      expect(timer.keys, timerFields);
      expect((timer['count'], timer['p99'], timer['duration_units']), (1, 4.0, 'milliseconds'));
      expect(((data['histograms']! as Map)['c.sizes'] as Map)['max'], 10.0);
    });

    test('with a filter gives only the names with the prefix', () {
      final filtered = registry.toData(filter: 'a.');
      expect((filtered['counters']! as Map).keys, ['a.count']);
      expect(filtered['meters'], isEmpty);
    });

    test('with include gives only the names that it accepts', () {
      final included = registry.toData(include: (name) => name.endsWith('.timer'));
      expect((included['timers']! as Map).keys, ['a.timer']);
      expect(included['counters'], isEmpty);
    });
  });
}
