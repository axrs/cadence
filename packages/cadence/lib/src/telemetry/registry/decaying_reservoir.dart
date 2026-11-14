/// The samples of a histogram, with more weight on recent values.
library;

import 'dart:collection';
import 'dart:math' as math;

import '../../support/clock.dart';

/// The statistics of the samples of a histogram at one time.
///
/// Each value has a weight. A recent value has more weight than an old value.
final class HistogramSnapshot {
  /// Makes the snapshot of the `values`, sorted from the smallest, with their normalized `weights`.
  HistogramSnapshot._(this._values, this._weights) : _quantiles = _cumulative(_weights);

  /// The snapshot of a histogram with no values. Each statistic is 0.
  static final empty = HistogramSnapshot._(const [], const []);

  final List<double> _values;
  final List<double> _weights;
  final List<double> _quantiles;

  static List<double> _cumulative(List<double> weights) {
    final sums = <double>[];
    var sum = 0.0;
    for (final weight in weights) {
      sums.add(sum);
      sum += weight;
    }
    return sums;
  }

  /// The number of samples in the snapshot. This is not the number of values that the histogram got.
  int get size => _values.length;

  /// The smallest sample, or 0 if the snapshot is empty.
  double get min => _values.isEmpty ? 0 : _values.first;

  /// The largest sample, or 0 if the snapshot is empty.
  double get max => _values.isEmpty ? 0 : _values.last;

  /// The weighted mean of the samples, or 0 if the snapshot is empty.
  double get mean {
    var sum = 0.0;
    for (var i = 0; i < _values.length; i++) {
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      sum += _values[i] * _weights[i];
    }
    return sum;
  }

  /// The weighted standard deviation of the samples, or 0 if the snapshot has fewer than 2 samples.
  double get stdDev {
    if (_values.length < 2) return 0;
    final mean = this.mean;
    var variance = 0.0;
    for (var i = 0; i < _values.length; i++) {
      final difference = _values[i] - mean;
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      variance += _weights[i] * difference * difference;
    }
    return math.sqrt(variance);
  }

  /// Gives the sample at the [quantile], from 0 to 1. For example, `value(0.99)` is the 99th percentile.
  ///
  /// If the snapshot is empty, gives 0. A [quantile] out of the range gives the nearest end.
  double value(double quantile) {
    if (_values.isEmpty) return 0;
    var low = 0;
    var high = _quantiles.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      // The search keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (_quantiles[middle] <= quantile) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return _values[(low - 1).clamp(0, _values.length - 1)];
  }
}

final class _Sample {
  _Sample(this.value, this.weight);

  final double value;
  double weight;
}

/// Keeps a fixed number of samples, with more weight on the recent values.
///
/// This is the forward-decay reservoir of Cormode and others, as in Dropwizard Metrics. With the default [size] and
/// [alpha], the snapshot shows the last 5 minutes most.
final class DecayingReservoir {
  /// Makes the reservoir that keeps [size] samples, and reads the time from the [clock].
  ///
  /// The [random] chooses which samples stay. Give a seeded `Random` in a test.
  DecayingReservoir({
    required Clock clock,
    math.Random? random,
    this.size = 1028,
    this.alpha = 0.015,
  }) : _clock = clock,
       _random = random ?? math.Random(),
       _start = clock.now(),
       _nextRescale = clock.now().add(_rescaleInterval);

  static const _rescaleInterval = Duration(hours: 1);

  /// The maximum number of samples.
  final int size;

  /// How fast an old value loses its weight.
  final double alpha;

  final Clock _clock;
  final math.Random _random;
  final _samples = SplayTreeMap<double, _Sample>();
  DateTime _start;
  DateTime _nextRescale;

  /// Adds the [value] at the time of the clock.
  void update(double value) {
    final now = _clock.now();
    if (!now.isBefore(_nextRescale)) _rescale(now);
    final weight = math.exp(alpha * _seconds(now.difference(_start)));
    final priority = weight / (1 - _random.nextDouble());
    if (_samples.length < size) {
      _samples[priority] = _Sample(value, weight);
    } else if (priority > _samples.firstKey()!) {
      _samples[priority] = _Sample(value, weight);
      if (_samples.length > size) _samples.remove(_samples.firstKey());
    }
  }

  /// Gives the statistics of the samples now.
  HistogramSnapshot snapshot() {
    final now = _clock.now();
    if (!now.isBefore(_nextRescale)) _rescale(now);
    if (_samples.isEmpty) return .empty;
    final samples = _samples.values.toList()..sort((a, b) => a.value.compareTo(b.value));
    final total = samples.fold(0.0, (sum, sample) => sum + sample.weight);
    return HistogramSnapshot._(
      [for (final sample in samples) sample.value],
      [for (final sample in samples) total == 0 ? 1 / samples.length : sample.weight / total],
    );
  }

  // Move the start time to [now], and scale each priority and weight. The weights then stay in the range of a double.
  void _rescale(DateTime now) {
    final scale = math.exp(-alpha * _seconds(now.difference(_start)));
    final entries = _samples.entries.toList();
    _samples.clear();
    for (final MapEntry(:key, :value) in entries) {
      // After a long time with no samples, the scale can be 0. A sample with a priority of 0 has no weight, and
      // would keep an old maximum. Thus remove it.
      final priority = key * scale;
      if (priority == 0) continue;
      value.weight *= scale;
      _samples[priority] = value;
    }
    _start = now;
    _nextRescale = now.add(_rescaleInterval);
  }

  static double _seconds(Duration duration) => duration.inMicroseconds / Duration.microsecondsPerSecond;
}
