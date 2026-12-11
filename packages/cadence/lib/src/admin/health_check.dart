/// The health checks of an app, as in Dropwizard Metrics.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../support/circuit_breaker.dart';
import '../work/unit_of_work.dart';

/// The result of one health check: healthy or unhealthy, with a message.
final class Health {
  /// A healthy result, with an optional [message].
  const Health.healthy({this.message}) : isHealthy = true;

  /// An unhealthy result. The [message] tells the operator the cause.
  const Health.unhealthy(String this.message) : isHealthy = false;

  /// Whether the check passed.
  final bool isHealthy;

  /// The message for the operator, or `null`.
  final String? message;

  @override
  String toString() =>
      isHealthy ? 'healthy${message == null ? '' : ': $message'}' : 'unhealthy${message == null ? '' : ': $message'}';
}

/// A named check of a part of the app, for example the database.
///
/// The [check] must give a [Health]. If it throws, or if it does not finish in the [timeout], the result is
/// unhealthy. Thus the runner of the checks is a safety net, as the safety net of the engine.
///
/// ```dart
/// HealthCheck('cache', () async => await cache.ping() ? const Health.healthy() : const Health.unhealthy('no reply'));
/// ```
final class HealthCheck {
  /// Makes the check [name] that runs [check], with the time limit [timeout].
  const HealthCheck(this.name, this.check, {this.timeout = const Duration(seconds: 5)});

  /// Makes the check [name] that begins a work of the [unitOfWork] on the [root], and rolls it back.
  ///
  /// The check is unhealthy if the work does not begin, or if the rollback fails. Use it to examine the database.
  static HealthCheck work<R, D>(
    UnitOfWork<R, D> unitOfWork,
    R root, {
    String name = 'database',
    Duration timeout = const Duration(seconds: 5),
  }) => .new(name, () async {
    final begun = await unitOfWork.begin(root, requestId: 'health_check');
    if (begun case Fail(:final issues)) return Health.unhealthy('the work did not begin: ${_codes(issues)}');
    final work = begun.valueOrNull!;
    if (await work.rollback() case Fail(:final issues)) {
      return Health.unhealthy('the rollback failed: ${_codes(issues)}');
    }
    return const Health.healthy();
  }, timeout: timeout);

  /// Makes the check [name] that is unhealthy if the [count] is more than [max].
  ///
  /// Use it for the backlog of the outbox or for the dead jobs, with a count function of the app. If [count] gives
  /// a `Fail`, the check is unhealthy.
  static HealthCheck threshold(
    String name, {
    required Future<Checked<int>> Function() count,
    required int max,
    Duration timeout = const Duration(seconds: 5),
  }) => .new(name, () async {
    return switch (await count()) {
      Fail(:final issues) => Health.unhealthy('the count failed: ${_codes(issues)}'),
      Pass(:final value) when value > max => Health.unhealthy('$value is more than $max'),
      Pass(:final value) => Health.healthy(message: '$value'),
    };
  }, timeout: timeout);

  /// Makes the check of the [breaker], with the name `breaker.<name>`. The message is the state of the breaker.
  ///
  /// The check is healthy in each state, because an open breaker shows a fault of another service, not of this
  /// instance. An unhealthy check stops the traffic of a load balancer to the instance. Read the message, or the
  /// gauge of the breaker, to see an open breaker.
  static HealthCheck breaker(CircuitBreaker breaker) => .new('breaker.${breaker.name}', () async {
    return switch (breaker.state) {
      .closed => const Health.healthy(message: 'closed'),
      .halfOpen => const Health.healthy(message: 'half open'),
      .open => Health.healthy(message: 'open for ${breaker.retryAfter?.inSeconds ?? 0} more seconds'),
    };
  });

  /// The name, for example `database`. The admin route `GET /_admin/health?only=<name>` runs only this check.
  final String name;

  /// The function that examines the part of the app.
  final Future<Health> Function() check;

  /// The time limit of the check.
  final Duration timeout;

  /// Runs the check, and gives its result. This method does not throw.
  Future<HealthResult> run() async {
    final watch = Stopwatch()..start();
    Health health;
    try {
      health = await check().timeout(timeout);
    } on TimeoutException {
      health = Health.unhealthy('the check did not finish in ${timeout.inMilliseconds} ms');
    } on Object catch (error) {
      health = Health.unhealthy('the check threw ${error.runtimeType}');
    }
    return HealthResult(name, health, watch.elapsed);
  }

  /// Runs each of the [checks] at the same time, and gives their results in the sequence of [checks].
  static Future<List<HealthResult>> runAll(Iterable<HealthCheck> checks) =>
      Future.wait([for (final check in checks) check.run()]);

  static String _codes(Issues issues) => issues.map((issue) => issue.code).join(', ');

  @override
  String toString() => 'HealthCheck($name)';
}

/// The result of one run of a [HealthCheck].
final class HealthResult {
  /// Makes the result of the check [name], with its [health] and its [duration].
  const HealthResult(this.name, this.health, this.duration);

  /// The name of the check.
  final String name;

  /// The result.
  final Health health;

  /// How long the check ran.
  final Duration duration;

  // #docregion expression
  /// The Data of the result: `healthy`, `message` if there is one, and `duration` in milliseconds.
  Map<String, Object?> toData() => {
    'healthy': health.isHealthy,
    'message': ?health.message,
    'duration': duration.inMicroseconds / Duration.microsecondsPerMillisecond,
  };
  // #enddocregion expression
}

/// A health check that is not healthy. The admin route `GET /_admin/health` gives one issue for each such check.
///
/// The status is `503`, so a load balancer stops the traffic to the instance.
final class HealthCheckFailed extends DomainIssue {
  /// Makes the kind for the check [check], with the [message] of its result.
  const HealthCheckFailed(this.check, this.message);

  /// The public description of this kind.
  static const info = IssueInfo<HealthCheckFailed>('cadence.health_check_failed', status: 503);

  /// The name of the check.
  final String check;

  /// The message of the result.
  final String message;

  @override
  IssueInfo<HealthCheckFailed> get descriptor => info;

  @override
  IssueSource get defaultSource => .internal;

  @override
  Map<String, Object?> get params => {'check': check, 'message': message};
}
