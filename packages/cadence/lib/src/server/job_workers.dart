/// The workers and the scheduler of the jobs of an app, in the process of the server.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../job/job.dart';
import '../job/job_runner.dart';

/// Runs the jobs of an app in this process: workers for each queue, and a scheduler for the scheduled jobs.
///
/// Each queue gets as many workers as its `QueueOptions.concurrency`. A worker claims one job at a time with
/// `JobRunner.runOnce`. If it claims no job, it waits for [idle]. The scheduler calls `JobRunner.schedule`, then
/// waits until the next slot, for [maxSleep] at most.
///
/// With more than one instance of the app, each instance can run workers and a scheduler. The job store gives each
/// job to one worker, and each slot has one id, so a slot runs one time.
///
/// ```dart
/// final workers = JobWorkers(JobRunner.of(app))..start();
/// …
/// await workers.stop();
/// ```
final class JobWorkers<R, D> {
  /// Makes the workers.
  ///
  /// - [idle]: how long a worker waits after it claimed no job, or after a claim failed.
  /// - [maxSleep]: the longest time that the scheduler waits before it looks for due slots again.
  /// - [onFail]: gets the issues of each failed claim, schedule or record. Use it to write the issues to the log.
  JobWorkers(
    this.runner, {
    this.idle = const Duration(seconds: 1),
    this.maxSleep = const Duration(minutes: 1),
    void Function(String where, Issues issues)? onFail,
  }) : _onFail = onFail;

  /// The runner of the jobs.
  final JobRunner<R, D> runner;

  /// How long a worker waits after it claimed no job.
  final Duration idle;

  /// The longest time that the scheduler waits.
  final Duration maxSleep;

  final void Function(String where, Issues issues)? _onFail;
  final _stopping = Completer<void>();
  final List<Future<void>> _loops = [];
  var _ran = 0;

  /// The queues of the jobs, with the number of workers of each queue.
  Map<JobQueue, int> get queues => {
    for (final job in runner.jobs.jobs) job.queue: runner.jobs.optionsOf(job.queue).concurrency,
  };

  /// Whether the app has scheduled jobs, so the scheduler runs.
  bool get schedules => runner.jobs.jobs.any((job) => job is ScheduledJob);

  /// The number of jobs that the workers ran.
  int get ran => _ran;

  /// Whether the workers run.
  bool get running => _loops.isNotEmpty && !_stopping.isCompleted;

  /// Starts the workers and the scheduler.
  ///
  /// If the workers started before, does nothing and gives `false`. This method does not throw.
  bool start() {
    if (_loops.isNotEmpty || _stopping.isCompleted) return false;
    for (final MapEntry(key: queue, value: count) in queues.entries) {
      for (var i = 0; i < count; i++) {
        _loops.add(_work(queue));
      }
    }
    if (schedules) _loops.add(_schedule());
    return true;
  }

  /// Stops the workers and the scheduler, and lets each attempt that started finish in [timeout] at most.
  ///
  /// Gives `true` if all attempts finished in the time. A job that did not finish runs again after its lease. This
  /// method does not throw.
  Future<bool> stop({Duration timeout = const Duration(seconds: 10)}) async {
    if (!_stopping.isCompleted) _stopping.complete();
    try {
      await Future.wait(_loops).timeout(timeout);
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _work(JobQueue queue) async {
    while (!_stopping.isCompleted) {
      if (!await _runOne(queue)) await _sleep(idle);
    }
  }

  /// Runs one job of the [queue]. Gives `true` if the runner claimed a job, so that the worker continues at once.
  ///
  /// The runner must not throw. If it throws, the worker continues, so that the other jobs still run.
  Future<bool> _runOne(JobQueue queue) async {
    final Checked<JobReport> result;
    try {
      result = await runner.runOnce(queue: queue, limit: 1);
    } on Object catch (error, stackTrace) {
      _onFail?.call('claim ${queue.name}', Issues.single(Unexpected(error, stackTrace)));
      return false;
    }
    switch (result) {
      case Fail(:final issues):
        _onFail?.call('claim ${queue.name}', issues);
        return false;
      case Pass(:final value):
        _ran += value.claimed;
        for (final failed in value.results) {
          if (failed.recorded case Fail(:final issues)) _onFail?.call('record ${failed.attempt.job.jobId}', issues);
        }
        return value.claimed > 0;
    }
  }

  Future<void> _schedule() async {
    while (!_stopping.isCompleted) {
      try {
        if (await runner.schedule() case Fail(:final issues)) _onFail?.call('schedule', issues);
      } on Object catch (error, stackTrace) {
        // The scheduler must not throw. If it throws, the scheduler continues.
        _onFail?.call('schedule', Issues.single(Unexpected(error, stackTrace)));
      }
      final now = runner.clock.now();
      final next = runner.nextSlot(now);
      var wait = next == null ? maxSleep : next.difference(now);
      if (wait > maxSleep) wait = maxSleep;
      if (wait < .zero) wait = .zero;
      await _sleep(wait);
    }
  }

  /// Waits for [time], or until [stop].
  Future<void> _sleep(Duration time) => Future.any([Future<void>.delayed(time), _stopping.future]);

  @override
  String toString() =>
      'JobWorkers(${[for (final MapEntry(:key, :value) in queues.entries) '${key.name} ($value)'].join(', ')})';
}
