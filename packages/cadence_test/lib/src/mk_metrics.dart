/// A metric registry for a test, and the matchers of its metrics.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:matcher/matcher.dart';

import 'mk_clock.dart';

/// A [MetricRegistry] on an [MkClock], for a test.
///
/// Give it to `Observability(metrics:)`. Then examine it with [hasTimer], [hasMeter], [hasCounter], [hasHistogram]
/// and [hasGauge]. The [registry] chooses its samples with a seeded `Random`, so each run gives the same statistics.
///
/// ```dart
/// final metrics = MkMetrics();
/// final app = MkApp(routes: routes, dependencies: shop, observability: Observability(metrics: metrics));
/// await app.send(MkRequest.get('/products/prd_1'));
/// expect(metrics, hasTimer('http.server.request.duration', count: 1));
/// ```
final class MkMetrics implements MetricExport {
  /// Makes the registry on the [clock]. The default clock gives 2026-01-01 in UTC.
  ///
  /// The [seed] sets the `Random` that chooses the samples of each histogram.
  factory MkMetrics({MkClock? clock, int seed = 1}) {
    final used = clock ?? MkClock(DateTime.utc(2026));
    return MkMetrics._(used, MetricRegistry(clock: used, random: Random(seed)));
  }

  MkMetrics._(this.clock, this.registry);

  /// The clock of the meters and the histograms. Use `clock.advance` to move the rates and the reservoirs.
  final MkClock clock;

  /// The registry that holds the metrics.
  final MetricRegistry registry;

  @override
  void record(Metric metric) => registry.record(metric);

  /// The metrics in Dropwizard's JSON shape. See `MetricRegistry.toData`.
  Map<String, Object?> toData({String filter = ''}) => registry.toData(filter: filter);
}

/// Matches an [MkMetrics] or a [MetricRegistry] that has the timer [name].
///
/// The [count] is the sum of the counts of each entry of [name] whose dimensions include [dimensions]. It is a
/// value or a matcher. If you do not give it, the matcher accepts each count.
///
/// ```dart
/// expect(metrics, hasTimer('http.server.request.duration', count: 1, dimensions: {'status': '2xx'}));
/// ```
Matcher hasTimer(String name, {Object? count, Map<String, String> dimensions = const {}}) =>
    _HasMetric('timers', 'timer', name, dimensions: dimensions, field: 'count', expected: count);

/// Matches an [MkMetrics] or a [MetricRegistry] that has the meter [name]. See [hasTimer] for the arguments.
Matcher hasMeter(String name, {Object? count, Map<String, String> dimensions = const {}}) =>
    _HasMetric('meters', 'meter', name, dimensions: dimensions, field: 'count', expected: count);

/// Matches an [MkMetrics] or a [MetricRegistry] that has the counter [name]. See [hasTimer] for the arguments.
Matcher hasCounter(String name, {Object? count, Map<String, String> dimensions = const {}}) =>
    _HasMetric('counters', 'counter', name, dimensions: dimensions, field: 'count', expected: count);

/// Matches an [MkMetrics] or a [MetricRegistry] that has the histogram [name]. See [hasTimer] for the arguments.
Matcher hasHistogram(String name, {Object? count, Map<String, String> dimensions = const {}}) =>
    _HasMetric('histograms', 'histogram', name, dimensions: dimensions, field: 'count', expected: count);

/// Matches an [MkMetrics] or a [MetricRegistry] that has the gauge [name] with the [value].
///
/// The [value] is a value or a matcher. If more than one entry of [name] has the [dimensions], the value is their
/// sum.
Matcher hasGauge(String name, {Object? value, Map<String, String> dimensions = const {}}) =>
    _HasMetric('gauges', 'gauge', name, dimensions: dimensions, field: 'value', expected: value);

final class _HasMetric extends Matcher {
  _HasMetric(
    this.section,
    this.type,
    this.name, {
    required this.dimensions,
    required this.field,
    required Object? expected,
  }) : expected = expected == null ? null : wrapMatcher(expected);

  final String section;
  final String type;
  final String name;
  final Map<String, String> dimensions;
  final String field;
  final Matcher? expected;

  /// Gives the sum of the [field] of each matching entry, or `null` if no entry matches.
  num? _total(Object? item) {
    final data = switch (item) {
      MkMetrics() => item.registry.toData(filter: name),
      MetricRegistry() => item.toData(filter: name),
      _ => null,
    };
    if (data?[section] case final Map<String, Object?> entries) return _sum(entries);
    return null;
  }

  /// Gives the sum of the [field] of each of the [entries] that matches, or `null` if no entry matches.
  num? _sum(Map<String, Object?> entries) {
    num? total;
    for (final MapEntry(:key, :value) in entries.entries) {
      if (_dimensionsOf(key) case final found? when _accepts(found)) {
        total = (total ?? 0) + _valueOf(value);
      }
    }
    return total;
  }

  /// Gives the number of the [field] in the [entry], or 0 if the entry does not have it.
  num _valueOf(Object? entry) => switch (entry) {
    final Map<String, Object?> map => switch (map[field]) {
      final num value => value,
      _ => 0,
    },
    _ => 0,
  };

  // Gives the dimensions of the entry [key], or `null` if the entry is not of [name].
  Map<String, String>? _dimensionsOf(String key) {
    if (key == name) return const {};
    if (!key.startsWith('$name{') || !key.endsWith('}')) return null;
    return {
      for (final pair in key.substring(name.length + 1, key.length - 1).split(','))
        if (pair.indexOf('=') case final at when at > 0) pair.substring(0, at): pair.substring(at + 1),
    };
  }

  bool _accepts(Map<String, String> found) => dimensions.entries.every((entry) => found[entry.key] == entry.value);

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final total = _total(item);
    return total != null && (expected?.matches(total, matchState) ?? true);
  }

  @override
  Description describe(Description description) {
    description.add('a $type $name');
    if (dimensions.isNotEmpty) description.add(' with $dimensions');
    if (expected case final expected?) description.add(' and a $field of ').addDescriptionOf(expected);
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (item is! MkMetrics && item is! MetricRegistry) return mismatchDescription.add('is not a metric registry');
    final total = _total(item);
    return total == null
        ? mismatchDescription.add('has no $type $name with $dimensions')
        : mismatchDescription.add('has a $field of $total');
  }
}
