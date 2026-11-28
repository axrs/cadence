/// The types of metric in a `MetricRegistry`: counters, gauges, meters, histograms and timers.
library;

import 'dart:math' as math;

import '../../support/clock.dart';
import 'decaying_reservoir.dart';

/// A value that goes up or down, for example the number of open connections.
final class Counter {
  /// Makes a counter with the value 0.
  Counter();

  int _count = 0;

  /// The value now.
  int get count => _count;

  /// Adds [by] to the value.
  void increment({int by = 1}) => _count += by;

  /// Subtracts [by] from the value.
  void decrement({int by = 1}) => _count -= by;
}

/// A value that a function reads when the registry shows it, for example the number of pending outbox entries.
final class Gauge {
  /// Makes the gauge that reads its value with the function `read`.
  Gauge(this._read);

  final num? Function() _read;

  /// Reads the value now, or gives `null` if the function throws.
  num? get value {
    try {
      return _read();
    } on Object {
      return null;
    }
  }
}

/// An exponentially weighted moving average of a rate, with a tick every 5 seconds.
final class _MovingAverage {
  _MovingAverage(int minutes) : _alpha = 1 - math.exp(-Meter.tick.inSeconds / 60 / minutes);

  final double _alpha;
  double _rate = 0;
  bool _started = false;

  /// The rate in events for each second.
  double get rate => _rate;

  void apply(int events, int ticks) {
    if (ticks <= 0) return;
    final instant = events / Meter.tick.inSeconds;
    if (_started) {
      _rate += _alpha * (instant - _rate);
    } else {
      _rate = instant;
      _started = true;
    }
    // Each tick after the first has no events.
    _rate *= math.pow(1 - _alpha, ticks - 1);
  }
}

/// A count of events, with the mean rate and the 1, 5 and 15 minute moving averages of the rate.
///
/// Each rate is in events for each second. The moving averages change one time for each [tick].
final class Meter {
  /// Makes the meter that reads the time from the `clock`.
  Meter(this._clock) : _start = _clock.now(), _lastTick = _clock.now();

  /// The interval between two changes of the moving averages.
  static const tick = Duration(seconds: 5);

  final Clock _clock;
  final DateTime _start;
  DateTime _lastTick;
  int _count = 0;
  int _uncounted = 0;
  final _m1 = _MovingAverage(1);
  final _m5 = _MovingAverage(5);
  final _m15 = _MovingAverage(15);

  /// The number of events.
  int get count => _count;

  /// Records [by] events now.
  void mark({int by = 1}) {
    _tickIfDue();
    _count += by;
    _uncounted += by;
  }

  /// The mean rate since the meter was made, or 0 if it has no events.
  double get meanRate {
    if (_count == 0) return 0;
    final seconds = _clock.now().difference(_start).inMicroseconds / Duration.microsecondsPerSecond;
    return seconds <= 0 ? 0 : _count / seconds;
  }

  /// The moving average of the rate over 1 minute.
  double get oneMinuteRate {
    _tickIfDue();
    return _m1.rate;
  }

  /// The moving average of the rate over 5 minutes.
  double get fiveMinuteRate {
    _tickIfDue();
    return _m5.rate;
  }

  /// The moving average of the rate over 15 minutes.
  double get fifteenMinuteRate {
    _tickIfDue();
    return _m15.rate;
  }

  void _tickIfDue() {
    final ticks = _clock.now().difference(_lastTick).inMicroseconds ~/ tick.inMicroseconds;
    if (ticks <= 0) return;
    _lastTick = _lastTick.add(tick * ticks);
    for (final average in [_m1, _m5, _m15]) {
      average.apply(_uncounted, ticks);
    }
    _uncounted = 0;
  }
}

/// A distribution of values, for example the sizes of the request bodies.
///
/// The statistics come from a [DecayingReservoir], so they show the recent values most.
final class Histogram {
  /// Makes the histogram on the `reservoir`.
  Histogram(this._reservoir);

  final DecayingReservoir _reservoir;
  int _count = 0;

  /// The number of values that the histogram got.
  int get count => _count;

  /// Adds the [value].
  void update(num value) {
    _count++;
    _reservoir.update(value.toDouble());
  }

  /// Gives the statistics of the recent values.
  HistogramSnapshot snapshot() => _reservoir.snapshot();
}

/// A [Meter] and a [Histogram] of durations, for example the duration of each request.
///
/// The histogram holds each duration in milliseconds.
///
/// The name is not `Timer`, because `dart:async` has a `Timer`.
final class MetricTimer {
  /// Makes the timer from the [meter] and the [histogram].
  MetricTimer(this.meter, this.histogram);

  /// The count and the rates of the durations.
  final Meter meter;

  /// The distribution of the durations, in milliseconds.
  final Histogram histogram;

  /// The number of durations.
  int get count => histogram.count;

  /// Records the [duration].
  void update(Duration duration) => updateMillis(duration.inMicroseconds / Duration.microsecondsPerMillisecond);

  /// Records a duration of [millis] milliseconds.
  void updateMillis(num millis) {
    meter.mark();
    histogram.update(millis);
  }

  /// Gives the statistics of the recent durations, in milliseconds.
  HistogramSnapshot snapshot() => histogram.snapshot();
}
