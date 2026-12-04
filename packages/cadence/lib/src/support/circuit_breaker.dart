/// A circuit breaker and a bulkhead for the calls to another system. They do no I/O.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../telemetry/registry/metric_registry.dart';
import 'clock.dart';

/// The state of a [CircuitBreaker].
enum BreakerState {
  /// The breaker lets each call through, and counts the failures.
  closed,

  /// The breaker lets some trial calls through. Their results close the breaker or open it again.
  halfOpen,

  /// The breaker refuses each call at once.
  open,
}

/// Stops the calls to a service that fails, so that each request does not wait until its deadline.
///
/// The breaker counts the results of the calls in the last [window]. If the window has [minimumCalls] calls or more,
/// and the part of failed calls is [failureRate] or more, the breaker opens. An open breaker refuses each call at
/// once, with `UpstreamUnavailable` and the time until it is half open. After [openFor], the breaker is half open: it
/// lets [halfOpenCalls] trial calls through. If each trial passes, the breaker closes. If a trial fails, the breaker
/// opens again.
///
/// A failed call is a `Fail` with `UpstreamFailed`, `UpstreamTimedOut`, `UpstreamUnavailable`, `DeadlineExceeded` or
/// `Unexpected`, or a call that throws. Each other result passes, because the service gave an answer.
///
/// Make one breaker for each service, and keep it for the life of the process. The breaker does no I/O, and it
/// does not share its state with other processes.
///
/// ```dart
/// final rates = CircuitBreaker('rates');
/// final rate = await rates.run(() => fetchRate(currency));
/// ```
final class CircuitBreaker {
  /// Makes the breaker of the service [name].
  ///
  /// Give a [failureRate] from 0 to 1, and a [minimumCalls] and [halfOpenCalls] of 1 or more. The [clock] gives the
  /// current time. Give a `MkClock` in tests.
  CircuitBreaker(
    this.name, {
    this.failureRate = 0.5,
    this.window = const Duration(seconds: 30),
    this.minimumCalls = 10,
    this.openFor = const Duration(seconds: 30),
    this.halfOpenCalls = 1,
    this.clock = const Clock.system(),
  });

  /// The name of the service. The issue `UpstreamUnavailable` of an open breaker has it.
  final String name;

  /// The part of failed calls in the [window] that opens the breaker, from 0 to 1.
  final double failureRate;

  /// The time of the results that the breaker counts.
  final Duration window;

  /// The minimum number of calls in the [window] before the breaker can open.
  final int minimumCalls;

  /// The time that the breaker stays open before it lets trial calls through.
  final Duration openFor;

  /// The number of trial calls of a half-open breaker.
  final int halfOpenCalls;

  /// The source of the current time.
  final Clock clock;

  final _results = <(DateTime, bool)>[];
  _Phase _state = const _Closed(0);

  /// The state now. An open breaker is half open after [openFor].
  BreakerState get state {
    if (_state case _Open(:final openedAt) when !clock.now().isBefore(openedAt.add(openFor))) {
      _move((generation) => _HalfOpen(generation));
    }
    return switch (_state) {
      _Closed() => .closed,
      _Open() => .open,
      _HalfOpen() => .halfOpen,
    };
  }

  /// The time until an open breaker is half open, or `null` if the breaker is not open.
  Duration? get retryAfter => switch ((state, _state)) {
    (.open, _Open(:final openedAt)) => openedAt.add(openFor).difference(clock.now()),
    _ => null,
  };

  /// Runs the [call] if the breaker lets it through, and counts its result.
  ///
  /// If the breaker is open, the result is a `Fail` with `UpstreamUnavailable` at once. The same applies if each trial
  /// call of a half-open breaker is in progress. Then the breaker does not run the [call]. If the [call] throws, the result
  /// is a `Fail` with `Unexpected`, and the breaker counts a failure. This method does not throw.
  Future<Checked<T>> run<T>(Future<Checked<T>> Function() call) async {
    final current = state;
    if (current == .open) return _refuse(retryAfter);
    if (_state case final _HalfOpen half) {
      if (half.trials >= halfOpenCalls) return _refuse(null);
      _state = half.withTrial();
    }
    final generation = _state.generation;
    Checked<T> result;
    try {
      result = await call();
    } on Object catch (error, stackTrace) {
      result = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    // A result from before a change of the state does not count.
    if (generation == _state.generation) _count(failed: isFailure(result));
    return result;
  }

  /// Whether the breaker counts the [result] as a failure of the service.
  static bool isFailure(Checked<Object?> result) => switch (result) {
    Pass() => false,
    Fail(:final issues) => issues.any(
      (issue) => switch (issue.kind) {
        UpstreamFailed() || UpstreamTimedOut() || UpstreamUnavailable() || DeadlineExceeded() || Unexpected() => true,
        // An issue has many kinds, and an app adds its own. The other kinds share one answer.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        _ => false,
      },
    ),
  };

  /// Adds a gauge of the state to the [registry]: `cadence.breaker.state{name=<name>}`.
  ///
  /// The value is 0 if the breaker is closed, 1 if it is half open, and 2 if it is open.
  void registerIn(MetricRegistry registry) =>
      registry.gauge(MetricRegistry.nameOf(gaugeName, {'name': name}), () => state.index);

  /// The name of the gauge of the state of each breaker.
  static const gaugeName = 'cadence.breaker.state';

  Fail<T> _refuse<T>(Duration? wait) => .new(Issues.single(UpstreamUnavailable(name, retryAfter: wait)));

  void _count({required bool failed}) {
    final now = clock.now();
    switch (_state) {
      case final _HalfOpen half:
        if (failed) return _open(now);
        final passed = half.withPass();
        _state = passed;
        if (passed.passed >= halfOpenCalls) _move(_Closed.new);
      case _Closed():
        _results
          ..add((now, failed))
          ..removeWhere((result) => !result.$1.isAfter(now.subtract(window)));
        final failures = _results.where((result) => result.$2).length;
        if (_results.length >= minimumCalls && failures > 0 && failures >= failureRate * _results.length) _open(now);
      case _Open():
        break;
    }
  }

  void _open(DateTime now) => _move((generation) => _Open(generation, openedAt: now));

  /// Moves to the phase that [next] makes with the next generation, and forgets the results of the window.
  void _move(_Phase Function(int generation) next) {
    _state = next(_state.generation + 1);
    _results.clear();
  }

  @override
  String toString() => 'CircuitBreaker($name, ${state.name})';
}

/// Limits the number of calls to a service that run at the same time.
///
/// If [maxConcurrent] calls are in progress, the bulkhead refuses the next call at once, with
/// `UpstreamUnavailable`. It does not wait. Thus a slow service does not hold each request of the app.
final class Bulkhead {
  /// Makes the bulkhead of the service [name]. Give a [maxConcurrent] of 1 or more.
  Bulkhead(this.name, {required this.maxConcurrent});

  /// The name of the service. The issue `UpstreamUnavailable` of a full bulkhead has it.
  final String name;

  /// The maximum number of calls in progress.
  final int maxConcurrent;

  var _active = 0;

  /// The number of calls in progress.
  int get active => _active;

  /// Runs the [call] if fewer than [maxConcurrent] calls are in progress.
  ///
  /// If the bulkhead is full, the result is a `Fail` with `UpstreamUnavailable` at once. If the [call] throws, the
  /// result is a `Fail` with `Unexpected`. This method does not throw.
  Future<Checked<T>> run<T>(Future<Checked<T>> Function() call) async {
    if (_active >= maxConcurrent) return Fail(Issues.single(UpstreamUnavailable(name)));
    _active++;
    try {
      return await call();
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    } finally {
      _active--;
    }
  }

  /// Adds a gauge of the calls in progress to the [registry]: `cadence.bulkhead.active{name=<name>}`.
  void registerIn(MetricRegistry registry) =>
      registry.gauge(MetricRegistry.nameOf(gaugeName, {'name': name}), () => _active);

  /// The name of the gauge of the calls in progress of each bulkhead.
  static const gaugeName = 'cadence.bulkhead.active';

  @override
  String toString() => 'Bulkhead($name, $_active of $maxConcurrent)';
}

/// The phase of a [CircuitBreaker]. Each change of the phase has a new [generation].
sealed class _Phase {
  const _Phase(this.generation);

  /// The number of the phase. A result from an older generation does not count.
  final int generation;
}

/// The breaker lets each call through, and counts the failures in the window.
final class _Closed extends _Phase {
  const _Closed(super.generation);
}

/// The breaker refuses each call since [openedAt].
final class _Open extends _Phase {
  const _Open(super.generation, {required this.openedAt});

  final DateTime openedAt;
}

/// The breaker lets a few trial calls through. [trials] is the number of calls, and [passed] the calls that passed.
final class _HalfOpen extends _Phase {
  const _HalfOpen(super.generation, {this.trials = 0, this.passed = 0});

  final int trials;
  final int passed;

  /// Gives this phase with one more trial call.
  _HalfOpen withTrial() => _HalfOpen(generation, trials: trials + 1, passed: passed);

  /// Gives this phase with one more trial call that passed.
  _HalfOpen withPass() => _HalfOpen(generation, trials: trials, passed: passed + 1);
}
