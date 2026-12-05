/// The registry of named metrics in the process, as in Dropwizard Metrics.
library;

import 'dart:math' as math;

import '../../support/clock.dart';
import '../metrics.dart';
import '../standard_metrics.dart';
import 'decaying_reservoir.dart';
import 'registry_metrics.dart';

/// Holds the named metrics of the process: counters, gauges, meters, histograms and timers.
///
/// Each method gives the metric with the name, and makes it the first time. A name is unique within one type. Thus
/// a counter and a meter can have the same name. [toData] gives each type in a different map.
///
/// The meters and the histograms read the time from the [clock]. The `random` chooses the samples of each histogram.
/// Give a fixed clock and a seeded `Random` in a test.
///
/// The registry is also a [MetricExport]. Give it to `Observability(metrics:)`, and it records the standard metrics
/// of each request. For how a measurement goes into the registry, see [record].
///
/// ```dart
/// final registry = MetricRegistry();
/// registry.meter('orders.created').mark();
/// registry.gauge('outbox.pending', () => pending);
/// App.build(observability: Observability(metrics: registry), ...);
/// ```
final class MetricRegistry implements MetricExport {
  /// Makes an empty registry.
  MetricRegistry({this.clock = const Clock.system(), math.Random? random}) : _random = random ?? math.Random();

  /// The version of Dropwizard's JSON shape that [toData] gives.
  static const dataVersion = '4.0.0';

  /// The source of the time for the meters and the histograms.
  final Clock clock;

  final math.Random _random;
  final _counters = <String, Counter>{};
  final _gauges = <String, Gauge>{};
  final _meters = <String, Meter>{};
  final _histograms = <String, Histogram>{};
  final _timers = <String, MetricTimer>{};
  final _recorded = <String, num>{};

  /// Gives the counter [name].
  Counter counter(String name) => _counters[name] ??= .new();

  /// Gives the gauge [name]. The first call sets the function [read]. Each later call keeps the first function.
  Gauge gauge(String name, num? Function() read) => _gauges[name] ??= .new(read);

  /// Gives the meter [name].
  Meter meter(String name) => _meters[name] ??= .new(clock);

  /// Gives the histogram [name].
  Histogram histogram(String name) => _histograms[name] ??= .new(_reservoir());

  /// Gives the timer [name].
  MetricTimer timer(String name) => _timers[name] ??= .new(Meter(clock), Histogram(_reservoir()));

  /// Removes the gauge [name], so that a later call to [gauge] sets a new function.
  void removeGauge(String name) => _gauges.remove(name);

  /// Gives the name of the entry for the metric [name] with the [dimensions].
  ///
  /// The dimensions go in braces after the name, with the keys in alphabetical order:
  /// `http.server.request.duration{method=GET,route=/products/:productId,status=2xx}`. With no dimensions, the name
  /// stays the same.
  static String nameOf(String name, Map<String, String> dimensions) {
    if (dimensions.isEmpty) return name;
    final keys = _sorted(dimensions.keys);
    return '$name{${keys.map((key) => '$key=${dimensions[key] ?? ''}').join(',')}}';
  }

  /// Gives the [keys] in alphabetical order.
  ///
  /// The standard metrics give their keys in alphabetical order. Thus most calls do not make a sorted copy.
  static Iterable<String> _sorted(Iterable<String> keys) => _isSorted(keys) ? keys : (keys.toList()..sort());

  static bool _isSorted(Iterable<String> keys) {
    String? last;
    for (final key in keys) {
      if (last != null && last.compareTo(key) > 0) return false;
      last = key;
    }
    return true;
  }

  /// Records the [metric] in the entry of its name and its dimensions. This method does not throw.
  ///
  /// - A counter marks a [Meter] with its value, so the entry has the count and the rates.
  /// - A gauge sets a [Gauge] that gives the last value.
  /// - A histogram with the unit `ms` updates a [MetricTimer]. Another histogram updates a [Histogram].
  ///
  /// For `http.server.request.duration`, the `status` dimension becomes its class, for example `2xx`. Thus the
  /// registry has few timers for each route. The other exports keep the full status.
  @override
  void record(Metric metric) {
    try {
      final name = nameOf(metric.name, _dimensionsOf(metric));
      switch (metric.kind) {
        case .counter:
          if (metric.value > 0) meter(name).mark(by: metric.value.round());
        case .gauge:
          _recorded[name] = metric.value;
          gauge(name, () => _recorded[name]);
        case .histogram when metric.unit == 'ms':
          timer(name).updateMillis(metric.value);
        case .histogram:
          histogram(name).update(metric.value);
      }
    } on Object {
      // Drop the measurement. A metric must not stop the request.
    }
  }

  /// Gives the dimensions of the [metric]. The status of a duration is a class, for example `2xx`.
  static Map<String, String> _dimensionsOf(Metric metric) => switch (metric.dimensions) {
    {'status': final status} when metric.name == StandardMetrics.duration && status.isNotEmpty => {
      ...metric.dimensions,
      'status': '${status[0]}xx',
    },
    final dimensions => dimensions,
  };

  DecayingReservoir _reservoir() => .new(clock: clock, random: _random);

  /// Gives the metrics in Dropwizard's JSON shape.
  ///
  /// The result has the keys `version`, `gauges`, `counters`, `histograms`, `meters` and `timers`. Each type is a map
  /// from the name to its values, in alphabetical order. If [filter] is not empty, the result has only the names
  /// that start with [filter]. If [include] is not `null`, the result has only the names that it accepts.
  Map<String, Object?> toData({String filter = '', bool Function(String name)? include}) {
    Map<String, Object?> section<T>(Map<String, T> metrics, Map<String, Object?> Function(T metric) data) => {
      for (final name in metrics.keys.toList()..sort())
        if (name.startsWith(filter) && (include?.call(name) ?? true)) name: data(metrics[name] as T),
    };
    return {
      'version': dataVersion,
      'gauges': section(_gauges, (gauge) => {'value': gauge.value}),
      'counters': section(_counters, (counter) => {'count': counter.count}),
      'histograms': section(_histograms, (histogram) => _statistics(histogram.count, histogram.snapshot())),
      'meters': section(_meters, (meter) => {..._rates(meter), 'units': 'events/second'}),
      'timers': section(
        _timers,
        (timer) => {
          ..._statistics(timer.count, timer.snapshot()),
          ..._rates(timer.meter),
          'duration_units': 'milliseconds',
          'rate_units': 'calls/second',
        },
      ),
    };
  }

  static Map<String, Object?> _statistics(int count, HistogramSnapshot snapshot) => {
    'count': count,
    'max': snapshot.max,
    'mean': snapshot.mean,
    'min': snapshot.min,
    'p50': snapshot.value(0.5),
    'p75': snapshot.value(0.75),
    'p95': snapshot.value(0.95),
    'p98': snapshot.value(0.98),
    'p99': snapshot.value(0.99),
    'p999': snapshot.value(0.999),
    'stddev': snapshot.stdDev,
  };

  static Map<String, Object?> _rates(Meter meter) => {
    'count': meter.count,
    'm15_rate': meter.fifteenMinuteRate,
    'm1_rate': meter.oneMinuteRate,
    'm5_rate': meter.fiveMinuteRate,
    'mean_rate': meter.meanRate,
  };
}
