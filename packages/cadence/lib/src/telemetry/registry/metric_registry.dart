/// The registry of named metrics in the process, as in Dropwizard Metrics.
library;

import 'dart:math' as math;

import '../../support/clock.dart';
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
/// ```dart
/// final registry = MetricRegistry();
/// registry.meter('orders.created').mark();
/// registry.gauge('outbox.pending', () => pending);
/// ```
final class MetricRegistry {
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

  /// Gives the counter [name].
  Counter counter(String name) => _counters[name] ??= Counter();

  /// Gives the gauge [name]. The first call sets the function [read]. Each later call keeps the first function.
  Gauge gauge(String name, num? Function() read) => _gauges[name] ??= Gauge(read);

  /// Gives the meter [name].
  Meter meter(String name) => _meters[name] ??= Meter(clock);

  /// Gives the histogram [name].
  Histogram histogram(String name) => _histograms[name] ??= Histogram(_reservoir());

  /// Gives the timer [name].
  MetricTimer timer(String name) => _timers[name] ??= MetricTimer(Meter(clock), Histogram(_reservoir()));

  /// Removes the gauge [name], so that a later call to [gauge] sets a new function.
  void removeGauge(String name) => _gauges.remove(name);

  DecayingReservoir _reservoir() => DecayingReservoir(clock: clock, random: _random);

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
